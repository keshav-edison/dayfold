import SwiftUI

#if os(iOS)
  import UIKit
#endif

struct Postcard: View {
  var date: Date
  var day: Day
  var showIntention: Bool
  var showPact: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Mark(size: 23)
        Text("Dayfold").font(display(21))
        Spacer()
        Eyebrow("Day postcard")
      }
      VStack(alignment: .leading, spacing: 8) {
        Eyebrow(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()))
        Text("My day in review").font(display(32)).tracking(-1)
      }.padding(.top, 24).padding(.bottom, 16)
      ZStack(alignment: .topLeading) {
        Landscape()
        if showIntention && !day.intention.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            Eyebrow("My intention")
            Text(day.intention).font(display(21, italic: true)).lineLimit(4)
          }.padding(13).frame(maxWidth: 208, alignment: .leading)
        }
      }.frame(height: 143).clipShape(RoundedRectangle(cornerRadius: 10))
      VStack(spacing: 10) {
        row("Tasks completed", "\(day.done) of \(day.tasks.count)")
        row("Time logged", duration(day.minutes))
        row("Awareness", day.mean.map { String(format: "%.1f / 5", $0) } ?? "No check-ins")
        row("Day points", "\(day.points)")
        if showPact, let p = day.pact {
          row(
            day.fulfilled ? "Pact fulfilled" : "Daily pact",
            "\(min(day.pactProgress,p.target))/\(p.target) \(p.metric.unit)")
        }
      }.padding(.top, 18)
    }.padding(21).frame(width: 312).background(Color.paper).foregroundStyle(Color.ink).environment(
      \.dynamicTypeSize, .medium)
  }
  func row(_ title: String, _ value: String) -> some View {
    VStack(spacing: 6) {
      HStack {
        Text(title)
        Spacer()
        Text(value).bold()
      }.font(.subheadline)
      Divider()
    }
  }
}
struct ShareView: View {
  let date: Date
  let day: Day
  @State private var intention = false
  @State private var pact = true
  @State private var export: Export?
  @State private var error = false
  var card: Postcard { Postcard(date: date, day: day, showIntention: intention, showPact: pact) }
  var body: some View {
    SheetFrame(title: "Share your day", submit: "Choose where to share", save: render) {
      card.accessibilityElement(children: .contain).accessibilityIdentifier("sharePostcard").frame(
        maxWidth: .infinity
      ).shadow(color: .black.opacity(0.10), radius: 6, y: 2).padding(
        .vertical, 5)
      if !day.intention.isEmpty { Toggle("Include my intention", isOn: $intention) }
      if day.pact != nil { Toggle("Include my pact", isOn: $pact) }
      Text(
        "Only the postcard above is shared. Choose a person or an installed app in the share sheet."
      ).font(.footnote).foregroundStyle(Color.muted)
    }.sheet(item: $export, onDismiss: { export = nil }) { item in ActivitySheet(file: item.file) }
      .alert("Couldn’t prepare the postcard", isPresented: $error) {
        Button("OK") {}
      } message: {
        Text("Try sharing again.")
      }
  }
  @MainActor func render() {
    let renderer = ImageRenderer(content: card)
    renderer.scale = 3
    #if os(macOS)
      let data = renderer.cgImage.flatMap {
        NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
      }
    #else
      let data = renderer.uiImage?.pngData()
    #endif
    guard let data else {
      error = true
      return
    }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Dayfold-\(DayKey.from(date)).png")
    do {
      try data.write(to: file, options: .atomic)
      export = Export(file: file)
    } catch { self.error = true }
  }
}
struct Export: Identifiable {
  var id = UUID()
  var file: URL
}
#if os(macOS)
  struct ActivitySheet: View {
    let file: URL
    var body: some View {
      SheetFrame(title: "Day postcard") { ShareLink(item: file) }
        .frame(width: 360, height: 180)
    }
  }
#else
  struct ActivitySheet: UIViewControllerRepresentable {
    var file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
      UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
  }
#endif
