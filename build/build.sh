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

# What thinOS Connect's base needs in M1; the shell and apps come in M2 and M3
PACKAGES="alpine-base linux-lts linux-firmware-none eudev busybox-openrc openrc kmod e2fsprogs dosfstools tzdata ca-certificates"

log() { echo "==> $*"; }

log "build tools"
apk add -q squashfs-tools mtools dosfstools e2fsprogs sfdisk grub-efi mkinitfs coreutils

log "the system (Alpine $ALPINE)"
mkdir -p "$ROOT/etc/apk"
cp -r /etc/apk/keys "$ROOT/etc/apk/"
printf '%s\n' "https://dl-cdn.alpinelinux.org/alpine/$ALPINE/main" "https://dl-cdn.alpinelinux.org/alpine/$ALPINE/community" \
    > "$ROOT/etc/apk/repositories"
apk add -q --root "$ROOT" --initdb $PACKAGES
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
cat > "$ROOT/etc/inittab" <<'EOF'
::sysinit:/sbin/openrc sysinit
::sysinit:/sbin/openrc boot
::wait:/sbin/openrc default
::ctrlaltdel:/sbin/reboot
::shutdown:/sbin/openrc shutdown
EOF
mkdir -p "$ROOT/data" "$ROOT/boot/efi"
# Kernel names for network interfaces (eth0), as /etc/network/interfaces expects
mkdir -p "$ROOT/etc/udev/rules.d"
ln -sf /dev/null "$ROOT/etc/udev/rules.d/80-net-name-slot.rules"

# Once the system is up, tell GRUB this slot is good (it would fall back at the next start otherwise)
install -m 0755 "$HERE/thinos-up" "$ROOT/etc/init.d/thinos-up"

for s in devfs dmesg udev udev-trigger udev-settle; do chroot "$ROOT" rc-update -q add "$s" sysinit; done
for s in modules sysctl hostname bootmisc syslog networking; do chroot "$ROOT" rc-update -q add "$s" boot; done
chroot "$ROOT" rc-update -q add thinos-up default
for s in mount-ro killprocs savecache; do chroot "$ROOT" rc-update -q add "$s" shutdown; done

log "initramfs"
mkdir -p "$WORK/mkinitfs/features.d"
cp -r /etc/mkinitfs/features.d/. "$WORK/mkinitfs/features.d/"
echo 'features="base ata nvme scsi usb virtio ext4 squashfs mmc kms"' > "$WORK/mkinitfs/mkinitfs.conf"
echo 'kernel/fs/overlayfs/*' > "$WORK/mkinitfs/features.d/thinos.modules"
mkinitfs -q -c "$WORK/mkinitfs/mkinitfs.conf" -P "$WORK/mkinitfs/features.d" -F "base ata nvme scsi usb virtio ext4 squashfs mmc kms thinos" \
    -b "$ROOT" -i "$HERE/initramfs-init" -o "$ROOT/boot/thinos-initramfs" "$KVER"

log "slot image (SquashFS)"
rm -rf "$ROOT/var/cache/apk"/* "$ROOT/etc/apk/cache"
mkdir -p "$OUT"
SLOT="$OUT/thinos-$VERSION-slot.sqfs"
# xz: GRUB reads the kernel straight from the slot, and its SquashFS reader knows gzip, lzo and xz
mksquashfs "$ROOT" "$SLOT" -comp xz -noappend -quiet -no-progress
[ "$(stat -c %s "$SLOT")" -lt $((SLOT_MIB * 1024 * 1024)) ] || { echo "the system is bigger than a slot" >&2; exit 1; }

log "ESP"
grub-mkimage -O x86_64-efi -p /EFI/thinos -o "$WORK/BOOTX64.EFI" \
    part_gpt fat squash4 normal linux echo test regexp loadenv configfile search all_video efi_gop
grub-editenv "$WORK/grubenv" create
grub-editenv "$WORK/grubenv" set ORDER="A B" A_OK=1 A_TRY=0 B_OK=0 B_TRY=0
ESP="$WORK/esp.img"
mkfs.vfat -C -n ESP "$ESP" $((ESP_MIB * 1024)) >/dev/null
mmd -i "$ESP" ::/EFI ::/EFI/BOOT ::/EFI/thinos
mcopy -i "$ESP" "$WORK/BOOTX64.EFI" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$ESP" "$HERE/grub.cfg" "$WORK/grubenv" ::/EFI/thinos/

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
