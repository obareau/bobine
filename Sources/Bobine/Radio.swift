import AVFoundation

/// Écoute un flux MP3 ou AAC et le décode vers la bande.
final class RadioStream: NSObject, URLSessionDataDelegate {
    enum State: Equatable { case tuning, playing, ended, failed(String) }
    private let tape: Tape, report: (State) -> Void, title: (String) -> Void
    private let queue = OperationQueue()
    private var session: URLSession!, task: URLSessionDataTask?
    private var parser: AudioFileStreamID?, conv: AVAudioConverter?, src: AVAudioFormat?
    private let dst = AVAudioFormat(standardFormatWithSampleRate: SR, channels: 2)!
    private var packets: [(Data, AudioStreamPacketDescription)] = [], waiting: [Data] = [], waitingBytes = 0
    private var metaEvery = 0, toMeta = 0, metaLeft = 0, meta = Data(), inMeta = false
    private var stopped = false, finished = false, paused = false, told = false, got = 0
    private var pump: DispatchSourceTimer?

    init(_ url: URL, tape: Tape, report: @escaping (State) -> Void, title: @escaping (String) -> Void) {
        self.tape = tape; self.report = report; self.title = title
        super.init()
        let q = DispatchQueue(label: "bobine.radio")
        queue.underlyingQueue = q; queue.maxConcurrentOperationCount = 1
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20; c.timeoutIntervalForResource = 7 * 86400; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: c, delegate: self, delegateQueue: queue)
        var r = URLRequest(url: url); r.setValue("1", forHTTPHeaderField: "Icy-MetaData"); r.setValue("radio-client/1.0", forHTTPHeaderField: "User-Agent")
        task = session.dataTask(with: r)
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.2, repeating: 0.1); t.setEventHandler { [weak self] in self?.flow() }; t.resume(); pump = t
        task?.resume()
    }
    /// À appeler avant d'oublier le flux : la session tient son délégué.
    func stop() { queue.addOperation { self.close() } }
    private func close() {
        guard !stopped else { return }
        stopped = true; pump?.cancel(); pump = nil; task?.cancel(); session.invalidateAndCancel()
        if let p = parser { AudioFileStreamClose(p); parser = nil }
        packets = []; waiting = []
    }
    private func fail(_ s: String) { guard !stopped else { return }; report(.failed(s)); close() }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler done: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !stopped else { done(.cancel); return }
        let h = r as? HTTPURLResponse, type = (r.mimeType ?? "").lowercased()
        if let c = h?.statusCode, !(200..<300).contains(c) { done(.cancel); fail("la station répond \(c)"); return }
        if type.contains("mpegurl") || type.contains("scpls") || type.contains("html") || type.contains("ogg") { done(.cancel); fail("format non lisible (\(type))"); return }
        metaEvery = Int(h?.value(forHTTPHeaderField: "icy-metaint") ?? "") ?? 0; toMeta = metaEvery
        let hint = type.contains("aac") ? kAudioFileAAC_ADTSType : type.contains("mp4") || type.contains("m4a") ? kAudioFileM4AType : kAudioFileMP3Type
        let me = Unmanaged.passUnretained(self).toOpaque()
        let e = AudioFileStreamOpen(me, { me, id, prop, _ in
            Unmanaged<RadioStream>.fromOpaque(me).takeUnretainedValue().property(id, prop)
        }, { me, bytes, count, data, desc in
            Unmanaged<RadioStream>.fromOpaque(me).takeUnretainedValue().collect(Int(bytes), Int(count), data, desc)
        }, hint, &parser)
        if e != noErr { done(.cancel); fail("flux illisible"); return }
        done(.allow)
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
        guard !stopped else { return }
        got += d.count; waiting.append(d); waitingBytes += d.count
        if waitingBytes > 2_000_000, !paused { paused = true; task?.suspend() }
        flow()
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        guard !stopped else { return }
        if let e, got == 0 { fail("station injoignable (\((e as NSError).code))") } else { finished = true }
    }

    /// Décode tant que la bande n'a pas trop d'avance ; un fichier entier n'est donc pas avalé d'un coup.
    private func flow() {
        while !stopped, tape.ahead < 20, !waiting.isEmpty {
            let whole = waiting.removeFirst(), cut = min(16384, whole.count)
            let d = whole.prefix(cut)
            if cut < whole.count { waiting.insert(Data(whole.dropFirst(cut)), at: 0) }
            waitingBytes -= cut; split(Data(d)); decode()
        }
        guard !stopped else { return }
        if paused, waitingBytes < 500_000 { paused = false; task?.resume() }
        if !told, tape.isRunning { told = true; report(.playing) }
        if finished, waiting.isEmpty, tape.ahead < 0.1 || !told { if told { report(.ended); close() } else if tape.ahead < 1.2 { fail("aucun son reçu") } }
        if !told, got > 1_500_000, src == nil { fail("format non reconnu") }
    }

    /// Sépare le son des titres glissés dans le flux.
    private func split(_ d: Data) {
        guard metaEvery > 0 else { feed(d); return }
        var i = d.startIndex
        while i < d.endIndex {
            if inMeta {
                if metaLeft < 0 { metaLeft = Int(d[i]) * 16; i += 1; meta = Data() }
                else { let n = min(metaLeft, d.endIndex - i); meta.append(d[i..<(i + n)]); metaLeft -= n; i += n }
                if metaLeft == 0 { inMeta = false; toMeta = metaEvery; announce() }
            } else {
                let n = min(toMeta, d.endIndex - i); feed(d.subdata(in: i..<(i + n))); toMeta -= n; i += n
                if toMeta == 0 { inMeta = true; metaLeft = -1 }
            }
        }
    }
    private func announce() {
        guard !meta.isEmpty, let s = String(data: meta, encoding: .utf8) ?? String(data: meta, encoding: .isoLatin1),
              let a = s.range(of: "StreamTitle='"), let b = s.range(of: "';", range: a.upperBound..<s.endIndex) else { return }
        title(String(s[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private func feed(_ d: Data) {
        guard let p = parser, !d.isEmpty else { return }
        d.withUnsafeBytes { b in _ = AudioFileStreamParseBytes(p, UInt32(d.count), b.baseAddress, []) }
    }

    private func property(_ id: AudioFileStreamID, _ prop: AudioFileStreamPropertyID) {
        guard prop == kAudioFileStreamProperty_ReadyToProducePackets else { return }
        var f = AudioStreamBasicDescription(), n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileStreamGetProperty(id, kAudioFileStreamProperty_DataFormat, &n, &f) == noErr else { return }
        // L'AAC+ annonce une couche simple et une couche riche : la riche est la première de la liste.
        var size: UInt32 = 0, w = DarwinBoolean(false)
        if AudioFileStreamGetPropertyInfo(id, kAudioFileStreamProperty_FormatList, &size, &w) == noErr, size > 0 {
            var list = [AudioFormatListItem](repeating: AudioFormatListItem(), count: Int(size) / MemoryLayout<AudioFormatListItem>.stride)
            if AudioFileStreamGetProperty(id, kAudioFileStreamProperty_FormatList, &size, &list) == noErr, let best = list.first(where: { $0.mASBD.mSampleRate > 0 }) { f = best.mASBD }
        }
        guard let s = AVAudioFormat(streamDescription: &f) else { return }
        src = s; conv = AVAudioConverter(from: s, to: dst)
        if conv == nil { fail("format non décodable"); return }
        var c: UInt32 = 0
        if AudioFileStreamGetPropertyInfo(id, kAudioFileStreamProperty_MagicCookieData, &c, &w) == noErr, c > 0 {
            var cookie = [UInt8](repeating: 0, count: Int(c))
            if AudioFileStreamGetProperty(id, kAudioFileStreamProperty_MagicCookieData, &c, &cookie) == noErr { conv?.magicCookie = Data(cookie) }
        }
    }

    private func collect(_ bytes: Int, _ count: Int, _ data: UnsafeRawPointer, _ desc: UnsafeMutablePointer<AudioStreamPacketDescription>?) {
        if let desc {
            for i in 0..<count { packets.append((Data(bytes: data + Int(desc[i].mStartOffset), count: Int(desc[i].mDataByteSize)), desc[i])) }
        } else if count > 0 {
            let s = bytes / count
            for i in 0..<count { packets.append((Data(bytes: data + i * s, count: s), AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(s)))) }
        }
    }

    private func decode() {
        guard let conv, let src, !packets.isEmpty else { return }
        let batch = packets; packets = []
        let biggest = batch.map(\.0.count).max() ?? 1
        let c = AVAudioCompressedBuffer(format: src, packetCapacity: AVAudioPacketCount(batch.count), maximumPacketSize: biggest)
        var at = 0
        for (i, p) in batch.enumerated() {
            p.0.withUnsafeBytes { c.data.advanced(by: at).copyMemory(from: $0.baseAddress!, byteCount: p.0.count) }
            c.packetDescriptions?[i] = AudioStreamPacketDescription(mStartOffset: Int64(at), mVariableFramesInPacket: p.1.mVariableFramesInPacket, mDataByteSize: UInt32(p.0.count))
            at += p.0.count
        }
        c.byteLength = UInt32(at); c.packetCount = AVAudioPacketCount(batch.count)
        var given = false
        while true {
            guard let out = AVAudioPCMBuffer(pcmFormat: dst, frameCapacity: 8192) else { return }
            var err: NSError?
            let s = conv.convert(to: out, error: &err) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true; status.pointee = .haveData; return c
            }
            if out.frameLength > 0, let ch = out.floatChannelData { tape.write(ch[0], ch[1], Int(out.frameLength)) }
            if s == .error { conv.reset(); return }
            if s != .haveData || out.frameLength == 0 { return }
        }
    }
}
