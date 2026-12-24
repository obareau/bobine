import SwiftUI

func minutes(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

struct ContentView: View {
    @ObservedObject var store: Store
    static let size = CGSize(width: 880, height: 752), shelf: CGFloat = 356
    var body: some View {
        HStack(spacing: 0) { machine; if store.shelfOpen { ShelfView(store: store).frame(width: ContentView.shelf) } }
            .frame(height: ContentView.size.height).background(Theme.bg).preferredColorScheme(.dark).ignoresSafeArea()
    }
    private var machine: some View {
        VStack(spacing: 10) {
            top
            deck
            Live(fps: 8, paint: { store.lcd.draw($0, store) }).frame(height: 114)
                .clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.black, lineWidth: 3))
                .accessibilityElement().accessibilityLabel("Afficheur").accessibilityValue("\(store.lines.0), \(store.lines.1)")
            keys
            dial
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 12)
        .frame(width: ContentView.size.width, height: ContentView.size.height)
    }

    private var top: some View {
        HStack(spacing: 8) {
            Text("BOBINE").font(Theme.mono(18, .bold)).foregroundColor(Theme.ink).padding(.leading, 66)
            Spacer()
            PopKey(title: "♪ " + String((store.device?.name ?? "aucune sortie").prefix(22)), lit: store.device == nil, help: "La carte son qui joue Bobine") {
                [("Sortie du Mac\(Device.standard().map { " (\($0.name))" } ?? "")", store.wanted.isEmpty, { store.choose(output: "") })] + store.devices.map { d in (d.name, store.wanted == d.uid, { store.choose(output: d.uid) }) }
            }
        }.frame(height: 28)
    }

    private var deck: some View {
        ZStack(alignment: .top) {
            Live(fps: 18, paint: { Deck.draw($0, store) }, mouse: { _, p, s in
                guard p.y > s.height - 90 else { return }
                if let q = store.playing { let b = Deck.strip(s); q.seek(q.reel.seconds * Double(max(0, min(1, (p.x - b.minX) / b.width)))); return }
                guard store.recorder == nil else { return }
                store.back = Deck.seconds(p.x, s)
            })
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    ForEach(0..<2, id: \.self) { k in
                        Live(fps: 18, paint: { Draw.needle($0, k == 0 ? store.output.peakL : store.output.peakR, k == 0 ? "GAUCHE" : "DROITE") })
                            .frame(width: 124, height: 66).clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black, lineWidth: 2)).accessibilityLabel(k == 0 ? "Niveau gauche" : "Niveau droit")
                    }
                }
                HStack(spacing: 14) {
                    Knob(label: "volume", value: $store.volume, range: 0...1, normal: 0.8, text: { "\(Int(($0 * 100).rounded())) %" }, help: "Volume d'écoute. L'enregistrement n'en dépend pas.")
                    VStack(alignment: .leading, spacing: 6) {
                        Button("■ ARRÊTER LA RADIO") { store.hush() }.buttonStyle(KeyCap(wide: 150)).disabled(!store.on).help("Coupe le flux. La bande garde ses 2 minutes.")
                        Button(store.starred ? "★ FAVORI" : "☆ FAVORI") { store.star() }.buttonStyle(KeyCap(lit: store.starred, wide: 150)).disabled(store.station == nil).help("Garde cette station")
                    }
                }
            }.padding(.top, 22)
        }
        .frame(height: 324).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line, lineWidth: 1.5))
        .help("Le repère orange dit d'où partira l'enregistrement : glisse-le pour remonter moins loin.")
    }

    private var live: Bool { store.on || store.playing != nil }
    private var keys: some View {
        HStack(spacing: 10) {
            Button("◀◀") { store.move(-1) }.buttonStyle(BigKey(width: 70)).help("Station d'avant (←)")
            Button { store.big() } label: {
                VStack(spacing: 3) {
                    Text(!live ? "▶  ÉCOUTER" : store.muted ? "SON COUPÉ" : "COUPER LE SON").font(Theme.mono(24, .bold))
                    Text(!live ? "espace" : store.muted ? "la bande tourne · espace pour rendre le son" : "espace").font(Theme.mono(9)).opacity(0.7)
                }
            }.buttonStyle(BigKey(lit: live && store.muted, pale: true, width: 390)).help("Coupe le son tout de suite. La bande continue de tourner.")
            RecKey(store: store)
            Button("▶▶") { store.move(1) }.buttonStyle(BigKey(width: 70)).help("Station d'après (→)")
            Button("BANDES") { store.shelfOpen.toggle() }.buttonStyle(BigKey(lit: store.shelfOpen, width: 82)).help("L'étagère : tes enregistrements, à réécouter, exporter ou effacer (B)")
        }.frame(height: 72)
    }

    private var dial: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                PopKey(title: Directory.genres[store.shelf].0, lit: !store.starry && store.words.isEmpty, help: "Le genre") { Directory.genres.indices.map { k in (Directory.genres[k].0, k == store.shelf, { store.shelf = k; store.words = ""; store.find() }) } }
                PopKey(title: Directory.countries[store.land].0, help: "Le pays") { Directory.countries.indices.map { k in (Directory.countries[k].0, k == store.land, { store.land = k; store.find() }) } }
                    .disabled(!store.starry && store.words.isEmpty && Directory.genres[store.shelf].1 == "soma:")
                Button("★ FAVORIS") { store.showStars() }.buttonStyle(KeyCap(lit: store.starry))
                TextField("nom d'une radio", text: $store.words).textFieldStyle(.plain).font(Theme.mono(11)).padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.dim)).onSubmit { store.find(); NSApp.keyWindow?.makeFirstResponder(nil) }
                if store.pages > 1 { Button("\(store.page + 1)/\(store.pages) ▸") { store.turn(to: store.page + 1) }.buttonStyle(KeyCap()).help("La suite des stations") }
                Button("↻") { store.find() }.buttonStyle(KeyCap()).help("Chercher de nouveau")
            }
            Live(fps: 12, paint: { r in
                if !store.dragging { store.needle += (store.needleGoal - store.needle) * 0.22 }
                Draw.lamp(r, needle: store.needle, glow: store.onAir ? 0.45 + 0.55 * pow(Double(min(1, store.output.peakL)), 0.5) : 0.1)
            }, mouse: { phase, p, size in
                if phase == .down { store.pressed = p }
                let click = abs(p.x - store.pressed.x) < 4
                store.dragging = phase != .up && !click
                if !click { store.needle = min(1, max(0, p.x / size.width)) }
                if phase == .up, let i = Draw.pick(p, store.stations.count, size, click: click) { store.tune(i) }
            })
            .overlay { Live(fps: 0, paint: { r in Draw.glass(r, store.stations, current: store.current, note: store.dialNote, stars: Set(store.stars.map(\.id))) }).allowsHitTesting(false) }
            .clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(hex: 0x4A3F37), lineWidth: 1.5))
            .help("Clique une station ou glisse l'aiguille").accessibilityLabel("Cadran des stations")
        }
    }
}

