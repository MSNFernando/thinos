#!/bin/sh
# Builds a thinOS disk image (M1: boots to a console; see docs/roadmap.md).
#
#   ./build/run.sh [OUT]        from the repository, on any Linux with Docker (what CI runs)
#   build/build.sh OUT          inside an Alpine 3.24 container as root (run.sh does this)
#
# Writes OUT/thinos-<version>.img (raw GPT disk: ESP, slots A and B, thinos-data) and OUT/thinos-<version>-slot.sqfs
# (the system on its own, what an update writes to the spare slot). Needs no loop devices or privileges: each
# filesystem is made as a file and copied into the disk image at its partition's offset.
set -eu

OUT="${1:?usage: build.sh OUT}"
HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION="${THINOS_VERSION:-dev-$(date -u +%Y%m%d%H%M)}"
ALPINE="${ALPINE_BRANCH:-v3.24}"
WORK="$(mktemp -d)"
ROOT="$WORK/rootfs"
trap 'rm -rf "$WORK"' EXIT

ESP_MIB=64
SLOT_MIB=1024
DATA_MIB=256

# thinOS Connect's base (M1) and its shell (M2): Qt Quick with Wayland Compositor on the GPU (eglfs over KMS, Mesa's
# drivers, llvmpipe where there's no GPU), libinput for keyboard and mouse; Tailscale for the VPN panel (qrencode for
# its sign-in QR code, jq to read its status); curl and minisign for updates; Chromium for the web browser
# (browser/README.md); iwd for Wi-Fi (with D-Bus, which it needs, and openresolv, through which it and udhcpc set
# the DNS servers); remote desktops (remote/README.md): FreeRDP's SDL client for RDP, virt-viewer's remote-viewer
# for SPICE (GStreamer's base plugins for its sound), ALSA for their sound
PACKAGES="alpine-base linux-lts linux-firmware-none eudev busybox-openrc busybox-extras openrc kmod e2fsprogs dosfstools tzdata ca-certificates
 qt6-qtdeclarative qt6-qtwayland qt6-qtsvg qt6-qtimageformats mesa-dri-gallium mesa-egl mesa-gbm libinput font-dejavu
 tailscale tailscale-openrc libqrencode-tools jq curl minisign
 chromium
 iwd iwd-openrc dbus dbus-openrc openresolv wireless-regdb
 bluez bluez-openrc
 freerdp alsa-lib virt-viewer gst-plugins-base"

log() { echo "==> $*"; }

log "build tools"
apk add -q squashfs-tools mtools dosfstools e2fsprogs sfdisk grub-efi mkinitfs coreutils

log "the system (Alpine $ALPINE)"
mkdir -p "$ROOT/etc/apk"
cp -r /etc/apk/keys "$ROOT/etc/apk/"
printf '%s\n' "https://dl-cdn.alpinelinux.org/alpine/$ALPINE/main" "https://dl-cdn.alpinelinux.org/alpine/$ALPINE/community" \
    > "$ROOT/etc/apk/repositories"
apk add -q --root "$ROOT" --initdb $PACKAGES
# Wi-Fi firmware: only the Wi-Fi files from Alpine's firmware packages (the whole Intel package alone is 116 MiB of
# cameras and GPUs), chosen by firmware-select.sh: Intel (iwlwifi, the newest version per chip), Realtek (rtlwifi,
# rtw88, rtw89), MediaTek and Qualcomm Atheros laptop and USB chips, Broadcom PCIe: most thin clients and laptops.
FW="$WORK/firmware"
mkdir -p "$FW/etc/apk"
cp -r /etc/apk/keys "$FW/etc/apk/"
cp "$ROOT/etc/apk/repositories" "$FW/etc/apk/"
apk add -q --root "$FW" --initdb --no-scripts linux-firmware-intel linux-firmware-rtlwifi linux-firmware-rtw88 \
    linux-firmware-rtw89 linux-firmware-mediatek linux-firmware-ath10k linux-firmware-brcm linux-firmware-rtl_bt \
    linux-firmware-qca
