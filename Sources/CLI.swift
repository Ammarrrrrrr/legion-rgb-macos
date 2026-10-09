import AppKit
import Foundation

/// `legionrgb …`: the same executable as the app, run with a subcommand.
enum CLI {
    static let version = "1.1.0"

    private static let commands: Set<String> = [
        "set", "list", "load-profile", "loadProfile", "custom-effect", "customEffect",
        "status", "doctor", "off", "on", "show", "help", "--help", "-h", "--version", "-V",
    ]

    static func handles(_ arguments: [String]) -> Bool {
        guard let first = arguments.first(where: { $0 != "--dry-run" }) else { return false }
        return commands.contains(first)
    }

    private enum Action {
        case profile(Profile)
        case custom(CustomEffect)
        case off
        case on
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run(_ arguments: [String]) -> Int32 {
        var args = arguments
        let dryRun = args.contains("--dry-run")
        args.removeAll { $0 == "--dry-run" }
        let command = args.removeFirst()

        do {
            switch command {
            case "help", "--help", "-h":
                print(usage)
            case "--version", "-V":
                print("legionrgb \(version)")
            case "list":
                for kind in EffectKind.allCases {
                    print(kind.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0) + kind.summary)
                }
            case "status":
                return status()
            case "doctor":
                print("Checking (takes a few seconds)…\n")
                let checks = Diagnostics.run(assumeMissing: args.contains("--assume-missing"))
                print(Diagnostics.report(checks))
                return checks.allSatisfy { $0.state == .ok } ? 0 : 1
            case "set":
                let (profile, savePath) = try parseSet(args)
                if let savePath {
                    try JSON.encode(profile).write(to: URL(fileURLWithPath: savePath), options: .atomic)
                }
                return apply(.profile(profile), dryRun: dryRun)
            case "load-profile", "loadProfile":
                let path = try pathArgument(args)
                return apply(.profile(try JSON.decode(Profile.self, from: URL(fileURLWithPath: path))), dryRun: dryRun)
            case "custom-effect", "customEffect":
                let path = try pathArgument(args)
                var effect = try JSON.decode(CustomEffect.self, from: URL(fileURLWithPath: path))
                effect.name = effect.name ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                return apply(.custom(effect), dryRun: dryRun)
            case "off":
                return apply(.off, dryRun: dryRun)
            case "on":
                return apply(.on, dryRun: dryRun)
            case "show":
                if appIsRunning() {
                    post(["action": "show"])
                } else {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/LegionRGB.app"))
                }
            default:
                print(usage)
                return 2
            }
        } catch {
            fputs("legionrgb: \(error)\n", stderr)
            return 2
        }
        return 0
    }

    // MARK: Applying

