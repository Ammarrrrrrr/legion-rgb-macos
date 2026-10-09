# Guide: 4-zone Legion keyboard lighting on a macOS hackintosh

This guide takes a Legion with a 4-zone RGB keyboard from "macOS can't see the lighting at all" to full control from a menu bar app. It is the exact path taken on this machine:

| | |
|---|---|
| Laptop | Lenovo Legion Pro 5 16IRX9 (2024), i9-14900HX, RTX 4060 |
| RGB controller | ITE 8295, USB `048d:c995` |
| macOS | 15.8.1 Sequoia |
| Bootloader | OpenCore 1.0.8, USB map made with USBToolBox (`UTBMap.kext`) |

There are three problems, each with its own fix:

1. **macOS can't see the controller.** It sits on an internal USB port that the USB map leaves out, because macOS allows only 15 ports per controller. → [Step 3](#3-add-the-port-to-your-usb-map)
2. **Once visible, it resets about every 0.6 seconds.** macOS keeps polling an interface that never answers. → [Step 4](#4-stop-the-reset-loop)
3. **Opening it needs Input Monitoring,** because the lighting interface also contains a keyboard. The app avoids that by talking to it at the USB level. → [Step 7](#7-how-it-works)

Steps 3 and 4 change your OpenCore EFI. Back up first.

> **Short version:** the [README's Installation](../README.md#installation) is four steps with the release downloads. The app's **Setup check** (`legionrgb doctor` in a terminal) checks steps 3 and 4 for you and prints the exact map entry to add. This guide is the long version: how each problem was found, and how to do every step by hand.

---

## 0. Before you start

- **Back up the whole `EFI` folder**, and know how to boot a known-good config (a copy of `config.plist` you can swap back from Windows or another OS).
- **Command Line Tools** (no Xcode needed): `xcode-select --install`.
- **`ocvalidate`** matching your OpenCore version, from the OpenCore release zip (`Utilities/ocvalidate`).
- About 30 minutes and two reboots.

## 1. Check that you have a 4-zone RGB keyboard

The lighting is driven by a separate ITE USB controller, not by the keyboard chip. These are the 4-zone controllers (from [L5P-Keyboard-RGB](https://github.com/4JX/L5P-Keyboard-RGB)):

| Year | Legion Pro | Legion / Slim | LOQ | IdeaPad Gaming |
|---|---|---|---|---|
| 2024 | `c995` | `c994` | `c993` | |
| 2023 | `c985` | `c984` | `c983` | |
| 2022 | `c975` | `c975` | | `c973` |
| 2021 | `c965` | `c965` | | `c963` |
| 2020 | `c955` | `c955` | | |

All have vendor ID `048d` (ITE). Per-key RGB keyboards (Legion 7, "Spectrum") and white-only backlights use different protocols and are **not** supported.

How to look:

- **Windows (PowerShell):**
  ```powershell
  Get-PnpDevice -PresentOnly | Where-Object InstanceId -match 'VID_048D' | Select-Object FriendlyName, InstanceId
  ```
- **Linux:** `lsusb | grep 048d`
- **macOS:**
  ```bash
  ioreg -p IOUSB -w0 | grep -i 'ITE Device'
  ```
  If macOS lists only one ITE device, e.g. `ITE Device(8910)` (`048d:c106`), that is just the keys. The RGB controller is hidden by your USB map: go on to step 2.

## 2. Find the controller's USB port

You need the controller's port number on the USB controller's root hub.

**From Windows logs** (works even from macOS if the Windows partition is mounted): every device Windows has seen is logged with an instance ID that ends in its port number.

```bash
# macOS, with the Windows partition mounted at /Volumes/OS (read-only is fine)
LC_ALL=C grep -a -h -o -i -E 'USB\\VID_048D&PID_C9[0-9A-F]{2}\\[0-9]&[0-9a-f]+&[0-9]&[0-9]+' \
  /Volumes/OS/Windows/INF/setupapi.dev*.log | sort -fu
```

```
USB\VID_048D&PID_C995\5&14D9A93&0&1
```

The last number, `1`, is the port. Run the same search with `VID_048D&PID_C106` (the keys) to check the numbering. On this laptop the keys are on port 6, which matches the port macOS shows for them.

Alternatives: in Windows PowerShell, `Get-PnpDeviceProperty -InstanceId '<InstanceId>' -KeyName DEVPKEY_Device_LocationInfo` should print `Port_#0001.Hub_#0001`. **USBToolBox** on Windows also shows the device on its port while you build a map.

## 3. Add the port to your USB map

macOS uses at most **15 ports per USB controller**. Hackintosh USB maps pick which ones; internal ports with "unknown" devices are often the first to be left out. If your map already has 15 ports, one has to go to make room. The cheapest choice is the **USB 3 (SS) lane of a USB-A socket**: that socket keeps working, at USB 2 speed, and only in macOS.

On this laptop the map had 9 HS and 6 SS ports. With USBToolBox, the map is `EFI/OC/Kexts/UTBMap.kext/Contents/Info.plist`, under `IOKitPersonalities > XHCI > IOProviderMergeProperties`:

```diff
 <key>port-count</key>
-<data>GAAAAA==</data>          <!-- 0x18 = 24 -->
+<data>FQAAAA==</data>          <!-- 0x15 = 21, the highest port left -->
 <key>ports</key>
 <dict>
   ...
+  <key>HS10</key>              <!-- any unused 4-character name -->
+  <dict>
+    <key>UsbConnector</key>
+    <integer>255</integer>     <!-- 255 = internal -->
+    <key>port</key>
+    <data>AQAAAA==</data>      <!-- 01000000 = port 1, little-endian -->
+  </dict>
   ...
-  <key>SS06</key>              <!-- USB 3 lane of one USB-A socket -->
-  <dict>
-    <key>UsbConnector</key>
-    <integer>3</integer>
-    <key>port</key>
-    <data>GAAAAA==</data>      <!-- 18000000 = port 24 -->
-  </dict>
 </dict>
```

The same with `plutil`, if you prefer (adjust names and ports to your map):

```bash
P=EFI/OC/Kexts/UTBMap.kext/Contents/Info.plist
K=IOKitPersonalities.XHCI.IOProviderMergeProperties
cp "$P" "$P.backup"
plutil -remove "$K.ports.SS06" "$P"
plutil -insert "$K.ports.HS10" -xml '<dict><key>UsbConnector</key><integer>255</integer><key>port</key><data>AQAAAA==</data></dict>' "$P"
plutil -replace "$K.port-count" -data FQAAAA== "$P"
plutil -lint "$P"
```

The `port` value is the port number as 4 little-endian bytes, base64 in the plist: port 1 = `01000000` = `AQAAAA==`, port 24 = `18000000` = `GAAAAA==`. A corpnewt `USBMap.kext` has the same `ports` / `port-count` layout.

Reboot, then check:

```bash
ioreg -p IOUSB -w0 | grep -i 'ITE Device'
```

```
+-o ITE Device(8910)@14400000 ...     <- the keys
+-o ITE Device(8295)@14100000 ...     <- the RGB controller, on port 1
```

## 4. Stop the reset loop

**Symptom:** the controller appears and disappears a couple of times per second. Hackintool's USB list flickers, and the controller's registry ID changes on every sample:

```bash
for i in 1 2 3 4 5; do ioreg -p IOUSB -w0 | grep -o 'ITE Device(8295)@[0-9a-f]*  <class [A-Za-z]*, id 0x[0-9a-f]*'; sleep 0.3; done
```

**Cause:** the controller has two HID interfaces:

| Interface | HID usages | |
|---|---|---|
| 0 | `ff89:10`, `ff89:07`, `ff89:cc` (lighting), boot keyboard, consumer | fine |
| 1 | `ffc2:04`, feature and output reports only | has an interrupt IN endpoint `0x82` but no input reports |

macOS's HID driver polls endpoint `0x82` anyway. Every read fails with a USB transaction error. After 10 retries 50 ms apart, the driver resets the whole device, and the cycle starts again. Windows doesn't run into this, presumably because it doesn't poll an interface with no input reports. The kernel log shows it:

```bash
/usr/bin/log show --last 5s --style compact --predicate 'process == "kernel"' | grep -E '8295|Schedule retry'
```

```
AppleUSBIORequest::complete: device 9 (ITE Device(8295)@14100000) endpoint 0x82: status 0xe00002ed (transaction error)
[IOUserUSBHostHIDDevice.cpp:795] Schedule retry reason:0xe00002ed count:8 deadline:50ms
```

**Fix:** [`Kext/LegionRGBUSBFix.kext`](../Kext/LegionRGBUSBFix.kext/Contents/Info.plist), a codeless kext (an `Info.plist`, no code). It matches only interface 1 of the controller and attaches a plain `IOService` there at probe score 100000. Apple's HID driver (probe score 1) then never starts on that interface, so nothing polls the endpoint. Interface 0, which carries the lighting, keeps its normal driver.

1. Copy `LegionRGBUSBFix.kext` to `EFI/OC/Kexts/`. It is in the `LegionRGBUSBFix-x.y.z.zip` release download, together with `config-snippet.plist` (the entry for step 3), or in `Kext/` in this repository.
2. If your controller is not `c995`, change `idProduct` in its `Info.plist` to your PID **in decimal**:

   | PID | `c995` | `c994` | `c993` | `c985` | `c984` | `c983` | `c975` | `c973` | `c965` | `c963` | `c955` |
   |---|---|---|---|---|---|---|---|---|---|---|---|
   | decimal | 51605 | 51604 | 51603 | 51589 | 51588 | 51587 | 51573 | 51571 | 51557 | 51555 | 51541 |

   Only `c995` has been tested. Check the kernel log for the loop first; if your controller is stable, you don't need the kext.
3. Add it to `config.plist` under `Kernel > Add`, at the end:

   ```xml
   <dict>
   	<key>Arch</key><string>Any</string>
   	<key>BundlePath</key><string>LegionRGBUSBFix.kext</string>
   	<key>Comment</key><string>ITE 8295 RGB controller: stop interface 1 reset loop</string>
   	<key>Enabled</key><true/>
   	<key>ExecutablePath</key><string></string>
   	<key>MaxKernel</key><string></string>
   	<key>MinKernel</key><string></string>
   	<key>PlistPath</key><string>Contents/Info.plist</string>
   </dict>
   ```

   To append it from the command line (`-append` must come after the value):

   ```bash
   plutil -insert Kernel.Add -xml '<dict>…the dict above…</dict>' -append EFI/OC/config.plist
   ```

   Avoid `PlistBuddy` here: an `Add :Kernel:Add:N` with N equal to the array length scrambled the array on this machine.
4. Run `ocvalidate EFI/OC/config.plist`, then reboot.

Check that it worked:

```bash
ioreg -r -n 'ITE Device(8295)' -w0 | grep -A1 'IOUSBHostInterface@1'
```

```
+-o IOUSBHostInterface@1  <class IOUSBHostInterface, ...>
| +-o IOService  <class IOService, ...>        <- the placeholder from the kext
```

The registry ID loop from above now prints the same ID every time, and the kernel log has no more `transaction error` lines.

## 5. Install the app

**Download:** unzip `LegionRGB-x.y.z.zip` from the releases and drag `LegionRGB.app` to *Applications*. The app is not signed by an identified developer, so macOS blocks the first launch: open *System Settings → Privacy & Security* and click *Open Anyway*, or run

```bash
xattr -dr com.apple.quarantine /Applications/LegionRGB.app
```

The command-line tool lives inside the app. Link it onto your PATH:

```bash
mkdir -p ~/.local/bin && ln -sf /Applications/LegionRGB.app/Contents/MacOS/LegionRGB ~/.local/bin/legionrgb
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshenv     # if ~/.local/bin is not on your PATH yet
```

**Or build it** (needs only the Command Line Tools):

```bash
git clone <this repository> legion-rgb
cd legion-rgb
./build.sh install
```

`build.sh` compiles one C file with clang and the Swift sources with swiftc into `build/LegionRGB.app` (x86_64, ad-hoc signed). `install` copies the app to `/Applications`, links `~/.local/bin/legionrgb` and opens the app. `./build.sh release` also makes the two release zips in `dist/`.

## 6. Use it

Open the app. Its window shows the controller with a green dot. If anything is missing, a **Setup check** section appears and says what to fix. Run it any time from *General → Setup check*, or in a terminal:

```bash
legionrgb doctor
```

```
✓ RGB controller visible to macOS
    ITE Device(8295), USB 048d:c995 (Legion Pro 2024)
    on HS10 (port 1, internal) · USB map: 15 of 15 ports

✓ Controller stable
    LegionRGBUSBFix.kext is active on interface 1.

✓ Lighting control
    The controller answers over USB (cc 03 ff 0a 00 8d 04 95 c9 00 02); no permission needed.
```

When the controller isn't mapped, the first check instead finds its port in Windows' logs (if the Windows partition is mounted) and prints the map entry and the `plutil` command to add it. When the controller keeps resetting, the second check says so and, for a controller other than `c995`, which values to put in the kext.

For more detail on what macOS sees:

```bash
legionrgb status
```

```
Controller:  Legion Pro 2024, USB 048d:c995 (ITE Device(8295))
Access:      USB control transfers (no Input Monitoring needed)
Read back:   cc 03 ff 0a 00 8d 04 95 c9 00 02
ITE HID interfaces macOS sees:
  048d:c106  ITE Device(8910)  usages ff89:10 0001:06 000c:01 0001:0c
  048d:c995  ITE Device(8295)  usages ff89:10 ff89:07 ff89:cc 0001:06 000c:01
```

`Read back` is the controller answering a request for its `0xCC` report, with its own vendor and product ID inside (`8d 04 95 c9`). If you see that, the app can talk to it.

- **Menu bar icon:** effect, brightness, profiles, custom effects, lights off, open at login.
- **Window:** live preview of the four zones, all effects and their settings, zone colors, profiles and custom effects (JSON files compatible with L5P-Keyboard-RGB).
- **First launch:** the app leaves the lighting alone until you change something.
- **Fn+Space** still changes brightness in hardware; *Re-apply* sends the app's lighting again.
- **Open at login** writes a LaunchAgent that starts the app in the menu bar only.

Command line:

```bash
legionrgb set -e Static -c ff0000,ff8000,00ff00,0080ff -b High
legionrgb set -e Wave -s 3 -d Right
legionrgb set -e SmoothWave -s 4 -b High
legionrgb off
legionrgb on
```

Permissions: none for the lighting. **Input Monitoring** is needed for the Ripple effect only, and **Screen Recording** for Ambient only.

## 7. How it works

Each lighting change is one 33-byte HID feature report with report ID `0xCC`:

```
CC 16 <effect> <speed 1-4> <brightness 1-2> <R G B> x 4 zones, then zeros
effect: 01 static, 03 breath, 04 wave, 06 smooth
wave direction: byte 18 = 1 for right, byte 19 = 1 for left
```

Static, Breath, Smooth and Wave run on the controller itself. The other effects (Lightning, Swipe, Smooth Wave, Disco, Christmas, Fade, Temperature, Ripple, Ambient) are drawn by the app, which keeps sending Static frames, so they only run while the app (or `legionrgb` in a terminal) is running.

**Why there's no Input Monitoring prompt:** interface 0 carries the lighting report *and* a boot keyboard collection. macOS therefore treats it as a keyboard: `IOHIDDeviceOpen` on it fails with `kIOReturnNotPermitted` (`0xe00002e2`) unless the app has Input Monitoring. But a HID feature report is just a USB control transfer. The app finds the controller with IOHIDManager without opening it, walks up the I/O Registry to the `IOUSBHostDevice`, and sends:

| Field | Value |
|---|---|
| `bmRequestType` | `0x21` (class request, to an interface) |
| `bRequest` | `0x09` (`SET_REPORT`) |
| `wValue` | `0x03CC` (feature report, ID `0xCC`) |
| `wIndex` | `0` (interface 0) |
| data | the 33 bytes above |

It goes out through IOUSBLib's `DeviceRequestTO` on the default pipe ([`Sources/USBControl.c`](../Sources/USBControl.c)). That needs no device open and no permission.

### Fn+Space presets

Byte 1 of the controller's `0xCC` feature report (read with `GET_REPORT`) is the active Fn+Space preset, 0-4. A full reply looks like `cc 03 ff 0a 00 8d 04 95 c9 00 02`, with the preset (`03`) right after the report ID. Fn+Space steps it 0 → 1 → 2 → 3 → 4 → 0. Sending one `SET_REPORT` on each preset showed what software can and can't do:

| Preset when writing | Preset after the write |
|---|---|
| 1, 2, 3, 5 (index 0, 1, 2, 4) | 4 (index 3) |
| 4 (index 3) | 4 |

Preset 4 is the software slot: every write is stored there and selects it, and the keyboard keeps showing it after Fn+Space comes back around. The other four presets are stored in the keyboard and can't be written to. So the app treats preset 4 as its own and stays off the keys on the others. Assigning app profiles to the other presets can't work: the first write would jump the keyboard to preset 4 and break the Fn+Space cycle.

## 8. Troubleshooting

| What you see | What to do |
|---|---|
| Not sure what's wrong | Run the app's Setup check or `legionrgb doctor`. *Copy Report* copies the result, to share it when asking for help. |
| `status` lists only `c106` / `ITE Device(8910)` | The controller's port isn't in your USB map (steps 2 and 3). |
| The controller flickers in Hackintool, or `Controller` alternates between found and not found | Reset loop (step 4). |
| `Controller: not found` right after a USB map change | Did you reboot? Is the map's `port` value little-endian? Check `ioreg -p IOUSB -w0`. |
| Nothing changes on the keyboard | `legionrgb set -e Static -c ff0000 --dry-run` prints the report the app would send. Compare with step 7. |
| The app's lighting is gone after Fn+Space | Expected: you're on one of the keyboard's own presets. Fn+Space to preset 4, or change anything in the app, to bring it back. |
| Ripple does nothing | Allow Legion RGB under System Settings > Privacy & Security > Input Monitoring. |
| Ambient shows an error | Allow Screen & System Audio Recording. Screen capture may not work with every graphics driver. |
| A permission stops working after a rebuild | Ad-hoc signed apps change identity on every build: remove Legion RGB from the permission list and add it again. |

## 9. Undo

- **USB map:** restore your backup of `UTBMap.kext/Contents/Info.plist`.
- **Kext:** delete the `LegionRGBUSBFix.kext` entry from `Kernel > Add` and the kext from `EFI/OC/Kexts`.
- **App:**
  ```bash
  osascript -e 'tell application id "local.LegionRGB" to quit'
  rm -rf /Applications/LegionRGB.app ~/.local/bin/legionrgb
  rm -f ~/Library/LaunchAgents/local.LegionRGB.plist
  rm -rf ~/Library/Application\ Support/LegionRGB    # settings and profiles
  ```
