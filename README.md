# Legion RGB for macOS

A native macOS menu bar app and command-line tool for the **4-zone RGB keyboard** on Lenovo Legion laptops. It is a Swift port of [4JX/L5P-Keyboard-RGB](https://github.com/4JX/L5P-Keyboard-RGB), which runs only on Windows and Linux. It has the same effects and reads the same JSON profile and custom-effect files.

Built and tested on a **Legion Pro 5 16IRX9 (2024) hackintosh** running macOS 15 Sequoia.

<p align="center"><img src="docs/images/window.png" width="460" alt="Legion RGB window: live zone preview, effect picker, settings, profiles"></p>

**→ Hackintosh users: start with the [step-by-step guide](docs/GUIDE.md).** On a hackintosh, macOS usually can't see the RGB controller until the USB map is changed, and on this laptop it then kept resetting until a small kext was added. The guide covers both.

## Features

- **13 effects.** Static, Breath, Smooth and Wave run on the keyboard controller itself. Lightning, Swipe, Smooth Wave, Disco, Christmas, Fade, Temperature (CPU sensor), Ripple (reacts to key presses) and Ambient (follows the screen) are animated by the app.
- **Menu bar app** with a window showing a live preview of the four zones, color pickers per zone, brightness, speed and direction.
- **Profiles and custom effects** in L5P-Keyboard-RGB's JSON format: save, apply, import, export.
- **`legionrgb` command line.** When the app is running, commands are handed to it.
- **No permission prompts for the lighting.** The app talks to the controller with USB control transfers instead of opening it as a HID device, which macOS would treat as a keyboard (see [How it works](docs/GUIDE.md#7-how-it-works)).
- Optional **open at login** (menu bar only).
- Leaves the lighting alone on first launch, until you change something.

## Supported controllers

ITE USB controllers with vendor ID `048d` and HID usage `0xFF89:0xCC`:

| Year | Legion Pro | Legion / Slim | LOQ | IdeaPad Gaming |
|---|---|---|---|---|
| 2024 | `c995` ✅ tested | `c994` | `c993` | |
| 2023 | `c985` | `c984` | `c983` | |
| 2022 | `c975` | `c975` | | `c973` |
| 2021 | `c965` | `c965` | | `c963` |
| 2020 | `c955` | `c955` | | |

Per-key RGB (Legion 7, "Spectrum") and white-only backlights are not supported.

## Quick start

Needs macOS 14 or later and the Command Line Tools (`xcode-select --install`). No Xcode.

```bash
git clone <this repository> legion-rgb && cd legion-rgb
./build.sh install          # builds, copies to /Applications, links ~/.local/bin/legionrgb, opens the app
legionrgb status            # should show "Controller: ... 048d:c995"
```

If `status` lists only an `ITE Device(8910)` or the controller keeps disappearing, follow the [guide](docs/GUIDE.md).

## Command line

```bash
legionrgb set -e Static -c ff0000,ff8000,00ff00,0080ff -b High   # four zone colors
legionrgb set -e Static -c 255,255,255                             # one color for all zones
legionrgb set -e Wave -s 3 -d Right
legionrgb set -e SmoothWave -s 4 -b High -d Left
legionrgb load-profile -p Examples/sunset-profile.json
legionrgb custom-effect -p Examples/police.json
legionrgb off | on
legionrgb list                                                     # all effects
legionrgb status                                                   # what macOS sees
legionrgb set -e Breath -c 00ffff --dry-run                        # print the HID report only
```

Options you leave out keep their current value. Without the app running, software effects run in the terminal until Ctrl-C.

## Effects

| Effect | Runs on | Settings |
|---|---|---|
| Static, Breath | controller | zone colors; speed 1-4 (Breath) |
| Smooth, Wave | controller | speed 1-4; direction (Wave) |
| Lightning, Swipe, Smooth Wave, Disco, Christmas | app | speed 1-10; Change/Fill mode (Swipe, Smooth Wave) |
| Fade | app | lights fade after 20 s ÷ speed without input, back on the next key or touch |
| Temperature | app | green to red with the CPU temperature (SMC key `TC0P`, e.g. from VirtualSMC's SMCProcessor) |
| Ripple | app | pressed keys light their zone, which spreads outward. Needs **Input Monitoring** |
| Ambient | app | zones follow the screen colors. Needs **Screen Recording**; may not work with every graphics driver |

## Files

| Path | |
|---|---|
| `Sources/` | `Keyboard.swift` (finding the controller, report format), `USBControl.c` (USB control transfers), `Effects.swift` (effect engine), `Sensors.swift` (SMC, idle time), `Input.swift` (Ripple key tap), `Ambient.swift` (screen capture), `AppModel.swift`, `App.swift`, `MainView.swift` (UI), `CLI.swift` |
| `Kext/LegionRGBUSBFix.kext` | Codeless kext that stops the controller's reset loop on macOS ([guide, step 4](docs/GUIDE.md#4-stop-the-reset-loop)) |
| `Examples/` | A profile and two custom effects |
| `docs/GUIDE.md` | The hackintosh guide |
| `~/Library/Application Support/LegionRGB/settings.json` | Settings, in L5P-Keyboard-RGB's layout; `LEGION_KEYBOARD_CONFIG` overrides the path |

## Credits and license

The protocol and the effects come from [L5P-Keyboard-RGB](https://github.com/4JX/L5P-Keyboard-RGB) by 4JX and contributors, who credit legendk95 for reverse engineering the controller. This port is licensed under GPL-3.0, like upstream; see [LICENSE](LICENSE).

Not affiliated with Lenovo. Use at your own risk.
