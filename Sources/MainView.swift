import AppKit
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: AppModel
    @State private var newProfileName = ""

    private var effect: EffectKind { model.profile.effect }

    var body: some View {
        Form {
            Section {
                KeyboardPreview(live: model.live, off: model.lightsOff, keyboardPreset: model.followingPreset)
                DeviceStatus()
            }

            if model.device == nil || model.resetting || model.setupChecks != nil {
                SetupCheckSection()
            }

            Section("Effect") {
                EffectGrid(selection: $model.profile.effect)
                Text(effect.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if effect.takesColors {
                Section("Colors") {
                    ZoneColors(zones: $model.profile.zones)
                    QuickColors { model.setAllZones($0) }
                }
            }

            Section("Settings") {
                Picker("Brightness", selection: $model.profile.brightness) {
                    ForEach(Brightness.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if effect.takesDirection {
                    Picker("Direction", selection: $model.profile.direction) {
                        ForEach(Direction.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if effect.takesSpeed {
                    LabeledContent("Speed") {
                        HStack {
                            Slider(value: speed, in: Double(effect.speedRange.lowerBound)...Double(effect.speedRange.upperBound), step: 1)
                            Text("\(Int(speed.wrappedValue))")
                                .monospacedDigit()
                                .frame(width: 22, alignment: .trailing)
                        }
                    }
                }
                if effect == .swipe || effect == .smoothWave {
                    Picker("Swipe mode", selection: $model.profile.options.swipeMode) {
                        ForEach(SwipeMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Clean with black", isOn: $model.profile.options.cleanWithBlack)
                        .disabled(model.profile.options.swipeMode != .fill)
                }
                if effect == .ambientLight {
                    LabeledContent("Frames per second") {
                        Stepper("\(model.profile.options.ambientFPS)", value: $model.profile.options.ambientFPS, in: 1...60)
                    }
                    LabeledContent("Saturation boost") {
                        Slider(value: $model.profile.options.saturationBoost, in: 0...1)
                    }
                }
            }

            if let message = model.message {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                FnSpaceStrip(current: model.keyboardPreset)
            } header: {
                Text("Fn+Space")
            } footer: {
                Text("Fn+Space steps through the keyboard's five presets. Preset 4 holds Legion RGB's lighting: changing anything here switches the keyboard to it. On presets 1, 2, 3 and 5 the keyboard shows its own stored lighting and the app stays off the keys.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("Profiles") {
                HStack {
                    TextField("Name", text: $newProfileName, prompt: Text("Save the current lighting as…"))
                        .labelsHidden()
                        .onSubmit(saveProfile)
                    Button("Save", action: saveProfile)
                        .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(model.savedProfiles) { saved in
                    ProfileRow(profile: saved)
                }
                Button("Import Profile…") { model.importProfiles() }
            }

            Section("Custom Effects") {
                ForEach(model.customEffects) { effect in
                    CustomEffectRow(effect: effect)
                }
                Button("Import Custom Effect…") { model.importCustomEffects() }
            }

            Section("General") {
                Toggle("Lights off", isOn: Binding(get: { model.lightsOff }, set: { model.setLightsOff($0) }))
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                LabeledContent("Setup check") {
                    Button("Run") { model.runSetupCheck() }
                        .disabled(model.checkingSetup)
                }
                LabeledContent("Settings file") {
                    Button(Settings.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Settings.url])
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var speed: Binding<Double> {
        Binding(
            get: { Double(min(max(model.profile.speed, effect.speedRange.lowerBound), effect.speedRange.upperBound)) },
            set: { model.profile.speed = Int($0) })
    }

    private func saveProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        model.saveProfile(named: name)
        newProfileName = ""
    }
}

struct DeviceStatus: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(model.device == nil || model.resetting ? Color.orange : Color.green)
                .frame(width: 9, height: 9)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                if let device = model.device {
                    Text(model.resetting ? "Controller keeps resetting" : "\(device.model) 4-zone controller")
                        .font(.headline)
                    Text(model.resetting
                         ? "macOS resets it every second or so; see the setup check below."
                         : "\(device.product) · USB \(device.usbID)" + (model.keyboardPreset.map { " · Fn+Space preset \($0 + 1)" } ?? ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Keyboard controller not found")
                        .font(.headline)
                    Text(model.deviceError ?? "macOS does not see the ITE RGB controller (USB 048d:c9xx). The setup check below shows what is missing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button(model.device == nil ? "Try Again" : "Re-apply") { model.reapply() }
                .help(model.device == nil ? "Look for the controller again" : "Send the lighting again, e.g. after Fn+Space")
        }
    }
}

/// The five Fn+Space presets, the current one highlighted; preset 4 is Legion RGB's.
struct FnSpaceStrip: View {
    let current: Int?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<5, id: \.self) { preset in
                let selected = preset == current
                VStack(spacing: 1) {
                    Text("\(preset + 1)")
                        .font(.headline)
                    Text(preset == LegionUSB.softwarePreset ? "Legion RGB" : "keyboard")
                        .font(.caption2)
                        .foregroundStyle(selected ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.05)))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            }
        }
        .padding(.vertical, 2)
    }
}

struct SetupCheckSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section("Setup check") {
            if model.checkingSetup {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking the USB map, the reset loop and the controller…")
                        .foregroundStyle(.secondary)
                }
            } else if let checks = model.setupChecks {
                ForEach(checks.indices, id: \.self) { i in
                    CheckRow(check: checks[i])
                }
            }
            HStack {
                Button(model.setupChecks == nil ? "Run Setup Check" : "Check Again") { model.runSetupCheck() }
                    .disabled(model.checkingSetup)
                if let checks = model.setupChecks {
                    Button("Copy Report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Diagnostics.report(checks), forType: .string)
                    }
                }
                Spacer()
                Button("Open Guide") { NSWorkspace.shared.open(Diagnostics.guideURL) }
                    .buttonStyle(.link)
            }
        }
    }
}

struct CheckRow: View {
    let check: Diagnostics.Check

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.system(size: 15))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(check.title)
                    .font(.headline)
                // Indented lines are commands to copy.
                ForEach(Array(check.detail.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                    let command = line.hasPrefix("  ")
                    Text(command ? line.trimmingCharacters(in: .whitespaces) : String(line))
                        .font(command ? .system(.caption, design: .monospaced) : .caption)
                        .foregroundStyle(command ? .primary : .secondary)
                        .padding(command ? 6 : 0)
                        .background(command ? RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)) : nil)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var symbol: String {
        switch check.state {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch check.state {
        case .ok: .green
        case .warning: .orange
        case .failed: .red
        }
    }
}

struct KeyboardPreview: View {
    @ObservedObject var live: LivePreview
    let off: Bool
    /// Set while the keyboard shows its own Fn+Space preset (colors unknown to the app).
    var keyboardPreset: Int?

    var body: some View {
        let state = live.state
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: off || state.effect == .staticColor)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { zone in
                    let color = zoneColor(zone, state: state, time: time)
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(color)
                        .shadow(color: color.opacity(0.7), radius: 9)
                        .overlay(alignment: .bottomLeading) {
                            Text("\(zone + 1)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.55))
                                .padding(6)
                        }
                }
            }
            .frame(height: 64)
            .overlay {
                if let keyboardPreset {
                    VStack(spacing: 2) {
                        Text("Keyboard preset \(keyboardPreset + 1)")
                            .font(.headline)
                        Text("Fn+Space to preset 4, or change anything here, for Legion RGB")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.white)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.09)))
        }
        .padding(.vertical, 4)
    }

    private func zoneColor(_ zone: Int, state: HardwareState, time: Double) -> Color {
        if off || keyboardPreset != nil { return Color(white: 0.16) }
        let level = state.brightness >= 2 ? 1.0 : 0.8
        let speed = Double(state.speed)
        switch state.effect {
        case .smooth:
            return Color(hue: (time * 0.04 * speed).truncatingRemainder(dividingBy: 1), saturation: 1, brightness: level)
        case .wave(let direction):
            let offset = Double(direction == .left ? zone : 3 - zone) * 0.12
            return Color(hue: (time * 0.06 * speed + offset).truncatingRemainder(dividingBy: 1), saturation: 1, brightness: level)
        case .breath:
            return rgb(state.colors, zone, level * (0.55 + 0.45 * sin(time * speed * 1.6)))
        case .staticColor:
            return rgb(state.colors, zone, level)
        }
    }

    private func rgb(_ colors: [UInt8], _ zone: Int, _ level: Double) -> Color {
        let c = colors.count >= 12 ? Array(colors[zone * 3..<zone * 3 + 3]) : [0, 0, 0]
        let dark = 0.16
        func mix(_ v: UInt8) -> Double { max(Double(v) / 255 * level, dark * (1 - Double(v) / 255)) }
        return Color(.sRGB, red: mix(c[0]), green: mix(c[1]), blue: mix(c[2]))
    }
}

struct EffectGrid: View {
    @Binding var selection: EffectKind

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            group("Run by the keyboard", EffectKind.allCases.filter(\.isBuiltIn), columns: 4)
            group("Animated by Legion RGB while it runs", EffectKind.allCases.filter { !$0.isBuiltIn }, columns: 3)
        }
        .padding(.vertical, 2)
    }

    private func group(_ title: String, _ kinds: [EffectKind], columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(kinds) { tile($0) }
            }
        }
    }

    private func tile(_ kind: EffectKind) -> some View {
        let selected = kind == selection
        return Button {
            selection = kind
        } label: {
            VStack(spacing: 5) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 17))
                    .frame(height: 20)
                Text(kind.title)
                    .font(.caption)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05)))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(kind.summary)
    }
}

