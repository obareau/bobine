import AVFoundation

/// Contrôles sans réseau ni carte son.
enum SelfTest {
    static func run() -> Int32 {
        var bad = 0
        func check(_ s: String, _ ok: Bool) { print(ok ? "✓" : "✗", s); if !ok { bad += 1 } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bobine-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
        // Une rampe unique : chaque échantillon dit sa place, donc un trou ou un doublon se voit.
        let period = 1 << 20, tape = Tape(), out = Output(tape), l = buf(4800), r = buf(4800), a = buf(512), b = buf(512)
        var written = 0
        func value(_ i: Int) -> Float { Float(i % period) / Float(period) }
        func feed(_ s: Double) { for _ in 0..<Int(s * 10) { for i in 0..<4800 { l[i] = value(written + i); r[i] = -l[i] }; tape.write(l, r, 4800); written += 4800 } }
        func listen(_ s: Double) { var n = Int(s * SR) / 512; while n > 0 { if tape.ahead < 3 { feed(2) }; out.step(a, b); n -= 1 } }
        func samples(_ u: URL) -> [Float] {
            guard let f = try? AVAudioFile(forReading: u), f.length > 0, let p = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: p)) != nil else { return [] }
            return Array(UnsafeBufferPointer(start: p.floatChannelData![0], count: Int(p.frameLength)))
        }
        func seamless(_ s: [Float], from: Int) -> Bool { !s.isEmpty && s.indices.allSatisfy { abs(s[$0] - value(from + $0)) < 2e-6 } }

        out.volume = 1; feed(3); listen(20)
        check("mémoire de 20 s après 20 s", abs(tape.heard - 20) < 0.1)
        listen(290)
        check("la mémoire s'arrête à 2 minutes", tape.heard == 120)
        let u = dir.appendingPathComponent("a.wav"), p0 = tape.position, rec = try! Recorder(tape, back: 120, to: u)
        for _ in 0..<15 { listen(1); usleep(50_000) }
        out.muted = true; listen(3)
        check("son coupé : la sortie est muette", (0..<512).allSatisfy { abs(a[$0]) < 1e-3 })
        let p1 = tape.position, ok = rec.stop(), s = samples(u)
        check("le fichier part 2 minutes avant l'appui (\(Double(s.count) / SR) s)", ok && s.count == p1 - p0 + Int(120 * SR))
        check("aucun trou, aucun doublon, même son coupé", seamless(s, from: p0 - Int(120 * SR)))
        let v = dir.appendingPathComponent("b.wav"), q = tape.position, short = try! Recorder(tape, back: 12, to: v); _ = short.stop()
        check("le repère à 12 s donne 12 s", seamless(samples(v), from: q - Int(12 * SR)) && samples(v).count == Int(12 * SR))
        tape.retune(); let before = tape.position; listen(0.02)
        check("changer de station garde la bande", tape.position >= before && tape.heard == 120 && tape.trace().cuts.count == 1)
        let fresh = Tape(), e = dir.appendingPathComponent("c.wav"); check("bande vide : rien de gardé", (try? Recorder(fresh, back: 120, to: e))?.stop() == false)

        check("accents retirés", String(Segments.clean("Élan — Où ça ?")) == "ELAN - OU CA ?")
        check("autres écritures transcrites", !Segments.clean("Радио Маяк").allSatisfy { $0 == " " } && Segments.clean("Радио").count == 5)
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ012346789"), m = letters.map { Segments.masks[$0]! }
        check("toutes les lettres et chiffres sont distincts", Set(m).count == m.count)
        var roll = LCD.Roll()
        check("un texte court ne défile pas", roll.window("FIP", 18, 0) == Array("FIP") && roll.window("FIP", 18, 50) == Array("FIP"))
        let long = "UN TITRE BIEN TROP LONG", x0 = roll.window(long, 10, 100), x1 = roll.window(long, 10, 100 + LCD.Roll.pause + 3.5 * LCD.Roll.pace), turn = roll.window(long, 10, 100 + LCD.Roll.pause + 28.5 * LCD.Roll.pace)
        check("un texte long défile et revient", String(x0) == "UN TITRE B" && String(x1) == "TITRE BIEN" && turn == x0)
        check("nom à rallonge raccourci", Station(id: "", name: "IBIZA CHILLOUT LOUNGE - Ambient, Deep House, Balearic", url: "").short == "IBIZA CHILLOUT LOUNGE" && Station(id: "", name: "FIP - Jazz", url: "").short == "FIP - Jazz")
        let name = Store.fileName("Radio 1/2: test", "AC/DC\nTitre", Date(timeIntervalSince1970: 0))
        check("nom de fichier sûr : \(name)", !name.contains("/") && !name.contains(":") && !name.contains("\n") && name.hasSuffix(".wav"))
        print(bad == 0 ? "Tout est bon." : "\(bad) échec(s)."); return bad == 0 ? 0 : 1
    }
}
