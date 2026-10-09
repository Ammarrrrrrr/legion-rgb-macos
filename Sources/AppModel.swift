import AppKit
import Foundation
import UniformTypeIdentifiers

/// The colors last sent to the keyboard, at most ~30 times a second. Kept apart from
/// AppModel so animated effects only redraw the preview.
final class LivePreview: ObservableObject {
    @Published fileprivate(set) var state = HardwareState()
}

final class AppModel: ObservableObject {
    static let shared = AppModel()
    static let bundleID = "local.LegionRGB"
    static let commandNotification = Notification.Name("local.LegionRGB.command")

    @Published var profile: Profile {
        didSet { if profile != oldValue { userChanged() } }
    }
    @Published var savedProfiles: [Profile] {
        didSet { scheduleSave() }
    }
    @Published var customEffects: [CustomEffect] {
        didSet { scheduleSave() }
    }
    @Published private(set) var lightsOff = false
    @Published private(set) var playingCustom: UUID?
    @Published private(set) var device: KeyboardDevice.Info?
    @Published private(set) var deviceError: String?
    @Published private(set) var message: String?
    @Published private(set) var launchAtLogin = LoginItem.isEnabled
    @Published private(set) var setupChecks: [Diagnostics.Check]?
    @Published private(set) var checkingSetup = false
    /// The controller re-attached 3+ times within 10 s: the USB reset loop.
    @Published private(set) var resetting = false
    /// The keyboard preset (0-4) Fn+Space last selected, read from the controller.
    @Published private(set) var keyboardPreset: Int?
    /// Set while the keyboard shows one of its own presets (Fn+Space): the app stays off the
    /// keys until Fn+Space comes back to the software slot or the user changes something.
    @Published private(set) var followingPreset: Int?

    let live = LivePreview()
    let keyboard = KeyboardDevice()
    let engine: EffectEngine

    /// False on the very first run until the user picks something, so starting the app
    /// does not overwrite the lighting set in Windows.
    private var touched: Bool
    private var applyWork: DispatchWorkItem?
    private var saveWork: DispatchWorkItem?
    private var goneWork: DispatchWorkItem?
    private var attachTimes: [Date] = []
    private let previewLock = NSLock()
    private var pendingPreview: HardwareState?
    private let presetQueue = DispatchQueue(label: "Legion RGB preset poll")
    private var presetTimer: Timer?

