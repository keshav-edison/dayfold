import SwiftUI

struct SheetFrame<Content: View>: View {
  @Environment(\.dismiss) var dismiss
  let title: String
  var submit: String?
  var valid = true
  var save: () -> Void = {}
  @ViewBuilder var content: Content
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(title).font(display(28)).accessibilityAddTraits(.isHeader)
        Spacer()
        RoundButton(icon: "xmark", label: "Close") { dismiss() }
      }.padding(.horizontal, 20).padding(.top, 20)
      ScrollView {
        VStack(alignment: .leading, spacing: 20) { content }.frame(
          maxWidth: .infinity, alignment: .leading
        ).padding(20)
      }.scrollDismissesKeyboard(.interactively)
      if let submit {
        Button(action: save) {
          Text(submit).font(.headline).foregroundStyle(Color.paper).frame(maxWidth: .infinity)
            .padding(.vertical, 14).background(
              valid ? Color.ink : Color.muted.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
        }.disabled(!valid).padding(.horizontal, 20).padding(.vertical, 10)
      }
    }.background(Color.paper.ignoresSafeArea()).foregroundStyle(Color.ink)
  }
}
struct EntryField: View {
  let label: String
  let hint: String
  @Binding var text: String
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(label).font(.subheadline.weight(.semibold))
      TextField(hint, text: $text, axis: .vertical).lineLimit(2...8).padding(12).background(
        .white.opacity(0.8), in: RoundedRectangle(cornerRadius: 10)
      ).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rule)).accessibilityLabel(label)
    }
  }
}
struct DateSheet: View {
  @Environment(\.dismiss) var dismiss
  @Binding var date: Date
  var body: some View {
    SheetFrame(title: "Open a day", submit: "Open day", save: { dismiss() }) {
      DatePicker("Day", selection: $date, in: ...Date.now, displayedComponents: .date)
        .datePickerStyle(.graphical)
      Button("Return to today") {
        date = .now
        dismiss()
      }
    }.presentationDetents([.large])
  }
}
struct IntentionEditor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  let date: Date
  @State var text: String
  init(date: Date, day: Day) {
    self.date = date
    _text = State(initialValue: day.intention)
  }
  var body: some View {
    SheetFrame(
      title: "Daily intention", submit: "Save intention",
      save: {
        store.edit(date) { $0.intention = text.trimmed }
        if store.error == nil { dismiss() }
      }
    ) { EntryField(label: "What matters today?", hint: "Give my full attention to…", text: $text) }
    .presentationDetents([.medium, .large])
  }
}
struct TaskEditor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  let date: Date
  let item: PlanItem?
  @State var title: String
  @State var scheduled: Bool
  @State var time: Date
  @State var confirm = false
  init(date: Date, item: PlanItem?) {
    self.date = date
    self.item = item
    _title = State(initialValue: item?.title ?? "")
    _scheduled = State(initialValue: item?.minute != nil)
    _time = State(initialValue: item?.minute.map { atMinute($0, on: date) } ?? .now)
  }
  var body: some View {
    SheetFrame(
      title: item == nil ? "Add a task" : "Edit task", submit: "Save task",
      valid: !title.trimmed.isEmpty,
      save: {
        var t = item ?? PlanItem(title: title)
        t.title = title.trimmed
        t.minute = scheduled ? minuteOf(time) : nil
        store.edit(date) { d in
          if let i = d.tasks.firstIndex(where: { $0.id == t.id }) {
            d.tasks[i] = t
          } else {
            d.tasks.append(t)
          }
        }
        if store.error == nil { dismiss() }
      }
    ) {
      EntryField(label: "Task", hint: "What do you want to do?", text: $title)
      Toggle("Schedule a time", isOn: $scheduled)
      if scheduled {
        DatePicker("Start time", selection: $time, displayedComponents: .hourAndMinute)
      }
      if item != nil { Button("Delete task", role: .destructive) { confirm = true } }
    }.confirmationDialog("Delete this task?", isPresented: $confirm, titleVisibility: .visible) {
      Button("Delete task", role: .destructive) {
        store.edit(date) { $0.tasks.removeAll { $0.id == item?.id } }
        if store.error == nil { dismiss() }
      }
    }
  }
}
struct BlockEditor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  let date: Date
  let original: TimeBlock?
  @State var category: Category
  @State var start: Date
  @State var end: Date
  @State var midnight: Bool
  @State var title: String
  @State var confirm = false
  init(date: Date, block: TimeBlock?) {
    self.date = date
    original = block
    _category = State(initialValue: block?.category ?? .focus)
    _title = State(initialValue: block?.title ?? "")
    let endValue = block?.end ?? (Calendar.current.isDateInToday(date) ? minuteOf(.now) : 720)
    _end = State(initialValue: atMinute(endValue % 1440, on: date))
    _start = State(initialValue: atMinute(block?.start ?? max(0, endValue - 30), on: date))
    _midnight = State(initialValue: endValue == 1440)
  }
  var block: TimeBlock {
    TimeBlock(
      id: original?.id ?? UUID(), category: category, start: minuteOf(start),
      end: midnight ? 1440 : minuteOf(end), title: title.trimmed)
  }
  var problem: String? {
    if block.minutes <= 0 { return "Choose an end time after the start time." }
    if Calendar.current.isDateInToday(date) && block.end > minuteOf(.now) {
      return "Time logs can go up to the current time."
    }
    if store.day(date).blocks.contains(where: { block.overlaps($0) }) {
      return "This overlaps another time log. Adjust the times to count each minute once."
    }
    return nil
  }
  var body: some View {
    SheetFrame(
      title: original == nil ? "Log your time" : "Edit time log", submit: "Save time log",
      valid: problem == nil,
      save: {
        let entry = block
        store.edit(date) { d in
          if let i = d.blocks.firstIndex(where: { $0.id == entry.id }) {
            d.blocks[i] = entry
          } else {
            d.blocks.append(entry)
          }
        }
        if store.error == nil { dismiss() }
      }
    ) {
      Picker("Category", selection: $category) {
        ForEach(Category.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
      }.pickerStyle(.menu)
      EntryField(label: "Activity (optional)", hint: "What were you doing?", text: $title)
      DatePicker("From", selection: $start, displayedComponents: .hourAndMinute)
      if !midnight { DatePicker("Until", selection: $end, displayedComponents: .hourAndMinute) }
      if !Calendar.current.isDateInToday(date) { Toggle("Ended at midnight", isOn: $midnight) }
      Text(problem ?? "\(duration(block.minutes)) logged").font(.footnote).foregroundStyle(
        Color.muted)
      if original != nil { Button("Delete time log", role: .destructive) { confirm = true } }
    }.confirmationDialog("Delete this time log?", isPresented: $confirm, titleVisibility: .visible)
    {
      Button("Delete time log", role: .destructive) {
        store.edit(date) { $0.blocks.removeAll { $0.id == original?.id } }
        if store.error == nil { dismiss() }
      }
    }
  }
}
struct CheckInEditor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  let date: Date
  let original: CheckIn?
  @State var confirm = false
  @State var rating: Int?
  @State var note = ""
  @State var time = Date.now
  init(date: Date, original: CheckIn?) {
    self.date = date
    self.original = original
    _rating = State(initialValue: original?.rating)
    _note = State(initialValue: original?.note ?? "")
    _time = State(
      initialValue: original.map { atMinute($0.minute, on: date) }
        ?? (Calendar.current.isDateInToday(date) ? Date.now : atMinute(720, on: date)))
  }
  var body: some View {
    SheetFrame(
      title: "Awareness check-in", submit: "Save check-in", valid: rating != nil,
      save: {
        guard let rating else { return }
        let entry = CheckIn(
          id: original?.id ?? UUID(), minute: minuteOf(time), rating: rating, note: note.trimmed)
        store.edit(date) { day in
          if let index = day.checkIns.firstIndex(where: { $0.id == entry.id }) {
            day.checkIns[index] = entry
          } else {
            day.checkIns.append(entry)
          }
          day.checkIns.sort { $0.minute < $1.minute }
        }
        if store.error == nil { dismiss() }
      }
    ) {
      Text("How present did you feel?").font(display(24, italic: true))
      VStack(spacing: 3) {
        ForEach(1...5, id: \.self) { number in
          Button {
            rating = number
          } label: {
            HStack {
              Text("\(number)").font(.system(.caption, design: .monospaced)).frame(width: 22)
              Text(ratings[number - 1])
              Spacer()
              Image(systemName: rating == number ? "checkmark.circle.fill" : "circle")
            }.padding(11).background(
              rating == number ? Color.lilac : .white.opacity(0.6),
              in: RoundedRectangle(cornerRadius: 9))
          }.accessibilityAddTraits(rating == number ? .isSelected : [])
        }
      }
      DatePicker(
        "Check-in time", selection: $time, in: ...Date.now, displayedComponents: .hourAndMinute)
      EntryField(label: "What had your attention? (optional)", hint: "I noticed…", text: $note)
      if original != nil { Button("Delete check-in", role: .destructive) { confirm = true } }
    }.confirmationDialog("Delete this check-in?", isPresented: $confirm, titleVisibility: .visible)
    {
      Button("Delete check-in", role: .destructive) {
        store.edit(date) { $0.checkIns.removeAll { $0.id == original?.id } }
        if store.error == nil { dismiss() }
      }
    }
  }
}
struct PracticeEditor: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  let practice: Practice?
  @State var vision: String
  @State var cue: String
  @State var action: String
  init(practice: Practice?, seed: String) {
    self.practice = practice
    _vision = State(initialValue: practice?.vision ?? seed)
    _cue = State(initialValue: practice?.cue ?? "")
    _action = State(initialValue: practice?.action ?? "")
  }
  var body: some View {
    SheetFrame(
      title: "Shape a practice", submit: "Save practice",
      valid: [vision, cue, action].allSatisfy { !$0.trimmed.isEmpty },
      save: {
        let p = Practice(
          id: practice?.id ?? UUID(), vision: vision.trimmed, cue: cue.trimmed,
          action: action.trimmed)
        store.update { book in
          if let i = book.practices.firstIndex(where: { $0.id == p.id }) {
            book.practices[i] = p
          } else {
            book.practices.append(p)
          }
        }
        if store.error == nil { dismiss() }
      }
    ) {
      EntryField(
        label: "Picture the change", hint: "I want my mornings to feel unhurried.", text: $vision)
      EntryField(label: "When this happens…", hint: "When I make my first cup of tea", text: $cue)
      EntryField(label: "I will…", hint: "Leave my phone aside for five minutes", text: $action)
      if let practice {
        Button("Archive practice") {
          store.update { book in
            if let i = book.practices.firstIndex(where: { $0.id == practice.id }) {
              book.practices[i].archived = true
            }
          }
          if store.error == nil { dismiss() }
        }
      }
    }
  }
}
