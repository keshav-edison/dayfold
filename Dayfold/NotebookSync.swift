import Foundation

// Each field or identifiable entry has its own logical clock. A nil value is a
// retained deletion, so an offline copy cannot bring a deleted entry back.
struct JournalReplica: Codable, Equatable {
  enum Value: Codable, Equatable {
    case text(String)
    case task(PlanItem)
    case block(TimeBlock)
    case checkIn(CheckIn)
    case draft(ReflectionDraft)
    case pact(Pact)
    case practice(Practice)
    case practiced(UUID)
  }
  struct Record: Codable, Equatable {
    let counter: Int
    let writer: String
    let order: Int
    let value: Value?

    func supersedes(_ other: Self) -> Bool {
      (counter, writer) > (other.counter, other.writer)
    }
  }
  var version = 1
  var records: [String: Record] = [:]

  private static func fields(_ book: Notebook) -> [String: (Value, Int)] {
    var fields: [String: (Value, Int)] = [:]
    for (i, item) in book.practices.enumerated() {
      fields["practice/" + item.id.uuidString] = (.practice(item), i)
    }
    for (date, day) in book.days {
      let prefix = date + "/"
      if !day.intention.isEmpty { fields[prefix + "intention"] = (.text(day.intention), 0) }
      for (key, text) in [
        ("bright", day.reflection.bright), ("drift", day.reflection.drift),
        ("change", day.reflection.change),
      ] where !text.isEmpty {
        fields[prefix + key] = (.text(text), 0)
      }
      if let draft = day.reflectionDraft { fields[prefix + "draft"] = (.draft(draft), 0) }
      if let pact = day.pact { fields[prefix + "pact"] = (.pact(pact), 0) }
      for (i, item) in day.tasks.enumerated() {
        fields[prefix + "task/" + item.id.uuidString] = (.task(item), i)
      }
      for (i, item) in day.blocks.enumerated() {
        fields[prefix + "block/" + item.id.uuidString] = (.block(item), i)
      }
      for (i, item) in day.checkIns.enumerated() {
        fields[prefix + "check/" + item.id.uuidString] = (.checkIn(item), i)
      }
      for id in day.practiced { fields[prefix + "habit/" + id.uuidString] = (.practiced(id), 0) }
    }
    return fields
  }

  mutating func record(from old: Notebook, to new: Notebook, writer: String) {
    let before = Self.fields(old)
    let after = Self.fields(new)
    let next = (records.values.map(\.counter).max() ?? 0) + 1
    for key in Set(before.keys).union(after.keys) where before[key]?.0 != after[key]?.0 {
      records[key] = Record(
        counter: next, writer: writer,
        order: records[key]?.order ?? after[key]?.1 ?? 0, value: after[key]?.0)
    }
  }

  mutating func merge(_ remote: Self) {
    records.merge(remote.records) { current, incoming in
      incoming.supersedes(current) ? incoming : current
    }
  }

