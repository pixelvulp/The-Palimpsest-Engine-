#!/bin/sh
# build.sh -- compile the bootstrap seed (tools/seed.ada -> tools/seed)
# with the Ada compiler: https://github.com/pixelvulp/Ada
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"

find_ada() {
    if [ -n "${ADA:-}" ] && [ -x "$ADA" ]; then
        echo "$ADA"
        return 0
    fi
    if command -v ada >/dev/null 2>&1; then
        command -v ada
        return 0
    fi
    for c in "$DIR/../../Ada/ada" "$HOME/Ada/ada" "$DIR/ada"; do
        if [ -x "$c" ]; then
            echo "$c"
            return 0
        fi
    done
    return 1
}

if ! ADAC="$(find_ada)"; then
    echo "build.sh: the Ada compiler was not found." >&2
    echo "  clone https://github.com/pixelvulp/Ada, run make," >&2
    echo "  then set \$ADA to its ./ada binary (or put ada on PATH)." >&2
    exit 1
fi

"$ADAC" "$DIR/seed.ada" "$DIR/seed"
echo "built $DIR/seed"
