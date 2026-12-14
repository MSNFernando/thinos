# thinOS roadmap

What gets built, in order. **thinOS Connect first** (2026-12-13): the smallest edition proves the base, the
updates and the hardware support, and it's useful on its own with plain RDP hosts. Desktop follows on the same base.
Development and testing happen in virtual machines (QEMU locally, and VMs on vBase) until thin clients are on hand.

## M1: an image that boots

A disk image built by one script, locally or in GitHub Actions, that boots in a VM.

- **Disk layout (GPT, UEFI):**

  | Partition | Size | What |
  |---|---|---|
  | `ESP` | 64 MiB | GRUB (`BOOTX64.EFI`), its menu and its environment block (which slot to boot, and whether it was tried) |
  | `thinos-a` | 1 GiB | system slot A: the root filesystem as SquashFS (read-only), with its kernel and initramfs inside |
  | `thinos-b` | 1 GiB | system slot B: the same, for the next update |
  | `thinos-data` | the rest | settings and anything kept between restarts (ext4) |

- **Booting a slot:** GRUB reads the kernel and initramfs straight from the slot's SquashFS, so each slot carries
  its own and the ESP never changes in an update. The SquashFS is lzo: GRUB can't read zstd, and with xz the
  shell's first start spent 33 s decompressing Qt (lzo 1 s, gzip 1.7 s; the slot is 341 MiB against xz's 310). thinOS's own initramfs mounts the slot read-only, puts a tmpfs
  over it (changes vanish at restart), mounts `thinos-data`, and starts OpenRC.
- **Base system:** Alpine Linux 3.24, `linux-lts`, OpenRC, eudev, networking by DHCP on Ethernet, a serial and VGA
  console. No SSH, no root password.
- **Checks in CI:** the build runs on every pull request; the image boots in QEMU (with OVMF) and must reach
  "thinOS is up" on the serial console within a time limit.

## M2: the shell

thinOS's own desktop: the shell *is* the Wayland compositor, written in QML with Qt's Wayland Compositor module, so
the dock and the app windows are managed together (2026-12-13; `cage` and a wlroots compositor were the
alternatives).

- The wallpaper (`wallpapers/`, *Ember light* by default), the dock along the bottom (apps, running windows,
  network, sound, clock, power).
- Settings: network (Ethernet, Wi-Fi with `iwd`), displays, sound, keyboard, time zone. Kept on `thinos-data`.
- Runs as an unprivileged user with `seatd`; GPU through Mesa.

Done so far (2026-12-13): `shell/Shell.qml` (a `WaylandCompositor` with xdg-shell, the wallpaper, the dock with
Connect, VPN, network, settings, the clock and power) runs from the OpenRC service `thinos-shell` as the user
`thinos` (groups video and input for now; `seatd` later), on eglfs/KMS. GPUs that only do 2D (VM displays, server
BMCs, firmware framebuffers) get Mesa's software renderer straight away; others keep their driver. The dock's
buttons don't open anything yet, and the clock shows UTC until the time zone setting exists.

0.2.1 (2026-12-14): the dock works. Input (mouse, touchpad, keyboard) comes from eglfs's own libinput handling;
0.2.0 took no clicks on a Lenovo T450s. The dock opens panels: Network (addresses, gateway, DNS), About this device
(Settings), Power (Shut down, Restart), and a note on Connect and VPN. The panels get their facts from
`thinos-agent`, a small root service on 127.0.0.1:8173 (busybox httpd and shell CGI scripts, `agent/`) that
answers only callers holding its token in `/run/thinos/agent-token`. A splash (`build/splash/`) shows from the
initramfs until the shell starts; Shift at power-on shows GRUB's menu, which also offers the other slot.

## M3: Connect

