import Foundation

/// The effects of L5P-Keyboard-RGB, ported. `play` runs on the effect thread and only
/// returns once the effect is done or `lights.stop` fires.
enum EffectPlayer {
    private static let black = [UInt8](repeating: 0, count: 12)

    static func play(_ profile: Profile, on k: Lights) {
        k.onMessage?(nil)
        if profile.effect.isBuiltIn {
            k.state.speed = UInt8(min(max(profile.speed, 1), 4))
        } else {
            // Everything that is not built in rewrites static colors.
            k.state.effect = .staticColor
        }
        k.state.brightness = profile.brightness.hardwareValue
        let speed = max(profile.speed, 1)

        switch profile.effect {
        case .staticColor:
            k.state.effect = .staticColor
            k.state.colors = profile.rgbArray
            k.refresh()
        case .breath:
            k.state.effect = .breath
            k.state.colors = profile.rgbArray
            k.refresh()
        case .smooth:
            k.state.effect = .smooth
            k.refresh()
        case .wave:
            k.state.effect = .wave(profile.direction)
            k.refresh()
        case .lightning:
            lightning(profile.rgbArray, k, speed)
        case .ambientLight:
            ambient(profile.options, k)
        case .smoothWave:
            swipe([255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 0, 255], profile, k, speed)
        case .swipe:
            swipe(profile.rgbArray, profile, k, speed)
        case .disco:
            disco(k, speed)
        case .christmas:
            christmas(k)
        case .fade:
            fade(profile.rgbArray, k, speed)
        case .temperature:
            temperature(k)
        case .ripple:
            ripple(profile.rgbArray, k, speed)
        }
    }

    static func play(_ effect: CustomEffect, on k: Lights) {
        k.onMessage?(nil)
        k.state.effect = .staticColor
        guard !effect.steps.isEmpty else { return }
        repeat {
            for step in effect.steps {
                k.state.brightness = min(max(step.brightness, 1), 2)
                switch step.stepType {
                case .set:
                    k.setColors(step.rgbArray)
                case .transition:
                    k.transition(to: step.rgbArray, steps: step.steps, delay: step.delayBetweenSteps)
                }
                if !k.stop.sleep(ms: step.sleep) { return }
            }
        } while effect.shouldLoop && !k.stop.isStopped
    }

    private static func lightning(_ colors: [UInt8], _ k: Lights, _ speed: Int) {
        while !k.stop.isStopped {
            let zone = Int.random(in: 0..<4)
            var frame = black
            frame.replaceSubrange(zone * 3..<zone * 3 + 3, with: colors[zone * 3..<zone * 3 + 3])
            k.setColors(frame)
            k.transition(to: black, steps: Int.random(in: 50...200) / speed, delay: 5)
            k.stop.sleep(ms: Int.random(in: 100...2000))
        }
    }

    private static func swipe(_ colors: [UInt8], _ profile: Profile, _ k: Lights, _ speed: Int) {
        let steps = 150 / speed
        let order = profile.direction == .left ? Array(0..<4) : Array((0..<4).reversed())
        var rotating = colors
        var filled = black

        while !k.stop.isStopped {
            switch profile.options.swipeMode {
            case .change:
                // Upstream rotates right for Left and left for Right.
                rotating = profile.direction == .left
                    ? Array(rotating[9...] + rotating[..<9])
                    : Array(rotating[3...] + rotating[..<3])
                k.transition(to: rotating, steps: steps, delay: 10)
            case .fill:
                for source in order {
                    for zone in order {
                        filled.replaceSubrange(zone * 3..<zone * 3 + 3, with: colors[source * 3..<source * 3 + 3])
                        if !k.transition(to: filled, steps: steps, delay: 1) { return }
                    }
                    if profile.options.cleanWithBlack {
                        for zone in order {
                            filled.replaceSubrange(zone * 3..<zone * 3 + 3, with: [0, 0, 0])
                            if !k.transition(to: filled, steps: steps, delay: 1) { return }
                        }
                    }
                }
            }
            k.stop.sleep(ms: 20)
        }
    }

    private static func disco(_ k: Lights, _ speed: Int) {
        let palette: [[UInt8]] = [[255, 0, 0], [255, 255, 0], [0, 255, 0], [0, 255, 255], [0, 0, 255], [255, 0, 255]]
        while !k.stop.isStopped {
            k.setZone(Int.random(in: 0..<4), to: palette.randomElement()!)
            k.stop.sleep(ms: 2000 / (speed * 4))
        }
    }

