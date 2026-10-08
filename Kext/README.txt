LegionRGBUSBFix.kext
====================

Stops macOS from resetting the 4-zone RGB keyboard controller (ITE 8295,
USB 048d:c995) about every 0.6 seconds. It is a codeless kext: an Info.plist,
no code. It gives the controller's input-less HID interface 1 a do-nothing
driver so macOS stops polling it. Interface 0, which carries the lighting,
is not touched.

Install
1. Copy LegionRGBUSBFix.kext to EFI/OC/Kexts/.
2. Add it to config.plist, at the end of Kernel > Add:
   - ProperTree: File > OC Snapshot, or
   - paste the dict from config-snippet.plist.
3. Run ocvalidate, then reboot.

Check: open Legion RGB (Setup check) or run `legionrgb doctor`.
It should say "LegionRGBUSBFix.kext is active on interface 1".

Only the 2024 Legion Pro controller (048d:c995) is tested. For another one,
the Setup check tells you whether you need the kext and which idProduct and
bInterfaceNumber to put in its Info.plist.

Remove: delete the Kernel > Add entry and the kext, then reboot.
