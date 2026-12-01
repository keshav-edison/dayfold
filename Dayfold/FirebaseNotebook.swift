import CryptoKit
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import Foundation
import SwiftUI

@MainActor final class FirebaseNotebook: ObservableObject {
  @Published private(set) var project: String?
  @Published private(set) var email: String?
  @Published private(set) var status = "Saved on this device"
  @Published private(set) var session: FocusSession?
  @Published var problem: String?
  private var auth: Auth?
  private var authHandle: AuthStateDidChangeListenerHandle?
  private var database: Firestore?
  private var userPath: DocumentReference?
  private var listeners: [ListenerRegistration] = []
  private weak var store: Store?
  private var owner: String?
  private var generation = UUID()
  private var server = JournalReplica()
  private var ready = false
  private var uploading = false
  private var retry: Task<Void, Never>?
  private var expiry: Task<Void, Never>?
  private var focusKey: String { "DayfoldFocus." + (owner ?? "local") }
  private let configURL = URL.applicationSupportDirectory.appendingPathComponent(
    "Dayfold/Firebase.plist")

  func launch(store: Store) {
    guard self.store == nil else { return }
    self.store = store
    store.onReplicaChange = { [weak self] in self?.flush() }
    restoreSession()
    #if DEBUG
      if ProcessInfo.processInfo.environment["DAYFOLD_TEST_JOURNAL"] != nil {
        if ProcessInfo.processInfo.environment["DAYFOLD_FIREBASE_EMULATOR"] == "1" {
          let options = FirebaseOptions(
            googleAppID: "1:123456789:ios:abcdef1234567890", gcmSenderID: "123456789")
          options.projectID = "demo-dayfold"
          options.apiKey = "test-api-key"
          configure(options, projectID: "demo-dayfold", emulator: true)
        }
        return
      }
    #endif
    let bundled = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist")
    let file = FileManager.default.fileExists(atPath: configURL.path) ? configURL : bundled
    if let file { do { try configure(file) } catch { problem = error.localizedDescription } }
  }

  func importConfiguration(_ url: URL) throws {
    guard project == nil else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let data = try Data(contentsOf: url)
    let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    guard
      ["API_KEY", "GOOGLE_APP_ID", "PROJECT_ID"].allSatisfy({
        (dict?[$0] as? String)?.isEmpty == false
      }),
      dict?["BUNDLE_ID"] as? String == Bundle.main.bundleIdentifier
    else {
      throw NSError(
        domain: "Dayfold", code: 1,
        userInfo: [
          NSLocalizedDescriptionKey:
            "Choose the Firebase Apple configuration for \(Bundle.main.bundleIdentifier ?? "this app")."
        ])
    }
    try FileManager.default.createDirectory(
      at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: configURL, options: .atomic)
    try configure(configURL)
  }

  private func configure(_ url: URL) throws {
    guard let options = FirebaseOptions(contentsOfFile: url.path), let id = options.projectID,
      !id.isEmpty, options.apiKey?.isEmpty == false
    else { throw CocoaError(.fileReadCorruptFile) }
    configure(options, projectID: id)
  }

  private func configure(_ options: FirebaseOptions, projectID id: String, emulator: Bool = false) {
    FirebaseApp.configure(options: options)
    project = id
    let auth = Auth.auth()
    database = Firestore.firestore()
    #if DEBUG
      if emulator {
        auth.useEmulator(withHost: "127.0.0.1", port: 9198)
        if let database {
          let settings = database.settings
          settings.host = "127.0.0.1:8198"
          settings.isSSLEnabled = false
          database.settings = settings
        }
      }
    #endif
    self.auth = auth
    authHandle = auth.addStateDidChangeListener { [weak self] _, user in
      Task { @MainActor in self?.attach(user) }
    }
  }

  func login(_ email: String, password: String, create: Bool) async throws {
    guard let auth else { throw CocoaError(.fileNoSuchFile) }
    if create {
      _ = try await auth.createUser(withEmail: email.trimmed, password: password)
    } else {
      _ = try await auth.signIn(withEmail: email.trimmed, password: password)
    }
  }

