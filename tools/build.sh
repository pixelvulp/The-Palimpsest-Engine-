#!/bin/sh
# build.sh -- compile the Ada seed (tools/seed.adb -> tools/seed).
#
# Locates gnatmake on PATH first, then in an Alire toolchain install
# (~/.local/share/alire/toolchains/gnat_native_*/bin).
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"

GNATMAKE="$(command -v gnatmake 2>/dev/null || true)"
if [ -z "$GNATMAKE" ]; then
    for d in "$HOME"/.local/share/alire/toolchains/gnat_native_*/bin; do
        if [ -x "$d/gnatmake" ]; then
            GNATMAKE="$d/gnatmake"
            break
        fi
    done
fi

if [ -z "$GNATMAKE" ]; then
    echo "build.sh: gnatmake not found." >&2
    echo "  install a GNAT toolchain, e.g. via Alire:" >&2
    echo "    alr toolchain --select gnat_native" >&2
    exit 1
fi

mkdir -p "$DIR/.build"
"$GNATMAKE" -q -D "$DIR/.build" -o "$DIR/seed" "$DIR/seed.adb"
echo "built $DIR/seed"
