import AppKit
import SwiftUI
import IOKit.ps
import Carbon.HIToolbox

extension Notification.Name {
    static let failureRecorded = Notification.Name("calibrador.failureRecorded")
}

struct FailureEvent: Identifiable {
    let id = UUID()
    let date: Date
    let kind: String
    let brightness: Int?     // % de brillo, si se pudo leer
    let correction: Bool     // ¿estaba activa la corrección de Calibrador?
    let profile: String      // ganancias R/G/B en ese momento
    let power: String
    let thermal: String
}

/// Registro de fallas de la pantalla (parpadeo, cambios de color) en un CSV que se abre con Numbers o Excel.
final class FailureLog: ObservableObject {
    static let shared = FailureLog()
    static let kinds = ["Parpadeo", "Se puso verde", "Volvió a normal", "Cambio de color", "Otra"]

    @Published private(set) var events: [FailureEvent] = []

    private static let header = "fecha_hora,tipo,brillo_pct,correccion,perfil,energia,termico,seg_desde_anterior"
    private let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Calibrador", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("registro-de-fallas.csv")
    }()

    private init() { load() }

    private func load() {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        events = text.split(separator: "\n").dropFirst().compactMap { line in
            let c = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard c.count >= 7, let d = fmt.date(from: c[0]) else { return nil }
            return FailureEvent(date: d, kind: c[1], brightness: Int(c[2]), correction: c[3] == "si",
                                profile: c[4], power: c[5], thermal: c[6])
        }
    }

    private func powerSource() -> String {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? else { return "?" }
        return type == "AC Power" ? "corriente" : "bateria"
    }

    private func thermalState() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "normal"
        case .fair: return "tibio"
        case .serious: return "caliente"
        case .critical: return "critico"
        @unknown default: return "?"
        }
    }

    func record(_ kind: String) {
        let now = Date()
        let s = Store.shared.settings
        let b = Brightness.current()
        let corr = GammaEngine.shared.effective(s, brightness: b ?? Store.shared.brightness)
        let ev = FailureEvent(
            date: now, kind: kind, brightness: b.map { Int(($0 * 100).rounded()) },
            correction: s.enabled,
            profile: String(format: "R%.2f/G%.2f/B%.2f", corr.r.gain, corr.g.gain, corr.b.gain),
            power: powerSource(), thermal: thermalState())
        let since = events.last.map { String(Int(now.timeIntervalSince($0.date))) } ?? ""
        let line = [fmt.string(from: now), kind, ev.brightness.map(String.init) ?? "", ev.correction ? "si" : "no",
                    ev.profile, ev.power, ev.thermal, since].joined(separator: ",") + "\n"

        if !FileManager.default.fileExists(atPath: url.path) {
            try? (FailureLog.header + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        }
        DispatchQueue.main.async {
            self.events.append(ev)
            // Los dos estados de la pantalla: «se puso verde» activa la corrección y «volvió a normal» la apaga.
            // El registro guarda cómo estaba la corrección justo antes del cambio.
            if kind == "Se puso verde" { Store.shared.settings.enabled = true }
            if kind == "Volvió a normal" { Store.shared.settings.enabled = false }
            NSSound(named: "Tink")?.play()
            NotificationCenter.default.post(name: .failureRecorded, object: nil)
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
        events = []
    }
}

/// Atajo de teclado global (no pide permisos de accesibilidad).
enum HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var installed = false

    static func register(id: UInt32, keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        actions[id] = action
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                HotKey.actions[hk.id]?()
                return noErr
            }, 1, &spec, nil, nil)
        }
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: OSType(0x43414C49), id: id),
                            GetApplicationEventTarget(), 0, &ref)
    }
}

struct FailuresView: View {
    @ObservedObject var log = FailureLog.shared
    @State private var confirmDelete = false
    private let launch = Date()

    private func duration(_ t: TimeInterval) -> String {
        let s = Int(max(t, 0))
        return s >= 3600 ? "\(s / 3600) h \(s % 3600 / 60) min \(s % 60) s"
            : (s >= 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s")
    }

    private var summary: String {
        let e = log.events
        guard !e.isEmpty else { return "Todavía no hay fallas registradas." }
        let day = e.filter { $0.date > Date().addingTimeInterval(-86400) }.count
        var t = "\(e.count) en total · \(day) en las últimas 24 h"
        if e.count > 1, let a = e.first?.date, let b = e.last?.date {
            t += " · una cada \(duration(b.timeIntervalSince(a) / Double(e.count - 1))) en promedio"
        }
        let withC = e.filter { $0.correction }.count
        t += "\nCon la corrección activa: \(withC) · con la corrección desactivada: \(e.count - withC)"
        let br = e.compactMap { $0.brightness }
        if !br.isEmpty { t += "\nBrillo cuando falló: de \(br.min()!) % a \(br.max()!) % (media \(br.reduce(0, +) / br.count) %)" }
        return t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading) {
                    Text("Tiempo sin fallar: \(duration(ctx.date.timeIntervalSince(log.events.last?.date ?? launch)))")
                        .font(.title2.bold().monospacedDigit())
                    if log.events.isEmpty {
                        Text("Contado desde que se abrió Calibrador.").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            Text(summary).font(.callout)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading) {
                ForEach(FailureLog.kinds, id: \.self) { k in
                    Button("Registrar: \(k.lowercased())") { log.record(k) }
                }
            }
            Text("Atajos desde cualquier app (Control + Opción + Comando + …): F parpadeo, G se puso verde (activa la corrección y lo anota), N volvió a normal (la apaga y lo anota), K abre Calibrador, C activa o desactiva la corrección.")
                .font(.caption).foregroundColor(.secondary)
            List(log.events.reversed()) { e in
                HStack {
                    Text(e.date.formatted(date: .abbreviated, time: .standard)).monospacedDigit()
                    Text(e.kind).bold()
                    Spacer()
                    Text("\(e.brightness.map { "\($0) %" } ?? "–") · \(e.correction ? "con corrección" : "sin corrección")")
                        .foregroundColor(.secondary)
                }.font(.callout)
            }.frame(minHeight: 180)
            HStack {
                Button("Mostrar archivo CSV") {
                    if FileManager.default.fileExists(atPath: log.url.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([log.url])
                    }
                }
                Button("Borrar registro…") { confirmDelete = true }.disabled(log.events.isEmpty)
            }
            .confirmationDialog("¿Borrar todo el registro de fallas? No se puede deshacer.", isPresented: $confirmDelete) {
                Button("Borrar", role: .destructive) { log.clear() }
            }
        }.padding(16).frame(minWidth: 560, minHeight: 480)
    }
}