/// Une grosse touche de magnéto.
struct BigKey: ButtonStyle {
    var lit = false, pale = false, width: CGFloat
    func makeBody(configuration c: Configuration) -> some View {
        let down = lit || c.isPressed
        return c.label.font(Theme.mono(16, .bold)).lineLimit(1).frame(width: width, height: 62)
            .foregroundColor(lit || pale ? Theme.bg : Theme.ink)
            .background(LinearGradient(colors: lit ? [Color(hex: 0xF97316), Color(hex: 0xE0620C)] : pale ? [Color(hex: 0xF4F0E8), Color(hex: 0xCFCABF)] : [Color(hex: 0x35312E), Color(hex: 0x24211F)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(down ? 0 : 0.25)).frame(height: 1.5) }
            .clipShape(RoundedRectangle(cornerRadius: 6)).offset(y: down ? 5 : 0)
            .background { RoundedRectangle(cornerRadius: 6).fill(lit ? Color(hex: 0x7A380B) : pale ? Color(hex: 0x7C776D) : Color(hex: 0x100F0E)).offset(y: 7) }
            .padding(.bottom, 8).contentShape(Rectangle())
    }
}

private struct RecKey: View {
    @ObservedObject var store: Store
    var body: some View {
        // Relu deux fois par seconde : le repère de la bande bouge sans réveiller toute la fenêtre.
        TimelineView(.periodic(from: Date(), by: 0.5)) { _ in
            Button { store.record() } label: {
                VStack(spacing: 3) {
                    if let r = store.recorder { Text("■ " + minutes(r.seconds)).font(Theme.mono(22, .bold)); Text("arrêter et garder").font(Theme.mono(9)) }
                    else { HStack(spacing: 8) { Circle().fill(Theme.accent).frame(width: 15, height: 15); Text("REC") }.font(Theme.mono(22, .bold)); Text("part de −\(minutes(min(store.back, store.tape.heard)))").font(Theme.mono(9)).foregroundColor(Theme.muted) }
                }
            }.buttonStyle(BigKey(lit: store.recorder != nil, width: 200))
        }.help("Enregistre en remontant jusqu'à 2 minutes en arrière (R). WAV 24 bits dans Musique/Bobine.")
    }
}
