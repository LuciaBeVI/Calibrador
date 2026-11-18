import Foundation
import CoreGraphics

/// Corrección pedida para un nivel de gris (1,0 = blanco) a partir de una comparación con otra pantalla.
struct LevelFix {
    var level: Double
    var mult: [Double]     // multiplicador por canal (≤ 1), ya normalizado
}

extension Analysis {
    /// Mediana por canal (0…1) de un rectángulo normalizado (origen arriba a la izquierda) de la foto.
    /// La mediana ignora brillos puntuales, reflejos pequeños y texto dentro del rectángulo.
    static func median(pixels: [UInt8], width: Int, height: Int, rect: CGRect) -> [Double]? {
        let x0 = max(0, Int(Double(rect.minX) * Double(width))), x1 = min(width, Int(Double(rect.maxX) * Double(width)))
        let y0 = max(0, Int(Double(rect.minY) * Double(height))), y1 = min(height, Int(Double(rect.maxY) * Double(height)))
        guard x1 - x0 >= 4, y1 - y0 >= 4 else { return nil }
        let step = max(1, Int(Double((x1 - x0) * (y1 - y0) / 40000).squareRoot()))
        var ch = [[Double]](repeating: [], count: 3)
        for y in stride(from: y0, to: y1, by: step) {
            for x in stride(from: x0, to: x1, by: step) {
                let p = (y * width + x) * 4
                for c in 0..<3 { ch[c].append(Double(pixels[p + c]) / 255) }
            }
        }
        return ch.map { a in a.sorted()[a.count / 2] }
    }

    /// Qué multiplicador por canal haría que el parche del Mac tenga el mismo color que el de la referencia.
    /// Se compara el *tono* de cada parche (cada canal respecto a la media geométrica de los tres), así que da igual
    /// que una pantalla sea más brillante que la otra o que la cámara exponga distinto: ambas salen en la misma foto,
    /// de modo que el balance de blancos de la cámara las afecta por igual.
    static func compare(mac: [Double], ref: [Double]) -> [Double] {
        func dev(_ v: [Double]) -> [Double] {
            let l = v.map { log(max($0, 1e-3)) }
            let m = l.reduce(0, +) / 3
            return l.map { $0 - m }
        }
        let dm = dev(mac), dr = dev(ref)
        let m = (0..<3).map { exp(-(dm[$0] - dr[$0])) }
        let mx = m.max() ?? 1
        return m.map { $0 / mx }
    }

    /// Reajusta los parámetros a partir de una o más correcciones por nivel.
    /// Con el blanco (≥ 0,99) se ajusta `gain`; con uno o más grises (0,05–0,95) se ajustan `mid` y, con dos o más, también `gamma`.
    static func refitLevels(current: Correction, items: [LevelFix], damping: Double = 0.8) -> Correction {
        var out = current
        for c in 0..<3 {
            var ch = current[c]
            let target = items.map { ch.apply($0.level) * pow($0.mult[c], damping) }
            var gain = ch.gain
            if let i = items.firstIndex(where: { $0.level >= 0.99 }) { gain = min(max(target[i], 0.5), 1.0) }
            let grays = items.indices.filter { items[$0].level >= 0.05 && items[$0].level <= 0.95 && target[$0] > 0 }
            if grays.count >= 2 {
                var a11 = 0.0, a12 = 0.0, a22 = 0.0, b1 = 0.0, b2 = 0.0
                for i in grays {
                    let x = items[i].level, f1 = log(x), f2 = 4 * x * (1 - x), y = log(target[i] / gain)
                    a11 += f1 * f1; a12 += f1 * f2; a22 += f2 * f2; b1 += f1 * y; b2 += f2 * y
                }
                let det = a11 * a22 - a12 * a12
                if det > 1e-9 {
                    ch.gamma = min(max((b1 * a22 - b2 * a12) / det, 0.5), 2.0)
                    ch.mid = min(max((a11 * b2 - a12 * b1) / det, -0.25), 0.25)
                }
            } else if let i = grays.first {
                let x = items[i].level
                let y = log(target[i] / gain)
                ch.mid = min(max((y - ch.gamma * log(x)) / (4 * x * (1 - x)), -0.25), 0.25)
            }
            ch.gain = gain
            out[c] = ch
        }
        return out
    }
}

