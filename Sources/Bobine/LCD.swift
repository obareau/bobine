import AppKit

/// Quatorze segments par caractère, comme les vieux afficheurs alphanumériques.
enum Segments {
    /// a haut, b c droite, d bas, e f gauche, g h milieu, i j k diagonales et montant du haut, l m n celles du bas, p point, q deux-points.
    private static let codes: [Character: String] = [
        "A": "abcefgh", "B": "abcdhjm", "C": "adef", "D": "abcdjm", "E": "adefgh", "F": "aefgh", "G": "acdefh", "H": "bcefgh", "I": "adjm", "J": "bcde", "K": "efgkn", "L": "def", "M": "bcefik",
        "N": "bcefin", "O": "abcdef", "P": "abefgh", "Q": "abcdefn", "R": "abefghn", "S": "acdfgh", "T": "ajm", "U": "bcdef", "V": "efkl", "W": "bcefln", "X": "ikln", "Y": "ikm", "Z": "adkl",
        "0": "abcdefkl", "1": "bck", "2": "abdegh", "3": "abcdh", "4": "bcfgh", "5": "acdfgh", "6": "acdefgh", "7": "abc", "8": "abcdefgh", "9": "abcdfgh",
        "-": "gh", "+": "ghjm", "*": "ghijklmn", "/": "kl", "\\": "in", "'": "k", "\"": "fj", "(": "kn", ")": "il", "[": "adef", "]": "abcd", "_": "d", "=": "dgh", "&": "adegikn", "!": "bp", "?": "abhm",
        "|": "jm", "#": "bcdghjm", "$": "acdfghjm", "%": "cfkl", "@": "abdefhj", "<": "kn", ">": "il", ".": "p", ",": "l", ":": "q", ";": "ql"]
    static let masks: [Character: UInt32] = codes.mapValues { $0.unicodeScalars.reduce(0) { $0 | 1 << ($1.value - 97) } }
    static let all: UInt32 = (1 << 14) - 1

    /// Majuscules sans accents ; les autres écritures sont transcrites.
    static func clean(_ s: String) -> [Character] {
        var t = s
        for (a, b) in [("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""), ("«", "\""), ("»", "\""), ("–", "-"), ("—", "-"), ("·", "-"), ("…", "..."), ("œ", "oe"), ("Œ", "OE")] { t = t.replacingOccurrences(of: a, with: b) }
        t = (t.applyingTransform(.toLatin, reverse: false) ?? t).applyingTransform(StringTransform("Latin-ASCII"), reverse: false) ?? t
        t = t.folding(options: .diacriticInsensitive, locale: nil).uppercased()
        return t.map { masks[$0] != nil ? $0 : " " }.reduce(into: []) { if !($1 == " " && $0.last == " ") { $0.append($1) } }
    }

    static func add(_ mask: UInt32, to path: NSBezierPath, _ o: CGPoint, _ w: CGFloat, _ h: CGFloat) {
        let t = h * 0.10, g = t * 0.16, s = t * 1.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x + (h - y) * 0.09, y: o.y + y) }
        func bar(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            let L = hypot(x1 - x0, y1 - y0), dx = (x1 - x0) / L, dy = (y1 - y0) / L, k = t / 2
            let a = (x0 + dx * g, y0 + dy * g), b = (x1 - dx * g, y1 - dy * g)
            path.move(to: pt(a.0, a.1)); path.line(to: pt(a.0 + dx * k - dy * k, a.1 + dy * k + dx * k)); path.line(to: pt(b.0 - dx * k - dy * k, b.1 - dy * k + dx * k))
            path.line(to: pt(b.0, b.1)); path.line(to: pt(b.0 - dx * k + dy * k, b.1 - dy * k - dx * k)); path.line(to: pt(a.0 + dx * k + dy * k, a.1 + dy * k - dx * k)); path.close()
        }
        let m = h / 2, c = w / 2
        let bars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0, 0, w, 0), (w, 0, w, m), (w, m, w, h), (0, h, w, h), (0, m, 0, h), (0, 0, 0, m), (0, m, c, m), (c, m, w, m),
            (s, s, c - s * 0.55, m - s * 0.7), (c, 0, c, m), (w - s, s, c + s * 0.55, m - s * 0.7), (s, h - s, c - s * 0.55, m + s * 0.7), (c, m, c, h), (w - s, h - s, c + s * 0.55, m + s * 0.7)]
        for (i, b) in bars.enumerated() where mask & (1 << UInt32(i)) != 0 { bar(b.0, b.1, b.2, b.3) }
        func dot(_ x: CGFloat, _ y: CGFloat) { path.appendRect(CGRect(x: pt(x, y).x - t * 0.6, y: pt(x, y).y - t * 0.6, width: t * 1.2, height: t * 1.2)) }
        if mask & (1 << 15) != 0 { dot(mask == 1 << 15 ? c : w, h) }
        if mask & (1 << 16) != 0 { dot(c, h * 0.28); dot(c, h * 0.72) }
    }
}

