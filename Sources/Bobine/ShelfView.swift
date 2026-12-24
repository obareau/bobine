import SwiftUI

/// L'étagère : une boîte par bande gardée.
struct ShelfView: View {
    @ObservedObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("BANDES").font(Theme.mono(14, .bold)).foregroundColor(Theme.ink)
                Text("\(store.reels.count) · \(ByteCountFormatter.string(fromByteCount: Int64(store.reels.reduce(0) { $0 + $1.bytes }), countStyle: .file))").font(Theme.mono(10)).foregroundColor(Theme.muted)
                Spacer()
                Button("DOSSIER") { store.reveal() }.buttonStyle(KeyCap()).help("Ouvre Musique/Bobine dans le Finder")
                Button("✕") { store.shelfOpen = false }.buttonStyle(KeyCap()).help("Refermer l'étagère (B)")
            }.frame(height: 28)
            if store.reels.isEmpty {
                VStack(spacing: 8) {
                    Text("L'étagère est vide.").font(Theme.mono(12, .bold)).foregroundColor(Theme.ink)
                    Text("Appuie sur REC pendant une radio : la bande gardée viendra se ranger ici.").font(Theme.mono(10)).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView { LazyVStack(spacing: 10) { ForEach(store.reels) { BoxView(store: store, reel: $0) } }.padding(.bottom, 6) }
            }
        }
        .padding(.top, 8).padding(.bottom, 12).padding(.trailing, 14).padding(.leading, 4)
    }
}

/// La boîte : une étiquette de papier avec sa petite bobine et son onde, et trois touches.
private struct BoxView: View {
    @ObservedObject var store: Store
    let reel: Reel
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR"); f.dateFormat = "d MMM yyyy · HH:mm"; return f }()
    var body: some View {
        let on = store.playing?.reel.url == reel.url, wave = store.waves[reel.url] ?? []
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Live(fps: on ? 15 : 0, paint: { r in BoxView.disc(r, on ? store.playing?.position ?? 0 : 0) }).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(reel.station).font(Theme.mono(12, .bold)).lineLimit(1)
                    Text(reel.song.isEmpty ? "sans titre" : reel.song).font(Theme.mono(10)).lineLimit(1).opacity(reel.song.isEmpty ? 0.5 : 0.85)
                    HStack { Text(BoxView.day.string(from: reel.date)); Spacer(); Text(minutes(reel.seconds)).fontWeight(.bold) }.font(Theme.mono(9)).opacity(0.7)
                }
            }.padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 5)
            Live(fps: on ? 10 : 0, paint: { r in
                Deck.wave(wave, r, until: on ? r.width * CGFloat((store.playing?.position ?? 0) / max(0.1, reel.seconds)) : -1, Ink.orange, Ink.black)
            }, mouse: { phase, p, s in
                guard phase == .down else { return }
                if !on { store.playReel(reel) }
                store.playing?.seek(reel.seconds * Double(max(0, min(1, p.x / s.width))))
            }).frame(height: 26).padding(.horizontal, 10).padding(.bottom, 7).help("Clique pour écouter à partir de là")
            HStack(spacing: 6) {
                Button(on ? "■ ARRÊTER" : "▶ ÉCOUTER") { store.playReel(reel) }.buttonStyle(KeyCap(lit: on, wide: 96))
                PopKey(title: "EXPORTER", help: "Copier la bande où tu veux") { [("WAV · copie exacte…", false, { store.export(reel, .wav) }), ("M4A · plus léger…", false, { store.export(reel, .m4a) })] }
                Spacer(minLength: 0)
                Button("EFFACER") { store.trash(reel) }.buttonStyle(KeyCap()).help("Met la bande à la corbeille du Mac : elle reste récupérable")
            }.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 7).background(Theme.plate)
        }
        .foregroundColor(Theme.bg).background(Theme.paper).clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on || store.fresh == reel.url ? Theme.accent : Theme.line, lineWidth: on || store.fresh == reel.url ? 2 : 1))
        .contextMenu {
            Button("Montrer dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([reel.url]) }
        }
        .onDrag { NSItemProvider(contentsOf: reel.url) ?? NSItemProvider() }
        .accessibilityElement(children: .contain).accessibilityLabel("\(reel.station), \(reel.song), \(minutes(reel.seconds))")
    }
    static func disc(_ r: CGRect, _ t: Double) {
        let c = CGPoint(x: r.midX, y: r.midY), R = r.width / 2 - 1
        Deck.disc(c, R, Ink.black); Deck.disc(c, R * 0.86, Ink.c(0x6A3412)); Deck.disc(c, R * 0.42, Ink.paper); Deck.disc(c, R * 0.14, Ink.orange)
        for k in 0..<3 { let a = t * 1.5 + Double(k) * 2.0944; Draw.line(Ink.paper, CGPoint(x: c.x + R * 0.3 * cos(a), y: c.y + R * 0.3 * sin(a)), CGPoint(x: c.x + R * 0.92 * cos(a), y: c.y + R * 0.92 * sin(a)), 5) }
    }
}