    private static func christmas(_ k: Lights) {
        let palette: [[UInt8]] = [[255, 10, 10], [255, 255, 20], [30, 255, 30], [70, 70, 255]]
        var last = -1
        while !k.stop.isStopped {
            var pattern = Int.random(in: 0..<4)
            while pattern == last { pattern = Int.random(in: 0..<4) }
            last = pattern

            switch pattern {
            case 0:
                // Whole keyboard steps through the palette.
                for _ in 0..<3 {
                    for color in palette {
                        k.setAll(color)
                        if !k.stop.sleep(ms: 500) { return }
                    }
                }
            case 1:
                // Two palette colors blink in turn.
                let first = Int.random(in: 0..<4)
                var second = Int.random(in: 0..<4)
                while second == first { second = Int.random(in: 0..<4) }
                for _ in 0..<4 {
                    k.setAll(palette[first])
                    if !k.stop.sleep(ms: 400) { return }
                    k.setAll(palette[second])
                    if !k.stop.sleep(ms: 400) { return }
                }
            case 2:
                // Each color fills in zone by zone, then drains to black.
                k.transition(to: black, steps: 100, delay: 1)
                let order = Bool.random() ? Array(0..<4) : Array((0..<4).reversed())
                var frame = black
                for color in palette {
                    for zone in order {
                        frame.replaceSubrange(zone * 3..<zone * 3 + 3, with: color)
                        if !k.transition(to: frame, steps: 100, delay: 1) { return }
                    }
                    for zone in order {
                        frame.replaceSubrange(zone * 3..<zone * 3 + 3, with: [0, 0, 0])
                        if !k.transition(to: frame, steps: 100, delay: 1) { return }
                    }
                }
            default:
                // White on alternating zones.
                let a: [UInt8] = [255, 255, 255, 0, 0, 0, 255, 255, 255, 0, 0, 0]
                let b: [UInt8] = [0, 0, 0, 255, 255, 255, 0, 0, 0, 255, 255, 255]
                for _ in 0..<4 {
                    k.transition(to: a, steps: 30, delay: 1)
                    if !k.stop.sleep(ms: 400) { return }
                    k.transition(to: b, steps: 30, delay: 1)
                    if !k.stop.sleep(ms: 400) { return }
                }
            }
        }
    }

    /// Upstream watches key presses only; any input (keys, trackpad, mouse) counts here.
    private static func fade(_ colors: [UInt8], _ k: Lights, _ speed: Int) {
        let timeout = 20.0 / Double(speed)
        let started = Date()
        var lit = false
        while !k.stop.isStopped {
            // The countdown also starts with the effect, so it begins lit.
            if min(Sensors.idleSeconds(), Date().timeIntervalSince(started)) < timeout {
                if !lit {
                    k.setColors(colors)
                    lit = true
                }
                k.stop.sleep(ms: 20)
            } else if lit {
                k.transition(to: black, steps: 230, delay: 3, interrupt: { Sensors.idleSeconds() < 0.3 })
                lit = false
            } else {
                k.stop.sleep(ms: 20)
            }
        }
    }

    private static func temperature(_ k: Lights) {
        guard let smc = SMC() else {
            k.onMessage?("Temperature: could not open the SMC.")
            k.stop.waitUntilStopped()
            return
        }
        let cool: [Double] = [0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 255, 0]
        let hot: [Double] = [255, 0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0]
        while !k.stop.isStopped {
            if let celsius = smc.cpuTemperature() {
                // Same curve as upstream: 20 °C is fully green, ~82 °C fully red.
                let amount = max(celsius - 20, 0) / 100 * 1.6
                let target = (0..<12).map { UInt8(clamping: Int((hot[$0] - cool[$0]) * amount + cool[$0])) }
                k.transition(to: target, steps: 5, delay: 1)
            }
            k.stop.sleep(ms: 200)
        }
    }

    private static func ripple(_ colors: [UInt8], _ k: Lights, _ speed: Int) {
        enum Move { case center, left, right, off }

        let permissionHint = "Ripple needs Input Monitoring: System Settings > Privacy & Security > Input Monitoring > Legion RGB."
        if !KeyMonitor.hasAccess { k.onMessage?(permissionHint) }
        let monitor = KeyMonitor()
        guard monitor.start() else {
            k.onMessage?(permissionHint)
            k.setColors(colors)
            k.stop.waitUntilStopped()
            return
        }
        defer { monitor.stop() }

        var pressed = [Set<UInt16>](repeating: [], count: 4)
        var zones = [Move](repeating: .off, count: 4)
        var lastStep = Date()
        let stepInterval = Double(200 / speed) / 1000

        while !k.stop.isStopped {
            for event in monitor.drain() {
                guard let zone = KeyZones.zone(of: event.code) else { continue }
                if event.down { pressed[zone].insert(event.code) } else { pressed[zone].remove(event.code) }
            }

            if Date().timeIntervalSince(lastStep) > stepInterval {
                lastStep = Date()
                var next = [Move](repeating: .off, count: 4)
                for (i, move) in zones.enumerated() {
                    if move == .left, i > 0 { next[i - 1] = .left }
                    if move == .right, i < 3 { next[i + 1] = .right }
                }
                for (i, move) in zones.enumerated() where move == .center {
                    if i > 0 { next[i - 1] = .left }
                    if i < 3 { next[i + 1] = .right }
                }
                zones = next
            }
            for i in 0..<4 where !pressed[i].isEmpty { zones[i] = .center }

            var frame = black
            for i in 0..<4 where zones[i] != .off {
                frame.replaceSubrange(i * 3..<i * 3 + 3, with: colors[i * 3..<i * 3 + 3])
            }
            k.transition(to: frame, steps: 20, delay: 0)
            k.stop.sleep(ms: 50)
        }
    }

