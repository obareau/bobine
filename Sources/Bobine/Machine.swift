import SwiftUI

/// Touche épaisse, qui s'enfonce ; orange quand elle est active.
struct KeyCap: ButtonStyle {
    var lit = false, wide: CGFloat? = nil, tall: CGFloat = 24
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        let down = lit || c.isPressed
        return c.label.font(Theme.mono(10, .bold)).lineLimit(1).padding(.horizontal, 8).frame(width: wide, height: tall)
            .foregroundColor(lit ? Theme.bg : Theme.ink).background(lit ? Theme.accent : Theme.cap)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(down ? 0 : 0.16)).frame(height: 1) }
            .clipShape(RoundedRectangle(cornerRadius: 4)).offset(y: down ? 2 : 0)
            .background { RoundedRectangle(cornerRadius: 4).fill(lit ? Color(hex: 0x7A380B) : Color(hex: 0x3A3735)).offset(y: 3) }
            .opacity(enabled ? 1 : 0.4).padding(.bottom, 3).contentShape(Rectangle())
    }
}

/// Une touche qui ouvre une liste.
struct PopKey: View {
    let title: String
    var lit = false, wide: CGFloat? = nil
    var help = ""
    let items: () -> [(String, Bool, () -> Void)]
    @Local private var open = false
    var body: some View {
        Button { open.toggle() } label: { HStack(spacing: 5) { Text(title); Text("▾").foregroundColor(lit ? Theme.bg : Theme.accent) } }
            .buttonStyle(KeyCap(lit: lit, wide: wide)).help(help)
            .popover(isPresented: $open, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items().enumerated()), id: \.offset) { _, it in
                            Button { open = false; it.2() } label: {
                                HStack { Text(it.1 ? "●" : " ").foregroundColor(Theme.accent); Text(it.0).foregroundColor(Theme.ink); Spacer(minLength: 12) }
                                    .font(Theme.mono(11)).padding(.horizontal, 10).padding(.vertical, 5).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 6)
                }.frame(minWidth: 200, maxHeight: 420).background(Theme.plate)
            }
    }
}

/// Potard : glisser vers le haut ou le bas ; ⇧ pour régler fin ; double-clic pour revenir.
struct Knob: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var log = false
    let normal: Double
    let text: (Double) -> String
    let help: String
    var active = true
    @Local private var start: Double? = nil

    private func place(_ v: Double) -> Double {
        let x = log ? Foundation.log(v / range.lowerBound) / Foundation.log(range.upperBound / range.lowerBound) : (v - range.lowerBound) / (range.upperBound - range.lowerBound)
        return min(1, max(0, x))
    }
    private func at(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return log ? range.lowerBound * pow(range.upperBound / range.lowerBound, t) : range.lowerBound + (range.upperBound - range.lowerBound) * t
    }
    var body: some View {
        let p = place(value), zero = range.lowerBound < 0 ? place(0) : 0
        VStack(spacing: 1) {
            ZStack {
                Ticks(value: p, zero: zero).equatable()
                Circle().fill(Color.black).frame(width: 29, height: 29).offset(y: 2)
                Circle().fill(LinearGradient(colors: [Color(hex: 0x4A4643), Color(hex: 0x1D1B1A)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1)).frame(width: 28, height: 28)
                Capsule().fill(Theme.paper).frame(width: 2.5, height: 10).offset(y: -7.5).rotationEffect(.degrees(-135 + 270 * p))
            }.frame(width: 44, height: 42)
            Text(label.uppercased()).font(Theme.mono(8, .bold)).foregroundColor(Theme.muted).lineLimit(1).fixedSize()
            Text(text(value)).font(Theme.mono(9, .bold)).foregroundColor(Theme.ink).lineLimit(1).fixedSize()
        }
        .frame(width: 57).opacity(active ? 1 : 0.28).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { v in
                if start == nil { start = p }
                let fine = NSEvent.modifierFlags.contains(.shift) ? 900.0 : 160.0
                value = at((start ?? p) + (v.translation.width - v.translation.height) / fine)
            }.onEnded { _ in start = nil })
        .simultaneousGesture(TapGesture(count: 2).onEnded { value = normal })
        .allowsHitTesting(active).help(help)
        .accessibilityElement().accessibilityLabel(label).accessibilityValue(text(value))
        .accessibilityAdjustableAction { value = at(p + ($0 == .increment ? 0.05 : -0.05)) }
    }
    private struct Ticks: View, Equatable {
        let value: Double, zero: Double
        var body: some View {
            Canvas { ctx, s in
                let c = CGPoint(x: s.width / 2, y: s.height / 2)
                for k in 0...16 {
                    let f = Double(k) / 16, a = (-225 + 270 * f) * Double.pi / 180, r = k % 4 == 0 ? 20.5 : 19.5
                    var p = Path(); p.move(to: CGPoint(x: c.x + 17 * cos(a), y: c.y + 17 * sin(a))); p.addLine(to: CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
                    let on = abs(value - zero) > 0.004 && f >= min(value, zero) - 0.001 && f <= max(value, zero) + 0.001
                    ctx.stroke(p, with: .color(on ? Theme.accent : Theme.dim), lineWidth: 1.5)
                }
            }
        }
    }
}

