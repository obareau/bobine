import AppKit

/// Le magnétophone : deux bobines, les aiguilles, et la bande qui montre les 2 dernières minutes.
enum Deck {
    static let R: CGFloat = 116
    static func strip(_ s: CGSize) -> CGRect { CGRect(x: 58, y: s.height - 66, width: s.width - 116, height: 46) }
    static func seconds(_ x: CGFloat, _ s: CGSize) -> Double { let b = strip(s); return min(Tape.memory, max(5, Double((b.maxX - x) / b.width) * Tape.memory)) }

    static func wave(_ w: [Float], _ b: CGRect, until x0: CGFloat, _ before: NSColor, _ after: NSColor) {
        guard !w.isEmpty else { return }
        for k in 0..<Int(b.width / 2) { let h = max(1, CGFloat(pow(min(1, w[k * w.count * 2 / Int(b.width) % w.count]), 0.7)) * (b.height - 4)), x = b.minX + CGFloat(k) * 2; Draw.fill(x <= x0 ? before : after, CGRect(x: x, y: b.midY - h / 2, width: 1.3, height: h)) }
    }

    static func disc(_ c: CGPoint, _ r: CGFloat, _ color: NSColor) { color.setFill(); NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill() }

    static func reel(_ c: CGPoint, pack: CGFloat, angle: Double) {
        disc(CGPoint(x: c.x, y: c.y + 5), R + 2, Ink.c(0x000000, 0.55)); disc(c, R, Ink.c(0x0C0B0A))
        // La bande enroulée et ses spires.
        disc(c, pack, Ink.c(0x4A2510))
        for k in stride(from: R * 0.40, to: pack, by: 4) { Ink.c(0xF97316, 0.13).setStroke(); let p = NSBezierPath(ovalIn: CGRect(x: c.x - k, y: c.y - k, width: 2 * k, height: 2 * k)); p.lineWidth = 1; p.stroke() }
        // La joue : un disque crème percé de trois fenêtres.
        let face = NSBezierPath(ovalIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)); face.windingRule = .evenOdd
        let deg = angle * 180 / .pi
        for k in 0..<3 {
            let mid = deg + Double(k) * 120, w = NSBezierPath(), half = 43.0
            w.appendArc(withCenter: c, radius: R * 0.89, startAngle: mid - half, endAngle: mid + half)
            w.appendArc(withCenter: c, radius: R * 0.40, startAngle: mid + half * 0.72, endAngle: mid - half * 0.72, clockwise: true); w.close(); face.append(w)
        }
        NSGraphicsContext.saveGraphicsState(); face.addClip()
        NSGradient(colors: [Ink.c(0xF4F0E8), Ink.c(0xB9B4AA)])?.draw(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R), angle: 70)
        NSGraphicsContext.restoreGraphicsState()
        Ink.c(0x000000, 0.5).setStroke(); face.lineWidth = 1; face.stroke()
        // Le moyeu.
        disc(c, R * 0.24, Ink.c(0x1B1918)); disc(c, R * 0.20, Ink.c(0x3A3735))
        for k in 0..<3 {
            let a = angle + Double(k) * 2.0944 + 1.0472
            Draw.line(Ink.paper, CGPoint(x: c.x + R * 0.06 * cos(a), y: c.y + R * 0.06 * sin(a)), CGPoint(x: c.x + R * 0.17 * cos(a), y: c.y + R * 0.17 * sin(a)), 5)
        }
        disc(c, R * 0.045, Ink.orange)
    }

    static func draw(_ r: CGRect, _ s: Store) {
        let play = s.playing, t = s.tape.trace(), b = strip(r.size), rec = s.recorder, along = play.map { min(1, $0.position / max(0.1, $0.reel.seconds)) }
        let full = CGFloat(along ?? s.tape.heard / Tape.memory), turned = play?.position ?? t.turned
        Draw.fill(Ink.dark, r)
        for y in stride(from: CGFloat(1), to: r.height, by: 3) { Draw.fill(Ink.c(0xFFFFFF, 0.012), CGRect(x: 0, y: y, width: r.width, height: 1)) }
        for p in [CGPoint(x: 13, y: 13), CGPoint(x: r.width - 13, y: 13), CGPoint(x: 13, y: r.height - 13), CGPoint(x: r.width - 13, y: r.height - 13)] { disc(p, 5, Ink.c(0x4A4643)); Draw.line(Ink.black, CGPoint(x: p.x - 3, y: p.y - 2), CGPoint(x: p.x + 3, y: p.y + 2), 1.5) }
        let lc = CGPoint(x: R + 26, y: R + 12), rc = CGPoint(x: r.width - R - 26, y: R + 12)
        let pl = R * (0.86 - 0.36 * full), pr = R * (0.50 + 0.36 * full)
        // Le trajet de la bande, d'une bobine à l'autre en passant par la fenêtre.
        let g1 = CGPoint(x: b.minX - 22, y: b.midY), g2 = CGPoint(x: b.maxX + 22, y: b.midY)
        Draw.line(Ink.c(0x8A4A20), CGPoint(x: lc.x - pl, y: lc.y), CGPoint(x: g1.x - 9, y: g1.y), 2.5); Draw.line(Ink.c(0x8A4A20), CGPoint(x: g2.x + 9, y: g2.y), CGPoint(x: rc.x + pr, y: rc.y), 2.5)
        Draw.fill(Ink.c(0x8A4A20), CGRect(x: g1.x, y: g1.y + 8, width: g2.x - g1.x, height: 2.5))
        reel(lc, pack: pl, angle: turned * 1.5); reel(rc, pack: pr, angle: turned * 1.5)
        for g in [g1, g2] { disc(g, 10, Ink.c(0x4A4643)); disc(g, 7, Ink.paper); disc(g, 2.5, Ink.black) }

        // La fenêtre : l'onde des 2 minutes, maintenant à droite.
        Draw.fill(.black, b.insetBy(dx: -3, dy: -3)); Draw.fill(Ink.c(0x241710), b)
        if let play, let along {
            // Une bande gardée : son onde entière, la tête de lecture, et sa durée.
            let w = s.waves[play.reel.url] ?? [], x = b.minX + b.width * CGFloat(along)
            Draw.fill(Ink.c(0xF97316, 0.16), CGRect(x: b.minX, y: b.minY, width: x - b.minX, height: b.height)); wave(w, b, until: x, Ink.orange, Ink.c(0xE8E4DC, 0.75))
            Draw.fill(Ink.paper, CGRect(x: x - 1, y: b.minY - 5, width: 2, height: b.height + 10))
            for k in 0...4 { let f = Double(k) / 4, q = Ink.text(minutes(play.reel.seconds * f), 8, Ink.c(0x9A9590), bold: true), x = b.minX + b.width * CGFloat(f); Draw.fill(Ink.c(0x9A9590), CGRect(x: min(x, b.maxX - 1), y: b.maxY + 3, width: 1, height: 3)); q.draw(at: CGPoint(x: x - q.size().width / 2, y: b.maxY + 6)) }
            return
        }
        let gx = b.maxX - b.width * CGFloat(min(Tape.memory, rec?.seconds ?? s.back) / Tape.memory)
        Draw.fill(Ink.c(0xF97316, rec == nil ? 0.12 : 0.30), CGRect(x: gx, y: b.minY, width: b.maxX - gx, height: b.height))
        let n = Int(b.width / 2)
        for k in 0..<n {
            let i = k * t.peaks.count / n, z = max(i + 1, (k + 1) * t.peaks.count / n), v = CGFloat(t.peaks[i..<z].max() ?? 0), h = max(1, pow(min(1, v), 0.7) * (b.height - 6)), x = b.minX + CGFloat(k) * 2
            Draw.fill(x >= gx ? (rec == nil ? Ink.paper : Ink.orange) : Ink.c(0xE8E4DC, 0.35), CGRect(x: x, y: b.midY - h / 2, width: 1.3, height: h))
        }
        for c in t.cuts { let x = b.maxX - b.width * CGFloat(c / Tape.memory); for y in stride(from: b.minY, to: b.maxY, by: 6) { Draw.fill(Ink.paper, CGRect(x: x, y: y, width: 1, height: 3)) } }
        for (sec, name) in [(120.0, "−2:00"), (90, "−1:30"), (60, "−1:00"), (30, "−0:30"), (0, "0")] {
            let x = b.maxX - b.width * CGFloat(sec / Tape.memory), q = Ink.text(name, 8, Ink.c(0x9A9590), bold: true)
            Draw.fill(Ink.c(0x9A9590), CGRect(x: min(x, b.maxX - 1), y: b.maxY + 3, width: 1, height: 3)); q.draw(at: CGPoint(x: x - q.size().width / 2, y: b.maxY + 6))
        }
        // Le repère : d'où partira l'enregistrement.
        if rec == nil {
            Draw.fill(Ink.orange, CGRect(x: gx - 1, y: b.minY - 5, width: 2, height: b.height + 8))
            let k = NSBezierPath(); k.move(to: CGPoint(x: gx - 7, y: b.minY - 14)); k.line(to: CGPoint(x: gx + 7, y: b.minY - 14)); k.line(to: CGPoint(x: gx + 7, y: b.minY - 8)); k.line(to: CGPoint(x: gx, y: b.minY)); k.line(to: CGPoint(x: gx - 7, y: b.minY - 8)); k.close(); Ink.orange.setFill(); k.fill()
        }
    }
}
