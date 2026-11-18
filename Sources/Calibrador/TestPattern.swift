import AppKit

/// Patrón de prueba a pantalla completa en la pantalla integrada.
/// 1 rampa de grises · 2 blanco · 3 negro · 4 rojo · 5 verde · 6 azul · 7 gris 50 % · C corrección sí/no · Esc salir
final class PatternWindow: NSWindow {
    var mode = 1 {
        didSet {
            contentView?.needsDisplay = true
            TintOverlay.shared.suspended = (mode == 1 || mode == 8)
            StripOverlay.shared.forceShow = (mode == 8)
            StripOverlay.shared.suspended = (mode == 1)   // la rampa mide solo la curva global
            TintOverlay.shared.refresh()
            StripOverlay.shared.refresh()
        }
    }

    // --- Mapa de la franja (modo 8): gris liso con dos marcadores verticales que se mueven con las flechas ---
    static let mapLevels: [Double] = [0.05, 0.10, 0.15, 0.20, 0.25, 0.30, 0.35, 0.40, 0.45, 0.50, 0.55, 0.60, 0.65, 0.70, 0.75, 0.80, 0.90]
    var mapLevel = 0.25
    var mapX0 = 0.0, mapX1 = 0.0       // posición de los marcadores en puntos
    var mapActive = 0                  // 0 = borde izquierdo, 1 = borde derecho
    var mapSaved = ""
    var mapLines = true, mapText = true

