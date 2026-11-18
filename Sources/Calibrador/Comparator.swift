import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// «Comparar con otra pantalla»: en una MISMA foto se marcan el rectángulo del Mac y el de la referencia (por ejemplo un iPad)
/// y la app calcula la diferencia de color por canal y ajusta la corrección. Como las dos pantallas salen en la misma foto,
/// el balance de blancos y la exposición de la cámara las afectan por igual; solo importa la diferencia entre ellas.
struct ComparatorView: View {
    @ObservedObject var store = Store.shared

    enum Target: String { case mac = "Mac", ref = "Referencia" }
    struct Measure { var mac: [Double]; var ref: [Double]; var mult: [Double] }

    static let levels: [(name: String, value: Double)] = [("Blanco 100 %", 1.0), ("Gris 75 %", 0.75), ("Gris 50 %", 0.5), ("Gris 25 %", 0.25), ("Gris oscuro 10 %", 0.10)]

    @State private var photo: Analysis.Photo?
    @State private var macRect = CGRect(x: 0.06, y: 0.28, width: 0.26, height: 0.40)
    @State private var refRect = CGRect(x: 0.66, y: 0.28, width: 0.26, height: 0.40)
    @State private var active = Target.mac
    @State private var level = 1.0
    @State private var result: Measure?
    @State private var pending: [LevelFix] = []
    @State private var message = "Pon el mismo color (blanco o gris) a pantalla completa en el Mac y en la referencia, haz UNA foto con las dos pantallas a la vista, ábrela aquí y marca un rectángulo dentro de cada pantalla."

    private func fit(_ img: CGSize, in box: CGSize) -> CGSize {
        let s = min(box.width / img.width, box.height / img.height)
        return CGSize(width: img.width * s, height: img.height * s)
    }

    /// Dirección que, pegada en Safari, muestra un color liso a pantalla completa (sin usar apps con contenido personal).
    private func pageAddress(_ lv: Double) -> String {
        let v = Int((lv * 255).rounded())
        return String(format: "data:text/html,<body style=\"margin:0;background:%%23%02x%02x%02x\">", v, v, v)
    }

    private func pct(_ v: [Double]) -> (g: Double, b: Double) {
        ((v[1] / ((v[0] + v[2]) / 2) - 1) * 100, (v[2] / max(v[0], 1e-6) - 1) * 100)
    }

    private func rgb(_ v: [Double]) -> String { String(format: "R %3.0f  G %3.0f  B %3.0f", v[0] * 255, v[1] * 255, v[2] * 255) }

    func load(_ url: URL) {
        if let p = Analysis.load(url) {
            photo = p; result = nil
            message = "Foto cargada. Elige «Marcando: Mac» y arrastra sobre la pantalla del Mac; luego «Referencia» y arrastra sobre la otra pantalla. Pulsa «Medir»."
        } else { message = "No se pudo abrir esa imagen." }
    }