    init() {
        let settings = Settings.load()
        touched = settings != nil
        profile = settings?.currentProfile ?? .default
        savedProfiles = settings?.profiles ?? []
        customEffects = settings?.effects ?? []
        engine = EffectEngine(device: keyboard)
        live.state = HardwareState(previewing: profile)

        keyboard.dryRun = ProcessInfo.processInfo.environment["LEGIONRGB_DRY_RUN"] == "1"
        engine.onMessage = { [weak self] in self?.message = $0 }
        keyboard.onSend = { [weak self] in self?.queuePreview($0) }
        keyboard.onChange = { [weak self] in self?.deviceChanged($0) }
        keyboard.onPresetChange = { [weak self] in self?.presetChanged(to: $0) }
        keyboard.watch()
        // Fn+Space is handled by the controller alone; watch its preset byte. While an
        // effect runs, every write checks it too.
        presetTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.device != nil else { return }
            self.presetQueue.async {
                self.keyboard.checkPreset()
                let preset = self.keyboard.preset
                DispatchQueue.main.async {
                    if self.device != nil, self.keyboardPreset != preset { self.keyboardPreset = preset }
                }
            }
        }
        // Explain what is missing if the controller has not shown up shortly after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.device == nil { self?.runSetupCheck() }
        }

        DistributedNotificationCenter.default().addObserver(forName: Self.commandNotification, object: nil, queue: .main) { [weak self] note in
            self?.handle(command: note.userInfo as? [String: String] ?? [:])
        }
        // Coming back from System Settings after granting Input Monitoring.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.keyboard.needsPermission else { return }
            self.retryConnect()
        }
    }

    // MARK: Lighting

    var statusLine: String {
        if let device { return "Keyboard: \(device.model) (\(device.usbID))" }
        return "Keyboard controller not found"
    }

    func setLightsOff(_ off: Bool) {
        guard off != lightsOff || followingPreset != nil else { return }
        touched = true
        followingPreset = nil
        lightsOff = off
        applyNow()
    }

    func setAllZones(_ rgb: [UInt8]) {
        for i in profile.zones.indices {
            profile.zones[i].rgb = rgb
            profile.zones[i].enabled = true
        }
    }

    /// Sends the current lighting again, e.g. after Fn+Space changed it.
    func reapply() {
        touched = true
        followingPreset = nil
        if device == nil {
            retryConnect()
            return
        }
        keyboard.invalidate()
        applyNow()
    }

    /// Looks for the controller again, e.g. after Input Monitoring was granted.
    func retryConnect() {
        guard device == nil else { return }
        keyboard.connect()
        deviceChanged(keyboard.info)
    }

    func applyNow() {
        applyWork?.cancel()
        applyWork = nil
        guard touched, device != nil else {
            if device == nil { engine.stop() }
            live.state = HardwareState(previewing: lightsOff ? .off : profile)
            return
        }
        if followingPreset != nil {
            engine.stop()
            return
        }
        keyboard.resumeWrites()
        if lightsOff {
            engine.apply(.off)
        } else if let id = playingCustom, let effect = customEffects.first(where: { $0.id == id }) {
            engine.play(effect)
        } else {
            engine.apply(profile)
            requestPermissionIfNeeded(for: profile.effect)
        }
    }

    private func userChanged() {
        touched = true
        followingPreset = nil
        playingCustom = nil
        lightsOff = false
        applyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyNow() }
        applyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
        scheduleSave()
    }

    private func requestPermissionIfNeeded(for effect: EffectKind) {
        switch effect {
        case .ripple where !KeyMonitor.hasAccess: KeyMonitor.requestAccess()
        case .ambientLight where !ScreenSampler.hasAccess: ScreenSampler.requestAccess()
        default: break
        }
    }

    /// The keyboard's preset changed: Fn+Space, or our own write switching to the software slot.
    private func presetChanged(to preset: Int) {
        keyboardPreset = preset
        if preset == LegionUSB.softwarePreset {
            // Back on Legion RGB's slot: bring the app's lighting back.
            if followingPreset != nil {
                followingPreset = nil
                applyNow()
            }
        } else {
            // One of the keyboard's own presets; writes are already paused.
            engine.stop()
            applyWork?.cancel()
            followingPreset = preset
        }
    }

    func runSetupCheck() {
        guard !checkingSetup else { return }
        checkingSetup = true
        DispatchQueue.global(qos: .userInitiated).async {
            let checks = Diagnostics.run()
            DispatchQueue.main.async {
                self.setupChecks = checks
                self.checkingSetup = false
            }
        }
    }

    private func noteAttach() {
        let now = Date()
        attachTimes = attachTimes.filter { now.timeIntervalSince($0) < 10 } + [now]
        updateResetting()
        // Clear the flag again once the attaches stop.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.5) { [weak self] in self?.updateResetting() }
    }

    private func updateResetting() {
        attachTimes = attachTimes.filter { Date().timeIntervalSince($0) < 10 }
        let now = attachTimes.count >= 3
        guard now != resetting else { return }
        resetting = now
        if now { runSetupCheck() }
    }

    private func deviceChanged(_ info: KeyboardDevice.Info?) {
        if info == nil { keyboardPreset = nil }
        goneWork?.cancel()
        goneWork = nil
        if info != nil { noteAttach() }
        guard info == nil, device != nil else {
            device = info
            deviceError = info == nil ? keyboard.lastError : nil
            if info != nil { adoptKeyboardPreset() }
            applyNow()
            return
        }
        // A USB reset looks like unplug and replug within a second; only report the
        // controller missing if it stays away.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.device = nil
            self.deviceError = self.keyboard.lastError
            self.applyNow()
        }
        goneWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// On (re)connect, reads the Fn+Space preset before anything is written: on one of the
    /// keyboard's own presets the app stays off the keys.
    private func adoptKeyboardPreset() {
        keyboard.checkPreset()
        guard let preset = keyboard.preset else { return }
        keyboardPreset = preset
        followingPreset = preset == LegionUSB.softwarePreset ? nil : preset
    }

    private func queuePreview(_ state: HardwareState) {
        previewLock.lock()
        let first = pendingPreview == nil
        pendingPreview = state
        previewLock.unlock()
        guard first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in
            guard let self else { return }
            self.previewLock.lock()
            let latest = self.pendingPreview
            self.pendingPreview = nil
            self.previewLock.unlock()
            if let latest { self.live.state = latest }
        }
    }

    // MARK: Profiles and custom effects

    func saveProfile(named name: String) {
        var saved = profile
        saved.name = name
        if let i = savedProfiles.firstIndex(where: { $0.name == name }) {
            saved.id = savedProfiles[i].id
            savedProfiles[i] = saved
        } else {
            saved.id = UUID()
            savedProfiles.append(saved)
        }
    }

    func load(_ saved: Profile) {
        var copy = saved
        copy.id = UUID()
        profile = copy
    }

    func delete(_ saved: Profile) {
        savedProfiles.removeAll { $0.id == saved.id }
    }

    func importProfiles() {
        for url in openJSONFiles(title: "Import Profiles") {
            do {
                var imported = try JSON.decode(Profile.self, from: url)
                imported.name = imported.name ?? url.deletingPathExtension().lastPathComponent
                savedProfiles.append(imported)
            } catch {
                message = "\(url.lastPathComponent) is not a profile: \(error.localizedDescription)"
            }
        }
    }

    func export(_ saved: Profile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(saved.name ?? "profile").json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try JSON.encode(saved).write(to: url, options: .atomic) } catch { message = error.localizedDescription }
    }

    func importCustomEffects() {
        for url in openJSONFiles(title: "Import Custom Effects") {
            do {
                var effect = try JSON.decode(CustomEffect.self, from: url)
                effect.name = effect.name ?? url.deletingPathExtension().lastPathComponent
                customEffects.append(effect)
            } catch {
                message = "\(url.lastPathComponent) is not a custom effect: \(error.localizedDescription)"
            }
        }
    }

    func play(_ effect: CustomEffect) {
        touched = true
        followingPreset = nil
        lightsOff = false
        playingCustom = effect.id
        applyNow()
    }

    func stopCustom() {
        playingCustom = nil
        applyNow()
    }

    func delete(_ effect: CustomEffect) {
        if playingCustom == effect.id { stopCustom() }
        customEffects.removeAll { $0.id == effect.id }
    }

    private func openJSONFiles(title: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }

    // MARK: Persistence, login item, command line

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveNow() {
        guard let work = saveWork else { return }
        work.cancel()
        saveWork = nil
        var settings = Settings()
        settings.profiles = savedProfiles
        settings.effects = customEffects
        settings.currentProfile = profile
        do { try settings.save() } catch { message = "Could not save settings: \(error.localizedDescription)" }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            message = "Could not change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = LoginItem.isEnabled
    }

    /// Commands posted by `legionrgb` while the app runs.
    private func handle(command: [String: String]) {
        let json = command["json"].flatMap { $0.data(using: .utf8) }
        switch command["action"] {
        case "profile":
            guard let json, let new = try? JSONDecoder().decode(Profile.self, from: json) else { return }
            profile = new
        case "custom":
            guard let json, let effect = try? JSONDecoder().decode(CustomEffect.self, from: json) else { return }
            if let existing = customEffects.first(where: { $0.name != nil && $0.name == effect.name && $0.steps == effect.steps }) {
                play(existing)
            } else {
                customEffects.append(effect)
                play(effect)
            }
        case "off":
            setLightsOff(true)
        case "on":
            setLightsOff(false)
            reapply()
        case "show":
            AppDelegate.shared?.showMainWindow()
        default:
            break
        }
    }
}

/// Starts the app hidden at login through a LaunchAgent (works with an ad-hoc signature).
enum LoginItem {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(AppModel.bundleID).plist")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func set(_ enabled: Bool) throws {
        guard enabled else {
            if isEnabled { try FileManager.default.removeItem(at: url) }
            return
        }
        let plist: [String: Any] = [
            "Label": AppModel.bundleID,
            "ProgramArguments": [Bundle.main.executablePath ?? "/Applications/LegionRGB.app/Contents/MacOS/LegionRGB", "--hidden"],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
        ]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url, options: .atomic)
    }
}
