import AVFoundation
import AppKit

/// Un enregistrement gardé : tout se lit dans le nom du fichier et le fichier lui-même.
struct Reel: Identifiable, Equatable {
    let url: URL, station: String, song: String, date: Date, seconds: Double, bytes: Int
    var id: URL { url }

    private static func format() -> DateFormatter { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH'h'mm'm'ss"; return f }
    /// « 2026-12-24 20h04m36 Station - Morceau » ; un fichier renommé garde simplement son nom.
    static func parse(_ stem: String) -> (Date?, String, String) {
        guard stem.count > 20, let d = format().date(from: String(stem.prefix(19))) else { return (nil, stem, "") }
        let rest = String(stem.dropFirst(20))
        guard let r = rest.range(of: " - ") else { return (d, rest, "") }
        return (d, String(rest[..<r.lowerBound]), String(rest[r.upperBound...]))
    }
    static func all(in dir: URL, except: URL?) -> [Reel] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        return files.compactMap { u in
            guard u.pathExtension.lowercased() == "wav", u.lastPathComponent != except?.lastPathComponent, let f = try? AVAudioFile(forReading: u), f.length > 0 else { return nil }
            let v = try? u.resourceValues(forKeys: Set(keys)), p = parse(u.deletingPathExtension().lastPathComponent)
            return Reel(url: u, station: p.1, song: p.2, date: p.0 ?? v?.contentModificationDate ?? .distantPast, seconds: Double(f.length) / f.processingFormat.sampleRate, bytes: v?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }

    static let bins = 370
    /// L'onde en petit. Un long fichier est survolé, pas lu en entier.
    static func wave(_ u: URL) -> [Float] {
        guard let f = try? AVAudioFile(forReading: u), f.length > 0 else { return [] }
        let step = max(1, Int(f.length) / bins), look = min(step, 6000)
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(look)) else { return [] }
        return (0..<bins).map { k in
            f.framePosition = min(f.length - 1, AVAudioFramePosition(k * step))
            guard (try? f.read(into: b, frameCount: AVAudioFrameCount(look))) != nil, let c = b.floatChannelData else { return 0 }
            var m: Float = 0; for i in 0..<Int(b.frameLength) { m = max(m, abs(c[0][i])) }
            return m
        }
    }

    enum Kind: String { case wav, m4a }
    /// Copie le fichier, ou le convertit en AAC. Rien n'apparaît sous le nom choisi avant d'être complet.
    static func export(_ from: URL, to: URL, _ kind: Kind) throws {
        let fm = FileManager.default, tmp = to.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(kind.rawValue)")
        defer { try? fm.removeItem(at: tmp) }
        if kind == .wav { try fm.copyItem(at: from, to: tmp) } else {
            let f = try AVAudioFile(forReading: from), fmt = f.processingFormat
            let out = try AVAudioFile(forWriting: tmp, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: fmt.sampleRate, AVNumberOfChannelsKey: fmt.channelCount, AVEncoderBitRateKey: 128_000 * Int(fmt.channelCount)])
            let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 65536)!
            while f.framePosition < f.length { try f.read(into: b); if b.frameLength == 0 { break }; try out.write(from: b) }
        }
        if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: to) }
    }
}

/// Une bande gardée, remise sur le magnéto.
final class Player {
    let reel: Reel
    private let file: AVAudioFile, buffer: AVAudioPCMBuffer, conv: AVAudioConverter?, out: AVAudioPCMBuffer
    private var at = 0, have = 0, done = false, base = 0
    private let lock = NSLock()
    var ended: () -> Void = {}

    init(_ r: Reel) throws {
        reel = r; file = try AVAudioFile(forReading: r.url)
        let f = file.processingFormat, dst = AVAudioFormat(standardFormatWithSampleRate: SR, channels: 2)!
        buffer = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 16384)!; out = AVAudioPCMBuffer(pcmFormat: dst, frameCapacity: 16384)!
        conv = f == dst ? nil : AVAudioConverter(from: f, to: dst)
    }
    private var ratio: Double { SR / file.processingFormat.sampleRate }
    /// Secondes déjà jouées.
    var position: Double { lock.lock(); defer { lock.unlock() }; return Double(base + at) / SR }
    func seek(_ s: Double) {
        lock.lock(); defer { lock.unlock() }
        let p = max(0, min(file.length - 1, AVAudioFramePosition(s * file.processingFormat.sampleRate)))
        file.framePosition = p; base = Int(Double(p) * ratio); at = 0; have = 0; conv?.reset()
    }
    private func fill() -> Bool {
        base += have; at = 0; have = 0
        if let conv {
            var err: NSError?
            _ = conv.convert(to: out, error: &err) { [file, buffer] _, st in
                guard file.framePosition < file.length, (try? file.read(into: buffer, frameCount: 8192)) != nil, buffer.frameLength > 0 else { st.pointee = .endOfStream; return nil }
                st.pointee = .haveData; return buffer
            }
        } else {
            out.frameLength = 0
            if file.framePosition < file.length { try? file.read(into: out) }
        }
        have = Int(out.frameLength); return have > 0
    }
    func read(_ a: Buf, _ b: Buf, _ n: Int) {
        lock.lock(); defer { lock.unlock() }
        var i = 0
        while i < n {
            if at >= have, done || !fill() {
                for k in i..<n { a[k] = 0; b[k] = 0 }
                if !done { done = true; DispatchQueue.main.async { self.ended() } }
                return
            }
            let m = min(n - i, have - at), c = out.floatChannelData!
            for k in 0..<m { a[i + k] = c[0][at + k]; b[i + k] = c[1][at + k] }
            i += m; at += m
        }
    }
}