sh "$HERE/firmware-select.sh" "$FW/lib/firmware" > "$WORK/firmware.list"
( cd "$FW/lib/firmware" && tar -cf - -T "$WORK/firmware.list" ) | ( mkdir -p "$ROOT/lib/firmware" && cd "$ROOT/lib/firmware" && tar -xf - )
log "Wi-Fi and Bluetooth firmware: $(wc -l < "$WORK/firmware.list") files, $(du -sh "$ROOT/lib/firmware" | cut -f1)"
rm -rf "$FW"
# Only grub-editenv is used in the system (to mark a slot good); GRUB's own scripts would set up a boot loader here
apk add -q --root "$ROOT" --no-scripts grub
# Alpine's own initramfs (from the kernel's install script): thinOS makes its own below
rm -f "$ROOT"/boot/initramfs-*
KVER="$(ls "$ROOT/lib/modules")"

log "configuring (kernel $KVER)"
echo thinos > "$ROOT/etc/hostname"
cat > "$ROOT/etc/os-release" <<EOF
NAME="thinOS"
ID=thinos
ID_LIKE=alpine
VERSION_ID=$VERSION
PRETTY_NAME="thinOS Connect $VERSION"
HOME_URL="https://github.com/MSNFernando/thinos"
EOF
cat > "$ROOT/etc/network/interfaces" <<'EOF'
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
EOF
# No root password and no SSH: nothing to sign in to at the console in M1
sed -i 's|^root:[^:]*:|root:*:|' "$ROOT/etc/shadow"
# No ctrlaltdel line: Ctrl+Alt+Del is the shell's task manager. With one, init restarted the device whenever it was
# pressed (the kernel tells init even while the shell has the keyboard), in a remote desktop too, out of Windows habit.
cat > "$ROOT/etc/inittab" <<'EOF'
::sysinit:/sbin/openrc sysinit
::sysinit:/sbin/openrc boot
::wait:/sbin/openrc default
::shutdown:/sbin/openrc shutdown
EOF
mkdir -p "$ROOT/data" "$ROOT/boot/efi"
# Wi-Fi: iwd connects and runs DHCP itself, and passes DNS servers to openresolv (as udhcpc does for Ethernet); its
# saved networks are kept on thinos-data (/data/iwd, root only, made by the initramfs; given to iwd as its state
# directory: through a symlink at /var/lib/iwd it saved networks but never loaded them)
cat > "$ROOT/etc/iwd/main.conf" <<'EOF'
[General]
EnableNetworkConfiguration=true

[Network]
NameResolvingService=resolvconf

[DriverQuirks]
# Use the adapters the kernel made (wlan0…) rather than replacing them with iwd's own
DefaultInterface=*
EOF
printf '\n# thinOS: saved networks on thinos-data\nexport STATE_DIRECTORY=/data/iwd\n' >> "$ROOT/etc/conf.d/iwd"
# DNS from Ethernet (udhcpc) and Wi-Fi (iwd) both go through openresolv: Alpine's udhcpc script does so only when
# resolv.conf already says it's generated by resolvconf
printf '# Generated by resolvconf\n' > "$ROOT/etc/resolv.conf"
# Bluetooth (bluetooth/README.md): BlueZ, adapters on at start, paired keyboards and mice reconnecting by themselves;
# pairings on thinos-data (bound to /var/lib/bluetooth by the initramfs). uhid: BlueZ's keyboards and mice.
install -m 0644 "$HERE/../bluetooth/main.conf" "$ROOT/etc/bluetooth/main.conf"
echo uhid >> "$ROOT/etc/modules"
# Tailscale keeps its sign-in on thinos-data (the system is read-only and starts afresh each boot); its tunnel needs tun
cat >> "$ROOT/etc/conf.d/tailscale" <<'EOF'

# thinOS: the sign-in is kept on thinos-data
statedir="/data/tailscale"
EOF
echo tun >> "$ROOT/etc/modules"
# Kernel names for network interfaces (eth0), as /etc/network/interfaces expects
mkdir -p "$ROOT/etc/udev/rules.d"
ln -sf /dev/null "$ROOT/etc/udev/rules.d/80-net-name-slot.rules"

