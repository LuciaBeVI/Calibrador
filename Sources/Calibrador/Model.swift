import Foundation
import Combine

/// Curva de un canal: salida = (lift + (gain - lift) * x^gamma) * (1 + mid * 4x(1-x))
struct Channel: Codable, Equatable {
    var gain = 1.0   // nivel del blanco (1 = sin cambio)
    var gamma = 1.0  // forma general (<1 aclara, >1 oscurece)
    var lift = 0.0   // nivel del negro
    var mid = 0.0    // sube o baja solo la zona media, sin tocar negros ni blancos

    func apply(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        let base = lift + (gain - lift) * pow(x, gamma)
        return min(max(base * (1 + mid * 4 * x * (1 - x)), 0), 1)
    }

    static func mix(_ a: Channel, _ b: Channel, _ t: Double) -> Channel {
        Channel(gain: a.gain + (b.gain - a.gain) * t,
                gamma: a.gamma + (b.gamma - a.gamma) * t,
                lift: a.lift + (b.lift - a.lift) * t,
                mid: a.mid + (b.mid - a.mid) * t)
    }
}

struct Correction: Codable, Equatable {
    var r = Channel()
    var g = Channel()
    var b = Channel()

    subscript(i: Int) -> Channel {
        get { i == 0 ? r : (i == 1 ? g : b) }
        set { if i == 0 { r = newValue } else if i == 1 { g = newValue } else { b = newValue } }
    }

    static func mix(_ a: Correction, _ b: Correction, _ t: Double) -> Correction {
        Correction(r: .mix(a.r, b.r, t), g: .mix(a.g, b.g, t), b: .mix(a.b, b.b, t))
    }
}

/// Tinte suave por zonas para el caso en que el color cambia de un lado a otro de la pantalla.
/// Cada valor va de -1 (más verde) a +1 (más magenta); +1 equivale a un 12 % de opacidad.
struct Overlay: Codable, Equatable {
    var enabled = false
    var left = 0.0
    var right = 0.0
    var top = 0.0
    var bottom = 0.0
}

struct Settings: Codable, Equatable {
    var overlay = Overlay()
    var enabled = true
    var strength = 1.0
    var invert = false
    var adaptive = false
    var lowBrightness = 0.25
    var high = Correction()  // brillo alto (o único perfil)
    var low = Correction()   // brillo bajo
}

final class Store: ObservableObject {
    static let shared = Store()
    private let key = "calibrador.settings.v1"

    @Published var settings: Settings {
        didSet {
            save()
            GammaEngine.shared.refresh()
            scheduleBackup()
            // Se anotan los cambios grandes (no cada movimiento de un deslizador) para poder
            // distinguir un parpadeo de la pantalla de algo que hizo la usuaria o la app.
            if oldValue.enabled != settings.enabled {
                ActivityLog.add(settings.enabled ? "Corrección activada" : "Corrección desactivada")
            }
            if oldValue.invert != settings.invert {
                ActivityLog.add(settings.invert ? "Inversión de pantalla activada" : "Inversión de pantalla desactivada")
            }
            if oldValue.overlay.enabled != settings.overlay.enabled {
                ActivityLog.add(settings.overlay.enabled ? "Tinte por zonas activado" : "Tinte por zonas desactivado")
            }
        }
    }
    /// Modos de calibración con nombre; van al respaldo junto con los ajustes actuales.
    @Published var modes: [Mode] = [] { didSet { scheduleBackup() } }
    @Published var backupStatus = "Respaldo pendiente"
    @Published var editingLow = false
    @Published var brightness: Double?
    /// Copia previa para poder deshacer una corrección automática.
    @Published var previous: Settings?
    private var backupWork: DispatchWorkItem?

    private init() {
        let saved = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        let snap = Backup.load()
        // Si el Mac está recién restaurado (sin preferencias), se recupera del respaldo.
        settings = (saved ?? snap?.settings ?? Settings()).sanitized()
        modes = snap?.modes ?? []
        scheduleBackup()
    }

    /// Guarda el respaldo medio segundo después del último cambio, en el Mac y en iCloud Drive.
    func scheduleBackup() {
        backupWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let snap = Backup.Snapshot(savedAt: Date(), settings: self.settings, modes: self.modes)
            DispatchQueue.global(qos: .utility).async {
                let r = Backup.write(snap)
                DispatchQueue.main.async {
                    let f = DateFormatter()
                    f.timeStyle = .medium
                    f.dateStyle = .none
                    self.backupStatus = "Respaldo \(f.string(from: Date())) · Mac \(r.local ? "✓" : "✗") · iCloud \(r.icloud ? "✓" : "✗")"
                }
            }
        }
        backupWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveMode(named name: String) {
        modes.append(Mode(name: name, date: Date(), settings: settings))
    }

    func apply(_ mode: Mode) {
        previous = settings
        settings = mode.settings.sanitized()
    }

    func deleteMode(_ id: UUID) {
        modes.removeAll { $0.id == id }
    }

    /// Importa un respaldo desde un archivo; devuelve false si no es válido.
    func importBackup(_ url: URL) -> Bool {
        guard let snap = Backup.read(url) else { return false }
        previous = settings
        settings = snap.settings
        modes = snap.modes
        return true
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    var editsLow: Bool { editingLow && settings.adaptive }

    var current: Correction {
        get { editsLow ? settings.low : settings.high }
        set { if editsLow { settings.low = newValue } else { settings.high = newValue } }
    }

    /// Punto de partida según lo visto en las fotos: blanco verde menta, grises rosados
    /// y sombras café (falta azul en los negros).
    func applyStarter() {
        previous = settings
        var c = Correction()
        c.g.gain = 0.94      // menos verde en los blancos
        c.g.gamma = 0.97
        c.g.mid = 0.02       // algo más de verde en los grises (quita el rosa)
        c.b.gain = 0.97
        c.b.lift = 0.02      // más azul en las sombras (quita el café)
        c.r.lift = 0.0
        current = c
    }

    func reset() {
        previous = settings
        if editsLow { settings.low = Correction() } else { settings.high = Correction() }
    }

    func undo() {
        if let p = previous { settings = p; previous = nil }
    }
}
