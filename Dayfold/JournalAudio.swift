import AVFoundation
import Security
import SwiftUI

enum JournalKey {
  private static let item: [CFString: Any] = [
    kSecClass: kSecClassGenericPassword, kSecAttrService: "studio.dayfold.journal",
    kSecAttrAccount: "deepgram",
  ]
  static func read() -> String? {
    var query = item
    query[kSecReturnData] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }
  static func save(_ key: String) -> Bool {
    let data = Data(key.trimmed.utf8)
    guard !data.isEmpty else { return false }
    let status = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
    if status == errSecSuccess { return true }
    guard status == errSecItemNotFound else { return false }
    var query = item
    query[kSecValueData] = data
    query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
  }

  #if DEBUG
    // Personal-device installation can provision the key through the paired app container.
    static func importPersonalSetup() {
      let file = FileManager.default.temporaryDirectory.appendingPathComponent("deepgram.setup")
      guard let key = try? String(contentsOf: file, encoding: .utf8), save(key) else { return }
      try? FileManager.default.removeItem(at: file)
    }
  #endif
}

private struct VoiceError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}

// The tap copies owned mono PCM packets before AVAudioEngine recycles its buffers.
private final class JournalMicrophone {
  private let engine = AVAudioEngine()
  private var installed = false
  private var ownsSession = false

  func prepare() throws -> AVAudioFormat {
    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record, mode: .measurement)
      try session.setActive(true)
      ownsSession = true
    #endif
    let format = engine.inputNode.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw VoiceError(message: "Connect a microphone and try again.")
    }
    return format
  }

  func start(format: AVAudioFormat, into stream: AsyncThrowingStream<Data, Error>.Continuation)
    throws
  {
    guard
      let pcm = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: format.sampleRate, channels: 1, interleaved: true
      ),
      let converter = AVAudioConverter(from: format, to: pcm)
    else {
      throw VoiceError(message: "This microphone’s audio format is unavailable.")
    }
    engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
      guard buffer.frameLength > 0,
        let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: buffer.frameLength)
      else { return }
      do {
        try converter.convert(to: output, from: buffer)
        let audio = output.audioBufferList.pointee.mBuffers
        guard let bytes = audio.mData, audio.mDataByteSize > 0 else { return }
        if case .dropped = stream.yield(Data(bytes: bytes, count: Int(audio.mDataByteSize))) {
          stream.finish(
            throwing: VoiceError(
              message: "The connection fell behind. Review the text and record again."))
        }
      } catch {
        stream.finish(
          throwing: VoiceError(message: "The microphone format changed. Start dictation again."))
      }
    }
    installed = true
    engine.prepare()
    try engine.start()
  }

  func stop() {
    engine.stop()
    if installed {
      engine.inputNode.removeTap(onBus: 0)
      installed = false
    }
    #if os(iOS)
      if ownsSession {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        ownsSession = false
      }
    #endif
  }
}

@MainActor final class JournalDictation: ObservableObject {
  enum Phase { case idle, connecting, recording, finishing }
  @Published private(set) var phase: Phase = .idle
  @Published private(set) var interim = ""
  @Published private(set) var notice: String?
  private var run: UUID?
  private var microphone: JournalMicrophone?
  private var socket: URLSessionWebSocketTask?
  private var stream: AsyncThrowingStream<Data, Error>.Continuation?
  private var sending: Task<Void, Never>?
  private var receiving: Task<Void, Never>?
  private var deadline: Task<Void, Never>?
  private var append: ((String) -> Void)?
  private var heardSpeech = false

