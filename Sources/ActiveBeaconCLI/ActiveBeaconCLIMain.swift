import BeaconCore
import Darwin
import Foundation

private enum CLIError: Error, LocalizedError {
    case usage(String)
    case runtime(String)

    var errorDescription: String? {
        switch self {
        case .usage(let msg), .runtime(let msg):
            return msg
        }
    }
}

private struct ParsedOptions {
    var durationSeconds: Int?
    var untilDate: Date?
    var pulseMode: PulseMode?
    var preventDisplaySleep: Bool?
    var pauseWhenScreenLocked: Bool?
    var onlyWhenTeamsRunning: Bool?
    var disableOnLowBattery: Bool?
    var lowBatteryThresholdPercent: Int?
    var minIdleSeconds: Int?
    var maxIdleSeconds: Int?
    var jsonOutput: Bool = false
}

@MainActor
private final class ShutdownGate {
    private var resumed = false
    private let continuation: CheckedContinuation<Void, Never>
    private let engine: BeaconEngine
    private var signalSources: [DispatchSourceSignal] = []

    init(engine: BeaconEngine, continuation: CheckedContinuation<Void, Never>) {
        self.engine = engine
        self.continuation = continuation
    }

    func register(source: DispatchSourceSignal) {
        signalSources.append(source)
    }

    func finish() {
        guard !resumed else { return }
        resumed = true
        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
        engine.deactivate()
        continuation.resume()
    }
}

