import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())

if CLI.handles(arguments) {
    exit(CLI.run(arguments))
}

AppDelegate.startHidden = arguments.contains { ["--hidden", "-w", "--hide-window"].contains($0) }
MainActor.assumeIsolated {
    LegionRGBApp.main()
}