  func logout() throws { try auth?.signOut() }
  private static func hash(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private func attach(_ user: User?) {
    guard let store, let project else { return }
    let key = user.map { Self.hash(project + "/" + $0.uid) }
    guard key != owner else { return }
    let localSession = session
    let firstConnection: Bool
    generation = UUID()
    listeners.forEach { $0.remove() }
    listeners.removeAll()
    retry?.cancel()
    uploading = false
    ready = false
    server = JournalReplica()
    userPath = nil
    do { firstConnection = try store.selectCloudAccount(key) } catch {
      problem = "Couldn’t open the account notebook. Your saved copy is on this device."
      return
    }
    owner = key
    email = user?.email
    if firstConnection { UserDefaults.standard.removeObject(forKey: "DayfoldFocus.local") }
    restoreSession()
    guard let user, let database else {
      status = "Saved on this device"
      return
    }
    let root = database.collection("dayfoldUsers").document(user.uid)
    userPath = root
    status = "Connecting to Firebase…"
    listen()
    if firstConnection, let localSession, localSession.active { publish(localSession) }
  }

  func refresh() {
    expireIfNeeded()
    if userPath != nil && listeners.isEmpty { listen() }
    flush()
  }

  private func listen() {
    guard let root = userPath, let store else { return }
    let token = generation
    listeners.append(
      root.collection("records").addSnapshotListener(includeMetadataChanges: true) {
        [weak self] snap, error in
        Task { @MainActor in
          guard let self, self.generation == token else { return }
          guard let snap else {
            self.listenerFailed(error)
            return
          }
          do {
            var incoming = JournalReplica()
            for change in snap.documentChanges where change.type != .removed {
              let data = change.document.data()
              guard let key = data["field"] as? String, let bytes = data["payload"] as? Data,
                change.document.documentID == Self.hash(key)
              else { throw CocoaError(.fileReadCorruptFile) }
              let record = try JSONDecoder().decode(JournalReplica.Record.self, from: bytes)
              guard data["counter"] as? Int == record.counter,
                data["writer"] as? String == record.writer
              else { throw CocoaError(.fileReadCorruptFile) }
              incoming.records[key] = record
            }
            _ = try incoming.notebook()
            try store.acceptCloud(incoming)
            self.server.merge(incoming)
            self.ready = !snap.metadata.isFromCache
            if self.ready {
              self.flush()
            } else {
              self.status = "Offline copy · changes saved locally"
            }
          } catch {
            self.problem = "Couldn’t merge the Firebase notebook. Your local copy is preserved."
          }
        }
      })
    listeners.append(
      root.collection("sessions").order(by: "start", descending: true).limit(to: 1)
        .addSnapshotListener { [weak self] snapshot, error in
          Task { @MainActor in
            guard let self, self.generation == token else { return }
            guard let snapshot else {
              self.listenerFailed(error)
              return
            }
            guard let doc = snapshot.documents.first else {
              if !snapshot.metadata.isFromCache { self.setSession(nil) }
              return
            }
            let data = doc.data()
            guard let title = data["title"] as? String, let start = data["start"] as? Timestamp,
              let end = data["end"] as? Timestamp, let ended = data["ended"] as? Bool
            else { return }
            self.setSession(
              FocusSession(
                id: doc.documentID, title: title, start: start.dateValue(), end: end.dateValue(),
                ended: ended))
          }
        })
  }

  private func listenerFailed(_ error: Error?) {
    status = error?.localizedDescription ?? "Firebase disconnected"
    ready = false
    listeners.forEach { $0.remove() }
    listeners.removeAll()
    scheduleRetry()
  }

  private func scheduleRetry() {
    retry?.cancel()
    retry = Task {
      do { try await Task.sleep(for: .seconds(8)) } catch { return }
      refresh()
    }
  }

  private func flush() {
    guard let store, let database, let root = userPath, ready, !uploading else { return }
    let pending = store.replica.records.filter { key, record in
      server.records[key].map { record.supersedes($0) } ?? true
    }
    guard !pending.isEmpty else {
      status = "Notebook up to date"
      return
    }
    uploading = true
    status = "Syncing changes…"
    let token = generation
    Task {
      do {
        for (field, record) in pending {
          guard token == generation else { return }
          let ref = root.collection("records").document(Self.hash(field))
          let payload = try JSONEncoder().encode(record)
          _ = try await database.runTransaction { transaction, errorPointer in
            do {
              let existing = try transaction.getDocument(ref).data()
              if let count = existing?["counter"] as? Int,
                let writer = existing?["writer"] as? String,
                (count, writer) >= (record.counter, record.writer)
              {
                return nil
              }
              transaction.setData(
                [
                  "field": field, "counter": record.counter, "writer": record.writer,
                  "payload": payload,
                ], forDocument: ref)
            } catch let error as NSError { errorPointer?.pointee = error }
            return nil
          }
          guard token == generation else { return }
          var acknowledged = JournalReplica()
          acknowledged.records[field] = record
          server.merge(acknowledged)
        }
        uploading = false
        flush()
      } catch {
        guard token == generation else { return }
        uploading = false
        status = "Saved on this device. Firebase will retry. " + error.localizedDescription
        scheduleRetry()
      }
    }
  }

  @discardableResult func startFocus(title: String, end: Date) -> FocusSession {
    let value = FocusSession(title: title, end: end)
    publish(value)
    return value
  }

  private func publish(_ value: FocusSession) {
    setSession(value)
    let token = generation
    userPath?.collection("sessions").document(value.id).setData([
      "title": value.title, "start": Timestamp(date: value.start),
      "end": Timestamp(date: value.end), "ended": false,
    ]) { [weak self] error in
      Task { @MainActor in
        if let error, self?.generation == token { self?.problem = error.localizedDescription }
      }
    }
  }

  func endFocus(_ id: String) {
    guard var current = session, current.id == id else { return }
    current.ended = true
    setSession(current)
    let token = generation
    userPath?.collection("sessions").document(id).updateData(["ended": true]) { [weak self] error in
      Task { @MainActor in
        if let error, self?.generation == token { self?.problem = error.localizedDescription }
      }
    }
  }

  private func restoreSession() {
    let data = UserDefaults.standard.data(forKey: focusKey)
    setSession(data.flatMap { try? JSONDecoder().decode(FocusSession.self, from: $0) })
  }

  private func setSession(_ value: FocusSession?) {
    let active = value.flatMap { $0.active ? $0 : nil }
    guard active != session else { return }
    expiry?.cancel()
    session = active
    if let active {
      UserDefaults.standard.set(try? JSONEncoder().encode(active), forKey: focusKey)
      expiry = Task {
        do { try await Task.sleep(for: .seconds(max(0, active.end.timeIntervalSinceNow))) } catch {
          return
        }
        expireIfNeeded()
      }
    } else {
      UserDefaults.standard.removeObject(forKey: focusKey)
    }
  }

  private func expireIfNeeded() {
    if let session, !session.active { setSession(nil) }
  }
}
