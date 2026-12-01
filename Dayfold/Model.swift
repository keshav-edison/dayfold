import Foundation
import SwiftUI

enum DayKey {
  static func from(_ date: Date) -> String {
    let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
  }
}

enum Metric: String, Codable, CaseIterable, Identifiable {
  case tasks = "Tasks"
  case focus = "Focus minutes"
  case checkIns = "Check-ins"
  var id: Self { self }
  var unit: String {
    switch self {
    case .tasks: "tasks"
    case .focus: "min"
    case .checkIns: "check-ins"
    }
  }
}
struct Pact: Codable, Equatable {
  var metric: Metric
  var target: Int
  var startingValue: Int
  var committedMinute: Int?
  var alreadyCounted: Set<UUID>?

  init(metric: Metric, target: Int, day: Day, at date: Date = .now) {
    self.metric = metric
    self.target = target
    startingValue = day.value(metric)
    committedMinute = minuteOf(date)
    alreadyCounted = Set(
      metric == .tasks ? day.tasks.filter(\.done).map(\.id) : day.checkIns.map(\.id))
  }
}
struct PlanItem: Identifiable, Codable, Equatable {
  var id = UUID()
  var title: String
  var minute: Int?
  var done = false
}
enum Category: String, Codable, CaseIterable, Identifiable {
  case focus = "Focus"
  case care = "Self-care"
  case people = "Connection"
  case leisure = "Leisure"
  case other = "Other"
  var id: Self { self }
  var icon: String {
    switch self {
    case .focus: "scope"
    case .care: "leaf"
    case .people: "person.2"
    case .leisure: "cup.and.saucer"
    case .other: "circle.dotted"
    }
  }
}
struct TimeBlock: Identifiable, Codable, Equatable {
  var id = UUID()
  var category: Category
  var start: Int
  var end: Int
  var title: String
  var minutes: Int { end - start }
  func overlaps(_ other: TimeBlock) -> Bool {
    id != other.id && start < other.end && other.start < end
  }
}
struct CheckIn: Identifiable, Codable, Equatable {
  var id = UUID()
  var minute: Int
  var rating: Int
  var note: String
}
enum ReflectionPrompt: String, Codable, CaseIterable { case bright, drift, change }

struct ReflectionDraft: Codable, Equatable {
  var entry: Reflection
  var prompt: ReflectionPrompt
}

struct Reflection: Codable, Equatable {
  var bright = ""
  var drift = ""
  var change = ""
  var exists: Bool { [bright, drift, change].contains { !$0.trimmed.isEmpty } }
}
struct Practice: Identifiable, Codable, Equatable {
  var id = UUID()
  var vision: String
  var cue: String
  var action: String
  var archived = false
}
struct Day: Codable, Equatable {
  var intention = ""
  var tasks: [PlanItem] = []
  var blocks: [TimeBlock] = []
  var checkIns: [CheckIn] = []
  var reflection = Reflection()
  var reflectionDraft: ReflectionDraft?
  var pact: Pact?
  var practiced: Set<UUID> = []

  var minutes: Int { blocks.reduce(0) { $0 + $1.minutes } }
  var done: Int { tasks.filter(\.done).count }
  var mean: Double? {
    checkIns.isEmpty ? nil : Double(checkIns.reduce(0) { $0 + $1.rating }) / Double(checkIns.count)
  }
  func value(_ metric: Metric) -> Int {
    switch metric {
    case .tasks: done
    case .focus: blocks.filter { $0.category == .focus }.reduce(0) { $0 + $1.minutes }
    case .checkIns: checkIns.count
    }
  }
  var pactProgress: Int {
    guard let pact else { return 0 }
    guard let start = pact.committedMinute, let excluded = pact.alreadyCounted else {
      return max(0, value(pact.metric) - pact.startingValue)
    }
    switch pact.metric {
    case .tasks: return tasks.filter { $0.done && !excluded.contains($0.id) }.count
    case .checkIns: return checkIns.filter { $0.minute >= start && !excluded.contains($0.id) }.count
    case .focus:
      return blocks.filter { $0.category == .focus }.reduce(0) {
        $0 + max(0, $1.end - max(start, $1.start))
      }
    }
  }
  var fulfilled: Bool { pact.map { pactProgress >= $0.target } ?? false }
  static let intentionPoints = 3
  var points: Int {
    (intention.trimmed.isEmpty ? 0 : Self.intentionPoints) + min(done, 3) + min(checkIns.count, 3)
      + (reflection.exists ? 3 : 0) + (practiced.isEmpty ? 0 : 2) + (fulfilled ? 5 : 0)
  }
  var active: Bool { points > 0 || minutes > 0 || !tasks.isEmpty || pact != nil }
}
struct Notebook: Codable, Equatable {
  var days: [String: Day] = [:]
  var practices: [Practice] = []