/// Les dessins repris de Brume : l'aiguille et le cadran.
enum Draw {
    static func fill(_ c: NSColor, _ r: CGRect) { c.setFill(); r.fill(using: .sourceOver) }
    static func line(_ c: NSColor, _ a: CGPoint, _ b: CGPoint, _ w: CGFloat = 1) { let p = NSBezierPath(); p.move(to: a); p.line(to: b); p.lineWidth = w; c.setStroke(); p.stroke() }

    static func needle(_ r: CGRect, _ level: Float, _ name: String) {
        let db = 20 * log10(max(1e-4, Double(level))), place = { (d: Double) in pow(max(0, min(1, (d + 60) / 60)), 1.6) }
        fill(Ink.paper, r)
        let c = CGPoint(x: r.midX, y: r.height * 1.2), R = r.height * 0.98
        func at(_ x: Double, _ rr: CGFloat) -> CGPoint { let a = (x * 2 - 1) * 0.72; return CGPoint(x: c.x + rr * CGFloat(sin(a)), y: c.y - rr * CGFloat(cos(a))) }
        for d in [-60.0, -30, -20, -12, -6, -3, 0] { line(d >= -3 ? Ink.orange : Ink.black, at(place(d), R), at(place(d), R + 5), d >= -3 ? 2.5 : 1.2) }
        line(Ink.black, c, at(place(db), R), 1.6)
        fill(Ink.black, CGRect(x: 0, y: r.height - 12, width: r.width, height: 12))
        Ink.text(name, 8, Ink.paper, bold: true).draw(at: CGPoint(x: 5, y: r.height - 11))
        let t = Ink.text(db <= -59 ? "-∞" : "\(Int(db.rounded())) dB", 8, db > -3 ? Ink.orange : Ink.c(0x9A9590)); t.draw(at: CGPoint(x: r.width - t.size().width - 5, y: r.height - 11))
    }

    /// Le fond du cadran, qui bouge : lueur de la lampe et aiguille.
    static func lamp(_ r: CGRect, needle: Double, glow: Double) {
        fill(Ink.c(0x140C06), r)
        let nx = r.width * needle, c = CGPoint(x: nx, y: r.height)
        NSGradient(colors: [Ink.c(0xF97316, 0.06 + 0.30 * glow), Ink.c(0xF97316, 0.0)])?.draw(fromCenter: c, radius: 0, toCenter: c, radius: r.width * 0.5, options: [])
        fill(Ink.c(0xF97316, 0.25), CGRect(x: nx - 3, y: 0, width: 6, height: r.height)); fill(Ink.orange, CGRect(x: nx - 1, y: 0, width: 2, height: r.height))
    }
    /// Le verre : graduations et noms, dessinés seulement quand la liste change.
    static func glass(_ r: CGRect, _ stations: [Station], current: Int?, note: String, stars: Set<String>) {
        for k in 0...120 { let x = r.width * CGFloat(k) / 120; line(Ink.c(0xE8E4DC, k % 10 == 0 ? 0.7 : 0.28), CGPoint(x: x, y: 0), CGPoint(x: x, y: k % 10 == 0 ? 9 : 5)) }
        if stations.isEmpty { let t = Ink.text(note, 11, Ink.c(0xE8E4DC, 0.8)); t.draw(at: CGPoint(x: r.midX - t.size().width / 2, y: r.midY - 7)); return }
        // Sur une page entière de SomaFM, le préfixe ne sert à rien.
        let soma = stations.allSatisfy { $0.name.hasPrefix("SomaFM ") }
        for (i, s) in stations.enumerated() {
            let b = label(i, stations.count, r.size), on = i == current
            line(on ? Ink.orange : Ink.c(0xE8E4DC, 0.22), CGPoint(x: b.minX, y: 9), CGPoint(x: b.minX, y: b.maxY - 4))
            var name = (stars.contains(s.id) ? "★" : "") + (soma ? String(s.name.dropFirst(7)) : s.name), t = Ink.text(name, 10, on ? Ink.orange : Ink.c(0xE8E4DC, 0.88), bold: on)
            while t.size().width > b.width - 9, name.count > 1 { name.removeLast(); t = Ink.text(name, 10, on ? Ink.orange : Ink.c(0xE8E4DC, 0.88), bold: on) }
            t.draw(at: CGPoint(x: b.minX + 4, y: b.minY + 2))
        }
    }

    /// La place d'une station sur le verre, et la case de son nom, sur quatre rangées.
    static func spot(_ i: Int, _ n: Int) -> Double { 0.008 + 0.90 * Double(i) / Double(max(1, n - 1)) }
    static func label(_ i: Int, _ n: Int, _ s: CGSize) -> CGRect {
        let x = s.width * spot(i, n), h = (s.height - 12) / 4
        return CGRect(x: x, y: 11 + CGFloat(i % 4) * h, width: i + 4 < n ? s.width * spot(i + 4, n) - x : s.width - x, height: h)
    }
    /// Un clic sur un nom choisit ce nom ; ailleurs, ou en glissant, la station la plus proche de l'aiguille.
    static func pick(_ p: CGPoint, _ n: Int, _ s: CGSize, click: Bool) -> Int? {
        if click, let i = (0..<n).first(where: { label($0, n, s).contains(p) }) { return i }
        return (0..<n).min { abs(spot($0, n) - p.x / s.width) < abs(spot($1, n) - p.x / s.width) }
    }

}
