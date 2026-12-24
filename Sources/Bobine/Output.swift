import AVFoundation

/// Anneau stéréo entre le fil qui calcule et la carte son.
final class Ring {
    private let cap = 32768, l = buf(32768), r = buf(32768)
    private var w = 0, rd = 0
    private let lock: os_unfair_lock_t = { let p = os_unfair_lock_t.allocate(capacity: 1); p.initialize(to: os_unfair_lock()); return p }()
    deinit { l.deallocate(); r.deallocate(); lock.deallocate() }
    var filled: Int { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return w - rd }
    func write(_ a: Buf, _ b: Buf, _ n: Int) {
        os_unfair_lock_lock(lock); let at = w; os_unfair_lock_unlock(lock)
        for i in 0..<n { l[(at + i) & (cap - 1)] = a[i]; r[(at + i) & (cap - 1)] = b[i] }
        os_unfair_lock_lock(lock); w = at + n; os_unfair_lock_unlock(lock)
    }
    func read(_ a: Buf, _ b: Buf, _ n: Int) -> Bool {
        os_unfair_lock_lock(lock); let at = rd, m = min(n, w - rd); os_unfair_lock_unlock(lock)
        for i in 0..<m { a[i] = l[(at + i) & (cap - 1)]; b[i] = r[(at + i) & (cap - 1)] }
        if m < n { for i in m..<n { a[i] = 0; b[i] = 0 } }
        os_unfair_lock_lock(lock); rd = at + m; os_unfair_lock_unlock(lock)
        return m == n
    }
}

/// Lit la bande un peu en avance (≈ 130 ms) sur son propre fil, puis applique volume et coupure.
/// La bande et les aiguilles ignorent la coupure : rien ne se perd pendant le silence.
final class Output {
    static let block = 512
    private let tape: Tape
    var volume: Float = 0.8, muted = false
    private(set) var peakL: Float = 0, peakR: Float = 0
    private var gain: Float = 0, active: Player?, wanted: Player?
    private let swap = NSLock()
    /// Ce qu'on écoute : une bande gardée, ou la radio si rien. La radio, elle, continue toujours vers la mémoire.
    var player: Player? { get { swap.lock(); defer { swap.unlock() }; return wanted } set { swap.lock(); wanted = newValue; swap.unlock() } }
    private let ring = Ring(), av = AVAudioEngine()
    private var node: AVAudioSourceNode?, alive = true
    private(set) var misses = 0, pulled = 0
    private(set) var device: Device?

    init(_ t: Tape) { tape = t }

    var running: Bool { av.isRunning }

    func start(silent: Bool) {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: SR, channels: 2)!
        let node = AVAudioSourceNode(format: fmt) { [ring, weak self] _, _, n, abl in
            let b = UnsafeMutableAudioBufferListPointer(abl)
            self?.pulled += Int(n)
            guard b.count > 1, let l = b[0].mData, let r = b[1].mData else { return noErr }
            if !ring.read(l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), Int(n)) { self?.misses += 1 }
            return noErr
        }
        self.node = node
        av.attach(node); av.connect(node, to: av.mainMixerNode, format: fmt)
        av.mainMixerNode.outputVolume = silent ? 0 : 1
        let t = Thread { [weak self] in
            let l = buf(Output.block), r = buf(Output.block)
            while let s = self, s.alive {
                if s.ring.filled < 6144 { s.step(l, r) } else { usleep(3000) }
            }
            l.deallocate(); r.deallocate()
        }
        t.qualityOfService = .userInteractive; t.stackSize = 1 << 21; t.name = "bobine.moteur"; t.start()
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: av, queue: .main) { [weak self] _ in
            guard let self, self.alive, let d = self.device else { return }
            try? self.use(d)
        }
    }

    /// Branche la machine sur une carte son.
    func use(_ d: Device) throws {
        av.stop()
        var id = d.id
        guard let unit = av.outputNode.audioUnit else { throw NSError(domain: "Bobine", code: 3, userInfo: [NSLocalizedDescriptionKey: "aucune sortie"]) }
        let e = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard e == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(e)) }
        // Toujours en stéréo, sur les deux premières voies : une interface à 18 sorties ne brouille rien.
        let rate = av.outputNode.outputFormat(forBus: 0).sampleRate
        av.connect(av.mainMixerNode, to: av.outputNode, format: AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : SR, channels: 2))
        av.prepare(); try av.start()
        device = d
    }

    /// Un bloc, comme il part vers la carte son.
    func step(_ l: Buf, _ r: Buf) {
        let n = Output.block; tape.pull(l, r, n)
        // Un changement de source passe par un court silence : pas de claquement.
        let next = player, change = next !== active
        if change, gain < 0.001 { active = next }
        active?.read(l, r, n)
        var a: Float = 0, b: Float = 0
        let goal = muted || next !== active ? 0 : volume * volume
        for i in 0..<n {
            a = max(a, abs(l[i])); b = max(b, abs(r[i]))
            gain += (goal - gain) * 0.002; l[i] *= gain; r[i] *= gain
        }
        peakL = max(a, peakL * 0.955); peakR = max(b, peakR * 0.955)
        ring.write(l, r, n)
    }
    func stop() { alive = false; av.stop() }
}
