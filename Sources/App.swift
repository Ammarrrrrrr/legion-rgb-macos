import AppKit
import SwiftUI

struct LegionRGBApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environmentObject(model)
        } label: {
            Image(systemName: model.lightsOff ? "keyboard" : "keyboard.fill")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static private(set) weak var shared: AppDelegate?
    static var startHidden = false

    private var window: NSWindow?

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !Self.startHidden { showMainWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.saveNow()
        AppModel.shared.engine.stop()
    }

    func showMainWindow() {
        if window == nil {
            let hosting = NSHostingController(rootView: MainView().environmentObject(AppModel.shared))
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Legion RGB"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 560, height: 780))
            window.contentMinSize = NSSize(width: 500, height: 480)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("LegionRGB.main")
            self.window = window
        }
        // A Dock icon while the window is open, menu bar only otherwise.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

struct MenuContent: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Text(model.statusLine)
        if let preset = model.keyboardPreset {
            Text("Fn+Space preset \(preset + 1)" + (preset == LegionUSB.softwarePreset ? " (Legion RGB)" : " (keyboard's own)"))
        }
        Button("Open Legion RGB…") { AppDelegate.shared?.showMainWindow() }
        Divider()
        Picker("Effect", selection: $model.profile.effect) {
            ForEach(EffectKind.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        Picker("Brightness", selection: $model.profile.brightness) {
            ForEach(Brightness.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.menu)
        if !model.savedProfiles.isEmpty {
            Menu("Profiles") {
                ForEach(model.savedProfiles) { saved in
                    Button(saved.name ?? "Untitled") { model.load(saved) }
                }
            }
        }
        if !model.customEffects.isEmpty {
            Menu("Custom Effects") {
                ForEach(model.customEffects) { effect in
                    Button(effect.name ?? "Untitled") { model.play(effect) }
                }
                if model.playingCustom != nil {
                    Divider()
                    Button("Stop Custom Effect") { model.stopCustom() }
                }
            }
        }
        Toggle("Lights Off", isOn: Binding(get: { model.lightsOff }, set: { model.setLightsOff($0) }))
        Button("Re-apply Lighting") { model.reapply() }
        Divider()
        Toggle("Open at Login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        Button("Quit Legion RGB") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
