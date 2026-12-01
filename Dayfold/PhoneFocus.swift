#if os(iOS)
  import DeviceActivity
  import FamilyControls
  import ManagedSettings
  import SwiftUI

  @MainActor final class PhoneFocus: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "DayfoldBlockApps")
    @Published private(set) var selection: FamilyActivitySelection
    @Published var notice: String?
    private let center = DeviceActivityCenter()
    private var applied: String?
    private let prefix = "dayfold."
    init() {
      selection =
        UserDefaults.standard.data(forKey: "DayfoldBlocklist")
        .flatMap { try? JSONDecoder().decode(FamilyActivitySelection.self, from: $0) }
        ?? FamilyActivitySelection()
    }
    var count: Int {
      selection.applicationTokens.count + selection.categoryTokens.count
        + selection.webDomainTokens.count
    }
    var approved: Bool { AuthorizationCenter.shared.authorizationStatus == .approved }

    func enable(session: FocusSession?) async {
      #if DAYFOLD_SYNC_ONLY
        notice = "Install the Screen Time–enabled build to block apps on this iPhone."
      #else
        do {
          try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
          guard approved else {
            notice = "Allow Screen Time access to block your selected apps."
            return
          }
          enabled = true
          UserDefaults.standard.set(true, forKey: "DayfoldBlockApps")
          reconcile(session)
        } catch { notice = error.localizedDescription }
      #endif
    }

    func disable() {
      enabled = false
      UserDefaults.standard.set(false, forKey: "DayfoldBlockApps")
      reconcile(nil)
    }

    func save(_ newValue: FamilyActivitySelection, session: FocusSession?) {
      selection = newValue
      UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "DayfoldBlocklist")
      applied = nil
      reconcile(session)
    }

    func reconcile(_ session: FocusSession?) {
      #if !DAYFOLD_SYNC_ONLY
        let existing = center.activities.filter { $0.rawValue.hasPrefix(prefix) }
        guard enabled, approved, count > 0, let session, session.active else {
          if enabled && !approved {
            notice = "Screen Time access is off. Enable it to use your blocklist."
          }
          if approved || applied != nil || !existing.isEmpty {
            do { try ShieldState.clear() } catch { notice = error.localizedDescription }
          }
          if !existing.isEmpty { center.stopMonitoring(existing) }
          applied = nil
          return
        }
        let name = DeviceActivityName(prefix + session.id)
        if applied == name.rawValue && existing.contains(name) { return }
        do {
          if !existing.contains(name) {
            // Device Activity needs a 15-minute interval. For short sessions the
            // interval starts in the past and still ends at the original deadline.
            let start = min(
              Date.now.addingTimeInterval(-1), session.end.addingTimeInterval(-16 * 60))
            let components: Set<Calendar.Component> = [
              .year, .month, .day, .hour, .minute, .second, .timeZone,
            ]
            let calendar = Calendar.current
            let schedule = DeviceActivitySchedule(
              intervalStart: calendar.dateComponents(components, from: start),
              intervalEnd: calendar.dateComponents(components, from: session.end), repeats: false)
            try center.startMonitoring(name, during: schedule)
          }
          try ShieldState.access { shared in
            guard session.active else { return }
            shared.set(name.rawValue, forKey: "session")
            let settings = ShieldState.store
            let apps = selection.applicationTokens
            let categories = selection.categoryTokens
            let domains = selection.webDomainTokens
            settings.shield.applications = apps.isEmpty ? nil : apps
            settings.shield.applicationCategories = categories.isEmpty ? nil : .specific(categories)
            settings.shield.webDomains = domains.isEmpty ? nil : domains
            settings.shield.webDomainCategories = categories.isEmpty ? nil : .specific(categories)
          }
          let obsolete = existing.filter { $0 != name }
          if !obsolete.isEmpty { center.stopMonitoring(obsolete) }
          applied = name.rawValue
          notice = nil
        } catch {
          try? ShieldState.clear()
          if !existing.isEmpty { center.stopMonitoring(existing) }
          applied = nil
          notice = "Couldn’t schedule the iPhone block. " + error.localizedDescription
        }
      #endif
    }
  }

  struct PhoneFocusPanel: View {
    @EnvironmentObject private var cloud: FirebaseNotebook
    @EnvironmentObject private var phone: PhoneFocus
    @State private var picking = false
    @State private var draft = FamilyActivitySelection()
    @State private var minutes = 25
    var body: some View {
      SheetFrame(title: "Focus Mode") {
        if let session = cloud.session {
          Label(session.title, systemImage: "scope").font(.headline)
          Text("Ends at " + session.end.formatted(date: .omitted, time: .shortened))
          Button("End session") { cloud.endFocus(session.id) }.buttonStyle(.borderedProminent)
        } else {
          Picker("Duration", selection: $minutes) {
            ForEach([5, 15, 25, 45, 60, 90], id: \.self) { Text("\($0) minutes").tag($0) }
          }
          Button("Start focus") {
            cloud.startFocus(title: "Focus", end: Date.now.addingTimeInterval(Double(minutes * 60)))
          }
          .buttonStyle(.borderedProminent)
        }
        Divider()
        Text("Block distracting apps").font(.headline)
        #if DAYFOLD_SYNC_ONLY
          Text(
            "This build supports Focus sync. App blocking requires Dayfold signed with the Family Controls capability."
          )
        #else
          if phone.enabled && phone.approved {
            Button(
              phone.count == 0
                ? "Choose apps and websites…" : "Edit blocklist (\(phone.count) selected)…"
            ) {
              draft = phone.selection
              picking = true
            }.buttonStyle(.bordered)
            Button("Turn off blocking") { phone.disable() }
          } else {
            Text(
              "Choose apps, categories, or websites to shield during a Focus session. Your selections stay on this iPhone."
            )
            Button("Enable Screen Time access") {
              Task { await phone.enable(session: cloud.session) }
            }
            .buttonStyle(.bordered)
          }
          if let notice = phone.notice { Text(notice).font(.callout) }
        #endif
      }
      .familyActivityPicker(isPresented: $picking, selection: $draft)
      .onChange(of: draft) { _, new in phone.save(new, session: cloud.session) }
    }
  }
#endif
