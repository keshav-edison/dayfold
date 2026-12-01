import SwiftUI

extension Color {
  init(rgb: UInt32) {
    self.init(
      red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
  static let paper = Color(rgb: 0xFAF8F1), ink = Color(rgb: 0x272D31), muted = Color(rgb: 0x656761),
    rule = Color(rgb: 0xDAD8CD)
  static let plum = Color(rgb: 0x565172), lilac = Color(rgb: 0xEAE6F0), sage = Color(rgb: 0xE4EADE),
    coral = Color(rgb: 0xE18359)
}
func display(_ size: CGFloat, italic: Bool = false) -> Font {
  .custom(italic ? "Georgia-Italic" : "Georgia", size: size, relativeTo: .title)
}
struct Rosette: Shape {
  func path(in rect: CGRect) -> Path {
    var p = Path()
    for i in 0...360 {
      let a = Double(i) * .pi / 180
      let r = (0.82 + 0.18 * cos(10 * a)) * min(rect.width, rect.height) / 2
      let point = CGPoint(x: rect.midX + r * cos(a), y: rect.midY + r * sin(a))
      if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
    }
    p.closeSubpath()
    return p
  }
}
struct Mark: View {
  var size: CGFloat = 28
  var body: some View {
    ZStack {
      Rosette().fill(Color.ink)
      Circle().fill(Color.paper).frame(width: size * 0.24, height: size * 0.24)
    }.frame(width: size, height: size).accessibilityHidden(true)
  }
}
struct Eyebrow: View {
  let title: String
  init(_ title: String) { self.title = title }
  var body: some View {
    Text(title.uppercased()).font(.system(.caption2, design: .monospaced, weight: .semibold))
      .tracking(1.1)
  }
}
struct RoundButton: View {
  var icon: String
  var label: String
  var action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 16, weight: .medium)).frame(width: 36, height: 36)
        .overlay(Circle().stroke(Color.rule)).frame(minWidth: 44, minHeight: 44)
    }.accessibilityLabel(label)
  }
}
struct SectionHead: View {
  var title: String
  var button: String?
  var action: () -> Void = {}
  var body: some View {
    HStack {
      Text(title).font(display(25))
      Spacer()
      if let button {
        Button(action: action) {
          Text(button).font(.subheadline.weight(.medium)).foregroundStyle(Color.plum).frame(
            minHeight: 44)
        }
      }
    }
  }
}
// A resolution-independent print. Each ridge has its own engraving plate.
struct Landscape: View {
  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * w, y: y * h) }
      func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ width: Double) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        context.stroke(p, with: .color(color), lineWidth: width)
      }
      context.fill(
        Path(CGRect(origin: .zero, size: size)),
        with: .linearGradient(
          Gradient(colors: [Color(rgb: 0xF9E5BE), Color(rgb: 0xF4CEAB)]), startPoint: .zero,
          endPoint: pt(1, 1)))
      let radius = min(w * 0.155, h * 0.265)
      let sun = CGRect(
        x: w * 0.79 - radius, y: h * 0.47 - radius, width: 2 * radius, height: 2 * radius)
      context.fill(Path(ellipseIn: sun), with: .color(Color(rgb: 0xE88451)))
      for i in 1...4 {
        context.stroke(
          Path(ellipseIn: sun.insetBy(dx: -CGFloat(i) * 4.5, dy: -CGFloat(i) * 4.5)),
          with: .color(Color(rgb: 0xD48F62).opacity(0.3)), lineWidth: 0.55)
      }
      let hills: [(Double, Double, Double, Double, UInt32, UInt32)] = [
        (0.72, 0.09, 6.8, 0.15, 0xB1A9BF, 0x7A768D),
        (0.81, 0.14, 5.6, 1.8, 0x8C89A0, 0x595970),
        (0.94, 0.16, 5.2, 0.15, 0x666B84, 0x343F57),
        (1.06, 0.17, 5.6, 1.6, 0x454F65, 0x242D41),
      ]
      for (layer, spec) in hills.enumerated() {
        let (base, amp, freq, phase, fill, hatch) = spec
        func surface(_ x: Double) -> Double {
          base + sin(x * freq + phase) * amp + sin(x * 19 + phase) * 0.010 + sin(x * 42 + phase)
            * 0.003
        }
        var shape = Path()
        shape.move(to: pt(0, 1.1))
        for j in 0...220 {
          let x = Double(j) / 220
          shape.addLine(to: pt(x, surface(x)))
        }
        shape.addLine(to: pt(1, 1.1))
        shape.closeSubpath()
        context.fill(shape, with: .color(Color(rgb: fill)))
        var plate = context
        plate.clip(to: shape)
        for k in 0...48 {
          var contour = Path()
          for j in 0...120 {
            let x = Double(j) / 120
            let y =
              surface(x) + Double(k) * 0.014 + sin(x * 9 + Double(k) * 0.12) * Double(k) * 0.0019
            let p = pt(x, y)
            if j == 0 { contour.move(to: p) } else { contour.addLine(to: p) }
          }
          plate.stroke(
            contour, with: .color(Color(rgb: hatch).opacity(layer > 1 ? 0.85 : 0.65)),
            lineWidth: 0.56)
        }
      }
      // Deterministic ink and paper flecks keep the printed texture still.
      var seed: UInt32 = 517
      func noise() -> Double {
        seed = 1_664_525 &* seed &+ 1_013_904_223
        return Double(seed) / Double(UInt32.max)
      }
      for _ in 0..<2300 {
        let a = pt(noise(), noise())
        line(
          a, CGPoint(x: a.x + noise() * 1.25, y: a.y + 0.15),
          noise() > 0.55 ? .white.opacity(0.32) : Color.ink.opacity(0.14), 0.55)
      }
      for (x, y, s) in [(0.69, 0.23, 3.0), (0.74, 0.20, 2.1), (0.83, 0.19, 2.4)] {
        let a = pt(x, y)
        var bird = Path()
        bird.move(to: CGPoint(x: a.x - s * 2, y: a.y - s))
        bird.addQuadCurve(to: a, control: CGPoint(x: a.x - s, y: a.y - s))
        bird.addQuadCurve(
          to: CGPoint(x: a.x + s * 2, y: a.y - s * 1.3),
          control: CGPoint(x: a.x + s, y: a.y - s * 1.4))
        context.stroke(bird, with: .color(Color.ink.opacity(0.78)), lineWidth: 0.85)
      }
    }.accessibilityHidden(true)
  }
}
struct IntentionCard: View {
  let intention: String
  var action: () -> Void
  var body: some View {
    Button(action: action) {
      ZStack(alignment: .topLeading) {
        Landscape()
        VStack(alignment: .leading, spacing: 11) {
          HStack(spacing: 6) {
            Image(systemName: "sun.horizon").font(.subheadline)
            Eyebrow("Daily intention")
          }
          Text(intention.isEmpty ? "What matters\ntoday?" : intention)
            .font(display(31, italic: true)).lineSpacing(-2).lineLimit(3).frame(
              maxWidth: .infinity, alignment: .leading
            ).padding(.trailing, 68)
          Spacer(minLength: 4)
          Text(intention.isEmpty ? "Set intention  ↗" : "Edit intention  ↗").font(
            .footnote.weight(.semibold)
          )
          .padding(.horizontal, 13).padding(.vertical, 8).background(Color.paper, in: Capsule())
        }.padding(18)
      }.frame(minHeight: 204).clipShape(RoundedRectangle(cornerRadius: 17))
    }.buttonStyle(.plain)
  }
}
struct NoteBox: View {
  var icon: String
  var title: String
  var detail: String
  var tint: Color = Color.lilac
  var action: () -> Void
  var body: some View {
    Button(action: action) {
      HStack(spacing: 13) {
        Image(systemName: icon).font(.system(size: 21)).frame(width: 36)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.headline)
          Text(detail).font(.footnote).foregroundStyle(Color.muted).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Image(systemName: "arrow.up.right").font(.footnote)
      }.padding(16).background(tint, in: RoundedRectangle(cornerRadius: 14))
    }.buttonStyle(.plain)
  }
}
