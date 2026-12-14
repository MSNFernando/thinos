#!/bin/sh
# Writes and signs thinOS's update list for a channel (docs/roadmap.md, M4), for publishing beside vBase Imager's list:
#   release/update-list.sh VERSION SLOT_IMAGE RELEASES_CHECKOUT CHANNEL...
#     VERSION            e.g. 0.2.3 (the release v<VERSION> must carry SLOT_IMAGE as thinos-<VERSION>-slot.sqfs)
#     SLOT_IMAGE         the build's thinos-<VERSION>-slot.sqfs
#     RELEASES_CHECKOUT  a clone of MSNFernando/vbase-releases; writes thinos/<channel>.json and .json.minisig there
#     CHANNEL            stable and/or beta (signed with the release key), or dev or topbar (a test channel) (the dev
#                        key, for dev builds)
# The signing key comes from THINOS_SIGNING_KEY (a minisign secret key file). Neither key is in this repository: the
# release key is kept in 1Password; the dev key stays on the build machine (~/.config/thinos-signing/thinos-dev.key). minisign runs from Alpine in Docker when it isn't installed here.
set -eu
[ $# -ge 4 ] || { sed -n '2,8p' "$0" >&2; exit 2; }
VERSION=$1; SLOT=$2; OUT=$3; shift 3
KEY=${THINOS_SIGNING_KEY:?set THINOS_SIGNING_KEY to the signing key file}
[ -r "$KEY" ] || { echo "can't read $KEY" >&2; exit 1; }
[ -f "$SLOT" ] || { echo "no slot image $SLOT" >&2; exit 1; }

size=$(stat -c %s "$SLOT")
sha=$(sha256sum "$SLOT" | cut -d' ' -f1)
url="${THINOS_SLOT_URL:-https://github.com/MSNFernando/thinos/releases/download/v$VERSION/thinos-$VERSION-slot.sqfs}"   # THINOS_SLOT_URL: tests
mkdir -p "$OUT/thinos"

sign() {  # sign() FILE
    if command -v minisign >/dev/null; then
        minisign -S -s "$KEY" -m "$1" -t "thinOS $VERSION update list" >/dev/null
    else
        docker run --rm -v "$(cd "$(dirname "$KEY")" && pwd)/$(basename "$KEY"):/key:ro" \
            -v "$(cd "$(dirname "$1")" && pwd):/w" alpine:3.24 sh -c \
            "apk add -q --no-cache minisign >/dev/null && minisign -S -s /key -m /w/$(basename "$1") -t 'thinOS $VERSION update list' >/dev/null && chown $(id -u):$(id -g) /w/$(basename "$1").minisig"
    fi
}

for channel in "$@"; do
    case "$channel" in stable|beta|dev|topbar) ;; *) echo "channel must be stable, beta, dev or topbar" >&2; exit 2 ;; esac
    f="$OUT/thinos/$channel.json"
    cat > "$f" <<EOF
{
  "channel": "$channel",
  "version": "$VERSION",
  "released": "$(date -u +%Y-%m-%d)",
  "url": "$url",
  "size": $size,
  "sha256": "$sha",
  "notes": "https://github.com/MSNFernando/thinos/releases/tag/v$VERSION"
}
EOF
    sign "$f"
    echo "$f (signed)"
done
