import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class Store: ObservableObject {
    static let shared = Store()
    let tape = Tape(), lcd = LCD()
    private(set) var output: Output!
    private let support: URL, music: URL, prefs = UserDefaults.standard
    private var stream: RadioStream?, ticket = 0, search = 0, retries = 0, clock: Timer?, awake: NSObjectProtocol?

    @Published private(set) var stations: [Station] = []
    @Published private(set) var current: Int?
    @Published private(set) var station: Station? { didSet { save(station, "station.json") } }
    @Published private(set) var stars: [Station] = [] { didSet { save(stars, "favoris.json") } }
    @Published private(set) var on = false            // la radio est demandée
    @Published private(set) var onAir = false         // elle donne du son
    @Published private(set) var recorder: Recorder?
    @Published private(set) var reels: [Reel] = []
    @Published private(set) var playing: Player?
    @Published private(set) var fresh: URL?           // la bande qu'on vient de garder
    @Published var shelfOpen = false { didSet { prefs.set(shelfOpen, forKey: "etagere"); if shelfOpen { refresh() } } }
    @Published private(set) var waves: [URL: [Float]] = [:]
    private var wasMuted = false, listing = 0
    @Published private(set) var dialNote = "recherche…"
    @Published private(set) var starry = false
    @Published var muted = false { didSet { output.muted = muted } }
    @Published var volume = 0.8 { didSet { output.volume = Float(volume); prefs.set(volume, forKey: "volume") } }
    @Published var shelf = 0 { didSet { prefs.set(Directory.genres[shelf].0, forKey: "genreNom") } }
    @Published var land = 0 { didSet { prefs.set(land, forKey: "pays") } }
    @Published var words = ""
    /// De combien l'enregistrement remonte ; réglé par le repère de la bande.
    var back = Tape.memory { didSet { prefs.set(back, forKey: "recul") } }
    private(set) var air = "", song = "", message = ""
    var needle = 0.5, needleGoal = 0.5, dragging = false, pressed = CGPoint.zero

    private init() {
        let fm = FileManager.default, demo = ProcessInfo.processInfo.environment["BOBINE_SUPPORT"].map { URL(fileURLWithPath: $0) }
        support = demo ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Bobine")
        music = demo?.appendingPathComponent("Musique") ?? fm.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Bobine")
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        output = Output(tape)
        stars = load("favoris.json") ?? []; station = load("station.json")
        if prefs.object(forKey: "volume") != nil { volume = min(1, max(0, prefs.double(forKey: "volume"))) }
        if prefs.object(forKey: "recul") != nil { back = min(Tape.memory, max(5, prefs.double(forKey: "recul"))) }
        let kept = prefs.string(forKey: "genreNom") ?? "Ambient"; shelf = Directory.genres.firstIndex { $0.0 == kept } ?? 0; land = min(max(0, prefs.integer(forKey: "pays")), Directory.countries.count - 1)
        output.volume = Float(volume)
        output.start(silent: ProcessInfo.processInfo.environment["BOBINE_MUTE"] != nil)
        plug(); Device.watch { [weak self] in self?.plug() }
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.watchRecording() }; RunLoop.main.add(t, forMode: .common); clock = t
        shelfOpen = prefs.bool(forKey: "etagere"); refresh()
        Directory.spare = support.appendingPathComponent("somafm.json")
        find()
    }
    private func load<T: Decodable>(_ n: String) -> T? { (try? Data(contentsOf: support.appendingPathComponent(n))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func save<T: Encodable>(_ v: T, _ n: String) { try? JSONEncoder().encode(v).write(to: support.appendingPathComponent(n), options: .atomic) }

    /// Un mot passe sur l'afficheur, à la place du morceau.
    func say(_ s: String) { message = s; DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in if self?.message == s { self?.message = "" } } }

    /// Les deux lignes de l'afficheur.
    var lines: (String, String) {
        if let p = playing { return (p.reel.station, message.isEmpty ? (p.reel.song.isEmpty ? "lecture" : p.reel.song) : message) }
        guard let s = station else { return ("BOBINE", message.isEmpty ? "choisis une station sur le cadran" : message) }
        if !message.isEmpty { return (s.short, message) }
        if !on { return (s.short, "à l'arrêt") }
        if !onAir { return (s.short, air) }
        return (s.short, song.isEmpty ? (s.place.isEmpty ? "à l'antenne" : s.place) : song)
    }

    // MARK: sortie

    @Published private(set) var devices: [Device] = []
    @Published private(set) var device: Device?
    @Published private(set) var wanted = UserDefaults.standard.string(forKey: "sortie") ?? ""
    func choose(output uid: String) { wanted = uid; prefs.set(uid, forKey: "sortie"); plug() }
    private func plug() {
        devices = Device.all()
        guard let d = devices.first(where: { $0.uid == wanted }) ?? Device.standard() ?? devices.first else { device = nil; say("aucune sortie audio"); return }
        if d == device, output.running { return }
        do { try output.use(d); device = d } catch { device = nil; say("la sortie \(d.name) ne démarre pas") }
    }

    // MARK: radio

    func find() {
        search += 1; let k = search, w = words.trimmingCharacters(in: .whitespaces)
        starry = false; stations = []; current = nil; dialNote = "recherche des stations…"
        let country = Directory.countries[land].1, take: ([Station]?) -> Void = { [weak self] l in DispatchQueue.main.async {
            guard let self, k == self.search else { return }
            self.dialNote = l == nil ? "annuaire injoignable · vérifie la connexion" : "aucune station pour ce choix"
            self.show(l ?? [])
        } }
        if w.isEmpty, !Directory.genres[shelf].1.isEmpty { Directory.genre(Directory.genres[shelf].1, country: country, done: take) } else { Directory.radios(tag: "", country: country, text: w, done: take) }
    }
    private var pool: [Station] = []
    @Published private(set) var page = 0
    var pages: Int { max(1, (pool.count + Directory.page - 1) / Directory.page) }
    /// Une longue liste se range en pages de 24 ; on ouvre celle de la station écoutée.
    private func show(_ l: [Station]) { pool = l; turn(to: (l.firstIndex { $0.id == station?.id } ?? 0) / Directory.page) }
    func turn(to p: Int) {
        page = (p + pages) % pages; stations = Array(pool.dropFirst(page * Directory.page).prefix(Directory.page))
        current = stations.firstIndex { $0.id == station?.id }; if let c = current { needleGoal = Draw.spot(c, stations.count) }
    }
    func showStars() { search += 1; starry = true; dialNote = "aucun favori · ☆ garde la station écoutée"; show(stars) }
    var starred: Bool { stars.contains { $0.id == station?.id } }
    func star() { guard let s = station else { return }; if starred { stars.removeAll { $0.id == s.id } } else { stars.insert(s, at: 0) }; if starry { showStars() } }

    func tune(_ i: Int) {
        guard stations.indices.contains(i) else { return }
        stopReel(); current = i; needleGoal = Draw.spot(i, stations.count); station = stations[i]; song = ""; retries = 0; play()
    }
    func play() {
        guard let s = station, let u = URL(string: s.url) else { if !stations.isEmpty { tune(0) }; return }
        ticket += 1; let k = ticket
        stream?.stop(); tape.retune(); on = true; onAir = false; air = "accord…"
        stream = RadioStream(u, tape: tape, report: { [weak self] st in DispatchQueue.main.async {
            guard let self, k == self.ticket else { return }
            switch st {
            case .tuning: break
            case .playing: self.onAir = true; self.retries = 0
            case .ended: self.again("la station a coupé")
            case .failed(let why): self.again(why)
            }
        } }, title: { [weak self] t in DispatchQueue.main.async { if let self, k == self.ticket { self.song = t } } })
    }
    /// Une radio qui lâche est rappelée quelques fois, de plus en plus tard.
    private func again(_ why: String) {
        onAir = false; air = why; retries += 1; let k = ticket
        guard retries <= 5 else { hush(); say(why); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(retries) * 2) { [weak self] in if let self, k == self.ticket { self.play() } }
    }
    /// Arrête la radio ; la bande garde ses 2 minutes.
    func hush() {
        ticket += 1; stream?.stop(); stream = nil; tape.retune(); on = false; onAir = false; song = ""
        if recorder != nil { record() }
    }
    func move(_ d: Int) {
        guard !stations.isEmpty else { return }
        let i = (current ?? (d > 0 ? -1 : stations.count)) + d
        if stations.indices.contains(i) { tune(i) } else { turn(to: page + d); tune(d > 0 ? 0 : stations.count - 1) }
    }
    /// La grosse touche : lance la radio, puis coupe et rend le son.
    func big() { if on || playing != nil { muted.toggle() } else { muted = false; retries = 0; play() } }

    // MARK: enregistrer

    static func fileName(_ station: String, _ song: String, _ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH'h'mm'm'ss"
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let name = [station, song].filter { !$0.isEmpty }.map { String($0.components(separatedBy: bad).joined(separator: "-").prefix(60)).trimmingCharacters(in: .whitespaces) }.joined(separator: " - ")
        return "\(f.string(from: d)) \(name).wav"
    }
    func record() {
        if let r = recorder {
            let s = Int(r.seconds), ok = r.stop(); recorder = nil; fresh = r.url; refresh()
            if ok, !quitting { shelfOpen = true }
            if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
            say(ok ? String(format: "gardé %d:%02d sur l'étagère", s / 60, s % 60) : "l'enregistrement n'est pas complet : disque plein ?")
            return
        }
        guard tape.heard > 0.5 else { say("rien sur la bande : lance une station"); return }
        do {
            recorder = try Recorder(tape, back: back, to: music.appendingPathComponent(Store.fileName(station?.short ?? "radio", song, Date())))
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Enregistrement")
            message = ""
            if !on { record() }                       // radio arrêtée : on garde seulement la mémoire
        } catch { say("impossible d'enregistrer : \(error.localizedDescription)") }
    }
    /// Un WAV ne dépasse pas 4 Go : au bout de 3 heures, on ferme le fichier et on continue dans un autre.
    private func watchRecording() {
        guard let r = recorder, r.seconds > 3 * 3600 else { return }
        let keep = back; record(); back = 5; record(); back = keep
    }

    // MARK: étagère

    func refresh() {
        listing += 1; let k = listing, dir = music, busy = recorder?.url, known = Set(waves.keys)
        DispatchQueue.global(qos: .userInitiated).async {
            let l = Reel.all(in: dir, except: busy)
            DispatchQueue.main.async { if k == self.listing { self.reels = l } }
            for r in l where !known.contains(r.url) { let w = Reel.wave(r.url); DispatchQueue.main.async { self.waves[r.url] = w } }
        }
    }
    func playReel(_ r: Reel) {
        if playing?.reel.url == r.url { stopReel(); return }
        do {
            let p = try Player(r); p.ended = { [weak self, weak p] in if let self, let p, self.playing === p { self.stopReel() } }
            if playing == nil { wasMuted = muted }
            muted = false; playing = p; output.player = p; message = ""
        } catch { say("cette bande ne se lit pas"); refresh() }
    }
    /// Rend la main à la radio, dans l'état où elle était.
    func stopReel() { guard playing != nil else { return }; playing = nil; output.player = nil; if on { muted = wasMuted || muted } else { muted = false } }
    func trash(_ r: Reel) {
        if playing?.reel.url == r.url { stopReel() }
        do { try FileManager.default.trashItem(at: r.url, resultingItemURL: nil); reels.removeAll { $0.url == r.url }; waves[r.url] = nil; say("mis à la corbeille") } catch { say("impossible d'effacer : \(error.localizedDescription)"); refresh() }
    }
    func export(_ r: Reel, _ kind: Reel.Kind) {
        let p = NSSavePanel(); p.title = "Exporter la bande"; p.prompt = "Exporter"; p.message = kind == .wav ? "WAV 24 bits, copie exacte" : "M4A, environ dix fois plus léger"
        p.allowedContentTypes = [kind == .wav ? .wav : .mpeg4Audio]; p.canCreateDirectories = true
        p.nameFieldStringValue = r.url.deletingPathExtension().lastPathComponent + "." + kind.rawValue
        p.directoryURL = prefs.string(forKey: "dossierExport").map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        guard p.runModal() == .OK, let u = p.url else { return }
        guard u.standardizedFileURL != r.url.standardizedFileURL else { say("choisis un autre endroit que l'étagère"); return }
        prefs.set(u.deletingLastPathComponent().path, forKey: "dossierExport"); say("export en cours")
        DispatchQueue.global(qos: .userInitiated).async {
            let e = Result { try Reel.export(r.url, to: u, kind) }
            DispatchQueue.main.async {
                switch e { case .success: self.say("exporté : \(u.lastPathComponent)"); self.refresh(); case .failure(let x): self.say("export impossible : \(x.localizedDescription)") }
            }
        }
    }
    func reveal() {
        try? FileManager.default.createDirectory(at: music, withIntermediateDirectories: true); NSWorkspace.shared.open(music)
    }
    private var quitting = false
    func quit() { quitting = true; if recorder != nil { record() }; stream?.stop(); output.stop() }

    /// Vrai si la touche a servi.
    func key(_ e: NSEvent) -> Bool {
        if e.modifierFlags.intersection([.command, .control, .option]) != [] || NSApp.keyWindow?.firstResponder is NSText { return false }
        switch e.keyCode {
        case 49: if !e.isARepeat { big() }
        case 15: if !e.isARepeat { record() }
        case 11: shelfOpen.toggle()
        case 53: guard playing != nil else { return false }; stopReel()
        case 123: move(-1)
        case 124: move(1)
        default: return false
        }
        return true
    }
}