- **Remote desktops:** RDP (FreeRDP) and SPICE, full screen, with USB redirection, sound and several monitors to
  check early. **RDP done in 0.2.7** (2026-12-14, owner's request; `remote/README.md`): FreeRDP 3's SDL client as the
  user `rdp`, a window per saved computer that the remote desktop resizes to, sound (ALSA) and the clipboard;
  saved computers without passwords (typed at each connection, passed on standard input); certificates trusted
  the first time and refused if they change. **SPICE in 0.2.8** (`remote/README.md`): virt-viewer's remote-viewer
  in the same list (RDP or SPICE per computer), plain or TLS (system CAs), the guest resized to the window, sound
  through GStreamer; the shell finds each session's windows by its client's process ID. Still to come: `.vv` files
  from a broker, USB redirection, several monitors.
- **Connection list:** saved hosts, or a desktop service speaking thinOS's broker API (vBase Workspaces when it
  exists).
- **WireGuard:** a tunnel set up in Settings (or from the broker) before connecting.
- **Tailscale** (owner, 2026-12-14), done in 0.2.2: Alpine's `tailscale`, its sign-in kept on `thinos-data`
  (`/data/tailscale`), so a device signs in once. The VPN panel signs in (the login link and a QR code to approve
  from a phone), then shows the tailnet, the device's name and address, and the other devices; Disconnect, Connect
  and Sign out. Subnet routes are accepted (how vBase VPCs are reached); Tailscale's DNS and firewall rules are off.
  The device's tailnet name is `thinos-` and the end of its MAC address. Later: a pre-authorised key so many
  devices enrol at once, and MagicDNS names.
- Connect starts straight into the connection screen; signing out returns there.

## The dock (Connect, 0.2.7)