/// `Calibrador --compare foto.jpg ax ay aw ah bx by bw bh` (rectángulos normalizados 0…1, origen arriba a la izquierda):
/// usa la misma medición que la ventana y solo imprime cifras. A = Mac, B = referencia.
enum CompareCLI {
    static func run(_ args: [String]) -> Int32 {
        let nums = args.dropFirst().compactMap { Double($0) }
        guard args.count >= 9, nums.count >= 8, let photo = Analysis.load(URL(fileURLWithPath: args[0])) else {
            print("uso: Calibrador --compare foto.jpg ax ay aw ah bx by bw bh"); return 2
        }
        let a = CGRect(x: nums[0], y: nums[1], width: nums[2], height: nums[3]), b = CGRect(x: nums[4], y: nums[5], width: nums[6], height: nums[7])
        guard let m = Analysis.median(pixels: photo.pixels, width: photo.width, height: photo.height, rect: a),
              let r = Analysis.median(pixels: photo.pixels, width: photo.width, height: photo.height, rect: b) else { print("rectángulo demasiado pequeño"); return 2 }
        func line(_ n: String, _ v: [Double]) {
            print(String(format: "%@: R %3.0f G %3.0f B %3.0f | verde %+.1f %% | azul/rojo %+.1f %%", n, v[0] * 255, v[1] * 255, v[2] * 255,
                         (v[1] / ((v[0] + v[2]) / 2) - 1) * 100, (v[2] / v[0] - 1) * 100))
        }
        line("Mac       ", m); line("Referencia", r)
        let mult = Analysis.compare(mac: m, ref: r)
        print(String(format: "Corrección propuesta (Mac → referencia): rojo ×%.3f  verde ×%.3f  azul ×%.3f", mult[0], mult[1], mult[2]))
        return 0
    }
}

/// Pruebas del comparador: un Mac simulado con tintes distintos en el blanco y en el gris medio frente a una referencia neutra,
/// y una «foto» sintética para comprobar la medición por zonas. Se ejecutan con `Calibrador --selftest`.
enum CompareTest {
    static func run() -> Bool {
        var ok = true

        // 1) Medición por zonas sobre una imagen sintética: mitad izquierda (200,210,190), mitad derecha (180,180,180) con ruido.
        let w = 200, h = 100
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let p = (y * w + x) * 4
            let left = x < w / 2
            let noise = UInt8((x * 7 + y * 13) % 5)
            px[p] = (left ? 200 : 180) &+ noise; px[p + 1] = (left ? 210 : 180) &+ noise; px[p + 2] = (left ? 190 : 180) &+ noise
        } }
        let l = Analysis.median(pixels: px, width: w, height: h, rect: CGRect(x: 0.05, y: 0.2, width: 0.3, height: 0.6))!
        let r = Analysis.median(pixels: px, width: w, height: h, rect: CGRect(x: 0.65, y: 0.2, width: 0.3, height: 0.6))!
        let zonesOK = abs(l[0] * 255 - 202) < 3 && abs(l[1] * 255 - 212) < 3 && abs(l[2] * 255 - 192) < 3 && abs(r[0] * 255 - 182) < 3
        print("Medición de zonas en una foto sintética: \(zonesOK ? "OK" : "FALLO")")
        ok = ok && zonesOK

        // 2) El Mac tiene un blanco 5 % más verde y un gris medio 6 % menos verde; la referencia es neutra y más oscura.
        func macReading(_ corr: Correction, _ level: Double) -> [Double] {
            let k: [Double] = level > 0.9 ? [1.0, 1.05, 1.0] : [1.0, 0.94, 1.0]
            return (0..<3).map { corr[$0].apply(level) * k[$0] * 0.85 }
        }
        func imbalance(_ v: [Double]) -> Double { (v.max()! - v.min()!) / (v.reduce(0, +) / 3) }
        var corr = Correction()
        let before = max(imbalance(macReading(corr, 1.0)), imbalance(macReading(corr, 0.5)))
        for _ in 0..<6 {
            let items = [1.0, 0.5].map { lv -> LevelFix in
                LevelFix(level: lv, mult: Analysis.compare(mac: macReading(corr, lv), ref: [0.7 * lv, 0.7 * lv, 0.7 * lv]))
            }
            corr = Analysis.refitLevels(current: corr, items: items)
        }
        let afterWhite = imbalance(macReading(corr, 1.0)), afterGray = imbalance(macReading(corr, 0.5))
        print(String(format: "Comparador (simulado): desbalance antes %.1f %%, después blanco %.1f %% y gris %.1f %%", before * 100, afterWhite * 100, afterGray * 100))
        ok = ok && afterWhite < 0.015 && afterGray < 0.03

        // 3) Si ya son iguales no debe cambiar nada.
        let same = Analysis.compare(mac: [0.8, 0.8, 0.8], ref: [0.5, 0.5, 0.5])
        let stays = same.allSatisfy { abs($0 - 1) < 1e-9 }
        print("Pantallas ya iguales → sin cambios: \(stays ? "OK" : "FALLO")")
        ok = ok && stays
        return ok
    }
}
