import AppKit
import CoreGraphics
import Darwin

/// Aplica la corrección a la pantalla con tablas de gamma (256 valores por canal).
final class GammaEngine {
    static let shared = GammaEngine()

    /// Mientras se calibra se ignoran inversión e intensidad para medir la curva real.
    var calibrating = false
    /// Desactiva la corrección temporalmente (tecla C en el patrón de prueba).
    var bypass = false

    func effective(_ s: Settings, brightness: Double?) -> Correction {
        if s.autoAppearance && Store.shared.systemDark { return s.dark }     // perfil del modo oscuro del Mac
        guard s.adaptive, let b = brightness else { return s.high }
        let t = min(max((b - s.lowBrightness) / max(1 - s.lowBrightness, 0.01), 0), 1)
        return Correction.mix(s.low, s.high, t)
    }

    /// Con `force: false` solo escribe en la pantalla si la tabla activa ya no coincide
    /// con la deseada (por ejemplo, si macOS la restableció).
    func refresh(force: Bool = true) {
        let s = Store.shared.settings
        let corr = effective(s, brightness: Store.shared.brightness)
        let strength = calibrating ? 1.0 : s.strength
        let correcting = calibrating || s.enabled

        var rt = [CGGammaValue](repeating: 0, count: 256)
        var gt = rt, bt = rt
        for i in 0..<256 {
            let x = Double(i) / 255
            var out = (x, x, x)
            if !bypass {
                let base = x
                out = (base, base, base)
                if correcting {
                    let c = (corr.r.apply(base), corr.g.apply(base), corr.b.apply(base))
                    out = (base + (c.0 - base) * strength,
                           base + (c.1 - base) * strength,
                           base + (c.2 - base) * strength)
                }
            }
            rt[i] = CGGammaValue(out.0)
            gt[i] = CGGammaValue(out.1)
            bt[i] = CGGammaValue(out.2)
        }
        for d in targetDisplays() {
            if force {
                CGSetDisplayTransferByTable(d, 256, rt, gt, bt)
            } else if !tableMatches(d, rt, gt, bt) {
                ActivityLog.add("macOS había restablecido la tabla de color; se reaplicó")
                CGSetDisplayTransferByTable(d, 256, rt, gt, bt)
            }
        }
        TintOverlay.shared.refresh()
        StripOverlay.shared.refresh()
    }

    /// Compara la tabla activa de la pantalla con la deseada (tolerancia de un nivel de 8 bits).
    private func tableMatches(_ d: CGDirectDisplayID, _ rt: [CGGammaValue], _ gt: [CGGammaValue], _ bt: [CGGammaValue]) -> Bool {
        var r = [CGGammaValue](repeating: 0, count: 256), g = r, b = r
        var n: UInt32 = 0
        guard CGGetDisplayTransferByTable(d, 256, &r, &g, &b, &n) == .success, n == 256 else { return false }
        for i in 0..<256 where abs(r[i] - rt[i]) > 0.004 || abs(g[i] - gt[i]) > 0.004 || abs(b[i] - bt[i]) > 0.004 {
            return false
        }
        return true
    }

    func restore() {
        CGDisplayRestoreColorSyncSettings()
    }

    /// Pantalla integrada; si no hay (iMac, Mac mini), la principal.
    func targetDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        CGGetOnlineDisplayList(16, &ids, &count)
        let builtin = ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) != 0 }
        return builtin.isEmpty ? [CGMainDisplayID()] : Array(builtin)
    }
}

/// Lectura del brillo con la API privada DisplayServices (opcional: si no existe, devuelve nil).
enum Brightness {
    private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32

    private static let getFn: GetFn? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: GetFn.self)
    }()

    static func current() -> Double? {
        guard let fn = getFn, let d = GammaEngine.shared.targetDisplays().first else { return nil }
        var v: Float = 0
        return fn(d, &v) == 0 ? Double(v) : nil
    }
}
