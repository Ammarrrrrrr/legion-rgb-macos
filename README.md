# Legion RGB for macOS

A native macOS menu bar app and command-line tool for the **4-zone RGB keyboard** on Lenovo Legion laptops. It is a Swift port of [4JX/L5P-Keyboard-RGB](https://github.com/4JX/L5P-Keyboard-RGB), which runs only on Windows and Linux. It has the same effects and reads the same JSON profile and custom-effect files.

Built and tested on a **Legion Pro 5 16IRX9 (2024) hackintosh** running macOS 15 Sequoia.

<p align="center"><img src="docs/images/window.png" width="460" alt="Legion RGB window: live zone preview, effect picker, settings, profiles"></p>

**Install in four steps** (map the port, add the kext, add it to `config.plist`, install the app): see [Installation](#installation). On a hackintosh, macOS can't see the RGB controller until its USB port is mapped, and then keeps resetting it until the included kext is added. The [guide](docs/GUIDE.md) explains both in detail.

## Features

- **13 effects.** Static, Breath, Smooth and Wave run on the keyboard controller itself. Lightning, Swipe, Smooth Wave, Disco, Christmas, Fade, Temperature (CPU sensor), Ripple (reacts to key presses) and Ambient (follows the screen) are animated by the app.
- **Menu bar app** with a window showing a live preview of the four zones, color pickers per zone, brightness, speed and direction.
- **Profiles and custom effects** in L5P-Keyboard-RGB's JSON format: save, apply, import, export.
- **Setup check** in the app (and `legionrgb doctor`): tells you whether the USB map, the kext and the controller are OK, and if not, exactly what to change.
- **`legionrgb` command line.** When the app is running, commands are handed to it.
- **Works with Fn+Space.** The app follows the keyboard's five presets: preset 4 shows the app's lighting, and on the other four the keyboard's own presets stay put (see [Fn+Space](#fnspace)).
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

## Installation

Download both zips from [**Releases**](../../releases/latest): `LegionRGBUSBFix-x.y.z.zip` (the kext) and `LegionRGB-x.y.z.zip` (the app). Needs macOS 14 or later.

1. **Map the RGB controller's USB port.** Your USB map must include the controller's internal port (type *Internal*, `UsbConnector 255`). With USBToolBox on Windows, it's the port where `USB Composite Device`, VID `048D`, PID `C995` (2024 Legion Pro) shows up. Not sure which port, or already at macOS's 15-port limit? Do step 4 first: the app's **Setup check** finds the port (from Windows' logs, if your Windows partition is mounted) and prints the exact map entry to add.
2. **Copy the kext.** Put `LegionRGBUSBFix.kext` in `EFI/OC/Kexts/`. It stops macOS from resetting the controller every 0.6 s.
3. **Add it to `config.plist`.** In ProperTree, use *File → OC Snapshot*, or paste the dict from `config-snippet.plist` at the end of `Kernel → Add`. Run `ocvalidate`, then reboot.
4. **Install the app.** Unzip, drag `LegionRGB.app` to *Applications* and open it. macOS blocks apps from unidentified developers the first time: open *System Settings → Privacy & Security* and click *Open Anyway*, or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LegionRGB.app
   ```

Done when the window shows **Legion Pro 2024 4-zone controller** with a green dot. If something is missing, the Setup check says what and how to fix it:

<p align="center"><img src="docs/images/setup-check.png" width="460" alt="Setup check: RGB controller not visible, with the map entry to add"></p>

The same check from a terminal is `legionrgb doctor`. The [guide](docs/GUIDE.md) explains every step in detail, including how the port and the reset loop were found.

**Command line (optional):** the app contains the `legionrgb` tool. Link it somewhere on your PATH:

```bash
mkdir -p ~/.local/bin && ln -sf /Applications/LegionRGB.app/Contents/MacOS/LegionRGB ~/.local/bin/legionrgb
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshenv     # if ~/.local/bin is not on your PATH yet
```

### Build from source

Needs the Command Line Tools (`xcode-select --install`), no Xcode.

```bash
git clone <this repository> legion-rgb && cd legion-rgb
./build.sh            # build/LegionRGB.app
./build.sh install    # also copies it to /Applications, links ~/.local/bin/legionrgb and opens it
./build.sh release    # also makes the two release zips in dist/
```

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
legionrgb doctor                                                   # setup check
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

## Fn+Space

The keyboard stores five lighting presets, and Fn+Space steps through them: 1 → 2 → 3 → 4 → 5 → 1. **Preset 4 is the software slot.** Whatever software sends is stored there, and sending anything switches the keyboard to it. The other four presets live in the keyboard and can't be changed from the computer.

Legion RGB follows that:

- **Preset 4:** the app's lighting, including the effects it animates.
- **Presets 1, 2, 3, 5:** the app stops writing, so the keyboard's own preset stays on. The window shows "Keyboard preset N".
- **Changing anything in the app** (or `legionrgb set`) switches the keyboard to preset 4.

The app reads the active preset from the controller twice a second and before every write. The window's *Fn+Space* section, the menu and `legionrgb status` all show it.

## Files

| Path | |
|---|---|
| `Sources/` | `Keyboard.swift` (finding the controller, report format), `USBControl.c` (USB control transfers), `Diagnostics.swift` (Setup check), `Effects.swift` (effect engine), `Sensors.swift` (SMC, idle time), `Input.swift` (Ripple key tap), `Ambient.swift` (screen capture), `AppModel.swift`, `App.swift`, `MainView.swift` (UI), `CLI.swift` |
| `Kext/` | `LegionRGBUSBFix.kext`, a codeless kext that stops the controller's reset loop ([guide, step 4](docs/GUIDE.md#4-stop-the-reset-loop)), with `config-snippet.plist` and the release `README.txt` |
| `Examples/` | A profile and two custom effects |
| `docs/GUIDE.md` | The hackintosh guide |
| `~/Library/Application Support/LegionRGB/settings.json` | Settings, in L5P-Keyboard-RGB's layout; `LEGION_KEYBOARD_CONFIG` overrides the path |

## Credits and license

The protocol and the effects come from [L5P-Keyboard-RGB](https://github.com/4JX/L5P-Keyboard-RGB) by 4JX and contributors, who credit legendk95 for reverse engineering the controller. This port is licensed under GPL-3.0, like upstream; see [LICENSE](LICENSE).

Not affiliated with Lenovo. Use at your own risk.