Done in 0.2.7 (2026-12-14, owner's request): Settings › Dock puts the dock at the bottom, left or right of the
screen (a column at the sides, the panels beside it), and can hide it automatically: while a window is open the
dock slides away and windows take the whole screen; it comes back while the pointer is at its edge (a tap on that
edge on a touch screen) and stays while a panel is open. With no window open it always shows. Settings in
`/data/thinos/dock.conf` (the agent's `dock` handler).

## Time and the dock's size (Connect, 0.2.8)

Done in 0.2.8 (2026-12-14, owner's report: the dock showed the wrong time, and a side dock's clock didn't fit):

- **The clock** is set from the internet (busybox `ntpd`, pool.ntp.org) and kept in the hardware clock as UTC
  (`hwclock`). **Settings › Time** chooses the time zone (search by city; Pacific/Auckland until one is chosen),
  saved in `/data/thinos/time.conf` (agent: `time`) and applied to `/etc/localtime` at each start. The shell runs in
  UTC and adds the zone's offset (asked again every minute, for summer time), so a new zone shows at once.
- **Settings › Dock › Size:** small, medium or large. A side dock's time and date shrink to fit its column.
- Windows that can't be resized (an app's message box) keep their own size, centred, instead of being maximized.

## Window management (Connect, 0.2.9)

Done in 0.2.9 (2026-12-14, owner's report: minimizing or resizing the browser seemed to freeze it):

- Windows start maximized in the room the dock leaves. An app's own title bar buttons now work: **restore** (the
  window floats at 70% of the room, moved by dragging its title bar and resized by its edges), **maximize** again, and
  **minimize** (hidden until it's chosen in the dock or the window list, which marks it). Clicking a window brings it
  to the front. Several browser windows (Ctrl+N) are listed by the dock's browser button.
- Dragging a tab out into a window of its own works since 0.2.10's pointer frames (`input/`): Chromium needed them
  to finish the drag (QEMU, 0.2.12: the tab became its own window at once). Task manager, shortcuts and touchpad
  settings came in 0.2.10–0.2.12.

## Scrolling, the touchpad and sound (Connect, 0.2.10)

Done in 0.2.10 (2026-12-14, owner's reports from the T450s):

- **Scrolling** (`input/README.md`): no app scrolled, with a mouse wheel or a touchpad. A shim loaded into the shell
  gives QtWayland's pointer the frame events Chromium waits for, and passes touchpad (two-finger) scrolling, which
  Qt's libinput handler dropped.
- **Settings › Touchpad** (laptops): tap to click (on), natural scrolling (off), pointer speed.
- **Sound** (`sound/README.md`): Settings › Sound (volume, mute, and the output when there's more than one), the
  volume and mute keys with a moment's level on screen; the speakers rather than HDMI by default; 20% until set.
- Next: Bluetooth (keyboards and mice), keyboard shortcuts, a task manager.

## Bluetooth (Connect, 0.2.11)

Done in 0.2.11 (2026-12-14, owner's request: "how will users connect a Bluetooth mouse and keyboard"):
`bluetooth/README.md`. BlueZ with adapters on at start and trusted devices reconnecting; pairings on thinos-data;
Settings › Bluetooth (on/off, nearby devices, pair with a keyboard's code shown, connect, disconnect, forget);
firmware for Intel, Realtek, Qualcomm, MediaTek and Broadcom chips (about 17 MB). Tested in QEMU without hardware
(a stand-in for bluetoothctl): to be tried on the T450s.

## Shortcuts and the task manager (Connect, 0.2.12)

Done in 0.2.12 (2026-12-14, owner's requests):

- **Ctrl+Alt+Del** opens the **task manager** (also Power › Task manager): the device's memory and load, the web
  browser and each remote desktop session with the memory its processes use, and **Force quit** / **End session**
  (agent: `tasks`). It used to **restart the device**: Alpine's inittab reboots on Ctrl+Alt+Del, and the kernel
  passes it to init even while the shell has the keyboard; that line is gone. In a remote desktop, Windows' own
  Ctrl+Alt+Del is Ctrl+Alt+End.
- **Alt+Tab** brings back the window used before; **Alt+F4** closes the window in front. Both go to a remote
  desktop instead while it has the keyboard, for its own windows. The volume keys always work.
- Later: an administrator PIN that locks settings (with fleet control).

## Layout: dock, or top bar and dock (Connect, 0.2.13)

Done in 0.2.13 (2026-12-14, owner: "make the two designs a setting… just the dock or both dock and top bar"): Settings ›
Dock › Layout. **Dock** (the default): everything in the dock. **Top bar and dock**: a top bar with the front
window's title, sound, VPN, network, power and the date and time (their panels hang below it), and a dock with
remote desktop, the browser and settings. One build for both: the top bar test builds (branches `topbar-*`, channel
`topbar`) end here. A device that ran a top bar build keeps the top bar (the agent writes `layout=topbar` once).

## Test channels

Dev builds can follow another channel for an experiment, signed with the dev key; moving to it, or back, offers
its build even when its version isn't newer. The first, `topbar` (a top bar instead of the clock and status buttons
in the dock, 2026-12-14), ended in 0.2.13 when the top bar became a layout setting: the owner's Lenovo moved to Dev,
the channel's list and Imager entry were removed and the `topbar-*` branches deleted (its releases stay). A build from
it follows dev.

## M4: updates

Done in 0.2.3 (2026-12-14):

- **Where updates come from** (owner, 2026-12-14): GitHub releases for now, as vBase does; later through vBase or
  a dedicated fleet-control service (staged rollouts, pinning a version).
- **The update list** for each channel (stable, beta) is `thinos/<channel>.json` in MSNFernando/vbase-releases,
  beside vBase Imager's list, with a minisign signature (`.minisig`). It names the version and the release's
  `thinos-<version>-slot.sqfs` with its size and SHA-256. `release/update-list.sh` writes and signs it.
- **The signing key** is minisign's; the public half is built in (`build/update.pub`), the secret half is never in
  this repository (kept by the owner; 1Password).
- **On the device** (`build/thinos-update`, run by the agent and by crond every 6 hours with a random wait, and 90 s
  after start-up): the list's signature is checked, a newer version is streamed into the spare slot, read back and
  checked against the SHA-256, and GRUB is told to try that slot first, once. Settings shows "Restart to update"
  (and the dock's Settings button a dot). The new system marks itself good once it's up. If it doesn't come up,
  GRUB starts the old slot, which notes the failure (Settings says so) and doesn't fetch that version again by
  itself. If the new slot's kernel won't even load, GRUB's `fallback` starts the other entry (sticks made with
  0.2.3 and later: updates don't rewrite the ESP).
- Settings: the channel (stable or beta), Check now, Download, Restart to update.

## Web browser (Connect, after the updater)

- **A general browser** (owner, 2026-12-14), so a quick search doesn't need a remote desktop: Chromium as a Wayland
  app in the shell, with managed policy built into the system: `ForceEphemeralProfiles`, no browser sign-in, no
  saved passwords or autofill, and its home in memory, wiped when it closes.
- **Switched on or off in settings** (owner): off removes it from the dock; later set from fleet control.
- **Several windows** (owner, 2026-12-14): the dock's Browser button shows a line when it's open and the number
  of windows when there's more than one; clicking opens it, brings its one window forward, or lists the windows to
  choose from (with **New window**). Dialogs that belong to a window (file pickers, sign-in pop-ups) open at their
  own size, centred. Later: previews in the list, and the same for remote-desktop sessions (M3).
- Planned as 0.2.4. The fuller edition with synced profiles is the Desktop edition, later.

## Wi-Fi (Connect, 0.2.5)

Done in 0.2.5 (2026-12-14, owner's request):

- **iwd**, which joins networks and runs DHCP itself; its saved networks on `thinos-data` (`/data/iwd`, root
  only, given to iwd as `STATE_DIRECTORY`: through a symlink it saved networks but never loaded them). Adapters
  the kernel makes are used as they are (`DefaultInterface`). DNS from Ethernet and Wi-Fi merge through
  openresolv.
- **Firmware** (`build/firmware-select.sh`, about 43 MB): Intel `iwlwifi` (the newest version per chip), Realtek,
  MediaTek and Qualcomm Atheros laptop and USB chips, Broadcom PCIe.
- **Network panel › Wi-Fi:** On/Off, nearby networks (saved, open or secured, signal), connect (a password for a
  new secured network), Forget. A new network's password passes on iwctl's command line, so `/proc` is mounted
  with `hidepid=invisible`: only root sees root's processes.
- Tested in QEMU with `mac80211_hwsim` (a hostapd WPA2 access point on a second simulated radio): a wrong password
  is refused and not saved; the right one connects and gets an address; the device rejoins after a restart.
- Later: enterprise Wi-Fi (802.1X) from fleet control; an on-screen keyboard for touch-only devices; graphics
  firmware (AMD thin clients such as the HP t640 fall back to software drawing without it) in M5.

## Power (Connect, 0.2.6)

Done in 0.2.6 (2026-12-14, owner's request: "otherwise the screen will stay on indefinitely"):

- **ThinOS.Power** (`shell/plugin`, C++, built in the build container): `IdleMonitor` (seconds since the last
  keyboard, mouse or touch input, including input to app windows) and `ScreenPower` (DPMS through Qt's KMS backend:
  monitors go to standby).
- **Dim** after 5 minutes (a dark veil, and a laptop panel's backlight to 30%), **screen off** after 10, any input
  wakes both. **Sleep** (suspend to RAM, or s2idle) after an idle time that's off by default, and when a laptop's
  lid closes (busybox acpid, `LID/00000080`). Settings › Power sets the times and the lid.
- An app that asks for the screen to stay on (Wayland idle-inhibit, e.g. a video) holds them off.
- Tested in QEMU: dims, the display's DPMS goes Off, a key brings it back; the system suspends. Waking from sleep
  couldn't be tested in QEMU (no wake source there), so idle sleep stays off by default until a real laptop (the
  T450s) shows it wakes.

## M5: real hardware and releases

- **Both ways from one stick** (owner, 2026-12-13): thinOS runs straight from the USB stick (the
  same layout, written whole), and the stick's boot menu also offers **Install to this computer**,
  which writes the layout to the thin client's own disk. Installed is the everyday choice (faster;
  sticks wear out); the stick suits trying a machine or getting going again.
- Hardware support: Wi-Fi firmware, graphics, a first list of tested thin-client models.
- **vBase Imager writes thinOS sticks** (owner, 2026-12-13): thinOS appears in Imager's list beside
  vBase, from the same releases feed, signed the same way.

## Then: thinOS Desktop

Chromium, Thunderbird and the full dock, on the same base and update mechanism.

## Later

Device management (enrolment with a vBase tenant, settings pushed from the console), ARM64, Secure Boot.
