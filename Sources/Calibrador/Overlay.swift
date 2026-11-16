import AppKit
import QuartzCore

/// Ventana transparente que no recibe clics y no sale en las capturas de pantalla.
/// Mezcla un velo muy suave de magenta (quita verde) o verde (quita rosa) con un degradado
/// horizontal y otro vertical, para compensar un tinte que cambia según la zona.
final class TintOverlay {
    static let shared = TintOverlay()

    /// Se suspende durante la rampa de grises para medir solo la curva global.
    var suspended = false

    private var window: NSWindow?
    private var lastKey = ""
    private let horizontal = CAGradientLayer()
    private let vertical = CAGradientLayer()

    private func color(_ t: Double) -> CGColor {
        let a = CGFloat(min(abs(t), 1) * 0.12)
        return t >= 0
            ? NSColor(deviceRed: 1, green: 0, blue: 1, alpha: a).cgColor
            : NSColor(deviceRed: 0, green: 1, blue: 0, alpha: a).cgColor
    }

    private func makeWindow(_ frame: NSRect) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.sharingType = .none
        w.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: frame.size))
        v.wantsLayer = true
        v.layer?.addSublayer(horizontal)
        v.layer?.addSublayer(vertical)
        w.contentView = v
        return w
    }

    func refresh() {
        let o = Store.shared.settings.overlay
        guard o.enabled, !suspended, !GammaEngine.shared.bypass,
              let screen = PatternWindow.builtinScreen() else {
            if window?.isVisible == true { window?.orderOut(nil) }
            return
        }
        if window == nil { window = makeWindow(screen.frame) }
        guard let w = window else { return }
        // Sin cambios no se toca la ventana, para no provocar parpadeos.
        let key = "\(o.left),\(o.right),\(o.top),\(o.bottom),\(screen.frame)"
        if w.isVisible && key == lastKey { return }
        lastKey = key
        w.setFrame(screen.frame, display: true)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let size = screen.frame.size
        horizontal.frame = CGRect(origin: .zero, size: size)
        vertical.frame = CGRect(origin: .zero, size: size)
        horizontal.colors = [color(o.left), color(o.right)]
        horizontal.startPoint = CGPoint(x: 0, y: 0.5)
        horizontal.endPoint = CGPoint(x: 1, y: 0.5)
        vertical.colors = [color(o.top), color(o.bottom)]
        vertical.startPoint = CGPoint(x: 0.5, y: 1)   // en capas de AppKit y=1 es arriba
        vertical.endPoint = CGPoint(x: 0.5, y: 0)
        CATransaction.commit()

        w.orderFrontRegardless()
    }
}