# The shell, as its own unprivileged user with the GPU and input devices
chroot "$ROOT" adduser -D -H -h /run/thinos -s /sbin/nologin -g "thinOS shell" thinos
chroot "$ROOT" addgroup thinos video
chroot "$ROOT" addgroup thinos input
# The shell's display is shared with the group "wayland" (/run/thinos-display): the web browser's user is in it.
# The shell's own runtime folder (/run/thinos: the agent's token) stays the shell's alone.
chroot "$ROOT" addgroup -S wayland
chroot "$ROOT" addgroup thinos wayland
chroot "$ROOT" adduser -D -H -h /run/browser -s /sbin/nologin -g "thinOS web browser" browser
for g in wayland video audio; do chroot "$ROOT" addgroup browser "$g"; done
mkdir -p "$ROOT/etc/chromium/policies/managed" "$ROOT/usr/lib/thinos"
install -m 0644 "$HERE/../browser/policy.json" "$ROOT/etc/chromium/policies/managed/thinos.json"
install -m 0755 "$HERE/../browser/browser-session" "$ROOT/usr/lib/thinos/browser-session"
# Remote desktops (remote/): FreeRDP or remote-viewer as the user "remote", on the shell's display, with sound
chroot "$ROOT" adduser -D -H -h /run/remote -s /sbin/nologin -g "thinOS remote desktop" remote
for g in wayland video audio; do chroot "$ROOT" addgroup remote "$g"; done
install -m 0755 "$HERE/../remote/remote-session" "$ROOT/usr/lib/thinos/remote-session"
mkdir -p "$ROOT/usr/share/thinos/wallpapers"
cp -r "$HERE/../shell" "$ROOT/usr/share/thinos/shell"
rm -rf "$ROOT/usr/share/thinos/shell/plugin"
# The shell's native part (shell/plugin: idle time and screen power), compiled here against the same Alpine Qt;
# the compilers stay in this build container
log "the shell's plugin (ThinOS.Power)"
apk add -q qt6-qtbase-dev qt6-qtbase-private-dev qt6-qtdeclarative-dev cmake g++ samurai
cmake -S "$HERE/../shell/plugin" -B "$WORK/plugin" -G Ninja -DCMAKE_BUILD_TYPE=Release > "$WORK/plugin.log" 2>&1 \
    && cmake --build "$WORK/plugin" >> "$WORK/plugin.log" 2>&1 || { cat "$WORK/plugin.log"; exit 1; }
P="$ROOT/usr/lib/qt6/qml/ThinOS/Power"
mkdir -p "$P"
install -m 0755 "$WORK/plugin/ThinOS/Power/libthinospower.so" "$P/"
install -m 0644 "$WORK/plugin/ThinOS/Power/qmldir" "$WORK/plugin/ThinOS/Power/thinospower.qmltypes" "$P/"
# The shell's input shim (input/: touchpad scrolling and settings, and wl_pointer frames so apps act on scrolling),
# loaded into the shell with LD_PRELOAD; debug images also get a virtual touchpad for tests (and uinput, which it
# needs)
log "the input shim"
apk add -q gcc musl-dev libinput-dev wayland-dev linux-headers
gcc -O2 -Wall -shared -fPIC -o "$ROOT/usr/lib/thinos/libthinos-input.so" "$HERE/../input/thinos-input.c" \
    "$HERE/../input/thinos-wayland.c" -ldl -linput -lwayland-server
# Sound (sound/): the volume tool (alsa-lib's mixer) and the output's setup at each start
apk add -q alsa-lib-dev
gcc -O2 -Wall -o "$ROOT/usr/lib/thinos/thinos-volume" "$HERE/../sound/thinos-volume.c" -lasound
install -m 0755 "$HERE/../sound/sound-setup" "$ROOT/usr/lib/thinos/sound-setup"
if [ "${THINOS_DEBUG:-}" = 1 ]; then
    gcc -O2 -Wall -o "$ROOT/usr/lib/thinos/test-touchpad" "$HERE/../input/test-touchpad.c"
    echo uinput >> "$ROOT/etc/modules"