@main
struct ActiveBeaconCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            return
        }

        if subcommand == "help" || subcommand == "--help" || subcommand == "-h" {
            printUsage()
            return
        }

        do {
            let remaining = Array(args.dropFirst())
            if subcommand == "extend" {
                try await executeExtend(args: remaining)
            } else {
                let options = try parseOptions(remaining)
                try await execute(subcommand: subcommand, options: options)
            }
        } catch let error as CLIError {
            writeStderr("Error: \(error.localizedDescription)\n")
            if case .usage = error {
                printUsage()
            }
            Darwin.exit(1)
        } catch {
            writeStderr("Error: \(error.localizedDescription)\n")
            Darwin.exit(1)
        }
    }

    private static func executeExtend(args: [String]) async throws {
        var jsonOutput = false
        var durationArg: String?

        for arg in args {
            if arg == "--json" {
                jsonOutput = true
            } else if arg.hasPrefix("-") {
                throw CLIError.usage("Opción desconocida '\(arg)' para extend.")
            } else if durationArg == nil {
                durationArg = arg
            } else {
                throw CLIError.usage("Demasiados argumentos para extend.")
            }
        }

        guard let durationArg else {
            throw CLIError.usage("Debes indicar la duración a extender (ej. `active-beacon extend 15m`).")
        }

        let seconds = try DurationParser.parseDurationSeconds(durationArg)
        let client = ControlSocketClient()
        let response = try client.send(ControlRequest(command: .extend, durationSeconds: seconds))
        try handleResponse(response, json: jsonOutput)
    }

    private static func execute(subcommand: String, options: ParsedOptions) async throws {
        let client = ControlSocketClient()

        switch subcommand {
        case "on":
            let request = makeRequest(command: .on, options: options)
            let response = try await sendWithAutoLaunch(client: client, request: request)
            try handleResponse(response, json: options.jsonOutput)

        case "off":
            let response = try client.send(ControlRequest(command: .off))
            try handleResponse(response, json: options.jsonOutput)

        case "toggle":
            let request = makeRequest(command: .toggle, options: options)
            let response = try await sendWithAutoLaunch(client: client, request: request)
            try handleResponse(response, json: options.jsonOutput)

        case "status":
            do {
                let response = try client.send(ControlRequest(command: .status))
                try handleResponse(response, json: options.jsonOutput)
            } catch ControlSocketError.notRunning {
                if options.jsonOutput {
                    let offline: [String: Any] = ["running": false, "isActive": false]
                    if let data = try? JSONSerialization.data(withJSONObject: offline, options: [.prettyPrinted, .sortedKeys]),
                       let str = String(data: data, encoding: .utf8) {
                        print(str)
                    }
                } else {
                    print("Active Beacon (app de barra de menú): no está en ejecución.")
                    print("Usa `active-beacon on` para iniciarlo o `active-beacon run` para ejecutar en primer plano.")
                }
            }

        case "config":
            let request = makeRequest(command: .config, options: options)
            let response = try client.send(request)
            try handleResponse(response, json: options.jsonOutput)

        case "quit":
            do {
                let response = try client.send(ControlRequest(command: .quit))
                try handleResponse(response, json: options.jsonOutput)
            } catch ControlSocketError.notRunning {
                print("Active Beacon no estaba en ejecución.")
            }

        case "run":
            try await runStandalone(options: options)

        default:
            throw CLIError.usage("Comando desconocido '\(subcommand)'.")
        }
    }

    private static func makeRequest(command: ControlCommand, options: ParsedOptions) -> ControlRequest {
        let isoString: String?
        if let untilDate = options.untilDate {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            isoString = formatter.string(from: untilDate)
        } else {
            isoString = nil
        }

        return ControlRequest(
            command: command,
            durationSeconds: options.durationSeconds,
            untilISO8601: isoString,
            pulseMode: options.pulseMode,
            preventDisplaySleep: options.preventDisplaySleep,
            pauseWhenScreenLocked: options.pauseWhenScreenLocked,
            minIdleSeconds: options.minIdleSeconds,
            maxIdleSeconds: options.maxIdleSeconds,
            onlyWhenTeamsRunning: options.onlyWhenTeamsRunning,
            disableOnLowBattery: options.disableOnLowBattery,
            lowBatteryThresholdPercent: options.lowBatteryThresholdPercent
        )
    }

    private static func sendWithAutoLaunch(client: ControlSocketClient, request: ControlRequest) async throws -> ControlResponse {
        do {
            return try client.send(request)
        } catch ControlSocketError.notRunning {
            guard let appPath = findAppBundlePath() else {
                throw CLIError.runtime(
                    "ActiveBeacon.app no está en ejecución y no se encontró el bundle.\n" +
                    "Ejecuta `./scripts/install.sh` o usa `active-beacon run` para modo terminal."
                )
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-g", "-a", appPath]
            try process.run()
            process.waitUntilExit()

            let deadline = Date().addingTimeInterval(3.0)
            while Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
                if let response = try? client.send(request) {
                    return response
                }
            }
            throw CLIError.runtime("Se inició ActiveBeacon.app pero no respondió a tiempo en el socket.")
        }
    }

    private static func findAppBundlePath() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let executableDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path

        let candidates = [
            "/Applications/ActiveBeacon.app",
            "\(home)/Applications/ActiveBeacon.app",
            "\(executableDir)/ActiveBeacon.app"
        ]

        return candidates.first { fm.fileExists(atPath: $0) }
    }

    private static func handleResponse(_ response: ControlResponse, json: Bool) throws {
        if json {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(response)
            if let str = String(data: data, encoding: .utf8) {
                print(str)
            }
            if !response.ok {
                throw CLIError.runtime(response.message ?? "Error en la operación.")
            }
            return
        }

        if let message = response.message {
            print(message)
        }
        if let status = response.status {
            printStatusSummary(status)
        }
        if !response.ok {
            throw CLIError.runtime(response.message ?? "Error en la operación.")
        }
    }

    private static func printStatusSummary(_ status: BeaconStatus) {
        let stateText: String
        if status.isPausedForScreenLock {
            stateText = "Pausado (pantalla bloqueada)"
        } else if status.isPausedForTeamsNotRunning {
            stateText = "Pausado (Teams cerrado)"
        } else if status.isActive {
            stateText = "Activo"
        } else {
            stateText = "Inactivo"
        }

        print("Estado:         \(stateText)")
        print("Modo de pulso:  \(status.pulseMode.displayName)")
        print("Anti-reposo:    \(status.preventDisplaySleep ? "Sí" : "No")")
        print("Solo con Teams: \(status.onlyWhenTeamsRunning ? "Sí" : "No") (Teams: \(status.isTeamsRunning ? "Abierto" : "Cerrado"))")
        if let battery = status.batteryPercent {
            let powerSource = status.isOnBatteryPower ? "batería" : "corriente"
            let autoOff = status.disableOnLowBattery ? "auto-apagado ≤\(status.lowBatteryThresholdPercent)%" : "sin límite"
            print("Batería:        \(battery)% (\(powerSource), \(autoOff))")
        }
        print("Intervalo:      \(status.minIdleSeconds)s – \(status.maxIdleSeconds)s")
        print("Inactividad:    \(Int(status.idleSeconds))s")
        print("Pulsos:         \(status.pulseCount)")
        if let elapsed = status.sessionElapsedSeconds {
            print("Sesión:         \(DurationParser.formatCompactRemaining(elapsed))")
        }
        if let remaining = status.remainingSeconds {
            print("Restante:       \(DurationParser.formatRemaining(remaining))")
        } else if status.isActive {
            print("Duración:       Indefinida")
        }
        print("Accesibilidad:  \(status.accessibilityGranted ? "Concedida" : "Pendiente (requerida para pulsos HID)")")
    }

    @MainActor
    private static func runStandalone(options: ParsedOptions) async throws {
        let engine = BeaconEngine()

        var config = engine.config
        if let mode = options.pulseMode { config.pulseMode = mode }
        if let prevent = options.preventDisplaySleep { config.preventDisplaySleep = prevent }
        if let pause = options.pauseWhenScreenLocked { config.pauseWhenScreenLocked = pause }
        if let onlyTeams = options.onlyWhenTeamsRunning { config.onlyWhenTeamsRunning = onlyTeams }
        if let lowBat = options.disableOnLowBattery { config.disableOnLowBattery = lowBat }
        if let threshold = options.lowBatteryThresholdPercent { config.lowBatteryThresholdPercent = threshold }
        if let minIdle = options.minIdleSeconds { config.minIdleSeconds = minIdle }
        if let maxIdle = options.maxIdleSeconds { config.maxIdleSeconds = maxIdle }
        engine.updateConfig(config)

        if !engine.accessibilityGranted {
            writeStderr("Aviso: Permiso de Accesibilidad no concedido. Los pulsos HID no tendrán efecto hasta habilitarlo en Ajustes del Sistema > Privacidad y seguridad > Accesibilidad.\n")
        }

        engine.activate(forSeconds: options.durationSeconds, until: options.untilDate)
        print("Active Beacon ejecutándose en primer plano (Ctrl+C para detener).")
        printStatusSummary(engine.statusSnapshot())

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = ShutdownGate(engine: engine, continuation: continuation)

            engine.onStateChanged = {
                if !engine.isActive {
                    gate.finish()
                }
            }

            signal(SIGINT, SIG_IGN)
            signal(SIGTERM, SIG_IGN)

            let sigintSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
            gate.register(source: sigintSource)
            sigintSource.setEventHandler {
                Task { @MainActor in
                    print("\nDeteniendo Active Beacon...")
                    gate.finish()
                }
            }
            sigintSource.resume()

            let sigtermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
            gate.register(source: sigtermSource)
            sigtermSource.setEventHandler {
                Task { @MainActor in
                    print("\nDeteniendo Active Beacon...")
                    gate.finish()
                }
            }
            sigtermSource.resume()
        }
    }

    private static func parseOptions(_ args: [String]) throws -> ParsedOptions {
        var opts = ParsedOptions()
        var i = 0

        func nextValue(for flag: String) throws -> String {
            i += 1
            guard i < args.count else {
                throw CLIError.usage("Falta el valor para \(flag).")
            }
            return args[i]
        }

        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--for":
                let val = try nextValue(for: arg)
                opts.durationSeconds = try DurationParser.parseDurationSeconds(val)
            case "--until":
                let val = try nextValue(for: arg)
                opts.untilDate = try DurationParser.parseNextClockTime(val)
            case "--mode":
                let val = try nextValue(for: arg).lowercased()
                guard let mode = PulseMode(rawValue: val) else {
                    throw CLIError.usage("Modo inválido '\(val)'. Usa 'mouse' o 'key'.")
                }
                opts.pulseMode = mode
            case "--min-idle":
                let val = try nextValue(for: arg)
                guard let sec = Int(val) else {
                    throw CLIError.usage("Valor inválido para --min-idle: '\(val)'.")
                }
                opts.minIdleSeconds = sec
            case "--max-idle":
                let val = try nextValue(for: arg)
                guard let sec = Int(val) else {
                    throw CLIError.usage("Valor inválido para --max-idle: '\(val)'.")
                }
                opts.maxIdleSeconds = sec
            case "--display-sleep":
                opts.preventDisplaySleep = true
            case "--no-display-sleep":
                opts.preventDisplaySleep = false
            case "--pause-on-lock":
                opts.pauseWhenScreenLocked = true
            case "--no-pause-on-lock":
                opts.pauseWhenScreenLocked = false
            case "--only-teams":
                opts.onlyWhenTeamsRunning = true
            case "--no-only-teams":
                opts.onlyWhenTeamsRunning = false
            case "--low-battery":
                opts.disableOnLowBattery = true
            case "--no-low-battery":
                opts.disableOnLowBattery = false
            case "--low-battery-threshold":
                let val = try nextValue(for: arg)
                guard let pct = Int(val) else {
                    throw CLIError.usage("Valor inválido para --low-battery-threshold: '\(val)'.")
                }
                opts.lowBatteryThresholdPercent = pct
            case "--json":
                opts.jsonOutput = true
            default:
                throw CLIError.usage("Opción desconocida '\(arg)'.")
            }
            i += 1
        }

        if opts.durationSeconds != nil && opts.untilDate != nil {
            throw CLIError.usage("No puedes combinar --for y --until al mismo tiempo.")
        }

        return opts
    }

    private static func writeStderr(_ text: String) {
        if let data = text.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }

    private static func printUsage() {
        print("""
        active-beacon — Mantiene tu sesión de macOS y Microsoft Teams activa cuando lo necesites

        USO:
          active-beacon <comando> [opciones]

        COMANDOS:
          on         Activa el beacon (inicia ActiveBeacon.app si no está abierta)
          off        Desactiva el beacon manteniendo la app en la barra de menú
          toggle     Alterna entre activo e inactivo
          extend     Extiende la sesión actual (ej. `active-beacon extend 15m`)
          status     Muestra el estado actual de la app
          config     Actualiza la configuración de la app en ejecución
          run        Ejecuta el beacon directamente en la terminal (sin GUI)
          quit       Cierra ActiveBeacon.app por completo
          help       Muestra esta ayuda

        OPCIONES:
          --for <duración>             Activa por un tiempo (ej. 30m, 1h, 1h30m, 45s)
          --until <HH:MM>              Activa hasta una hora 24h (ej. 18:00)
          --mode <mouse|key>           Estrategia de pulso: 'mouse' (±1px) o 'key' (F18)
          --min-idle <seg>             Mínimo de segundos inactivo antes de pulsar (10–270)
          --max-idle <seg>             Máximo de segundos inactivo antes de pulsar (10–270)
          --display-sleep              Evita que se apague la pantalla (por defecto)
          --no-display-sleep           Permite que la pantalla se apague
          --pause-on-lock              Pausa si bloqueas la pantalla (por defecto)
          --no-pause-on-lock           No pausa al bloquear pantalla
          --only-teams                 Pausa si Microsoft Teams no está abierto
          --no-only-teams              Funciona aunque Teams esté cerrado (por defecto)
          --low-battery                Desactiva automáticamente con batería baja
          --no-low-battery             No desactiva por batería baja (por defecto)
          --low-battery-threshold <%>  Umbral de batería baja (5–50, por defecto 20)
          --json                       Salida en formato JSON (para status/comandos IPC)
        """)
    }
}