    private static func apply(_ action: Action, dryRun: Bool) -> Int32 {
        if !dryRun, appIsRunning() {
            forward(action)
            print("Handed to the running Legion RGB app.")
            return 0
        }

        let device = KeyboardDevice()
        device.dryRun = dryRun
        guard device.connect(), let info = device.info else {
            fputs("legionrgb: \(device.lastError ?? "keyboard controller not found")\n", stderr)
            fputs("legionrgb: run `legionrgb status` to see which ITE devices macOS can see.\n", stderr)
            return 1
        }
        if !dryRun { print("Keyboard: \(info.model) (\(info.usbID))") }

        let engine = EffectEngine(device: device)
        engine.onMessage = { if let message = $0 { fputs("legionrgb: \(message)\n", stderr) } }
        let ongoing: Bool
        let name: String
        switch action {
        case .profile(let profile):
            if !dryRun { remember(profile) }
            engine.apply(profile)
            ongoing = !profile.effect.isBuiltIn
            name = profile.effect.rawValue
        case .custom(let effect):
            engine.play(effect)
            ongoing = true
            name = effect.name ?? "custom effect"
        case .off:
            engine.apply(.off)
            ongoing = false
            name = "off"
        case .on:
            let profile = Settings.load()?.currentProfile ?? .default
            engine.apply(profile)
            ongoing = !profile.effect.isBuiltIn
            name = profile.effect.rawValue
        }

        guard ongoing else {
            engine.waitUntilDone()
            if let error = device.lastError {
                fputs("legionrgb: \(error)\n", stderr)
                return 1
            }
            return 0
        }

        // Software effects live as long as this process, or until Fn+Space picks a preset.
        print("Running \(name). Press Ctrl-C to stop.")
        device.onPresetChange = { preset in
            guard preset != LegionUSB.softwarePreset else { return }
            print("Fn+Space selected keyboard preset \(preset + 1); stopping.")
            engine.stop()
            exit(0)
        }
        let stopAndExit = {
            engine.stop()
            exit(0)
        }
        let signals = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler(handler: stopAndExit)
            source.resume()
            return source
        }
        Thread {
            engine.waitUntilDone()  // a custom effect without should_loop ends by itself
            DispatchQueue.main.async { exit(0) }
        }.start()
        withExtendedLifetime(signals) { dispatchMain() }
    }

    /// Makes a profile set from the terminal the app's current one, as when the app is running.
    private static func remember(_ profile: Profile) {
        var settings = Settings.load() ?? Settings()
        settings.currentProfile = profile
        try? settings.save()
    }

    private static func appIsRunning() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppModel.bundleID)
            .contains { $0.processIdentifier != getpid() }
    }

    private static func forward(_ action: Action) {
        switch action {
        case .profile(let profile):
            post(["action": "profile", "json": String(decoding: (try? JSON.encode(profile)) ?? Data(), as: UTF8.self)])
        case .custom(let effect):
            post(["action": "custom", "json": String(decoding: (try? JSON.encode(effect)) ?? Data(), as: UTF8.self)])
        case .off:
            post(["action": "off"])
        case .on:
            post(["action": "on"])
        }
    }

    private static func post(_ info: [String: String]) {
        DistributedNotificationCenter.default().postNotificationName(
            AppModel.commandNotification, object: nil, userInfo: info, deliverImmediately: true)
    }

    private static func status() -> Int32 {
        print("legionrgb \(version)")
        let device = KeyboardDevice()
        if device.connect(), let info = device.info {
            print("Controller:  \(info.model), USB \(info.usbID) (\(info.product))")
            print("Access:      \(info.overUSB ? "USB control transfers (no Input Monitoring needed)" : "IOHID (needs Input Monitoring)")")
            if let reply = device.probe() { print("Read back:   \(reply)") }
            device.checkPreset()
            if let preset = device.preset {
                print("Fn+Space:    preset \(preset + 1) of 5" + (preset == LegionUSB.softwarePreset ? " (Legion RGB's slot)" : " (the keyboard's own)"))
            }
        } else {
            print("Controller:  not found. \(device.lastError ?? "")")
        }
        print("ITE HID interfaces macOS sees:")
        let interfaces = KeyboardDevice.iteInterfaces()
        for line in interfaces { print("  " + line) }
        if interfaces.isEmpty { print("  none") }
        print("App running: \(appIsRunning() ? "yes" : "no")")
        print("Settings:    \(Settings.url.path)")
        return device.info == nil ? 1 : 0
    }

    // MARK: Parsing

    private static func parseSet(_ args: [String]) throws -> (Profile, String?) {
        var profile = Settings.load()?.currentProfile ?? .default
        profile.id = UUID()
        var effect: EffectKind?
        var savePath: String?
        var i = 0

        func next(_ option: String) throws -> String {
            i += 1
            guard i < args.count else { throw Failure(description: "\(option) needs a value") }
            return args[i]
        }

        while i < args.count {
            let option = args[i]
            switch option {
            case "-e", "--effect":
                let name = try next(option)
                guard let kind = EffectKind.named(name) else {
                    throw Failure(description: "unknown effect \(name); see `legionrgb list`")
                }
                effect = kind
            case "-c", "--colors":
                profile.zones = Profile.zones(fromArray: try parseColors(try next(option)))
            case "-b", "--brightness":
                let value = try next(option)
                switch value.lowercased() {
                case "low", "1": profile.brightness = .low
                case "high", "2": profile.brightness = .high
                default: throw Failure(description: "brightness is Low or High")
                }
            case "-s", "--speed":
                guard let speed = Int(try next(option)), (1...10).contains(speed) else {
                    throw Failure(description: "speed is 1-4 (built-in effects) or 1-10")
                }
                profile.speed = speed
            case "-d", "--direction":
                let value = try next(option)
                guard let direction = Direction.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(value) == .orderedSame }) else {
                    throw Failure(description: "direction is Left or Right")
                }
                profile.direction = direction
            case "--swipe-mode":
                let value = try next(option)
                guard let mode = SwipeMode.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(value) == .orderedSame }) else {
                    throw Failure(description: "swipe mode is Change or Fill")
                }
                profile.options.swipeMode = mode
            case "--clean-with-black":
                profile.options.cleanWithBlack = true
            case "--fps":
                guard let fps = Int(try next(option)), (1...60).contains(fps) else { throw Failure(description: "fps is 1-60") }
                profile.options.ambientFPS = fps
            case "--saturation-boost":
                guard let boost = Double(try next(option)), (0...1).contains(boost) else {
                    throw Failure(description: "saturation boost is 0-1")
                }
                profile.options.saturationBoost = boost
            case "--save":
                savePath = try next(option)
            default:
                throw Failure(description: "unknown option \(option)")
            }
            i += 1
        }

        guard let effect else { throw Failure(description: "set needs -e EFFECT; see `legionrgb list`") }
        profile.effect = effect
        profile.name = nil
        return (profile, savePath)
    }

    /// "255,0,0", twelve numbers, "ff0000" or four hex colors; one color fills every zone.
    private static func parseColors(_ text: String) throws -> [UInt8] {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        var bytes: [UInt8] = []
        if parts.allSatisfy({ UInt8($0) != nil }), parts.count == 3 || parts.count == 12 {
            bytes = parts.map { UInt8($0)! }
        } else if parts.count == 1 || parts.count == 4 {
            for part in parts {
                let hex = part.hasPrefix("#") ? String(part.dropFirst()) : part
                guard hex.count == 6, let value = UInt32(hex, radix: 16) else {
                    throw Failure(description: "colors are 3 or 12 numbers, or 1 or 4 hex colors like ff8000")
                }
                bytes += [UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
            }
        } else {
            throw Failure(description: "colors are 3 or 12 numbers, or 1 or 4 hex colors like ff8000")
        }
        return bytes.count == 3 ? Array([[UInt8]](repeating: bytes, count: 4).joined()) : bytes
    }

    private static func pathArgument(_ args: [String]) throws -> String {
        if let i = args.firstIndex(where: { $0 == "-p" || $0 == "--path" }), i + 1 < args.count {
            return (args[i + 1] as NSString).expandingTildeInPath
        }
        if let first = args.first, !first.hasPrefix("-") { return (first as NSString).expandingTildeInPath }
        throw Failure(description: "needs -p FILE")
    }

    static let usage = """
    legionrgb \(version): 4-zone keyboard lighting for Lenovo Legion laptops on macOS

    Usage:
      legionrgb                        open the app (menu bar icon and window)
      legionrgb --hidden               start the app in the menu bar only
      legionrgb set -e EFFECT [options]
      legionrgb list                   list the effects
      legionrgb load-profile -p FILE   apply a profile (L5P-Keyboard-RGB JSON)
      legionrgb custom-effect -p FILE  play a custom effect (L5P-Keyboard-RGB JSON)
      legionrgb off | on               lights off / back to the current lighting
      legionrgb show                   open the app window
      legionrgb doctor                 setup check: USB map, reset loop, the fix kext, lighting control
      legionrgb status                 show the controller and every ITE device macOS sees

    Options for set (options you leave out keep their current value):
      -e, --effect NAME          Static Breath Smooth Wave Lightning AmbientLight SmoothWave
                                 Swipe Disco Christmas Fade Temperature Ripple
      -c, --colors LIST          255,0,0 | 12 numbers for zones 1-4 | ff8000 | 4 hex colors
      -b, --brightness LEVEL     Low or High
      -s, --speed N              1-4 for Static/Breath/Smooth/Wave, 1-10 for the rest
      -d, --direction DIR        Left or Right
          --swipe-mode MODE      Change or Fill (Swipe, SmoothWave)
          --clean-with-black     clear zones between fills (Fill mode)
          --fps N                Ambient capture rate, 1-60
          --saturation-boost X   Ambient color boost, 0-1
          --save FILE            also write the profile to FILE
      --dry-run                  print the HID reports instead of sending them

    When the app is running, commands are handed to it. Otherwise software effects run
    in the terminal until Ctrl-C.

    Examples:
      legionrgb set -e Static -c ff0000,ff8000,00ff00,0080ff -b High
      legionrgb set -e Wave -s 3 -d Right
      legionrgb set -e SmoothWave -s 4 -b High -d Left
    """
}
