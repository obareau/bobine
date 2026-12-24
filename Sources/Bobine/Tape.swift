import AVFoundation

let SR = 48000.0
typealias Buf = UnsafeMutablePointer<Float>
func buf(_ n: Int) -> Buf { let p = Buf.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }

/// La bande : une boucle qui garde toujours les 2 dernières minutes entendues, et un peu d'avance.
final class Tape {
    static let memory = 120.0, step = 1024
    private let cap = 1 << 23, l = buf(1 << 23), r = buf(1 << 23)          // ≈ 175 s
    private var w = 0, rd = 0, running = false, fade = 0, lastL: Float = 0, lastR: Float = 0
    private var peaks = [Float](repeating: 0, count: 8192), cuts: [Int] = []
    private let lock = NSLock()
    deinit { l.deallocate(); r.deallocate() }

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    var ahead: Double { locked { Double(w - rd) / SR } }
    var isRunning: Bool { locked { running } }
    /// Position de lecture, en échantillons depuis le lancement.
    var position: Int { locked { rd } }
    var heard: Double { locked { min(Tape.memory, Double(rd) / SR) } }

    /// Nouvelle station : ce qui n'a pas été entendu est jeté, le reste demeure sur la bande.
    func retune() { locked { w = rd; running = false; if cuts.last != rd, rd > 0 { cuts.append(rd) }; cuts.removeAll { rd - $0 > Int(Tape.memory * SR) } } }

    func write(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ n: Int) {
        locked {
            guard w - rd + n < cap - Int((Tape.memory + 5) * SR) else { return }
            for i in 0..<n { l[(w + i) & (cap - 1)] = a[i]; r[(w + i) & (cap - 1)] = b[i] }
            w += n
        }
    }

    /// Lit la suite. Sans son prêt, la dernière valeur s'éteint en douceur : pas de claquement.
    func pull(_ a: Buf, _ b: Buf, _ n: Int) {
        locked {
            let have = w - rd
            if !running, have > Int(1.2 * SR) { running = true; fade = 0 }
            if !running || have < n {
                running = false
                for i in 0..<n { lastL *= 0.99; lastR *= 0.99; a[i] = lastL; b[i] = lastR }
                return
            }
            for i in 0..<n {
                let k = (rd + i) & (cap - 1)
                if fade < 480 { let g = Float(fade) / 480; l[k] *= g; r[k] *= g; fade += 1 }
                a[i] = l[k]; b[i] = r[k]
                let s = ((rd + i) / Tape.step) & 8191
                if (rd + i) % Tape.step == 0 { peaks[s] = 0 }
                peaks[s] = max(peaks[s], abs(a[i]), abs(b[i]))
            }
            lastL = a[n - 1]; lastR = b[n - 1]; rd += n
        }
    }

    /// Recopie ce qui a été entendu à partir d'une position, par petits bouts pour ne pas retenir le son.
    func copy(from: Int, upTo end: Int, _ a: Buf, _ b: Buf, max n: Int) -> Int {
        locked {
            let m = min(n, min(end, rd) - from)
            guard m > 0 else { return 0 }
            for i in 0..<m { a[i] = l[(from + i) & (cap - 1)]; b[i] = r[(from + i) & (cap - 1)] }
            return m
        }
    }

    /// Les crêtes, la plus récente en dernier, et les changements de station en secondes avant maintenant.
    func trace() -> (peaks: [Float], cuts: [Double], turned: Double) {
        locked {
            let n = Int(Tape.memory * SR) / Tape.step, e = rd / Tape.step
            return ((0..<n).map { let k = e - n + $0; return k < 0 ? 0 : peaks[k & 8191] }, cuts.map { Double(rd - $0) / SR }.filter { $0 < Tape.memory }, Double(rd) / SR)
        }
    }
}

final class WavFile {
    private let file: AVAudioFile
    private(set) var failed = false
    init(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SR, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    func write(_ l: Buf, _ r: Buf, _ n: Int) {
        guard let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { failed = true; return }
        b.frameLength = AVAudioFrameCount(n)
        b.floatChannelData![0].update(from: l, count: n); b.floatChannelData![1].update(from: r, count: n)
        do { try file.write(from: b) } catch { failed = true }
    }
}

/// L'enregistreur part d'un point déjà passé de la bande, puis suit la lecture sans trou.
final class Recorder {
    let url: URL, start: Int
    private let tape: Tape, queue = DispatchQueue(label: "bobine.disque")
    private var file: WavFile?, at: Int, timer: DispatchSourceTimer?
    private let a = buf(12000), b = buf(12000)

    init(_ tape: Tape, back: Double, to url: URL) throws {
        let now = tape.position
        self.tape = tape; self.url = url
        start = max(0, now - Int(min(back, Tape.memory) * SR)); at = start
        file = try WavFile(url)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 0.2); t.setEventHandler { [weak self] in self?.drain(.max) }; t.resume(); timer = t
    }
    deinit { a.deallocate(); b.deallocate() }
    var seconds: Double { Double(tape.position - start) / SR }
    private func drain(_ end: Int) {
        while let f = file, !f.failed { let n = tape.copy(from: at, upTo: end, a, b, max: 12000); if n == 0 { return }; f.write(a, b, n); at += n }
    }
    /// Rend vrai si tout est bien sur le disque.
    func stop() -> Bool {
        let end = tape.position
        return queue.sync { timer?.cancel(); drain(end); let ok = file.map { !$0.failed } ?? false; file = nil; return ok && at > start }
    }
}