    var mapWidthCm: Double {
        guard let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return 28.6 }
        return Double(CGDisplayScreenSize(id).width) / 10
    }

    private func mapMove(_ d: Double) {
        let w = Double(contentView?.bounds.width ?? 1280)
        if mapActive == 0 { mapX0 = min(max(mapX0 + d, 0), w) } else { mapX1 = min(max(mapX1 + d, 0), w) }
        mapSaved = ""
        contentView?.needsDisplay = true
    }

    private func mapSave() {
        let w = Double(contentView?.bounds.width ?? 1280)
        let e = StripEntry(level: mapLevel, x0: min(mapX0, mapX1) / w, x1: max(mapX0, mapX1) / w, tint: Store.shared.settings.stripTint, warm: Store.shared.settings.stripWarm, lum: Store.shared.settings.stripLum)
        var s = Store.shared.settings.strips
        s.removeAll { abs($0.level - mapLevel) < 0.001 }
        s.append(e)
        Store.shared.settings.strips = s.sorted { $0.level < $1.level }
        ActivityLog.add(String(format: "Franja guardada al %.0f %%: de %.1f %% a %.1f %% del ancho, velo magenta %+.0f, amarillo %+.0f, luz %+.0f", mapLevel * 100, e.x0 * 100, e.x1 * 100, e.tint * 100, e.warm * 100, e.lum * 100))
        mapSaved = "Guardado ✓"
        contentView?.needsDisplay = true
    }

    /// Flechas: mover el marcador activo (Mayús = 10 pt, Opción = medio punto) · ↑↓ nivel de gris · Tab cambia de borde · Intro guarda.
    private func handleMap(_ e: NSEvent) -> Bool {
        let step: Double = e.modifierFlags.contains(.shift) ? 10 : (e.modifierFlags.contains(.option) ? 0.5 : 1)
        switch e.keyCode {
        case 123: mapMove(-step)
        case 124: mapMove(step)
        case 126, 125:
            let i = PatternWindow.mapLevels.firstIndex { abs($0 - mapLevel) < 0.001 } ?? 3
            mapLevel = PatternWindow.mapLevels[min(max(i + (e.keyCode == 126 ? 1 : -1), 0), PatternWindow.mapLevels.count - 1)]
            mapSaved = ""
            let saved = Store.shared.settings.strips.first(where: { abs($0.level - mapLevel) < 0.001 })   // velo guardado para ese nivel (0 si aún no hay)
            Store.shared.settings.stripTint = saved?.tint ?? 0
            Store.shared.settings.stripWarm = saved?.warm ?? 0
            Store.shared.settings.stripLum = saved?.lum ?? 0
            StripOverlay.shared.refresh()
            contentView?.needsDisplay = true
        case 48, 49: mapActive = 1 - mapActive; contentView?.needsDisplay = true   // Tab o Espacio
        case 15: mapActive = 0; contentView?.needsDisplay = true                    // R = rojo (izquierdo)
        case 0: mapActive = 1; contentView?.needsDisplay = true                 // A = azul (derecho)
        case 36, 76: mapSave()
        case 4: mapLines.toggle(); contentView?.needsDisplay = true      // H: ocultar/mostrar las líneas
        case 17: mapText.toggle(); contentView?.needsDisplay = true      // T: ocultar/mostrar el texto
        // Velo de la franja con letras: M/V magenta↔verde · Y/B amarillo↔azul · L/O aclarar↔oscurecer (también + y −)
        case 46, 9, 24, 69, 27, 78, 16, 11, 37, 31:
            let st = e.modifierFlags.contains(.option) ? 0.05 : 0.01   // normal = 1 %, con Opción = 5 %
            let plus: Set<UInt16> = [46, 24, 69, 16, 37]
            let d = plus.contains(e.keyCode) ? st : -st
            func nudge(_ v: Double) -> Double { (min(max(v + d, -1), 1) * 100).rounded() / 100 }
            switch e.keyCode {
            case 46, 9, 24, 69, 27, 78: Store.shared.settings.stripTint = nudge(Store.shared.settings.stripTint)
            case 16, 11: Store.shared.settings.stripWarm = nudge(Store.shared.settings.stripWarm)
            default: Store.shared.settings.stripLum = nudge(Store.shared.settings.stripLum)
            }
            Store.shared.settings.stripOn = true
            StripOverlay.shared.refresh(); mapSave()   // cada cambio queda guardado para este nivel
        default: return false
        }
        return true
    }

    static func builtinScreen() -> NSScreen? {
        NSScreen.screens.first { s in
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        } ?? NSScreen.main
    }

    init(startMode: Int = 1) {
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
        if startMode != 1 {
            let w = Double(screen.frame.width)
            let sp = StripOverlay.span() ?? (0.45, 0.55)     // los marcadores arrancan sobre la franja ya medida
            mapX0 = w * sp.0; mapX1 = w * sp.1
            mode = startMode
        }
        // Dentro del init los observadores de `mode` no se disparan: se fijan a mano.
        TintOverlay.shared.suspended = (startMode == 1 || startMode == 8)
        StripOverlay.shared.suspended = (startMode == 1)
        StripOverlay.shared.forceShow = (startMode == 8)
        StripOverlay.shared.refresh()
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close(); return }
        if mode == 8 && handleMap(event) { return }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "1", "2", "3", "4", "5", "6", "7", "8":
            mode = Int(event.charactersIgnoringModifiers!)!
        case "c":
            GammaEngine.shared.bypass.toggle()
            GammaEngine.shared.refresh()
        default: break
        }
    }

    override func close() {
        StripOverlay.shared.forceShow = false
        StripOverlay.shared.refresh()
        GammaEngine.shared.calibrating = false
        GammaEngine.shared.bypass = false
        TintOverlay.shared.suspended = false
        StripOverlay.shared.suspended = false
        GammaEngine.shared.refresh()
        StripOverlay.shared.refresh()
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
        case 8: drawMap()
        default: drawRamp()
        }
    }

    private func drawMap() {
        guard let w = window as? PatternWindow else { return }
        let l = CGFloat(w.mapLevel)
        fill(l, l, l, bounds)
        let marks: [Double] = w.mapLines ? [w.mapX0, w.mapX1] : []
        for (i, x) in marks.enumerated() {
            let active = i == w.mapActive
            (i == 0 ? NSColor(deviceRed: 1, green: 0.15, blue: 0.15, alpha: 1) : NSColor(deviceRed: 0.1, green: 0.9, blue: 1, alpha: 1)).setStroke()
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x, y: 0)); p.line(to: NSPoint(x: x, y: bounds.height))
            p.lineWidth = active ? 1.5 : 0.75
            p.stroke()
        }
        let W = Double(bounds.width), cm = w.mapWidthCm
        let a = min(w.mapX0, w.mapX1) / W, b = max(w.mapX0, w.mapX1) / W
        let saved = Store.shared.settings.strips.map { String(format: "%.0f %%: %.1f–%.1f %% velo %+.0f", $0.level * 100, $0.x0 * 100, $0.x1 * 100, $0.tint * 100) }.joined(separator: "   ")
        let lines = [
            String(format: "MAPA DE LA FRANJA · gris %.0f %% (código %.0f)  ·  rojo = borde izquierdo %.1f %% (%.1f cm)  ·  azul = borde derecho %.1f %% (%.1f cm)  ·  ancho %.1f cm  %@",
                   w.mapLevel * 100, w.mapLevel * 255, a * 100, a * cm, b * 100, b * cm, (b - a) * cm, w.mapSaved),
            String(format: "VELO %@ · magenta(+)/verde(−) %+.0f · amarillo(+)/azul(−) %+.0f · luz %+.0f   (E: activar/desactivar)", Store.shared.settings.stripOn ? "ACTIVO" : "apagado", Store.shared.settings.stripTint * 100, Store.shared.settings.stripWarm * 100, Store.shared.settings.stripLum * 100),
            "← → mover el marcador activo (Mayús: rápido, Opción: fino) · R: línea roja · A: línea azul · Espacio: alternar · ↑ ↓ nivel de gris · Intro: guardar · H: quitar/poner líneas · T: quitar/poner texto · M/V magenta/verde · Y/B amarillo/azul · L/O aclarar/oscurecer (Opción = 5 %) · Todo se guarda solo · 1-7: otros patrones · C: corrección sí/no · Esc: salir",
            saved.isEmpty ? "" : "Guardado: " + saved]
        let shown: [String] = w.mapText ? lines : []
        for (i, t) in shown.enumerated() {
            (t as NSString).draw(at: NSPoint(x: 12, y: 12 + CGFloat(3 - i) * 16), withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor(deviceWhite: l > 0.5 ? 0.15 : 0.75, alpha: 1)])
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
