import AppKit
import SwiftUI

/// Charte Robōtariis : #0A0A0A, #F2F2F2, un seul accent #F97316, Menlo partout.
enum Theme {
    static let bg = Color(hex: 0x0A0A0A), ink = Color(hex: 0xF2F2F2), accent = Color(hex: 0xF97316), line = Color(hex: 0x2E2E2E), dim = Color(hex: 0x484848)
    static let muted = Color(hex: 0xF2F2F2).opacity(0.55), paper = Color(hex: 0xE8E4DC), plate = Color(hex: 0x161412), cap = Color(hex: 0x2A2725)
    static func mono(_ s: CGFloat = 11, _ w: Font.Weight = .regular) -> Font { .custom("Menlo", size: s).weight(w) }
    static func spaced(_ s: String) -> String { s.uppercased().map(String.init).joined(separator: " ") }
}
extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1) }
}
enum Ink {
    static func c(_ h: UInt32, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    static let black = c(0x0A0A0A), paper = c(0xE8E4DC), orange = c(0xF97316), dark = c(0x161412)
    static func text(_ s: String, _ size: CGFloat, _ color: NSColor, bold: Bool = false) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont(name: bold ? "Menlo-Bold" : "Menlo", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular), .foregroundColor: color])
    }
}

/// Un dessin vivant : redessiné `fps` fois par seconde tant que la fenêtre se voit, sans réveiller SwiftUI.
struct Live: NSViewRepresentable {
    enum Phase { case down, drag, up }
    var fps = 25.0
    let paint: (CGRect) -> Void
    var mouse: ((Phase, CGPoint, CGSize) -> Void)? = nil
    func makeNSView(context: Context) -> Board { Board() }
    func updateNSView(_ v: Board, context: Context) { v.paint = paint; v.mouse = mouse; v.fps = fps; v.needsDisplay = true }
    static func dismantleNSView(_ v: Board, coordinator: ()) { v.fps = 0 }

    final class Board: NSView {
        var paint: ((CGRect) -> Void)?, mouse: ((Phase, CGPoint, CGSize) -> Void)?
        private var timer: Timer?
        var fps = 0.0 { didSet {
            guard fps != oldValue else { return }
            timer?.invalidate(); timer = nil
            if fps > 0 {
                let t = Timer(timeInterval: 1 / fps, repeats: true) { [weak self] _ in
                    guard let self, let w = self.window, w.occlusionState.contains(.visible) else { return }
                    self.needsDisplay = true
                }
                RunLoop.main.add(t, forMode: .common); timer = t
            }
        } }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { mouse == nil ? nil : super.hitTest(p) }
        override func draw(_ r: NSRect) { paint?(bounds) }
        private func send(_ p: Phase, _ e: NSEvent) { mouse?(p, convert(e.locationInWindow, from: nil), bounds.size); needsDisplay = true }
        override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(nil); send(.down, e) }
        override func mouseDragged(with e: NSEvent) { send(.drag, e) }
        override func mouseUp(with e: NSEvent) { send(.up, e) }
    }
}