struct ZoneColors: View {
    @Binding var zones: [Zone]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(zones.indices, id: \.self) { i in
                VStack(spacing: 6) {
                    ColorPicker("Zone \(i + 1)", selection: color(i), supportsOpacity: false)
                        .labelsHidden()
                        .controlSize(.large)
                        .disabled(!zones[i].enabled)
                    Toggle("Zone \(i + 1)", isOn: $zones[i].enabled)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 2)
    }

    private func color(_ i: Int) -> Binding<CGColor> {
        Binding(
            get: {
                let c = zones[i].rgb
                return CGColor(srgbRed: CGFloat(c[0]) / 255, green: CGFloat(c[1]) / 255, blue: CGFloat(c[2]) / 255, alpha: 1)
            },
            set: { new in
                guard let srgb = NSColor(cgColor: new)?.usingColorSpace(.sRGB) else { return }
                zones[i].rgb = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent].map {
                    UInt8(clamping: Int(($0 * 255).rounded()))
                }
            })
    }
}

struct QuickColors: View {
    let apply: ([UInt8]) -> Void

    private let swatches: [[UInt8]] = [
        [255, 0, 0], [255, 80, 0], [255, 200, 0], [0, 255, 0], [0, 255, 200],
        [0, 120, 255], [0, 0, 255], [140, 0, 255], [255, 0, 160], [255, 255, 255],
    ]

