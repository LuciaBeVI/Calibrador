import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ServiceManagement

struct MainView: View {
    @AppStorage("calibrador.icloud") private var icloud = true
    @State private var loginOn = SMAppService.mainApp.status == .enabled
    @ObservedObject var store = Store.shared

    private func slider(_ title: String, _ ch: Int, _ field: WritableKeyPath<Channel, Double>,
                        _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 90, alignment: .leading)
            Slider(value: Binding(get: { store.current[ch][keyPath: field] },
                                  set: { v in var c = store.current; c[ch][keyPath: field] = v; store.current = c }),
                   in: range)
            Text(String(format: "%.2f", store.current[ch][keyPath: field])).monospacedDigit().frame(width: 40)
        }
    }

    private func channelBox(_ name: String, _ color: Color, _ ch: Int) -> some View {
        GroupBox(label: Label(name, systemImage: "circle.fill").foregroundColor(color)) {
            VStack {
                slider("Blancos", ch, \.gain, 0.6...1.0)
                slider("Zona media", ch, \.mid, -0.2...0.2)
                slider("Forma (gamma)", ch, \.gamma, 0.6...1.6)
                slider("Negros", ch, \.lift, 0...0.15)
            }.padding(.top, 4)
        }
    }

    private func zoneSlider(_ title: String, _ path: WritableKeyPath<Overlay, Double>) -> some View {
        HStack {
            Text(title).frame(width: 90, alignment: .leading)
            Text("verde").font(.caption).foregroundColor(.green)
            Slider(value: Binding(get: { store.settings.overlay[keyPath: path] },
                                  set: { store.settings.overlay[keyPath: path] = $0 }),
                   in: -1...1)
            Text("magenta").font(.caption).foregroundColor(.pink)
        }
    }

    private var modesBox: some View {
        GroupBox(label: Label("Modos guardados y respaldo", systemImage: "tray.full")) {
            VStack(alignment: .leading, spacing: 6) {
                if store.modes.isEmpty {
                    Text("Todavía no hay modos guardados.").font(.caption).foregroundColor(.secondary)
                }
                ForEach(store.modes) { m in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(m.name).bold()
                            Text(m.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("Aplicar") { store.apply(m) }
                        Button("Usar como perfil oscuro") {
                            store.previous = store.settings
                            store.settings.autoAppearance = true
                            store.settings.dark = m.settings.high
                        }
                        Button("Borrar") { AppDelegate.shared.confirmDelete(m) }
                    }
                }
                HStack {
                    Button("Guardar modo actual…") { AppDelegate.shared.askModeName() }
                    Button("Importar respaldo…") { AppDelegate.shared.importBackup() }
                    Button("Ver carpeta") { AppDelegate.shared.revealBackup() }
                }
                Text(store.backupStatus).font(.caption).foregroundColor(.secondary)
                Toggle("Copiar también el respaldo a iCloud Drive (carpeta Calibrador)", isOn: $icloud)
                    .onChange(of: icloud) { _ in store.scheduleBackup() }
                Text("Solo se guarda un archivo con tus valores de color; la app no lee nada de iCloud ni de tus cuentas.")
                    .font(.caption).foregroundColor(.secondary)
            }.padding(.top, 4)
        }
    }

    private var overlayBox: some View {
        GroupBox(label: Label("Tinte por zonas", systemImage: "square.split.2x2")) {
            VStack(alignment: .leading) {
                Toggle("Activar (si el color cambia de un lado a otro de la pantalla)", isOn: $store.settings.overlay.enabled)
                if store.settings.overlay.enabled {
                    zoneSlider("Izquierda", \.left)
                    zoneSlider("Derecha", \.right)
                    zoneSlider("Arriba", \.top)
                    zoneSlider("Abajo", \.bottom)
                    Text("Zona verdosa: mueve hacia magenta. Zona rosada: mueve hacia verde. Usa el patrón blanco (tecla 2) para ajustar.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }.padding(.top, 4)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Calibrador de pantalla").font(.title2.bold())
                Toggle("Corrección activa", isOn: $store.settings.enabled)
                Toggle("Abrir al iniciar sesión, en silencio (recomendado)", isOn: $loginOn)
                    .onChange(of: loginOn) { on in
                        AppDelegate.shared.setLogin(on)
                        loginOn = SMAppService.mainApp.status == .enabled
                    }
                Text("Atajos (Control+Opción+Comando+…): C activa o desactiva la corrección, K abre esta ventana, F parpadeo, G se puso verde (activa la corrección y lo anota), N volvió a normal (la apaga y lo anota).")
                    .font(.caption).foregroundColor(.secondary)
                HStack {
                    Text("Intensidad").frame(width: 90, alignment: .leading)
                    Slider(value: $store.settings.strength, in: 0...1)
                    Text("\(Int(store.settings.strength * 100)) %").monospacedDigit().frame(width: 46)
                }
                Toggle("Perfil distinto para el modo oscuro del Mac (cambia solo)", isOn: $store.settings.autoAppearance)
                    .onChange(of: store.settings.autoAppearance) { on in
                        if on { store.settings.dark = store.settings.high }      // al activarlo, el oscuro parte igual que el claro
                        else { store.editingDark = false }
                    }
                if store.settings.autoAppearance {
                    Picker("Perfil que estás editando", selection: $store.editingDark) {
                        Text("Claro").tag(false)
                        Text("Oscuro").tag(true)
                    }.pickerStyle(.segmented)
                    Text("Ahora el Mac está en modo \(store.systemDark ? "oscuro" : "claro"), así que se está usando el perfil \(store.systemDark ? "oscuro" : "claro"). Para ver lo que editas, pon el Mac en ese modo.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Toggle("Ajustar según el brillo de la pantalla", isOn: $store.settings.adaptive)
                if store.settings.adaptive {
                    Picker("Perfil que estás editando", selection: $store.editingLow) {
                        Text("Brillo alto").tag(false)
                        Text("Brillo bajo").tag(true)
                    }.pickerStyle(.segmented)
                    Text(store.brightness.map { "Brillo actual: \(Int($0 * 100)) %. Pon el brillo en el nivel del perfil que editas antes de calibrar." }
                         ?? "No se pudo leer el brillo en este Mac; se usará el perfil de brillo alto.")
                        .font(.caption).foregroundColor(.secondary)
                }
                channelBox("Rojo", .red, 0)
                channelBox("Verde", .green, 1)
                channelBox("Azul", .blue, 2)
                Text("Blanco verdoso: baja «Blancos» del verde. Grises rosados: sube «Zona media» del verde. Sombras cafés: sube «Negros» del azul.")
                    .font(.caption).foregroundColor(.secondary)
                overlayBox
                modesBox
                HStack {
                    Button("Punto de partida") { store.applyStarter() }
                    Button("Patrón de prueba") { AppDelegate.shared.showPattern() }
                    Button("Analizar foto…") { AppDelegate.shared.showAnalyzer() }
                    Button("Comparar con otra pantalla…") { AppDelegate.shared.showComparator() }
                    Button("Mapear la franja…") { AppDelegate.shared.showStripMapper() }
                    Toggle("Corrección de la franja", isOn: $store.settings.stripOn)
                    Button("Guardar calibración de la franja") { store.saveStripSnapshot() }
                }
                HStack {
                    Button("Registrar parpadeo") { FailureLog.shared.record("Parpadeo") }
                    Button("Registro de fallas…") { AppDelegate.shared.showFailures() }
                }
                HStack {
                    Button("Deshacer") { store.undo() }.disabled(store.previous == nil)
                    Button("Restablecer perfil") { store.reset() }
                    Button("Diagnóstico…") { AppDelegate.shared.showHardware() }
                }
            }.padding(16)
        }.frame(minWidth: 460, minHeight: 620)
    }
}

struct AnalyzerView: View {
    @ObservedObject var store = Store.shared
    @State private var photo: Analysis.Photo?
    @State private var sel = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @State private var strictness = 0.5
    @State private var message = "1. En «Patrón de prueba» deja la rampa de grises (tecla 1).\n2. Hazle una foto con el celular, de frente, en una habitación con luz estable y con el brillo de la pantalla fijo.\n3. Abre la foto aquí, arrastra el rectángulo amarillo para cubrir justo las 10 franjas y pulsa «Corregir»."

    private func fit(_ img: CGSize, in box: CGSize) -> CGSize {
        let s = min(box.width / img.width, box.height / img.height)
        return CGSize(width: img.width * s, height: img.height * s)
    }

    func load(_ url: URL) {
        if let p = Analysis.load(url) {
            photo = p
            sel = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
            message = "Foto cargada. Ajusta el rectángulo a las franjas y pulsa «Corregir»."
        } else {
            message = "No se pudo abrir esa imagen."
        }
    }

    func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let url = p.url { load(url) }
    }

    func correct() {
        guard let p = photo else { return }
        let st = Analysis.sample(width: p.width, height: p.height, pixels: p.pixels, rect: sel)
        let m = Analysis.multipliers(st, strictness: strictness)
        let dev = st.map { s -> Double in
            let mean = s.rgb.reduce(0, +) / 3
            return mean > 0 ? ((s.rgb.max() ?? 0) - (s.rgb.min() ?? 0)) / mean : 0
        }
        store.previous = store.settings
        store.current = Analysis.refit(current: store.current, stripes: st, mult: m)
        let worst = Int((dev.dropFirst().max() ?? 0) * 100)
        message = "Listo. Desviación de color entre canales en la foto: hasta \(worst) %. Pulsa 'C' en el patrón para comparar con y sin corrección, haz otra foto y vuelve a pulsar «Corregir» para afinar (2 o 3 rondas bastan)."
    }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                if let p = photo {
                    let box = fit(CGSize(width: p.width, height: p.height), in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: p.cgImage, scale: 1).resizable().frame(width: box.width, height: box.height)
                        Rectangle().stroke(Color.yellow, lineWidth: 2)
                            .frame(width: sel.width * box.width, height: sel.height * box.height)
                            .offset(x: sel.minX * box.width, y: sel.minY * box.height)
                        ForEach(1..<Analysis.stripeCount, id: \.self) { i in
                            Rectangle().fill(Color.yellow.opacity(0.6))
                                .frame(width: 1, height: sel.height * box.height)
                                .offset(x: (sel.minX + sel.width * CGFloat(i) / CGFloat(Analysis.stripeCount)) * box.width,
                                        y: sel.minY * box.height)
                        }
                    }
                    .frame(width: box.width, height: box.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                        func clamp(_ p: CGPoint) -> CGPoint {
                            CGPoint(x: min(max(p.x / box.width, 0), 1), y: min(max(p.y / box.height, 0), 1))
                        }
                        let a = clamp(v.startLocation), b = clamp(v.location)
                        sel = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                    })
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                } else {
                    Text("Arrastra aquí una foto o pulsa «Abrir foto…»")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minHeight: 300)
            .background(Color.black.opacity(0.08))
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                providers.first?.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let d = item as? Data, let url = URL(dataRepresentation: d, relativeTo: nil) {
                        DispatchQueue.main.async { load(url) }
                    }
                }
                return true
            }
            HStack {
                Text("Qué parte del tinte es real").font(.caption)
                Slider(value: $strictness, in: 0...1)
                Text(strictness < 0.4 ? "Solo diferencias entre grises" : (strictness > 0.7 ? "Todo el tinte" : "Intermedio"))
                    .font(.caption).frame(width: 150)
            }
            Text(message).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("Abrir foto…") { choose() }
                Button("Corregir") { correct() }.disabled(photo == nil).keyboardShortcut(.defaultAction)
                Button("Deshacer") { store.undo() }.disabled(store.previous == nil)
            }
        }.padding(14).frame(minWidth: 640, minHeight: 560)
    }
}
