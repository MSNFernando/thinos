# Bluetooth

For keyboards and mice above all (and headsets). BlueZ (`bluetoothd`), driven by the agent's `bluetooth` handler
through `bluetoothctl`; the shell's Settings › Bluetooth.

- **Adapters** are switched on at start (`main.conf`: `AutoEnable`); paired devices that are trusted reconnect by
  themselves (`ReconnectAttempts`). Firmware for Intel, Realtek, Qualcomm, MediaTek and Broadcom chips
  (`build/firmware-select.sh`).
- **Pairings** are kept on thinos-data: `/data/bluetooth`, bound to `/var/lib/bluetooth` (BlueZ's fixed path) by the
  initramfs.
- **Pairing** (`?action=pair&mac=…`) runs in the background as a keyboard-and-display agent: a keyboard gets a
  six-digit code, shown in Settings, to type on it and confirm with Enter; a request to confirm a code or allow a
  service is answered yes (the user chose the device). Then the device is trusted (so it reconnects) and connected.
  `JustWorksRepairing` lets a keyboard that was paired elsewhere pair again.
- Keyboards and mice reach the system through `uhid` (BlueZ's input), and the shell's libinput like any other.
- Not tested in a VM (QEMU has no Bluetooth): tested on hardware.