    var body: some View {
        LabeledContent("All zones") {
            HStack(spacing: 7) {
                ForEach(swatches.indices, id: \.self) { i in
                    let c = swatches[i]
                    Button {
                        apply(c)
                    } label: {
                        Circle()
                            .fill(Color(.sRGB, red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255))
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.2)))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct ProfileRow: View {
    @EnvironmentObject private var model: AppModel
    let profile: Profile

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let c = profile.rgbArray[i * 3..<i * 3 + 3].map { Double($0) / 255 }
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(.sRGB, red: c[0], green: c[1], blue: c[2]))
                        .frame(width: 8, height: 16)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name ?? "Untitled")
                Text("\(profile.effect.title) · \(profile.brightness.rawValue)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Apply") { model.load(profile) }
            Button {
                model.export(profile)
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .help("Export as JSON")
            Button(role: .destructive) {
                model.delete(profile)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete")
        }
    }
}

struct CustomEffectRow: View {
    @EnvironmentObject private var model: AppModel
    let effect: CustomEffect

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(effect.name ?? "Untitled")
                Text("\(effect.steps.count) steps\(effect.shouldLoop ? ", loops" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.playingCustom == effect.id {
                Button("Stop") { model.stopCustom() }
            } else {
                Button("Play") { model.play(effect) }
            }
            Button(role: .destructive) {
                model.delete(effect)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete")
        }
    }
}