/// L'afficheur : le nom de la station, le morceau, et un compteur. Un texte trop long défile caractère par caractère.
final class LCD {
    /// Une ligne qui défile : une pause, puis un pas tous les 0,26 s, en boucle.
    struct Roll {
        var text: [Character] = [], since = 0.0
        static let pause = 2.2, pace = 0.26
        mutating func window(_ s: String, _ n: Int, _ now: Double) -> [Character] {
            let c = Segments.clean(s); if c != text { text = c; since = now }
            if c.count <= n { return c }
            let loop = c + Array("  *  "), k = Int(max(0, now - since - Roll.pause) / Roll.pace) % loop.count
            return (0..<n).map { loop[(k + $0) % loop.count] }
        }
    }
    private var top = Roll(), bottom = Roll()
    private let ink = Ink.c(0x1A0D04)

    private func row(_ c: [Character], _ n: Int, _ o: CGPoint, _ w: CGFloat, _ h: CGFloat, _ pitch: CGFloat) {
        let ghost = NSBezierPath(), on = NSBezierPath()
        for i in 0..<n {
            let p = CGPoint(x: o.x + CGFloat(i) * pitch, y: o.y), m = i < c.count ? Segments.masks[c[i]] ?? 0 : 0
            Segments.add(Segments.all & ~m, to: ghost, p, w, h); Segments.add(m, to: on, p, w, h)
        }
        ink.withAlphaComponent(0.055).setFill(); ghost.fill(); ink.withAlphaComponent(0.92).setFill(); on.fill()
    }
    static let topCount = 18, bottomCount = 30

    func draw(_ r: CGRect, _ s: Store) {
        let now = ProcessInfo.processInfo.systemUptime, play = s.playing, lit = s.on || play != nil, rec = s.recorder
        NSGradient(colors: lit ? [Ink.c(0xF9A24E), Ink.c(0xEB7D22)] : [Ink.c(0x8F8A7C), Ink.c(0x7B7669)])?.draw(in: r, angle: 90)
        Draw.fill(Ink.c(0x000000, 0.22), CGRect(x: 0, y: 0, width: r.width, height: 3)); Draw.fill(Ink.c(0x000000, 0.10), CGRect(x: 0, y: 3, width: r.width, height: 3))
        let side: CGFloat = 176, left: CGFloat = 20, W = r.width - side - left - 14, (a, b) = s.lines
        let p1 = W / CGFloat(LCD.topCount), p2 = W / CGFloat(LCD.bottomCount)
        row(top.window(a, LCD.topCount, now), LCD.topCount, CGPoint(x: left, y: 15), p1 * 0.70, 44, p1)
        row(bottom.window(b, LCD.bottomCount, now), LCD.bottomCount, CGPoint(x: left, y: 77), p2 * 0.68, 25, p2)
        let x = r.width - side + 12
        Draw.fill(ink.withAlphaComponent(0.25), CGRect(x: x - 14, y: 14, width: 1, height: r.height - 28))
        // Le compteur : la lecture, sinon la durée du fichier en cours, sinon ce que la bande a en mémoire.
        let t = Int(play?.position ?? rec?.seconds ?? s.tape.heard), long = t >= 3600
        let digits = Array(long ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%2d:%02d", t / 60, t % 60)), pitch: CGFloat = long ? 21 : 29
        row(digits, digits.count, CGPoint(x: x, y: 36), long ? 14 : 19, 38, pitch)
        func tag(_ t: String, _ x: CGFloat, _ y: CGFloat, on: Bool) {
            let q = Ink.text(t, 9, on ? (lit ? Ink.c(0xF9A24E) : Ink.c(0x8F8A7C)) : ink.withAlphaComponent(0.14), bold: true), z = q.size()
            if on { Draw.fill(ink.withAlphaComponent(0.92), CGRect(x: x, y: y, width: z.width + 8, height: 14)) }
            q.draw(at: CGPoint(x: x + 4, y: y + 1.5))
        }
        tag(play == nil ? "MÉMOIRE" : "LECTURE", x, 13, on: play != nil || rec == nil); tag("● ENREG.", x + 66, 13, on: rec != nil && now.truncatingRemainder(dividingBy: 1) < 0.7)
        tag("SON COUPÉ", x, 87, on: s.muted); tag("ANTENNE", x + 78, 87, on: s.onAir)
    }
}
