import Foundation

/// Un modo de calibración guardado con nombre.
struct Mode: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var date: Date
    var settings: Settings
}

// MARK: - Validación (protege contra archivos dañados o manipulados)

private func clampFinite(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double {
    v.isFinite ? min(max(v, lo), hi) : fallback
}

extension Channel {
    func sanitized() -> Channel {
        Channel(gain: clampFinite(gain, 0.5, 1, 1), gamma: clampFinite(gamma, 0.5, 2, 1),
                lift: clampFinite(lift, 0, 0.2, 0), mid: clampFinite(mid, -0.3, 0.3, 0))
    }
}

extension Correction {
    func sanitized() -> Correction { Correction(r: r.sanitized(), g: g.sanitized(), b: b.sanitized()) }
}

extension Settings {
    /// Nunca deja una configuración que apague o desfigure la pantalla.
    func sanitized() -> Settings {
        var s = self
        s.strength = clampFinite(strength, 0, 1, 1)
        s.lowBrightness = clampFinite(lowBrightness, 0.05, 0.9, 0.25)
        s.high = high.sanitized()
        s.low = low.sanitized()
        s.dark = dark.sanitized()
        s.stripSnapshots = stripSnapshots.suffix(20).map {
            StripSnapshot(name: String($0.name.prefix(80)), date: $0.date, on: $0.on, tint: clampFinite($0.tint, -1, 1, 0), warm: clampFinite($0.warm, -1, 1, 0), lum: clampFinite($0.lum, -1, 1, 0),
                          strips: $0.strips.prefix(30).map { StripEntry(level: clampFinite($0.level, 0, 1, 0.25), x0: clampFinite($0.x0, 0, 1, 0), x1: clampFinite($0.x1, 0, 1, 0), tint: clampFinite($0.tint, -1, 1, 0), warm: clampFinite($0.warm, -1, 1, 0), lum: clampFinite($0.lum, -1, 1, 0)) })
        }
        s.stripTint = clampFinite(stripTint, -1, 1, 0)
        s.stripWarm = clampFinite(stripWarm, -1, 1, 0)
        s.stripLum = clampFinite(stripLum, -1, 1, 0)
        s.strips = strips.prefix(30).map { StripEntry(level: clampFinite($0.level, 0, 1, 0.25), x0: clampFinite($0.x0, 0, 1, 0), x1: clampFinite($0.x1, 0, 1, 0), tint: clampFinite($0.tint, -1, 1, 0), warm: clampFinite($0.warm, -1, 1, 0), lum: clampFinite($0.lum, -1, 1, 0)) }
        s.overlay.left = clampFinite(overlay.left, -1, 1, 0)
        s.overlay.right = clampFinite(overlay.right, -1, 1, 0)
        s.overlay.top = clampFinite(overlay.top, -1, 1, 0)
        s.overlay.bottom = clampFinite(overlay.bottom, -1, 1, 0)
        return s
    }
}

// MARK: - Respaldo en el Mac y en iCloud Drive

enum Backup {
    struct Snapshot: Codable {
        var version = 1
        var savedAt: Date
        var settings: Settings
        var modes: [Mode]
    }

    static let fileName = "ajustes-calibrador.json"
    static let previousName = "ajustes-calibrador.anterior.json"
    private static let maxBytes = 1_000_000

    static var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Calibrador", isDirectory: true)
    }

    static var localURL: URL { appSupport.appendingPathComponent(fileName) }

    /// Interruptor de la ventana de ajustes (activado por defecto).
    static var icloudEnabled: Bool {
        UserDefaults.standard.object(forKey: "calibrador.icloud") as? Bool ?? true
    }

    /// Solo existe si iCloud Drive está activado en este Mac y el interruptor está encendido.
    /// La app solo escribe su archivo de ajustes dentro de la carpeta «Calibrador»; no lee nada más.
    static var icloudURL: URL? {
        guard icloudEnabled else { return nil }
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: base.path) else { return nil }
        return base.appendingPathComponent("Calibrador", isDirectory: true).appendingPathComponent(fileName)
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Lee un respaldo. Rechaza archivos enormes y recorta todos los valores a rangos seguros.
    static func read(_ url: URL) -> Snapshot? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int,
              size > 0, size <= maxBytes,
              let data = try? Data(contentsOf: url),
              var snap = try? decoder().decode(Snapshot.self, from: data) else { return nil }
        snap.settings = snap.settings.sanitized()
        snap.modes = snap.modes.prefix(100).map { var m = $0; m.settings = m.settings.sanitized(); return m }
        return snap
    }

    /// El respaldo más reciente entre el del Mac y el de iCloud.
    static func load() -> Snapshot? {
        let found = [localURL, icloudURL].compactMap { $0 }.compactMap { read($0) }
        return found.max { $0.savedAt < $1.savedAt }
    }

    static func write(_ snap: Snapshot) -> (local: Bool, icloud: Bool) {
        guard let data = try? encoder().encode(snap) else { return (false, false) }
        func put(_ url: URL) -> Bool {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Se conserva una generación anterior por si el archivo nuevo se daña.
                let prev = url.deletingLastPathComponent().appendingPathComponent(previousName)
                if fm.fileExists(atPath: url.path) {
                    try? fm.removeItem(at: prev)
                    try? fm.copyItem(at: url, to: prev)
                }
                try data.write(to: url, options: .atomic)
                return true
            } catch { return false }
        }
        return (put(localURL), icloudURL.map(put) ?? false)
    }
}

// MARK: - Actividad de la app (para distinguir un fallo de la pantalla de un reinicio de la app)

enum ActivityLog {
    private static let queue = DispatchQueue(label: "calibrador.activity")
    static let url = Backup.appSupport.appendingPathComponent("actividad-de-la-app.log")

    /// `sync: true` al cerrar la app, para que la línea llegue al disco antes de salir.
    static func add(_ text: String, sync: Bool = false) {
        let work = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let line = "\(f.string(from: Date()))  \(text)\n"
            let fm = FileManager.default
            try? fm.createDirectory(at: Backup.appSupport, withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: url.path)[.size]) as? Int, size > 200_000,
               let old = try? Data(contentsOf: url) {
                try? old.suffix(100_000).write(to: url)
            }
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            }
        }
        if sync { queue.sync(execute: work) } else { queue.async(execute: work) }
    }
}