    private static func ambient(_ options: EffectOptions, _ k: Lights) {
        let fps = min(max(options.ambientFPS, 1), 60)
        let sampler = ScreenSampler()
        guard sampler.start(fps: fps) else {
            k.onMessage?("Ambient: \(sampler.error ?? "screen capture failed"). Allow Legion RGB under System Settings > Privacy & Security > Screen & System Audio Recording.")
            k.stop.waitUntilStopped()
            return
        }
        defer { sampler.stop() }
        while !k.stop.isStopped {
            if let colors = sampler.latest {
                k.setColors(saturate(colors, by: min(max(options.saturationBoost, 0), 1)))
            }
            k.stop.sleep(ms: 1000 / fps)
        }
    }

    /// Pushes each zone's HSV saturation toward full by `amount` (0...1).
    private static func saturate(_ colors: [UInt8], by amount: Double) -> [UInt8] {
        guard amount > 0 else { return colors }
        var out = colors
        for zone in 0..<4 {
            let r = Double(colors[zone * 3]) / 255, g = Double(colors[zone * 3 + 1]) / 255, b = Double(colors[zone * 3 + 2]) / 255
            let maxC = max(r, g, b), minC = min(r, g, b)
            guard maxC > 0 else { continue }
            let s = (maxC - minC) / maxC
            let boosted = s + (1 - s) * amount
            // Scale each channel's distance from the max to reach the new saturation.
            let newMin = maxC * (1 - boosted)
            let scale = maxC - minC > 0 ? (maxC - newMin) / (maxC - minC) : 0
            for c in 0..<3 {
                let v = Double(colors[zone * 3 + c]) / 255
                let adjusted = maxC - (maxC - v) * scale
                out[zone * 3 + c] = UInt8(clamping: Int((adjusted * 255).rounded()))
            }
        }
        return out
    }
}

/// Runs one effect at a time on its own thread (upstream's effect manager).
final class EffectEngine {
    let device: KeyboardDevice
    var onMessage: ((String?) -> Void)?

    private var current: (lights: Lights, done: DispatchSemaphore)?
    private var lastState = HardwareState()

    init(device: KeyboardDevice) {
        self.device = device
    }

    func apply(_ profile: Profile) {
        run { EffectPlayer.play(profile, on: $0) }
    }

    func play(_ effect: CustomEffect) {
        run { EffectPlayer.play(effect, on: $0) }
    }

    func stop() {
        guard let current else { return }
        current.lights.stop.stop()
        _ = current.done.wait(timeout: .now() + 3)
        lastState = current.lights.state
        self.current = nil
    }

    /// Blocks until the running effect ends by itself (built-in effects end right away).
    func waitUntilDone() {
        guard let current else { return }
        current.done.wait()
        current.done.signal()
    }

    private func run(_ body: @escaping (Lights) -> Void) {
        stop()
        let lights = Lights(device: device, stop: StopToken(), state: lastState)
        lights.onMessage = { [weak self] message in
            DispatchQueue.main.async { self?.onMessage?(message) }
        }
        let done = DispatchSemaphore(value: 0)
        current = (lights, done)
        let thread = Thread {
            body(lights)
            done.signal()
        }
        thread.name = "Legion RGB effect"
        thread.qualityOfService = .userInitiated
        thread.start()
    }
}

extension HardwareState {
    /// The first frame of a profile, for the preview while nothing is being sent.
    init(previewing profile: Profile) {
        self.init()
        brightness = profile.brightness.hardwareValue
        speed = UInt8(min(max(profile.speed, 1), 4))
        colors = profile.rgbArray
        switch profile.effect {
        case .breath: effect = .breath
        case .smooth: effect = .smooth
        case .wave: effect = .wave(profile.direction)
        default: effect = .staticColor
        }
    }
}
