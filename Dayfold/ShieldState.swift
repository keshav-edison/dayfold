#if os(iOS)
  import DeviceActivity
  import Foundation
  import ManagedSettings

  // Both processes serialize shield changes. A delayed callback from an earlier
  // session must never clear the shields of its replacement.
  enum ShieldState {
    static let group = "group.studio.dayfold.daybook.focus"
    static let store = ManagedSettingsStore(named: .init("dayfoldFocus"))
    static func access(_ body: (UserDefaults) throws -> Void) throws {
      guard
        let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
        let defaults = UserDefaults(suiteName: group)
      else { throw CocoaError(.fileNoSuchFile) }
      let fd = open(dir.appendingPathComponent("shield.lock").path, O_CREAT | O_RDWR, 0o600)
      guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
      defer { close(fd) }
      guard flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
      defer { flock(fd, LOCK_UN) }
      defaults.synchronize()
      try body(defaults)
      defaults.synchronize()
    }

    static func clear(_ expected: String? = nil) throws {
      try access { shared in
        if let expected, expected != shared.string(forKey: "session") { return }
        store.clearAllSettings()
        shared.removeObject(forKey: "session")
      }
    }
  }
#endif
