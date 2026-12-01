import SwiftUI

struct BecomingView: View {
  @EnvironmentObject var store: Store
  var date: Date
  var edit: (Editor) -> Void
  @State private var showArchive = false
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      NoteBox(
        icon: "leaf", title: "Build a daily habit",
        detail: "Choose one change and a moment to act on it. For example, “After I make tea, I’ll read one page.”",
        tint: Color.sage
      ) { edit(.practice(nil, "")) }
      SectionHead(title: "My practices", button: "+ New") { edit(.practice(nil, "")) }
      ForEach(store.book.practices.filter { !$0.archived }) { p in
        let done = store.day(date).practiced.contains(p.id)
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .top) {
            Text(p.vision).font(display(23, italic: true))
            Spacer()
            RoundButton(icon: "pencil", label: "Edit practice") { edit(.practice(p, "")) }
          }
          Text("When · \(p.cue)").font(.subheadline).foregroundStyle(Color.muted)
          Text("I will · \(p.action)").font(.body)
          Divider()
          Button {
            store.edit(date) { d in
              if done { d.practiced.remove(p.id) } else { d.practiced.insert(p.id) }
            }
          } label: {
            Label(
              done ? "Practiced this day" : "Mark as practiced",
              systemImage: done ? "checkmark.circle.fill" : "circle"
            ).font(.subheadline.weight(.semibold)).frame(minHeight: 36)
          }
        }.padding(16).background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
          .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.rule))
      }
      if store.book.practices.allSatisfy(\.archived) {
        Text("Create a practice here, or bring one over from your journal. Check it off on each day you do it.").font(.subheadline)
          .foregroundStyle(Color.muted)
      }
      if store.book.practices.contains(where: \.archived) {
        DisclosureGroup("Archived practices", isExpanded: $showArchive) {
          ForEach(store.book.practices.filter(\.archived)) { p in
            HStack {
              Text(p.vision)
              Spacer()
              Button("Restore") {
                store.update { book in
                  if let i = book.practices.firstIndex(where: { $0.id == p.id }) {
                    book.practices[i].archived = false
                  }
                }
              }
            }.padding(.vertical, 7)
          }
        }
      }
    }
  }
}
struct PactView: View {
  @EnvironmentObject var store: Store
  @Environment(\.dismiss) var dismiss
  var date: Date
  @State var metric: Metric = .tasks
  @State var target = 1
  var day: Day { store.day(date) }
  var body: some View {
    SheetFrame(
      title: "Daily pact", submit: day.pact == nil ? "Commit to this target" : "Done",
      valid: day.pact != nil || Calendar.current.isDateInToday(date),
      save: {
        if day.pact == nil && Calendar.current.isDateInToday(date) {
          store.edit(date) { d in d.pact = Pact(metric: metric, target: target, day: d) }
        }
        if store.error == nil { dismiss() }
      }
    ) {
      if let pact = day.pact {
        Eyebrow(day.fulfilled ? "Pact fulfilled" : "My commitment")
        Text("\(min(day.pactProgress,pact.target)) / \(pact.target) \(pact.metric.unit)").font(
          display(33))
        ProgressView(value: Double(min(day.pactProgress, pact.target)), total: Double(pact.target))
          .tint(Color.plum)
        Text(
          day.fulfilled
            ? "You followed through. Your day includes 5 pact points."
            : "Each \(pact.metric == .focus ? "focus minute" : (pact.metric == .tasks ? "completed task" : "check-in")) after your commitment counts toward this target."
        ).foregroundStyle(Color.muted)
      } else {
        Text("Choose a promise for the rest of today.").font(display(25, italic: true))
        Picker("Measure", selection: $metric) {
          ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        Stepper(
          "\(target) more \(metric.unit)", value: $target, in: 1...(metric == .focus ? 720 : 50))
        Text(
          "Committing fixes the target for this day. Only new progress counts. Following through earns 5 bonus points."
        ).font(.subheadline).foregroundStyle(Color.muted)
      }
    }.onChange(of: metric) { _, m in target = m == .focus ? 25 : 1 }.presentationDetents([
      .medium, .large,
    ])
  }
}
struct PointsView: View {
  var body: some View {
    SheetFrame(title: "Day points") {
      ForEach(
        [
          ("Set an intention", "+\(Day.intentionPoints)"), ("Complete tasks", "+1 each, up to 3"),
          ("Check in", "+1 each, up to 3"), ("Write a reflection", "+3"), ("Do a practice", "+2"),
          ("Fulfill your pact", "+5"),
        ], id: \.0
      ) { row in
        HStack {
          Text(row.0)
          Spacer()
          Text(row.1).font(.subheadline.weight(.semibold))
        }
        Divider()
      }
      Text("Points reflect your saved day. Every awareness rating earns the same credit.").font(
        .subheadline
      ).foregroundStyle(Color.muted)
    }
  }
}
struct ProgressViewPage: View {
  @EnvironmentObject var store: Store
  @Binding var date: Date
  var edit: (Editor) -> Void
  @State private var showAwareness = false
  var day: Day { store.day(date) }
  var week: [Date] {
    let start = Calendar.current.dateInterval(of: .weekOfYear, for: date)!.start
    return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Eyebrow("Week of " + week[0].formatted(.dateTime.month(.abbreviated).day()))
          Spacer()
          Menu {
            Button("Day points") { showAwareness = false }
            Button("Awareness") { showAwareness = true }
          } label: {
            HStack(spacing: 4) {
              Text(showAwareness ? "Awareness" : "Day points")
              Image(systemName: "chevron.down")
            }.font(.subheadline.weight(.medium))
          }
        }
        HStack(alignment: .bottom, spacing: 6) {
          ForEach(week, id: \.self) { d in
            let entry = store.day(d)
            let selected = Calendar.current.isDate(d, inSameDayAs: date)
            let value = showAwareness ? (entry.mean ?? 0) * 13.6 : Double(entry.points) * 4
            let label =
              showAwareness
              ? (entry.mean.map { String(format: "%.1f", $0) } ?? "—") : String(entry.points)
            Button {
              date = d
            } label: {
              VStack(spacing: 5) {
                Text(label).font(.caption2.monospacedDigit())
                RoundedRectangle(cornerRadius: 4).fill(selected ? Color.plum : Color(rgb: 0xAEA5BD))
                  .frame(height: CGFloat(max(2, value)))
                Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption)
                Text(d.formatted(.dateTime.day())).font(
                  .caption.weight(selected ? .bold : .regular))
              }.frame(maxWidth: .infinity).opacity(d > Date.now ? 0.35 : 1)
            }.disabled(d > Date.now).accessibilityLabel(
              "\(d.formatted(date:.complete,time:.omitted)), \(label) \(showAwareness ? "awareness" : "points")"
            ).accessibilityAddTraits(selected ? .isSelected : [])
          }
        }.frame(minHeight: 95, alignment: .bottom)
      }.padding(17).background(Color.lilac, in: RoundedRectangle(cornerRadius: 15))
      SectionHead(title: "Day totals", button: "Point rules") { edit(.points) }
      HStack {
        metric("\(day.points)", "Points")
        Spacer()
        metric(day.mean.map { String(format: "%.1f/5", $0) } ?? "—", "Awareness")
        Spacer()
        metric("\(day.done)/\(day.tasks.count)", "Tasks")
      }.padding(.horizontal, 6)
      Divider()
      SectionHead(title: "Where time went", button: "+ Log time") { edit(.block(nil)) }
      if day.minutes == 0 {
        Text("Log time by activity to see your breakdown.").font(.subheadline).foregroundStyle(
          Color.muted)
      }
      ForEach(Category.allCases) { cat in
        let mins = day.blocks.filter { $0.category == cat }.reduce(0) { $0 + $1.minutes }
        if mins > 0 {
          VStack(spacing: 6) {
            HStack {
              Label(cat.rawValue, systemImage: cat.icon)
              Spacer()
              Text(duration(mins))
            }.font(.subheadline)
            ProgressView(value: Double(mins), total: Double(day.minutes)).tint(Color.plum)
          }
        }
      }
      if day.minutes > 0 {
        Text("\(duration(day.minutes)) logged in total").font(.footnote).foregroundStyle(
          Color.muted)
      }
      if day.pact != nil || Calendar.current.isDateInToday(date) {
        NoteBox(
          icon: "flag", title: day.fulfilled ? "Pact fulfilled" : "Daily pact",
          detail: day.pact.map {
            "\(min(day.pactProgress,$0.target)) of \($0.target) \($0.metric.unit)"
          } ?? "Precommit to a target for today.", tint: Color.sage
        ) { edit(.pact) }
      }
      NoteBox(
        icon: "square.and.arrow.up", title: "Share your day",
        detail: "Send a postcard to your accountability partner.", tint: Color(rgb: 0xF3EADD)
      ) { edit(.share) }
    }
  }
  func metric(_ number: String, _ name: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(number).font(display(28))
      Text(name).font(.caption).foregroundStyle(Color.muted)
    }
  }
}
