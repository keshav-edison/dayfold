import Foundation

struct FocusSession: Codable, Equatable, Identifiable {
  let id: String
  let title: String
  let start: Date
  let end: Date
  var ended: Bool

  init(
    id: String = UUID().uuidString, title: String, start: Date = .now, end: Date,
    ended: Bool = false
  ) {
    self.id = id
    self.title = title
    self.start = start
    self.end = end
    self.ended = ended
  }

  var active: Bool { !ended && end > .now }
}
