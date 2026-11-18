import AppKit
import Foundation

struct Stripe {
    var level: Double      // gris nominal mostrado en pantalla (0...1)
    var rgb: [Double]      // color medido en la foto (0...1)
}

enum Analysis {
    static let stripeCount = 10

    /// Multiplicador por canal y franja que haría neutro cada gris.
    /// `strictness` (0...1): cuánto del tinte común a todas las franjas se atribuye
    /// a la pantalla y no al balance de blancos del celular. Lo que cambia entre
    /// franjas (blanco verdoso vs. grises rosados) siempre se corrige.
    static func multipliers(_ stripes: [Stripe], strictness: Double) -> [[Double]] {
        let valid = stripes.map { ($0.rgb.max() ?? 0) >= 0.06 }
        let d: [[Double]] = stripes.map { s in
            let v = s.rgb.map { max($0, 1e-3) }
            let gm = exp(v.map { log($0) }.reduce(0, +) / 3)
            return v.map { log($0 / gm) }
        }
        var common = [0.0, 0, 0]
        var n = 0.0
        for (i, row) in d.enumerated() where valid[i] {
            for c in 0..<3 { common[c] += row[c] }
            n += 1
        }
        if n > 0 { common = common.map { $0 / n } }
        let camera = 1 - min(max(strictness, 0), 1)

        return d.enumerated().map { i, row in
            guard valid[i] else { return [1, 1, 1] }
            let m = (0..<3).map { exp(-(row[$0] - camera * common[$0])) }
            let mx = m.max() ?? 1
            return m.map { $0 / mx }
        }
    }

    /// Ajusta ganancia y gamma de cada canal para alcanzar la corrección medida.
    static func refit(current: Correction, stripes: [Stripe], mult: [[Double]], damping: Double = 0.8) -> Correction {
        var out = current
        for c in 0..<3 {
            var ch = current[c]
            let target = stripes.enumerated().map { i, s in
                ch.apply(s.level) * pow(mult[i][c], damping)
            }
            // La franja de 100 % fija el blanco.
            let gain = min(max(target.last ?? ch.gain, 0.5), 1.0)
            // Gamma y zona media por mínimos cuadrados: log(target/gain) ≈ gamma·ln x + mid·4x(1-x)
            var a11 = 0.0, a12 = 0.0, a22 = 0.0, b1 = 0.0, b2 = 0.0
            for (i, s) in stripes.enumerated() where s.level >= 0.1 && s.level <= 0.9 && target[i] > 0 {
                let f1 = log(s.level), f2 = 4 * s.level * (1 - s.level)
                let y = log(target[i] / gain)
                a11 += f1 * f1; a12 += f1 * f2; a22 += f2 * f2
                b1 += f1 * y; b2 += f2 * y
            }
            let det = a11 * a22 - a12 * a12
            if det > 1e-9 {
                ch.gamma = min(max((b1 * a22 - b2 * a12) / det, 0.5), 2.0)
                ch.mid = min(max((a11 * b2 - a12 * b1) / det, -0.25), 0.25)
            }
            ch.gain = gain
            out[c] = ch
        }
        return out
    }

    // MARK: - Lectura de la foto

    /// Foto normalizada a sRGB y reducida; así la vista previa y las coordenadas coinciden.
    struct Photo {
        let cgImage: CGImage
        let width: Int
        let height: Int
        let pixels: [UInt8]   // RGBA, fila 0 = arriba
    }

