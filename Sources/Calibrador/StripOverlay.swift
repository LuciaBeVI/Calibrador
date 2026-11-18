import AppKit
import QuartzCore

/// Velo de color solo sobre la franja defectuosa (bordes rectos, de arriba abajo).
/// tint > 0 → magenta (quita verde) · tint < 0 → verde (quita rosa). No recibe clics ni sale en capturas.
final class StripOverlay {
    static let shared = StripOverlay()
    var suspended = false
    /// Solo en las tonalidades oscuras: con el Mac en modo claro el velo se quita (en claro la franja no se nota).
    /// El mapa de la franja lo fuerza para poder calibrar.
    var forceShow = false
    private var window: NSWindow?
    private var lastKey = ""
    private let layerMG = CALayer(), layerWC = CALayer(), layerLum = CALayer()

    /// Posición de la franja (fracción del ancho): promedio de lo medido a distintos niveles.
    static func span() -> (Double, Double)? {
        let s = Store.shared.settings.strips
        guard !s.isEmpty else { return nil }
        func median(_ a: [Double]) -> Double { a.sorted()[a.count / 2] }     // la mediana no se desplaza si algún guardado quedó fuera de sitio
        return (median(s.map(\.x0)), median(s.map(\.x1)))
    }

    func refresh() {
        let st = Store.shared.settings
        guard st.stripOn, !suspended, forceShow || Store.shared.systemDark, !GammaEngine.shared.bypass, let (x0, x1) = StripOverlay.span(),
              x1 > x0, let screen = PatternWindow.builtinScreen() else {
            if window?.isVisible == true { window?.orderOut(nil) }
            return
        }
        if window == nil {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false; w.sharingType = .none
            w.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.wantsLayer = true
            for l in [layerMG, layerWC, layerLum] { v.layer?.addSublayer(l) }
            w.contentView = v
            window = w
        }
        guard let w = window else { return }
        let key = "\(Store.shared.systemDark),\(st.stripTint),\(st.stripWarm),\(st.stripLum),\(x0),\(x1),\(screen.frame)"
        if w.isVisible && key == lastKey { return }
        lastKey = key
        w.setFrame(screen.frame, display: true)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let W = screen.frame.width, H = screen.frame.height
        let rect = CGRect(x: W * x0, y: 0, width: W * (x1 - x0), height: H)
        func veil(_ l: CALayer, _ v: Double, _ pos: NSColor, _ neg: NSColor) {
            l.frame = rect
            let c = v >= 0 ? pos : neg
            l.backgroundColor = c.withAlphaComponent(CGFloat(min(abs(v), 1) * 0.10)).cgColor
        }
        veil(layerMG, st.stripTint, NSColor(deviceRed: 1, green: 0, blue: 1, alpha: 1), NSColor(deviceRed: 0, green: 1, blue: 0, alpha: 1))
        veil(layerWC, st.stripWarm, NSColor(deviceRed: 1, green: 1, blue: 0, alpha: 1), NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1))
        veil(layerLum, st.stripLum, NSColor(deviceWhite: 1, alpha: 1), NSColor(deviceWhite: 0, alpha: 1))
        CATransaction.commit()
        w.orderFrontRegardless()
    }
}
