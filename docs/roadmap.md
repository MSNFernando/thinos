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

## M3: Connect

- **Remote desktops:** RDP (FreeRDP) and SPICE, full screen, with USB redirection, sound and several monitors to
  check early.
- **Connection list:** saved hosts, or a desktop service speaking thinOS's broker API (vBase Workspaces when it
  exists).
- **WireGuard:** a tunnel set up in Settings (or from the broker) before connecting.
- Connect starts straight into the connection screen; signing out returns there.

## M4: updates

- An update is a signed slot image (SquashFS plus a signature). The updater checks the signature, writes it to the
  spare slot, and tells GRUB to try it once. The new system marks itself good once it's up; if it doesn't come up,
  GRUB falls back to the old slot at the next start.
- Signing keys live in 1Password, never in the repository.
- Update channel (stable, beta) and where it's hosted: to decide.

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