fi
cp "$HERE/../wallpapers/1920x1080/ember-light.webp" "$ROOT/usr/share/thinos/wallpapers/"
install -m 0755 "$HERE/thinos-shell" "$ROOT/etc/init.d/thinos-shell"
# The agent: what the shell asks the system for (agent/; served on 127.0.0.1 only). Only cgi-bin is under httpd's
# home, so nothing else there can be fetched
mkdir -p "$ROOT/usr/share/thinos/agent/cgi-bin" "$ROOT/usr/lib/thinos"
install -m 0755 "$HERE/../agent/cgi-bin/"* "$ROOT/usr/share/thinos/agent/cgi-bin/"
install -m 0644 "$HERE/../agent/common.sh" "$ROOT/usr/lib/thinos/agent-common.sh"
install -m 0755 "$HERE/thinos-agent" "$ROOT/etc/init.d/thinos-agent"
# Power: sleep, and what closing the lid does (busybox acpid names it LID/00000080 and runs that under /etc/acpi)
install -m 0755 "$HERE/suspend" "$HERE/lid" "$ROOT/usr/lib/thinos/"
mkdir -p "$ROOT/etc/acpi/LID"
ln -sf /usr/lib/thinos/lid "$ROOT/etc/acpi/LID/00000080"
# Updates (M4): the updater, the key its lists are signed with, and its schedule (every 6 hours; each device then
# waits a random time of its own, so they don't all fetch at once)
install -m 0755 "$HERE/thinos-update" "$ROOT/usr/sbin/thinos-update"
# Release builds trust only the release key (kept by the owner) and follow stable or beta; dev builds
# (THINOS_UPDATE_KEY=dev) trust only the dev key (kept on the build machine) and follow the dev channel, so a
# dev-signed list can never update a release-built device
case "${THINOS_UPDATE_KEY:-release}" in
    release) install -m 0644 "$HERE/update.pub" "$ROOT/usr/share/thinos/update.pub"; echo stable > "$ROOT/usr/share/thinos/update-channel" ;;
    # A test build for an experiment: THINOS_UPDATE_CHANNEL=topbar (its own channel, still the dev key)
    dev) install -m 0644 "$HERE/update-dev.pub" "$ROOT/usr/share/thinos/update.pub"
         case "${THINOS_UPDATE_CHANNEL:-dev}" in dev|topbar) ;; *) echo "THINOS_UPDATE_CHANNEL must be dev or topbar" >&2; exit 1 ;; esac
         echo "${THINOS_UPDATE_CHANNEL:-dev}" > "$ROOT/usr/share/thinos/update-channel" ;;
    *) echo "THINOS_UPDATE_KEY must be release or dev" >&2; exit 1 ;;
esac
mkdir -p "$ROOT/etc/crontabs"
echo "0 */6 * * * /usr/sbin/thinos-update auto" > "$ROOT/etc/crontabs/root"

# Debug builds only: a root shell on the serial port, for poking at a test VM (never in a release)
if [ "${THINOS_DEBUG:-}" = 1 ]; then echo 'ttyS0::respawn:/bin/sh -l' >> "$ROOT/etc/inittab"; fi

# Once the system is up, tell GRUB this slot is good (it would fall back at the next start otherwise)
install -m 0755 "$HERE/thinos-up" "$ROOT/etc/init.d/thinos-up"

for s in devfs dmesg udev udev-trigger udev-settle; do chroot "$ROOT" rc-update -q add "$s" sysinit; done
for s in modules sysctl hostname bootmisc syslog networking hwclock; do chroot "$ROOT" rc-update -q add "$s" boot; done
chroot "$ROOT" rc-update -q add thinos-up default
chroot "$ROOT" rc-update -q add thinos-agent default
chroot "$ROOT" rc-update -q add tailscale default
for s in dbus iwd bluetooth acpid; do chroot "$ROOT" rc-update -q add "$s" default; done
chroot "$ROOT" rc-update -q add crond default
# The clock: set from the internet (busybox ntpd, pool.ntp.org; Alpine's defaults), kept in the hardware clock as UTC
# (hwclock, above); the time zone is Pacific/Auckland until one is chosen in Settings (agent: time)
chroot "$ROOT" rc-update -q add ntpd default
ln -sf /usr/share/zoneinfo/Pacific/Auckland "$ROOT/etc/localtime"
chroot "$ROOT" rc-update -q add thinos-shell default
for s in mount-ro killprocs savecache; do chroot "$ROOT" rc-update -q add "$s" shutdown; done

