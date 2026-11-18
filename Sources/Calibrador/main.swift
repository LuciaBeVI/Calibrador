import AppKit
import SwiftUI
import ServiceManagement
import Combine
import Carbon.HIToolbox

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run())
}
if let i = CommandLine.arguments.firstIndex(of: "--compare") {
    exit(CompareCLI.run(Array(CommandLine.arguments[(i + 1)...])))
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let shared = AppDelegate()

    private var statusItem: NSStatusItem!
    private var cancellables = Set<AnyCancellable>()
    private var appearanceObs: NSKeyValueObservation?
    private var windows: [String: NSWindow] = [:]
    private var pattern: PatternWindow?
    private var ticks = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "Calibrador")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Perfil claro/oscuro: se sigue la apariencia del sistema (también cuando cambia sola al atardecer).
        appearanceObs = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { app, _ in
            Store.shared.updateAppearance(app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        }
        Store.shared.brightness = Brightness.current()
        // Copia de seguridad inicial de lo ya calibrado, para poder volver a ello.
        if Store.shared.settings.stripSnapshots.isEmpty,
           Store.shared.settings.strips.contains(where: { $0.tint != 0 || $0.warm != 0 || $0.lum != 0 }) {
            Store.shared.saveStripSnapshot(auto: true)
        }
        // Una sola vez: se reinicia el velo de la franja (los valores de las primeras pruebas quedaron desajustados).
        if !UserDefaults.standard.bool(forKey: "calibrador.stripReset.v2") {
            Store.shared.resetStrip()
            UserDefaults.standard.set(true, forKey: "calibrador.stripReset.v2")
        }
        GammaEngine.shared.refresh()

        ActivityLog.add("Calibrador iniciado")
        let reapply: (String) -> (Notification) -> Void = { why in
            { _ in
                ActivityLog.add(why)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { GammaEngine.shared.refresh() }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main,
                                                          using: reapply("El Mac despertó; se reaplica la calibración"))
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main,
                                               using: reapply("Cambió la configuración de pantallas; se reaplica la calibración"))

        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }

        // Control + Opción + Comando + F: registrar parpadeo · K: abrir Calibrador · C: corrección sí/no
        let mods = controlKey | optionKey | cmdKey
        HotKey.register(id: 1, keyCode: kVK_ANSI_F, modifiers: mods) { FailureLog.shared.record("Parpadeo") }
        HotKey.register(id: 2, keyCode: kVK_ANSI_K, modifiers: mods) { AppDelegate.shared.showSettings() }
        HotKey.register(id: 3, keyCode: kVK_ANSI_C, modifiers: mods) { Store.shared.settings.enabled.toggle() }
        // G y N documentan los ciclos de la pantalla (verde / normal) con su hora.
        HotKey.register(id: 4, keyCode: kVK_ANSI_G, modifiers: mods) { FailureLog.shared.record("Se puso verde") }
        HotKey.register(id: 5, keyCode: kVK_ANSI_N, modifiers: mods) { FailureLog.shared.record("Volvió a normal") }

        // El icono muestra el estado: lleno = corrección activa, vacío = desactivada.
        Store.shared.$settings.map(\.enabled).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] on in
            self?.statusItem.button?.image = NSImage(systemSymbolName: on ? "circle.lefthalf.filled" : "circle",
                                                     accessibilityDescription: on ? "Calibrador: corrección activa" : "Calibrador: corrección desactivada")
        }.store(in: &cancellables)
        NotificationCenter.default.addObserver(forName: .failureRecorded, object: nil, queue: .main) { [weak self] _ in
            guard let b = self?.statusItem.button else { return }
            let normal = b.image
            b.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Falla registrada")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { b.image = normal }
        }
        // Inicio discreto: la ventana solo se muestra la primera vez. Después, la calibración se aplica
        // en silencio; los ajustes se abren con el icono, con Control+Opción+Comando+K o abriendo la app de nuevo.
        if !UserDefaults.standard.bool(forKey: "calibrador.didFirstRun") {
            UserDefaults.standard.set(true, forKey: "calibrador.didFirstRun")
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        ActivityLog.add("Calibrador cerrado; los colores vuelven a los originales hasta que se abra de nuevo", sync: true)
        GammaEngine.shared.restore()
    }

    // MARK: Modos y respaldo

    func askModeName() {
        let alert = NSAlert()
        alert.messageText = "Guardar la calibración actual"
        alert.informativeText = "Ponle un nombre para reconocerla después."
        let f = DateFormatter()
        f.dateFormat = "d MMM HH:mm"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = "Calibración \(f.string(from: Date()))"
        alert.accessoryView = field
        alert.addButton(withTitle: "Guardar")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            Store.shared.saveMode(named: String((name.isEmpty ? "Sin nombre" : name).prefix(60)))
        }
    }

    func confirmDelete(_ mode: Mode) {
        let alert = NSAlert()
        alert.messageText = "¿Borrar el modo «\(mode.name)»?"
        alert.informativeText = "No se puede deshacer."
        alert.addButton(withTitle: "Borrar")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { Store.shared.deleteMode(mode.id) }
    }

    func importBackup() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let url = p.url else { return }
        if !Store.shared.importBackup(url) {
            let a = NSAlert()
            a.messageText = "Ese archivo no es un respaldo válido de Calibrador"
            a.runModal()
        }
    }

    func revealBackup() {
        let url = Backup.icloudURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? Backup.localURL
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func tick() {
        ticks += 1
        let store = Store.shared
        if store.settings.adaptive, let b = Brightness.current() {
            if abs(b - (store.brightness ?? -1)) > 0.01 {
                store.brightness = b
                GammaEngine.shared.refresh()
            }
        } else if ticks % 10 == 0 {
            // macOS puede restablecer las tablas (True Tone, Night Shift). Cada 20 s se comprueba
            // y solo se reescribe si la tabla activa ya no coincide: sin cambios, no toca la pantalla.
            GammaEngine.shared.refresh(force: false)
        }
    }

    // MARK: Menú

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, on: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        let s = Store.shared.settings
        add("Registrar parpadeo  (⌃⌥⌘F)", #selector(logFlicker))
        add("Se puso verde: activar corrección y anotar  (⌃⌥⌘G)", #selector(logGreen))
        add("Volvió a normal: apagar corrección y anotar  (⌃⌥⌘N)", #selector(logNormal))
        add("Registrar cambio de color", #selector(logColor))
        add("Ver registro de fallas…", #selector(openFailures))
        menu.addItem(.separator())
        add("Abrir ajustes…", #selector(openSettings))
        add("Corrección activa", #selector(toggleEnabled), on: s.enabled)
        add("Corrección de la franja activa", #selector(toggleStrip), on: s.stripOn)
        menu.addItem(.separator())
        add("Patrón de prueba", #selector(openPattern))
        add("Analizar foto…", #selector(openAnalyzer))
        add("Comparar con otra pantalla…", #selector(openComparator))
        add("Mapear la franja defectuosa…", #selector(openStripMapper))
        add("Guardar calibración de la franja", #selector(saveStrip))
        if !s.stripSnapshots.isEmpty {
            let sub = NSMenu()
            for (i, n) in s.stripSnapshots.enumerated().reversed() {
                let it = NSMenuItem(title: n.name, action: #selector(restoreStrip(_:)), keyEquivalent: "")
                it.target = self; it.tag = i
                sub.addItem(it)
            }
            let parent = NSMenuItem(title: "Restaurar calibración de la franja", action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(parent)
        }
        add("Reiniciar velo de la franja", #selector(resetStripVeil))
        add("Diagnóstico de pantalla…", #selector(openHardware))
        menu.addItem(.separator())
        add("Abrir al iniciar sesión", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        add("Salir", #selector(quit))
    }

    @objc private func logFlicker() { FailureLog.shared.record("Parpadeo") }
    @objc private func logColor() { FailureLog.shared.record("Cambio de color") }
    @objc private func logGreen() { FailureLog.shared.record("Se puso verde") }
    @objc private func logNormal() { FailureLog.shared.record("Volvió a normal") }
    @objc private func openFailures() { showFailures() }
    @objc private func openSettings() { showSettings() }
    @objc private func toggleEnabled() { Store.shared.settings.enabled.toggle() }
    @objc private func saveStrip() { Store.shared.saveStripSnapshot() }
    @objc private func restoreStrip(_ sender: NSMenuItem) { Store.shared.restoreStripSnapshot(sender.tag) }
    @objc private func toggleStrip() { Store.shared.settings.stripOn.toggle(); StripOverlay.shared.refresh() }
    @objc private func openPattern() { showPattern() }
    @objc private func openAnalyzer() { showAnalyzer() }
    @objc private func openComparator() { showComparator() }
    @objc private func openStripMapper() { showStripMapper() }
    @objc private func openHardware() { showHardware() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() { setLogin(SMAppService.mainApp.status != .enabled) }

    /// Activa o desactiva el inicio automático al abrir sesión (se ve en Ajustes del Sistema > General > Ítems de inicio).
    func setLogin(_ on: Bool) {
        if (SMAppService.mainApp.status == .enabled) == on { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            ActivityLog.add(on ? "Inicio automático activado" : "Inicio automático desactivado")
        } catch {
            let a = NSAlert()
            a.messageText = "No se pudo cambiar el inicio automático"
            a.informativeText = "Copia Calibrador.app a la carpeta Aplicaciones y vuelve a intentarlo.\n\(error.localizedDescription)"
            a.runModal()
        }
    }

    // MARK: Ventanas

    private func show<V: View>(_ id: String, _ title: String, _ view: V) {
        if let w = windows[id] {
            w.makeKeyAndOrderFront(nil)
        } else {
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = title
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.center()
            windows[id] = w
            w.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func showSettings() { show("main", "Calibrador", MainView()) }
    func showAnalyzer() { show("analyzer", "Analizar foto de la pantalla", AnalyzerView()) }
    @objc func resetStripVeil() { Store.shared.resetStrip(); StripOverlay.shared.refresh() }
    func showStripMapper() {
        pattern?.close()
        let p = PatternWindow(startMode: 8)
        pattern = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }
    func showComparator() { show("comparator", "Comparar con otra pantalla", ComparatorView()) }
    func showFailures() { show("failures", "Registro de fallas", FailuresView()) }

    func showPattern() {
        pattern?.close()
        let p = PatternWindow()
        pattern = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    func showHardware() {
        if let w = windows["hw"] { w.close(); windows["hw"] = nil }
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 520))
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.string = "Leyendo información de la pantalla…"
        let sv = NSScrollView(frame: tv.frame)
        sv.documentView = tv
        sv.hasVerticalScroller = true
        let w = NSWindow(contentRect: sv.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.contentView = sv
        w.title = "Diagnóstico de pantalla"
        w.isReleasedWhenClosed = false
        w.center()
        windows["hw"] = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global().async {
            let text = HardwareReport.text()
            DispatchQueue.main.async { tv.string = text }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = AppDelegate.shared
app.run()
