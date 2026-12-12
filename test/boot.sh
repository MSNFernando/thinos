#!/bin/sh
# Boots a thinOS image in QEMU with UEFI (OVMF) and waits for "thinOS is up" on the serial console.
# The test copy's disk ignores flushes (cache=unsafe): on a build machine that has just written gigabytes, each flush
# waits for all of it, and the first mount of thinos-data took up to 50 s for that reason alone.
#   test/boot.sh IMAGE [SECONDS]   → exit 0 when it comes up; serial.log and screen.png beside the image
#   SHOT_DELAY=20 test/boot.sh …    → the screenshot 20 s after it's up (the shell draws after "thinOS is up")
set -u
IMG="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
LIMIT="${2:-180}"
DIR="$(dirname "$IMG")"
OVMF="${OVMF_DIR:-/usr/share/OVMF}"
cp "$OVMF/OVMF_VARS_4M.fd" "$DIR/vars.fd"
cp --sparse=always "$IMG" "$DIR/test.img"
rm -f "$DIR/serial.log" "$DIR/screen.ppm"
PORT=$((40000 + $$ % 20000))
qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 1024 -smp 2 -no-reboot \
    -drive if=pflash,format=raw,readonly=on,file="$OVMF/OVMF_CODE_4M.fd" -drive if=pflash,format=raw,file="$DIR/vars.fd" \
    -drive file="$DIR/test.img",format=raw,if=virtio,cache=unsafe -nic user,model=virtio-net-pci -device virtio-rng-pci -vga std -display none \
    -serial file:"$DIR/serial.log" -monitor tcp:127.0.0.1:$PORT,server,nowait &
QEMU=$!
rc=1
i=0
while [ $i -lt "$LIMIT" ] && kill -0 $QEMU 2>/dev/null; do
    if grep -q "thinOS is up" "$DIR/serial.log" 2>/dev/null; then rc=0; sleep "${SHOT_DELAY:-3}"; break; fi
    sleep 1; i=$((i + 1))
done
python3 - "$PORT" "$DIR/screen.ppm" <<'PY' 2>/dev/null
import socket, sys, time
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=5); time.sleep(0.5); s.recv(4096)
s.send(f"screendump {sys.argv[2]}\n".encode()); time.sleep(1.5); s.send(b"quit\n"); time.sleep(0.5)
PY
kill $QEMU 2>/dev/null; wait $QEMU 2>/dev/null
[ -f "$DIR/screen.ppm" ] && convert "$DIR/screen.ppm" "$DIR/screen.png" 2>/dev/null
tr -d '\r' < "$DIR/serial.log" | sed 's/\x1b\[[0-9;=]*[a-zA-Z]//g' | grep -v '^\s*$' | tail -25
echo "result: $([ $rc = 0 ] && echo "came up" || echo "did not come up within ${LIMIT}s")"
rm -f "$DIR/test.img" "$DIR/vars.fd" "$DIR/screen.ppm"
exit $rc