  func streak(at date: Date) -> Int {
    var cursor = date
    if days[DayKey.from(cursor)]?.active != true {
      cursor = Calendar.current.date(byAdding: .day, value: -1, to: cursor)!
    }
    var count = 0
    while days[DayKey.from(cursor)]?.active == true {
      count += 1
      cursor = Calendar.current.date(byAdding: .day, value: -1, to: cursor)!
    }
    return count
  }
}
@MainActor final class Store: ObservableObject {
  @Published private(set) var book = Notebook()
  @Published var error: String?
  private var file: URL
  private var localFile: URL {
    file.deletingLastPathComponent().appendingPathComponent("Notebook-v2.json")
  }
  private(set) var cloudAccount: String?
  var onReplicaChange: (() -> Void)?
  private let writer: String
  private(set) var replica = JournalReplica()
  private var usable = true
  private var folder: URL?
  private var working = false
  private var scheduled: Task<Void, Never>?
  @Published private(set) var syncFolderName: String?
  @Published private(set) var syncStatus = "Saved on this device"

  init() {
    let defaults = UserDefaults.standard
    let id = defaults.string(forKey: "DayfoldWriter") ?? UUID().uuidString
    writer = id
    defaults.set(id, forKey: "DayfoldWriter")
    #if os(macOS)
      var directory = URL.applicationSupportDirectory.appending(path: "Dayfold")
    #else
      var directory = URL.documentsDirectory
    #endif
    var testing = false
    #if DEBUG
      if let session = ProcessInfo.processInfo.environment["DAYFOLD_TEST_JOURNAL"],
        let id = UUID(uuidString: session)
      {
        directory = URL.temporaryDirectory.appending(path: id.uuidString)
        testing = true
      }
    #endif
    file = directory.appending(path: "Notebook-v2.json")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: file.path) {
        replica = try JSONDecoder().decode(JournalReplica.self, from: Data(contentsOf: file))
        book = try replica.notebook()
      } else {
        let legacy = directory.appending(path: "Dayfold.json")
        if FileManager.default.fileExists(atPath: legacy.path) {
          book = try JSONDecoder().decode(Notebook.self, from: Data(contentsOf: legacy))
          replica.record(from: Notebook(), to: book, writer: writer)
          try persist(replica)
        }
      }
    } catch {
      usable = false
      self.error =
        "Your journal could not be read. Its saved copy has been preserved. Reopen Dayfold to try again."
    }
    if !testing, let bookmark = defaults.data(forKey: JournalFolder.bookmarkKey) {
      do {
        folder = try JournalFolder.resolve(bookmark)
        syncFolderName = folder?.lastPathComponent
        syncStatus = "Waiting to check folder"
      } catch {
        syncStatus = "Choose your sync folder again to reconnect."
      }
    }
  }

  private func persist(_ value: JournalReplica) throws {
    try JSONEncoder().encode(value).write(
      to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
  }

  // The first signed-in account imports this installation’s existing notebook.
  // Each account then has a separate durable journal, including offline edits.
  func selectCloudAccount(_ account: String?) throws -> Bool {
    guard usable else { throw CocoaError(.fileReadCorruptFile) }
    guard cloudAccount != account else { return false }
    let deviceFile = localFile
    let target =
      account.map {
        deviceFile.deletingLastPathComponent().appendingPathComponent("Firebase-" + $0 + ".json")
      } ?? deviceFile
    var imported = false
    var next = JournalReplica()
    if FileManager.default.fileExists(atPath: target.path) {
      next = try JSONDecoder().decode(JournalReplica.self, from: Data(contentsOf: target))
    } else if account != nil {
      let siblings = try FileManager.default.contentsOfDirectory(atPath: deviceFile.deletingLastPathComponent().path)
      imported = !siblings.contains { $0.hasPrefix("Firebase-") && $0.hasSuffix(".json") }
      if imported { next = replica }
      try JSONEncoder().encode(next).write(
        to: target, options: [.atomic, .completeFileProtectionUnlessOpen])
    }
    let decoded = try next.notebook()
    scheduled?.cancel()
    cloudAccount = account
    file = target
    replica = next
    book = decoded
    return imported
  }

  func acceptCloud(_ incoming: JournalReplica) throws {
    guard cloudAccount != nil else { return }
    var next = replica
    next.merge(incoming)
    guard next != replica else { return }
    let decoded = try next.notebook()
    try persist(next)
    replica = next
    book = decoded
  }

  func connect(_ url: URL) {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let bookmark = try JournalFolder.bookmark(url)
      folder = url
      syncFolderName = url.lastPathComponent
      UserDefaults.standard.set(bookmark, forKey: JournalFolder.bookmarkKey)
      scheduleSync()
    } catch { syncStatus = "Couldn’t open this folder. Choose it again." }
  }

  func disconnect() {
    scheduled?.cancel()
    UserDefaults.standard.removeObject(forKey: JournalFolder.bookmarkKey)
    folder = nil
    syncFolderName = nil
    syncStatus = "Saved on this device"
  }

  func synchronize() async {
    guard cloudAccount == nil, usable, let folder, !working else { return }
    working = true
    defer { working = false }
    let snapshot = replica
    let writer = writer
    do {
      let (incoming, waiting) = try await Task.detached(priority: .utility) {
        try JournalFolder.exchange(snapshot, writer: writer, folder: folder)
      }.value
      guard cloudAccount == nil, self.folder == folder else { return }
      var merged = replica
      merged.merge(incoming)
      if merged != replica {
        let next = try merged.notebook()
        try persist(merged)
        book = next
        replica = merged
      }
      if merged != incoming {
        scheduleSync()
      } else {
        syncStatus =
          waiting
          ? "Downloading journal from iCloud…"
          : "Folder checked at " + Date.now.formatted(date: .omitted, time: .shortened)
      }
    } catch {
      guard cloudAccount == nil, self.folder == folder else { return }
      syncStatus =
        "Couldn’t sync. Check the folder and your connection. Changes are saved on this device."
    }
  }

  private func scheduleSync() {
    guard cloudAccount == nil, folder != nil else { return }
    syncStatus = "Changes waiting to sync"
    scheduled?.cancel()
    scheduled = Task {
      do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
      await synchronize()
    }
  }

  func update(_ change: (inout Notebook) -> Void) {
    guard usable else {
      error = "Reopen Dayfold to reload your saved journal."
      return
    }
    var copy = book
    change(&copy)
    do {
      var next = replica
      next.record(from: book, to: copy, writer: writer)
      try persist(next)
      replica = next
      book = copy
      error = nil
      onReplicaChange?()
      scheduleSync()
    } catch {
      self.error = "Your changes could not be saved. Check device storage and try again."
    }
  }
  func edit(_ date: Date, _ change: (inout Day) -> Void) {
    update { change(&$0.days[DayKey.from(date), default: Day()]) }
  }
  func day(_ date: Date) -> Day { book.days[DayKey.from(date)] ?? Day() }
}
extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
func duration(_ minutes: Int) -> String {
  if minutes < 60 { return "\(minutes)m" }
  return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
}
func minuteOf(_ date: Date) -> Int {
  Calendar.current.component(.hour, from: date) * 60
    + Calendar.current.component(.minute, from: date)
}
func atMinute(_ value: Int, on date: Date = .now) -> Date {
  Calendar.current.date(bySettingHour: min(23, value / 60), minute: value % 60, second: 0, of: date)
    ?? date
}
func clockText(_ value: Int) -> String {
  if value == 1440 { return "Midnight" }
  return atMinute(value).formatted(date: .omitted, time: .shortened)
}
let ratings = ["On autopilot", "Distracted", "Aware", "Present", "Fully present"]
