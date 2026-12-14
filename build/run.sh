#!/bin/sh
# Builds thinOS in an Alpine container (Docker), so any Linux machine and CI build it the same way.
#   build/run.sh [OUT]     default OUT: ./out
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mkdir -p "${1:-$REPO/out}" && cd "${1:-$REPO/out}" && pwd)"
exec docker run --rm -e THINOS_VERSION="${THINOS_VERSION:-}" -e THINOS_DEBUG="${THINOS_DEBUG:-}" -e THINOS_COMP="${THINOS_COMP:-}" -e THINOS_UPDATE_KEY="${THINOS_UPDATE_KEY:-}" -e THINOS_UPDATE_CHANNEL="${THINOS_UPDATE_CHANNEL:-}" -v "$REPO:/src:ro" -v "$OUT:/out" alpine:3.24 \
    sh -c 'sh /src/build/build.sh /out && chown -R '"$(id -u):$(id -g)"' /out'