log "initramfs"
mkdir -p "$WORK/mkinitfs/features.d"
cp -r /etc/mkinitfs/features.d/. "$WORK/mkinitfs/features.d/"
echo 'features="base ata nvme scsi usb virtio ext4 squashfs mmc kms"' > "$WORK/mkinitfs/mkinitfs.conf"
echo 'kernel/fs/overlayfs/*' > "$WORK/mkinitfs/features.d/thinos.modules"
# The boot splash goes into the initramfs (build/splash)
install -D -m 0644 "$HERE/splash/splash.ppm" "$ROOT/usr/share/thinos/splash.ppm"
echo '/usr/share/thinos/splash.ppm' > "$WORK/mkinitfs/features.d/thinos.files"
mkinitfs -q -c "$WORK/mkinitfs/mkinitfs.conf" -P "$WORK/mkinitfs/features.d" -F "base ata nvme scsi usb virtio ext4 squashfs mmc kms thinos" \
    -b "$ROOT" -i "$HERE/initramfs-init" -o "$ROOT/boot/thinos-initramfs" "$KVER"

log "slot image (SquashFS)"
rm -rf "$ROOT/var/cache/apk"/* "$ROOT/etc/apk/cache"
mkdir -p "$OUT"
SLOT="$OUT/thinos-$VERSION-slot.sqfs"
# xz: GRUB reads the kernel straight from the slot, and its SquashFS reader knows gzip, lzo and xz
mksquashfs "$ROOT" "$SLOT" -comp ${THINOS_COMP:-lzo} -noappend -quiet -no-progress
[ "$(stat -c %s "$SLOT")" -lt $((SLOT_MIB * 1024 * 1024)) ] || { echo "the system is bigger than a slot" >&2; exit 1; }

log "ESP"
grub-mkimage -O x86_64-efi -p /EFI/thinos -o "$WORK/BOOTX64.EFI" \
    part_gpt fat squash4 normal linux echo test regexp loadenv configfile search all_video efi_gop keystatus
grub-editenv "$WORK/grubenv" create
grub-editenv "$WORK/grubenv" set ORDER="A B" A_OK=1 A_TRY=0 B_OK=0 B_TRY=0
ESP="$WORK/esp.img"
mkfs.vfat -C -n ESP "$ESP" $((ESP_MIB * 1024)) >/dev/null
mmd -i "$ESP" ::/EFI ::/EFI/BOOT ::/EFI/thinos
mcopy -i "$ESP" "$WORK/BOOTX64.EFI" ::/EFI/BOOT/BOOTX64.EFI
# THINOS_DEBUG=1: thinos.debug on the kernel's command line (the initramfs's timings, the shell's log on serial)
if [ "${THINOS_DEBUG:-}" = 1 ]; then sed 's/ quiet / quiet thinos.debug /' "$HERE/grub.cfg" > "$WORK/grub.cfg"; else cp "$HERE/grub.cfg" "$WORK/grub.cfg"; fi
mcopy -i "$ESP" "$WORK/grub.cfg" "$WORK/grubenv" ::/EFI/thinos/

log "thinos-data"
DATA="$WORK/data.img"
truncate -s ${DATA_MIB}M "$DATA"
mkfs.ext4 -q -L thinos-data "$DATA"

log "disk image"
IMG="$OUT/thinos-$VERSION.img"
TOTAL=$((1 + ESP_MIB + SLOT_MIB * 2 + DATA_MIB + 1))
rm -f "$IMG"
truncate -s ${TOTAL}M "$IMG"
sfdisk -q "$IMG" <<EOF
label: gpt
start=1MiB, size=${ESP_MIB}MiB, type=uefi, name=ESP
size=${SLOT_MIB}MiB, type=linux, name=thinos-a
size=${SLOT_MIB}MiB, type=linux, name=thinos-b
size=${DATA_MIB}MiB, type=linux, name=thinos-data
EOF
put() { dd if="$1" of="$IMG" bs=1M seek="$2" conv=notrunc,sparse status=none; }
put "$ESP" 1
put "$SLOT" $((1 + ESP_MIB))
put "$DATA" $((1 + ESP_MIB + SLOT_MIB * 2))

log "done: $IMG ($(du -h "$IMG" | cut -f1) used of ${TOTAL} MiB), slot $(du -h "$SLOT" | cut -f1)"
