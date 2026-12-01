#if os(macOS)
  import AppKit
  import Carbon
  import Combine
  import SwiftUI
  import UniformTypeIdentifiers

  struct FocusWebsite: Equatable {
    let url: URL
    init?(_ input: String) {
      let text = input.trimmed
      guard !text.isEmpty,
        let parts = URLComponents(string: text.contains("://") ? text : "https://" + text),
        ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
        let host = parts.host, !host.isEmpty, !host.contains(where: { $0.isWhitespace }),
        parts.user == nil, parts.password == nil, let url = parts.url
      else { return nil }
      self.url = url
    }
    func allows(_ address: String) -> Bool {
      guard let candidate = URL(string: address), let scheme = candidate.scheme?.lowercased() else {
        return false
      }
      func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
      return scheme == url.scheme?.lowercased()
        && candidate.host?.lowercased() == url.host?.lowercased()
        && port(candidate) == port(url)
    }
  }

  // Arguments travel as Apple event descriptors, separate from the script source.
  @MainActor private final class ChromeFocus {
    static let bundle = "com.google.Chrome"
    private var script: NSAppleScript?
    private func call(_ arguments: [String]) throws -> String {
      if script == nil {
        script = NSAppleScript(
          source: """
            on run argv
              set verb to item 1 of argv
              with timeout of 4 seconds
                tell application id "com.google.Chrome"
                  if verb is "open" then
                    set w to make new window
                    set URL of active tab of w to item 2 of argv
                    return (id of w as text) & "|" & (id of active tab of w as text)
                  end if
                  set windowID to item 2 of argv
                  set tabID to item 3 of argv
                  repeat with w in windows
                    if (id of w as text) is windowID then
                      if minimized of w then set minimized of w to false
                      if index of w is not 1 then set index of w to 1
                      if (id of active tab of w as text) is not tabID then
                        repeat with i from 1 to count tabs of w
                          if (id of tab i of w as text) is tabID then
                            set active tab index of w to i
                            exit repeat
                          end if
                        end repeat
                      end if
                      if (id of active tab of w as text) is not tabID then return ""
                      if verb is "restore" then set URL of active tab of w to item 4 of argv
                      return URL of active tab of w
                    end if
                  end repeat
                  return ""
                end tell
              end timeout
            end run
            """)
      }
      let args = NSAppleEventDescriptor.list()
      for (i, text) in arguments.enumerated() {
        args.insert(NSAppleEventDescriptor(string: text), at: i + 1)
      }
      let event = NSAppleEventDescriptor(
        eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
        targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID))
      event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
      var detail: NSDictionary?
      let value = script?.executeAppleEvent(event, error: &detail)
      if detail != nil || value == nil {
        let code = detail?[NSAppleScript.errorNumber] as? Int
        throw NSError(
          domain: "Dayfold.Chrome", code: code ?? -1,
          userInfo: [
            NSLocalizedDescriptionKey:
              code == -1743
              ? "Allow Dayfold to control Google Chrome in System Settings → Privacy & Security → Automation, then try again."
              : "Chrome did not respond. Open Chrome and try starting the session again."
          ])
      }
      return value?.stringValue ?? ""
    }
    func open(_ site: FocusWebsite) throws -> [String] {
      let ids = try call(["open", site.url.absoluteString]).components(separatedBy: "|")
      guard ids.count == 2, ids.allSatisfy({ !$0.isEmpty }) else {
        throw CocoaError(.coderInvalidValue)
      }
      return ids
    }
    func enforce(_ site: FocusWebsite, ids: [String]) throws -> [String] {
      let current = try call(["check"] + ids)
      if current.isEmpty { return try open(site) }
      if !site.allows(current) { _ = try call(["restore"] + ids + [site.url.absoluteString]) }
      return ids
    }
  }

  @MainActor final class FocusController: ObservableObject {
    @Published private(set) var title: String?
    @Published private(set) var deadline: Date?
    @Published private(set) var starting = false
    @Published private(set) var notice: String?
    private weak var cloud: FirebaseNotebook?
    private var subscription: AnyCancellable?
    private var sessionID: String?
    private var target: NSRunningApplication?

    func bind(_ service: FirebaseNotebook) {
      guard cloud !== service else { return }
      cloud = service
      subscription = service.$session.sink { [weak self] _ in
        Task { @MainActor in self?.reconcile(service.session) }
      }
    }

    private func reconcile(_ session: FocusSession?) {
      if let sessionID, sessionID != session?.id { stop(publish: false) }
      guard let session, session.active, sessionID != session.id, !starting,
        let bundle = UserDefaults.standard.string(forKey: "DayfoldFocusApp"),
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
      else { return }
      let site = UserDefaults.standard.string(forKey: "DayfoldFocusSite").flatMap(FocusWebsite.init)
      Task { await start(app: app, site: site, minutes: 0, joining: session) }
    }

    private var website: FocusWebsite?
    private var chromeTab: [String] = []
    private let chrome = ChromeFocus()
    private var generation = UUID()
    private var checkingChrome = false
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var restoringApp = false

    func start(app: URL, site: FocusWebsite?, minutes: Int, joining: FocusSession? = nil) async {
      guard !starting, title == nil else { return }
      starting = true
      notice = nil
      defer { starting = false }
      do {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let running = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
        if let joining, cloud?.session?.id != joining.id || !joining.active { return }
        if let site { chromeTab = try chrome.open(site) }
        target = running
        website = site
        title =
          site?.url.host ?? running.localizedName ?? app.deletingPathExtension().lastPathComponent
        let end = joining?.end ?? Date.now.addingTimeInterval(Double(minutes * 60))
        deadline = end
        UserDefaults.standard.set(running.bundleIdentifier, forKey: "DayfoldFocusApp")
        UserDefaults.standard.set(site?.url.absoluteString, forKey: "DayfoldFocusSite")
        sessionID = joining?.id ?? cloud?.startFocus(title: title ?? "Focus", end: end).id
        observer = NSWorkspace.shared.notificationCenter.addObserver(
          forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
          Task { @MainActor in self?.tick() }
        }
        let clock = Timer(timeInterval: 0.45, repeats: true) { [weak self] _ in
          Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
        registerExit()
        tick()
      } catch {
        notice = error.localizedDescription
        NSApp.activate()
      }
    }

    func stop(_ message: String? = nil, publish: Bool = true) {
      if publish, let sessionID { cloud?.endFocus(sessionID) }
      sessionID = nil
      generation = UUID()
      timer?.invalidate()
      timer = nil
      if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
      observer = nil
      if let hotKey { UnregisterEventHotKey(hotKey) }
      hotKey = nil
      if let handler { RemoveEventHandler(handler) }
      handler = nil
      target = nil
      website = nil
      title = nil
      deadline = nil
      checkingChrome = false
      restoringApp = false
      notice = message
    }

    private func registerExit() {
      var type = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let ref = Unmanaged.passUnretained(self).toOpaque()
      let status = InstallEventHandler(
        GetApplicationEventTarget(),
        { _, _, context in
          guard let context else { return OSStatus(eventNotHandledErr) }
          let controller = Unmanaged<FocusController>.fromOpaque(context).takeUnretainedValue()
          Task { @MainActor in controller.stop("Session ended.") }
          return noErr
        }, 1, &type, ref, &handler)
      guard status == noErr else { return }
      let id = EventHotKeyID(signature: 0x4446_4F43, id: 1)
      RegisterEventHotKey(
        UInt32(kVK_ANSI_F), UInt32(controlKey | optionKey | cmdKey), id,
        GetApplicationEventTarget(), 0, &hotKey)
    }

    private func tick() {
      guard let target, let deadline else { return }
      if Date.now >= deadline {
        stop("Session complete.")
        return
      }
      if target.isTerminated {
        stop("Session ended because the focused app quit.")
        return
      }
      if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier,
        !restoringApp, let url = target.bundleURL
      {
        restoringApp = true
        let token = generation
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        target.unhide()
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
          Task { @MainActor in
            guard let self, self.generation == token else { return }
            self.restoringApp = false
            if let error { self.stop(error.localizedDescription) }
          }
        }
      }
      guard let website, !checkingChrome else { return }
      checkingChrome = true
      let token = generation
      let ids = chromeTab
      Task {
        do {
          let updated = try chrome.enforce(website, ids: ids)
          guard generation == token else { return }
          chromeTab = updated
          checkingChrome = false
        } catch {
          if generation == token { stop(error.localizedDescription) }
        }
      }
    }
  }

  struct FocusPanel: View {
    @ObservedObject var focus: FocusController
    @EnvironmentObject var cloud: FirebaseNotebook
    @State private var useSite = false
    @State private var selected: URL?
    @State private var running: [URL] = []
    @State private var address = "chatgpt.com"
    @State private var minutes = 25
    private var site: FocusWebsite? { FocusWebsite(address) }
    private var chrome: URL? {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: ChromeFocus.bundle)
    }
    private var chosen: URL? { useSite ? chrome : selected }
    var body: some View {
      SheetFrame(title: "Focus Mode") {
        if let title = focus.title, let end = focus.deadline {
          Label(title, systemImage: "scope").font(display(25))
          Text("Ends at " + end.formatted(date: .omitted, time: .shortened))
          Button("End session") { focus.stop("Session ended.") }.buttonStyle(.borderedProminent)
        } else {
          if let active = cloud.session {
            Text(
              active.title + " · until " + active.end.formatted(date: .omitted, time: .shortened)
            ).font(.headline)
            Button("End shared session") { cloud.endFocus(active.id) }
          }
          Picker("Focus on", selection: $useSite) {
            Text("An app").tag(false)
            Text("A Chrome website").tag(true)
          }.pickerStyle(.segmented)
          if useSite {
            TextField("Website address", text: $address).textFieldStyle(.roundedBorder)
            Text(
              "Chrome opens a focus window and returns you to this site if you switch tabs, windows, or websites."
            )
            if chrome == nil { Text("Install Google Chrome to use website focus.") }
          } else {
            Picker("Application", selection: $selected) {
              Text("Choose an application").tag(Optional<URL>.none)
              ForEach(running, id: \.self) { url in
                Text(url.deletingPathExtension().lastPathComponent).tag(Optional(url))
              }
            }
            Button("Browse applications…") {
              let panel = NSOpenPanel()
              panel.directoryURL = URL(fileURLWithPath: "/Applications")
              panel.allowedContentTypes = [.applicationBundle]
              guard panel.runModal() == .OK, let url = panel.url, url != Bundle.main.bundleURL
              else { return }
              if !running.contains(url) { running.append(url) }
              selected = url
            }
            Text("Dayfold brings your chosen app back to the front when you switch away.")
          }
          if cloud.session == nil {
            Picker("Duration", selection: $minutes) {
              ForEach([5, 15, 25, 45, 60, 90], id: \.self) { Text("\($0) minutes").tag($0) }
            }
          }
          Text("End early from the Dayfold menu bar icon or press ⌃⌥⌘F.").font(.callout)
          Button(
            focus.starting ? "Starting…" : (cloud.session == nil ? "Start focus" : "Focus this Mac")
          ) {
            guard let chosen else { return }
            Task {
              await focus.start(
                app: chosen, site: useSite ? site : nil, minutes: minutes, joining: cloud.session)
            }
          }.buttonStyle(.borderedProminent).disabled(
            focus.starting || chosen == nil || (useSite && site == nil))
        }
        if let notice = focus.notice { Text(notice).foregroundStyle(Color.plum) }
      }
      .onAppear {
        let ws = NSWorkspace.shared
        running = Array(
          Set(
            ws.runningApplications.filter {
              $0.activationPolicy == .regular && $0.bundleURL != Bundle.main.bundleURL
            }.compactMap(\.bundleURL))
        )
        .sorted {
          $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent)
            == .orderedAscending
        }
        if let chat = running.first(where: { $0.lastPathComponent == "ChatGPT.app" })
          ?? ws.urlForApplication(withBundleIdentifier: "com.openai.chat")
          ?? ws.urlForApplication(withBundleIdentifier: "com.openai.codex")
        {
          if !running.contains(chat) { running.append(chat) }
          selected = chat
        } else {
          selected = running.first
        }
      }
    }
  }
#endif