  func notebook() throws -> Notebook {
    guard version == 1 else { throw CocoaError(.fileReadCorruptFile) }
    var book = Notebook()
    for (key, record) in records.sorted(by: { ($0.value.order, $0.key) < ($1.value.order, $1.key) })
    {
      guard record.counter > 0 && record.counter < Int.max - 1 else {
        throw CocoaError(.fileReadCorruptFile)
      }
      guard let value = record.value else { continue }
      let parts = key.components(separatedBy: "/")
      guard parts.count >= 2 else { throw CocoaError(.fileReadCorruptFile) }
      if case .practice(let item) = value, key == "practice/" + item.id.uuidString {
        book.practices.append(item)
        continue
      }
      let date = parts[0]
      guard date.range(of: #"^\d{4}-\d\d-\d\d$"#, options: .regularExpression) != nil else {
        throw CocoaError(.fileReadCorruptFile)
      }
      func matches(_ field: String, _ id: UUID) -> Bool {
        parts.count == 3 && parts[1] == field && parts[2] == id.uuidString
      }
      switch value {
      case .text(let text) where parts == [date, "intention"]:
        book.days[date, default: Day()].intention = text
      case .text(let text) where parts == [date, "bright"]:
        book.days[date, default: Day()].reflection.bright = text
      case .text(let text) where parts == [date, "drift"]:
        book.days[date, default: Day()].reflection.drift = text
      case .text(let text) where parts == [date, "change"]:
        book.days[date, default: Day()].reflection.change = text
      case .pact(let p) where parts == [date, "pact"]: book.days[date, default: Day()].pact = p
      case .draft(let d) where parts == [date, "draft"]:
        book.days[date, default: Day()].reflectionDraft = d
      case .task(let t) where matches("task", t.id): book.days[date, default: Day()].tasks.append(t)
      case .block(let b)
      where matches("block", b.id) && (0..<1440).contains(b.start) && b.end > b.start
        && b.end <= 1440:
        book.days[date, default: Day()].blocks.append(b)
      case .checkIn(let c) where matches("check", c.id) && (1...5).contains(c.rating):
        book.days[date, default: Day()].checkIns.append(c)
      case .practiced(let id) where matches("habit", id):
        book.days[date, default: Day()].practiced.insert(id)
      default: throw CocoaError(.fileReadCorruptFile)
      }
    }
    for date in book.days.keys {
      book.days[date]?.checkIns.sort {
        ($0.minute, $0.id.uuidString) < ($1.minute, $1.id.uuidString)
      }
    }
    return book
  }
}

enum JournalFolder {
  static let bookmarkKey = "DayfoldSyncFolder.v1"

  static func bookmark(_ url: URL) throws -> Data {
    #if os(macOS)
      let options: URL.BookmarkCreationOptions = [.withSecurityScope]
    #else
      let options: URL.BookmarkCreationOptions = [.minimalBookmark]
    #endif
    return try url.bookmarkData(
      options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  static func resolve(_ data: Data) throws -> URL {
    var stale = false
    #if os(macOS)
      let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
    #else
      let options: URL.BookmarkResolutionOptions = []
    #endif
    return try URL(
      resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
  }

  // A separate file per installation avoids competing replacements while iCloud
  // is offline. Read and write through the file provider on a background thread.
  static func exchange(_ snapshot: JournalReplica, writer: String, folder: URL) throws -> (
    JournalReplica, Bool
  ) {
    let scoped = folder.startAccessingSecurityScopedResource()
    defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
    let fm = FileManager.default
    let own = folder.appendingPathComponent("Dayfold-" + writer + ".dayfoldsync")
    let files = try fm.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey])
    var combined = snapshot
    var existing: JournalReplica?
    var downloading = false
    for file in files {
      let isPlaceholder =
        file.lastPathComponent.hasPrefix(".Dayfold-")
        && file.lastPathComponent.hasSuffix(".dayfoldsync.icloud")
      let url =
        isPlaceholder
        ? folder.appendingPathComponent(
          String(file.deletingPathExtension().lastPathComponent.dropFirst())) : file
      guard url.lastPathComponent.hasPrefix("Dayfold-"), url.pathExtension == "dayfoldsync" else {
        continue
      }
      if isPlaceholder
        || (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
          .ubiquitousItemDownloadingStatus) == .notDownloaded
      {
        try fm.startDownloadingUbiquitousItem(at: url)
        downloading = true
        continue
      }
      var failure: NSError?
      var read: Result<JournalReplica, Error>?
      NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) {
        coordinated in
        read = Result {
          try JSONDecoder().decode(JournalReplica.self, from: Data(contentsOf: coordinated))
        }
      }
      if let failure { throw failure }
      guard let remote = try read?.get() else { throw CocoaError(.fileReadUnknown) }
      _ = try remote.notebook()
      combined.merge(remote)
      if url.lastPathComponent == own.lastPathComponent { existing = remote }
    }
    guard !downloading else { return (combined, true) }
    if existing != combined {
      let data = try JSONEncoder().encode(combined)
      var failure: NSError?
      var writeFailure: Error?
      NSFileCoordinator().coordinate(writingItemAt: own, options: .forReplacing, error: &failure) {
        url in
        do { try data.write(to: url, options: .atomic) } catch { writeFailure = error }
      }
      if let failure { throw failure }
      if let writeFailure { throw writeFailure }
    }
    return (combined, false)
  }
}
