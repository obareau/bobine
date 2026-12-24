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

        // Une bande gardée : lue, rejouée au même échantillon, exportée.
        let kept = Reel.all(in: dir, except: v), one = kept.first { $0.url.lastPathComponent == "a.wav" }
        check("l'étagère liste les bandes, sauf celle en cours et les vides", kept.count == 1 && abs((one?.seconds ?? 0) - Double(s.count) / SR) < 0.001)
        if let one, let pl = try? Player(one) {
            var got: [Float] = []; for _ in 0..<100 { pl.read(a, b, 512); got += (0..<512).map { a[$0] } }
            pl.seek(60); pl.read(a, b, 512)
            check("relecture exacte, et saut à 1:00 exact", got == Array(s[0..<51200]) && (0..<512).allSatisfy { a[$0] == s[60 * 48000 + $0] } && abs(pl.position - 60.0107) < 0.001)
            let before = tape.position; out.muted = false; out.player = pl; listen(1)
            check("pendant la lecture, la radio remplit toujours la mémoire", tape.position - before == Int(SR) / 512 * 512)
            pl.seek(one.seconds - 0.02); var ended = false; pl.ended = { ended = true }; listen(0.5); RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            check("la fin de la bande est annoncée", ended); out.player = nil
            let w2 = dir.appendingPathComponent("copie.wav"), m4 = dir.appendingPathComponent("copie.m4a")
            try? Reel.export(one.url, to: w2, .wav); try? Reel.export(one.url, to: m4, .m4a)
            check("export WAV identique", (try? Data(contentsOf: w2)) == (try? Data(contentsOf: one.url)))
            let secs = (try? AVAudioFile(forReading: m4)).map { Double($0.length) / SR } ?? 0
            check("export M4A complet (\(secs) s)", abs(secs - one.seconds) < 0.1)
            check("onde lue", Reel.wave(one.url).count == Reel.bins && Reel.wave(one.url).contains { $0 > 0.5 })
        } else { check("bande lisible", false) }
        let pz = Reel.parse("2026-12-24 20h04m36 Ambient Pill - Gimu - Weather"), pn = Reel.parse("mon morceau")
        check("nom relu : station, morceau, date", pz.0 != nil && pz.1 == "Ambient Pill" && pz.2 == "Gimu - Weather" && pn.0 == nil && pn.1 == "mon morceau")
        let twins = ["Groove (128k MP3)", "Groove (256k AAC)", "FIP (Paris)", "FIP (Lyon)"].map { Station(id: $0, name: $0, url: "") }
        check("une radio en plusieurs qualités compte une fois", Directory.merge(twins).map(\.name) == ["Groove (128k MP3)", "FIP (Paris)", "FIP (Lyon)"] && twins[0].short == "Groove")
        let sj = Data(#"{"channels":[{"id":"a1","title":"Un","listeners":"3"},{"id":"b","title":"SomaFM Live","listeners":"20"},{"id":"../x","title":"Non"}]}"#.utf8)
        check("liste SomaFM lue et triée", Directory.parseSoma(sj)?.map(\.name) == ["SomaFM Live", "SomaFM Un"])
        let spare = FileManager.default.temporaryDirectory.appendingPathComponent("bobine-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: spare) }
        let odd = Data("{\"channels\":[{\"id\":\"a\",\"title\":\"Un\",\"lastPlaying\":\"x\u{01}\ty\"}]}".utf8)
        check("titre SomaFM mal formé : la liste se lit quand même", Directory.latest(odd, spare: spare)?.map(\.name) == ["SomaFM Un"])
        check("liste SomaFM illisible ou absente : la dernière bonne sert", [Data("{cassé".utf8), nil].allSatisfy { Directory.latest($0, spare: spare)?.count == 1 } && Directory.latest(nil, spare: nil) == nil)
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

    /// Chaque genre sur le vrai annuaire, puis quelques stations écoutées pour de bon.
    static func network() -> Int32 {
        var bad = 0
        for (name, q) in Directory.genres where !q.isEmpty {
            var l: [Station]?, back = false
            Directory.genre(q, country: "") { r in DispatchQueue.main.async { l = r; back = true } }
            let end = Date().addingTimeInterval(60); while !back, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            print(l?.isEmpty == false ? "✓" : "✗", name, l?.count ?? 0); if l?.isEmpty != false { bad += 1 }
            guard ["SomaFM", "Dark ambient", "Industrial", "Gothic"].contains(name), let l else { continue }
            for s in l.prefix(8) {
                let t = Tape(); var ok = false, why = "trop long"
                guard let u = URL(string: s.url) else { continue }
                let st = RadioStream(u, tape: t, report: { x in if case .failed(let w) = x { DispatchQueue.main.async { why = w } } }, title: { _ in })
                let a = buf(512), b = buf(512), stop = Date().addingTimeInterval(12)
                while !ok, Date() < stop, why == "trop long" { t.pull(a, b, 512); ok = t.heard > 0.5; RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
                st.stop(); a.deallocate(); b.deallocate(); print("   ", ok ? "♪" : "— \(why)", s.short)
            }
        }
        return bad == 0 ? 0 : 1
    }
}
