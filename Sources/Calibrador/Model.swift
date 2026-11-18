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
    var adaptive = false
    var lowBrightness = 0.25
    var high = Correction()  // brillo alto (o único perfil)
    var low = Correction()   // brillo bajo
    var autoAppearance = false   // cambiar de perfil con el modo claro/oscuro de macOS
    var dark = Correction()      // perfil que se usa cuando el Mac está en modo oscuro
    var stripOn = false             // velo de color solo sobre la franja
    var stripWarm = 0.0             // -1…1: positivo = amarillo (quita azul), negativo = azul (quita amarillo)
    var stripLum = 0.0              // -1…1: positivo = aclara, negativo = oscurece
    var stripTint = 0.0             // -1…1: positivo = magenta (quita verde), negativo = verde
    var stripSnapshots: [StripSnapshot] = []   // copias guardadas de la calibración de la franja
    var strips: [StripEntry] = []   // posición de la franja defectuosa medida a distintos niveles de gris
}

/// Copia con nombre de toda la calibración de la franja (para poder volver a ella).
struct StripSnapshot: Codable, Equatable {
    var name: String
    var date: Date
    var on: Bool
    var tint: Double
    var warm: Double
    var lum: Double
    var strips: [StripEntry]
}

/// Franja vertical defectuosa a un nivel de gris: bordes izquierdo y derecho como fracción del ancho de la pantalla (0…1).
struct StripEntry: Codable, Equatable {
    var level: Double
    var x0: Double
    var x1: Double
    var tint = 0.0          // velo magenta (+) / verde (−) que mejor la iguala a este nivel
    var warm = 0.0          // amarillo (+) / azul (−)
    var lum = 0.0           // aclarar (+) / oscurecer (−)

    init(level: Double, x0: Double, x1: Double, tint: Double = 0, warm: Double = 0, lum: Double = 0) { self.level = level; self.x0 = x0; self.x1 = x1; self.tint = tint; self.warm = warm; self.lum = lum }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        level = try c.decode(Double.self, forKey: .level); x0 = try c.decode(Double.self, forKey: .x0); x1 = try c.decode(Double.self, forKey: .x1)
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        warm = try c.decodeIfPresent(Double.self, forKey: .warm) ?? 0
        lum = try c.decodeIfPresent(Double.self, forKey: .lum) ?? 0
    }
}

extension Settings {
    /// Los respaldos y preferencias guardados con versiones anteriores no tienen los campos nuevos: se rellenan con su valor por defecto.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        overlay = try c.decodeIfPresent(Overlay.self, forKey: .overlay) ?? overlay
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? strength
        adaptive = try c.decodeIfPresent(Bool.self, forKey: .adaptive) ?? adaptive
        lowBrightness = try c.decodeIfPresent(Double.self, forKey: .lowBrightness) ?? lowBrightness
        high = try c.decodeIfPresent(Correction.self, forKey: .high) ?? high
        low = try c.decodeIfPresent(Correction.self, forKey: .low) ?? low
        autoAppearance = try c.decodeIfPresent(Bool.self, forKey: .autoAppearance) ?? autoAppearance
        dark = try c.decodeIfPresent(Correction.self, forKey: .dark) ?? high
        strips = try c.decodeIfPresent([StripEntry].self, forKey: .strips) ?? []
        stripOn = try c.decodeIfPresent(Bool.self, forKey: .stripOn) ?? false
        stripSnapshots = try c.decodeIfPresent([StripSnapshot].self, forKey: .stripSnapshots) ?? []
        stripTint = try c.decodeIfPresent(Double.self, forKey: .stripTint) ?? 0
        stripWarm = try c.decodeIfPresent(Double.self, forKey: .stripWarm) ?? 0
        stripLum = try c.decodeIfPresent(Double.self, forKey: .stripLum) ?? 0
    }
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
            if oldValue.overlay.enabled != settings.overlay.enabled {
                ActivityLog.add(settings.overlay.enabled ? "Tinte por zonas activado" : "Tinte por zonas desactivado")
            }
        }
    }
    /// Modos de calibración con nombre; van al respaldo junto con los ajustes actuales.
    @Published var modes: [Mode] = [] { didSet { scheduleBackup() } }
    @Published var backupStatus = "Respaldo pendiente"
    @Published var editingLow = false
    @Published var editingDark = false
    /// ¿El Mac está ahora en modo oscuro? Lo actualiza AppDelegate al cambiar la apariencia del sistema.
    @Published var systemDark = false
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

    /// Apaga el velo de la franja y lo deja en cero, con la franja en su posición medida (66,9 %–83,5 % del ancho).
    func resetStrip() {
        var s = settings
        s.stripOn = false; s.stripTint = 0; s.stripWarm = 0; s.stripLum = 0
        s.strips = PatternWindow.mapLevels.map { StripEntry(level: $0, x0: 0.669, x1: 0.835) }
        settings = s
        ActivityLog.add("Velo de la franja reiniciado (apagado y en cero)")
    }

    /// Guarda una copia de la calibración de la franja (velos por nivel + posición + velo activo).
    @discardableResult
    func saveStripSnapshot(auto: Bool = false) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "es_MX"); f.dateFormat = "d MMM HH:mm"
        let name = (auto ? "Calibración de la franja (copia inicial) " : "Calibración de la franja ") + f.string(from: Date())
        var s = settings
        s.stripSnapshots.append(StripSnapshot(name: name, date: Date(), on: s.stripOn, tint: s.stripTint, warm: s.stripWarm, lum: s.stripLum, strips: s.strips))
        if s.stripSnapshots.count > 20 { s.stripSnapshots.removeFirst(s.stripSnapshots.count - 20) }
        settings = s
        ActivityLog.add("Calibración de la franja guardada: \(name)")
        return name
    }

    func restoreStripSnapshot(_ i: Int) {
        guard settings.stripSnapshots.indices.contains(i) else { return }
        let n = settings.stripSnapshots[i]
        var s = settings
        s.stripOn = n.on; s.stripTint = n.tint; s.stripWarm = n.warm; s.stripLum = n.lum; s.strips = n.strips
        settings = s
        ActivityLog.add("Calibración de la franja restaurada: \(n.name)")
        StripOverlay.shared.refresh()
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

    var editsLow: Bool { editingLow && settings.adaptive && !editsDark }
    var editsDark: Bool { editingDark && settings.autoAppearance }

    var current: Correction {
        get { editsDark ? settings.dark : (editsLow ? settings.low : settings.high) }
        set { if editsDark { settings.dark = newValue } else if editsLow { settings.low = newValue } else { settings.high = newValue } }
    }

    func updateAppearance(_ dark: Bool) {
        guard dark != systemDark else { return }
        systemDark = dark
        ActivityLog.add(dark ? "El Mac pasó a modo oscuro" : "El Mac pasó a modo claro")
        if settings.autoAppearance { GammaEngine.shared.refresh() }
        StripOverlay.shared.refresh()     // el velo de la franja solo va en modo oscuro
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
        if editsDark { settings.dark = Correction() } else if editsLow { settings.low = Correction() } else { settings.high = Correction() }
    }

    func undo() {
        if let p = previous { settings = p; previous = nil }
    }
}