  func start(append: @escaping (String) -> Void) {
    guard phase == .idle, let key = JournalKey.read() else { return }
    let id = UUID()
    self.append = append
    run = id
    phase = .connecting
    notice = nil
    heardSpeech = false
    Task {
      #if os(macOS)
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
      #else
        let allowed = await AVAudioApplication.requestRecordPermission()
      #endif
      guard run == id else { return }
      guard allowed else {
        end("Allow microphone access in iPhone Settings to dictate a reflection.")
        return
      }
      do {
        let mic = JournalMicrophone()
        microphone = mic
        let format = try mic.prepare()
        var components = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        components.queryItems = [
          .init(name: "model", value: "nova-3"), .init(name: "language", value: "en"),
          .init(name: "smart_format", value: "true"), .init(name: "interim_results", value: "true"),
          .init(name: "encoding", value: "linear16"), .init(name: "channels", value: "1"),
          .init(name: "sample_rate", value: String(Int(format.sampleRate))),
        ]
        var request = URLRequest(url: components.url!, timeoutInterval: 15)
        request.setValue("Token " + key, forHTTPHeaderField: "Authorization")
        let ws = URLSession.shared.webSocketTask(with: request)
        socket = ws
        ws.resume()
        armDeadline(
          id, seconds: 15,
          message: "Deepgram took too long to connect. Check your connection and try again.")
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
          ws.sendPing { error in
            if let error { ready.resume(throwing: error) } else { ready.resume() }
          }
        }
        guard run == id else { return }
        deadline?.cancel()
        let (packets, input) = AsyncThrowingStream<Data, Error>.makeStream(
          bufferingPolicy: .bufferingOldest(64))
        stream = input
        try mic.start(format: format, into: input)
        phase = .recording
        sending = Task {
          do {
            for try await packet in packets { try await ws.send(.data(packet)) }
            guard run == id else { return }
            try await ws.send(.string(#"{"type":"CloseStream"}"#))
          } catch { fail(id, error) }
        }
        receiving = Task {
          do {
            while run == id {
              let message = try await ws.receive()
              guard run == id else { return }
              switch message {
              case .string(let text): try receive(Data(text.utf8))
              case .data(let bytes): try receive(bytes)
              @unknown default: break
              }
            }
          } catch { fail(id, error) }
        }
      } catch { fail(id, error) }
    }
  }

  private struct Reply: Decodable {
    struct Channel: Decodable {
      struct Alternative: Decodable { let transcript: String }
      let alternatives: [Alternative]
    }
    let type: String
    let is_final: Bool?
    let channel: Channel?
  }
  private func receive(_ data: Data) throws {
    let reply = try JSONDecoder().decode(Reply.self, from: data)
    switch reply.type {
    case "Results":
      let words = reply.channel?.alternatives.first?.transcript.trimmed ?? ""
      if reply.is_final == true {
        interim = ""
        if !words.isEmpty {
          append?(words)
          heardSpeech = true
        }
      } else {
        interim = words
      }
    case "Metadata" where phase == .finishing:
      end(heardSpeech || !interim.isEmpty ? nil : "No speech was detected. Try dictating again.")
    case "Error": end("Deepgram could not transcribe this session. Review your text and try again.")
    default: break
    }
  }
  private func fail(_ id: UUID, _ error: Error) {
    guard run == id else { return }
    if let error = error as? VoiceError {
      end(error.message)
      return
    }
    if phase == .connecting {
      end(
        "Couldn’t connect to Deepgram. Check your internet connection, API key, and Deepgram credit."
      )
    } else {
      end("Dictation was interrupted. Review the words received so far before saving.")
    }
  }
  func stop() {
    guard phase == .recording, let id = run else {
      if phase == .connecting { end(nil) }
      return
    }
    phase = .finishing
    microphone?.stop()
    stream?.finish()
    armDeadline(
      id, seconds: 8,
      message: "The final transcript timed out. Review the last words before saving.")
  }
  private func armDeadline(_ id: UUID, seconds: UInt64, message: String) {
    deadline?.cancel()
    deadline = Task {
      do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
      if run == id { end(message) }
    }
  }
  func end(_ message: String?) {
    run = nil
    microphone?.stop()
    microphone = nil
    stream?.finish()
    stream = nil
    sending?.cancel()
    receiving?.cancel()
    deadline?.cancel()
    socket?.cancel(with: .goingAway, reason: nil)
    socket = nil
    if !interim.isEmpty { append?(interim) }
    interim = ""
    append = nil
    phase = .idle
    notice = message
  }
}