    func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let url = p.url { load(url) }
    }

    func measure() {
        guard let p = photo,
              let mac = Analysis.median(pixels: p.pixels, width: p.width, height: p.height, rect: macRect),
              let ref = Analysis.median(pixels: p.pixels, width: p.width, height: p.height, rect: refRect) else {
            message = "Los rectángulos son demasiado pequeños."; return
        }
        result = Measure(mac: mac, ref: ref, mult: Analysis.compare(mac: mac, ref: ref))
        let all = mac + ref
        if all.contains(where: { $0 > 0.97 }) {
            message = "Ojo: la foto está sobreexpuesta (algún canal llega al máximo) y los colores se aplastan. Repite la foto con menos exposición (toca la pantalla del celular y baja el sol)."
        } else if all.max() ?? 0 < 0.12 {
            message = "Los parches son muy oscuros para medir bien; usa un nivel más claro o sube la exposición."
        } else {
            message = "Medido. Si la diferencia es mayor de 1 %, pulsa «Añadir este nivel» y luego «Aplicar»."
        }
    }

    func addLevel() {
        guard let r = result else { return }
        pending.removeAll { abs($0.level - level) < 0.001 }
        pending.append(LevelFix(level: level, mult: r.mult))
        message = "Nivel añadido (\(pending.count)). Puedes medir otros niveles con otras fotos antes de aplicar, o aplicar ya."
    }

    func apply() {
        guard !pending.isEmpty else { return }
        store.previous = store.settings
        store.current = Analysis.refitLevels(current: store.current, items: pending)
        ActivityLog.add("Corrección ajustada comparando con otra pantalla (\(pending.count) nivel(es))")
        pending.removeAll(); result = nil
        message = "Aplicado. Vuelve a hacer una foto igual para comprobar: la diferencia debería ser menor. Puedes deshacer."
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(message).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Picker("Nivel que muestran las pantallas", selection: $level) {
                    ForEach(Self.levels, id: \.value) { Text($0.name).tag($0.value) }
                }.frame(maxWidth: 300)
                Button("Copiar dirección de esa página") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pageAddress(level), forType: .string)
                    message = "Copiada. Pégala en la barra de direcciones de Safari (en el Mac y en la referencia): muestra ese color liso. Con el Mac en modo claro."
                }
            }
            HStack {
                Picker("Marcando", selection: $active) {
                    Text("Mac").tag(Target.mac); Text("Referencia").tag(Target.ref)
                }.pickerStyle(.segmented).frame(maxWidth: 260)
                Button("Abrir foto…") { choose() }
                Button("Medir") { measure() }.disabled(photo == nil).keyboardShortcut(.defaultAction)
            }
            GeometryReader { geo in
                if let p = photo {
                    let box = fit(CGSize(width: p.width, height: p.height), in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: p.cgImage, scale: 1).resizable().frame(width: box.width, height: box.height)
                        ForEach([Target.mac, Target.ref], id: \.rawValue) { t in
                            let r = t == .mac ? macRect : refRect
                            Rectangle().stroke(t == .mac ? Color.blue : Color.orange, lineWidth: t == active ? 3 : 1.5)
                                .frame(width: r.width * box.width, height: r.height * box.height)
                                .offset(x: r.minX * box.width, y: r.minY * box.height)
                            Text(t.rawValue).font(.caption.bold()).foregroundColor(.white).padding(2)
                                .background(t == .mac ? Color.blue : Color.orange)
                                .offset(x: r.minX * box.width, y: max(0, r.minY * box.height - 16))
                        }
                    }
                    .frame(width: box.width, height: box.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                        func clamp(_ pt: CGPoint) -> CGPoint { CGPoint(x: min(max(pt.x / box.width, 0), 1), y: min(max(pt.y / box.height, 0), 1)) }
                        let a = clamp(v.startLocation), b = clamp(v.location)
                        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                        if active == .mac { macRect = rect } else { refRect = rect }
                        result = nil
                    })
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                } else {
                    Text("Arrastra aquí una foto o pulsa «Abrir foto…»").foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minHeight: 280)
            .background(Color.black.opacity(0.08))
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                providers.first?.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let d = item as? Data, let url = URL(dataRepresentation: d, relativeTo: nil) { DispatchQueue.main.async { load(url) } }
                }
                return true
            }
            if let r = result {
                let m = pct(r.mac), f = pct(r.ref)
                let dg = m.g - f.g, db = m.b - f.b
                GroupBox {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Mac:        \(rgb(r.mac))   verde \(String(format: "%+.1f", m.g)) %  ·  azul/rojo \(String(format: "%+.1f", m.b)) %").font(.system(.caption, design: .monospaced))
                        Text("Referencia: \(rgb(r.ref))   verde \(String(format: "%+.1f", f.g)) %  ·  azul/rojo \(String(format: "%+.1f", f.b)) %").font(.system(.caption, design: .monospaced))
                        if abs(dg) < 1 && abs(db) < 1 {
                            Text("Diferencia de tono: verde \(String(format: "%+.1f", dg)) %, azul \(String(format: "%+.1f", db)) %. Ya son prácticamente iguales.").foregroundColor(.green)
                        } else {
                            Text("Diferencia de tono (Mac − referencia): verde \(String(format: "%+.1f", dg)) %, azul \(String(format: "%+.1f", db)) %. Corrección propuesta: rojo ×\(String(format: "%.3f", r.mult[0])), verde ×\(String(format: "%.3f", r.mult[1])), azul ×\(String(format: "%.3f", r.mult[2])).")
                        }
                    }
                }
            }
            HStack {
                Button("Añadir este nivel") { addLevel() }.disabled(result == nil)
                Button("Aplicar (\(pending.count) nivel\(pending.count == 1 ? "" : "es"))") { apply() }.disabled(pending.isEmpty)
                Button("Vaciar lista") { pending.removeAll() }.disabled(pending.isEmpty)
                Button("Deshacer") { store.undo() }.disabled(store.previous == nil)
            }
            if !pending.isEmpty {
                Text("En la lista: " + pending.sorted { $0.level > $1.level }.map { lv in Self.levels.first { abs($0.value - lv.level) < 0.001 }?.name ?? "\(lv.level)" }.joined(separator: ", "))
                    .font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(14).frame(minWidth: 700, minHeight: 640)
    }
}