    static func load(_ url: URL, maxWidth: Int = 1600) -> Photo? {
        guard let img = NSImage(contentsOf: url), img.size.width > 0 else { return nil }
        let scale = min(1, Double(maxWidth) / Double(img.size.width))
        let w = max(1, Int(Double(img.size.width) * scale))
        let h = max(1, Int(Double(img.size.height) * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = ctx.data, let cg = ctx.makeImage() else { return nil }
        let px = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        return Photo(cgImage: cg, width: w, height: h, pixels: px)
    }

    /// `rect` en coordenadas normalizadas (0...1, origen arriba a la izquierda).
    static func sample(width: Int, height: Int, pixels: [UInt8], rect: CGRect, count: Int = stripeCount) -> [Stripe] {
        let x0 = Double(rect.minX) * Double(width), cw = Double(rect.width) * Double(width) / Double(count)
        let y0 = (Double(rect.minY) + Double(rect.height) * 0.3) * Double(height)
        let y1 = (Double(rect.minY) + Double(rect.height) * 0.7) * Double(height)
        return (0..<count).map { i in
            let xa = Int(x0 + cw * (Double(i) + 0.25)), xb = Int(x0 + cw * (Double(i) + 0.75))
            var sum = [0.0, 0, 0]
            var n = 0.0
            for y in max(0, Int(y0))..<min(height, max(Int(y0) + 1, Int(y1))) {
                for x in max(0, xa)..<min(width, max(xa + 1, xb)) {
                    let p = (y * width + x) * 4
                    sum[0] += Double(pixels[p]); sum[1] += Double(pixels[p + 1]); sum[2] += Double(pixels[p + 2])
                    n += 1
                }
            }
            let rgb = n > 0 ? sum.map { $0 / n / 255 } : [0, 0, 0]
            return Stripe(level: Double(i + 1) / Double(count), rgb: rgb)
        }
    }
}

// MARK: - Autoprueba (swift run Calibrador --selftest)

enum SelfTest {
    /// Simula una pantalla con blancos verdosos y grises rosados.
    /// Blanco verdoso: rojo y azul quedan 7 % por debajo del verde en el 100 %.
    /// Grises rosados: el verde queda 6 % por debajo en torno al 40 %.
    static func screen(_ ch: Int, _ code: Double) -> Double {
        let pts: [(Double, Double)] = ch == 1
            ? [(0, 1.0), (0.4, 0.94), (0.7, 1.0), (1.0, 1.0)]
            : [(0, 1.0), (0.7, 1.0), (1.0, 0.926)]
        var k = pts.last!.1
        for j in 1..<pts.count where code <= pts[j].0 {
            let t = (code - pts[j - 1].0) / (pts[j].0 - pts[j - 1].0)
            k = pts[j - 1].1 + (pts[j].1 - pts[j - 1].1) * t
            break
        }
        return min(code * k, 1)
    }

    static func imbalance(_ corr: Correction) -> Double {
        var worst = 0.0
        for i in 2...10 {
            let x = Double(i) / 10
            let v = (0..<3).map { screen($0, corr[$0].apply(x)) }
            let mean = v.reduce(0, +) / 3
            worst = max(worst, (v.max()! - v.min()!) / mean)
        }
        return worst
    }

    static func run() -> Int32 {
        var corr = Correction()
        let before = imbalance(corr)
        for _ in 0..<4 {
            let stripes = (1...Analysis.stripeCount).map { i -> Stripe in
                let x = Double(i) / Double(Analysis.stripeCount)
                return Stripe(level: x, rgb: (0..<3).map { screen($0, corr[$0].apply(x)) })
            }
            let m = Analysis.multipliers(stripes, strictness: 1)
            corr = Analysis.refit(current: corr, stripes: stripes, mult: m)
        }
        let after = imbalance(corr)
        for i in 1...10 {
            let x = Double(i) / 10
            let v = (0..<3).map { screen($0, corr[$0].apply(x)) }
            print(String(format: "  %3d %%: R %.3f G %.3f B %.3f", i * 10, v[0], v[1], v[2]))
        }
        print(String(format: "Desbalance RGB máximo antes: %.1f %%, después: %.1f %%", before * 100, after * 100))
        print("Verde: gain \(corr.g.gain) gamma \(corr.g.gamma)")
        // Un archivo dañado o manipulado nunca debe dejar la pantalla negra ni desfigurada.
        var bad = Settings()
        bad.strength = .nan
        bad.high.g.gain = 0
        bad.high.r.gamma = 99
        let clean = bad.sanitized()
        let sane = clean.strength == 1 && clean.high.g.gain == 0.5 && clean.high.r.gamma == 2
        print("Validación de valores corruptos: \(sane ? "OK" : "FALLO")")
        // Los ajustes guardados por versiones anteriores (sin los campos de perfil oscuro) deben seguir leyéndose.
        var old = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings()))) as? [String: Any] ?? [:]
        old.removeValue(forKey: "autoAppearance"); old.removeValue(forKey: "dark")
        var oldS = Settings(); oldS.high.g.gain = 0.9
        old["high"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(oldS.high))) ?? [:]
        let decoded = (try? JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: old)))
        let compatOK = decoded != nil && decoded!.autoAppearance == false && decoded!.dark.g.gain == 0.9
        print("Lectura de ajustes de versiones anteriores: \(compatOK ? "OK" : "FALLO")")
        let compareOK = CompareTest.run() && compatOK
        if after < 0.04 && after < before / 2 && sane && compareOK { print("OK"); return 0 }
        print("FALLO"); return 1
    }
}
