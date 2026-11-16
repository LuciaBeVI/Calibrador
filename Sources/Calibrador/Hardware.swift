import AppKit

/// Informe de solo lectura sobre la pantalla. No puede confirmar un cable flex dañado.
enum HardwareReport {
    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return "(no se pudo ejecutar \(path))" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func text() -> String {
        var out = "DIAGNÓSTICO DE PANTALLA (solo lectura)\n\n"
        for d in GammaEngine.shared.targetDisplays() {
            let cs = CGDisplayCopyColorSpace(d)
            let name = (cs.name as String?) ?? "sin nombre"
            out += "Pantalla \(d): \(CGDisplayPixelsWide(d))×\(CGDisplayPixelsHigh(d)) px, "
            out += CGDisplayIsBuiltin(d) != 0 ? "integrada, " : "externa, "
            out += "perfil de color activo: \(name)\n"
        }
        out += "\n" + run("/usr/sbin/system_profiler", ["SPDisplaysDataType"])
        out += """


        QUÉ MIRAR PRIMERO (software)
        • Ajustes del Sistema > Pantallas > Ajustes avanzados: desactiva True Tone y Night Shift y comprueba si el tinte cambia.
        • Ajustes del Sistema > Pantallas > Preset de color: prueba "Apple XDR/Display P3" o "sRGB".
        • Reinicia en modo seguro (Apple silicon: apaga, mantén el botón de encendido y elige el disco, luego Shift) para descartar software.

        SEÑALES DE QUE ES HARDWARE (cable flex o panel)
        • El tinte cambia al abrir o cerrar la tapa, o al mover la bisagra.
        • El tinte es distinto arriba que abajo, o hay parpadeo y líneas.
        • Aparece igual en capturas de pantalla: si la captura se ve normal en otro dispositivo, el problema es del panel.

        PRUEBA OFICIAL DE APPLE
        Apaga el Mac. Mantén pulsado el botón de encendido hasta que aparezcan las opciones de arranque y pulsa Cmd+D
        para ejecutar Apple Diagnostics. Si da un código, llévalo a un Apple Store o servicio autorizado.
        Con los patrones de prueba de esta app (rojo, verde, azul, blanco, negro) se ven mejor las zonas defectuosas.
        """
        return out
    }
}
