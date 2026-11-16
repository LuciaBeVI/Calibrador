import AppKit

/// Patrón de prueba a pantalla completa en la pantalla integrada.
/// 1 rampa de grises · 2 blanco · 3 negro · 4 rojo · 5 verde · 6 azul · 7 gris 50 % · C corrección sí/no · Esc salir
final class PatternWindow: NSWindow {
    var mode = 1 {
        didSet {
            contentView?.needsDisplay = true
            TintOverlay.shared.suspended = (mode == 1)   // la rampa mide solo la curva global
            TintOverlay.shared.refresh()
        }
    }

    static func builtinScreen() -> NSScreen? {
        NSScreen.screens.first { s in
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        } ?? NSScreen.main
    }

    init() {
        let screen = PatternWindow.builtinScreen() ?? NSScreen.screens[0]
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .screenSaver
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .black
        contentView = PatternView()
        setFrame(screen.frame, display: true)
        GammaEngine.shared.calibrating = true
        GammaEngine.shared.bypass = false
        TintOverlay.shared.suspended = true
        GammaEngine.shared.refresh()
        NSCursor.hide()
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close(); return }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "1", "2", "3", "4", "5", "6", "7":
            mode = Int(event.charactersIgnoringModifiers!)!
        case "c":
            GammaEngine.shared.bypass.toggle()
            GammaEngine.shared.refresh()
        default: break
        }
    }

    override func close() {
        GammaEngine.shared.calibrating = false
        GammaEngine.shared.bypass = false
        TintOverlay.shared.suspended = false
        GammaEngine.shared.refresh()
        NSCursor.unhide()
        super.close()
    }
}

final class PatternView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }

    private func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: NSRect) {
        NSColor(deviceRed: r, green: g, blue: b, alpha: 1).setFill()
        rect.fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let mode = (window as? PatternWindow)?.mode ?? 1
        switch mode {
        case 2: fill(1, 1, 1, bounds)
        case 3: fill(0, 0, 0, bounds)
        case 4: fill(1, 0, 0, bounds)
        case 5: fill(0, 1, 0, bounds)
        case 6: fill(0, 0, 1, bounds)
        case 7: fill(0.5, 0.5, 0.5, bounds)
        default: drawRamp()
        }
    }

    /// 10 franjas verticales de 10 % a 100 %. La foto se mide solo en el 40 % central
    /// de la altura; las etiquetas quedan fuera de esa zona.
    private func drawRamp() {
        let n = Analysis.stripeCount
        let w = bounds.width / CGFloat(n)
        for i in 0..<n {
            let l = CGFloat(i + 1) / CGFloat(n)
            let r = NSRect(x: CGFloat(i) * w, y: 0, width: w + 1, height: bounds.height)
            fill(l, l, l, r)
            let label = "\((i + 1) * 10)" as NSString
            let tone: CGFloat = l > 0.5 ? 0 : 1
            label.draw(at: NSPoint(x: r.minX + 8, y: 14), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor(deviceWhite: tone, alpha: 1)])
        }
        let hint = "Esc salir · 1-7 patrones · C corrección sí/no" as NSString
        hint.draw(at: NSPoint(x: 12, y: bounds.height - 28), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor(deviceWhite: 0.5, alpha: 1)])
    }
}
