#!/bin/sh
# run_tests.sh — verify the archive language and the Palimpsest Engine,
# in both the bootstrap (direct) and self-hosted modes.
set -u
cd "$(dirname "$0")/.."
FAIL=0

expect_ok () {
    desc="$1"; shift
    if "$@" >/dev/null 2>&1; then
        echo "ok   - $desc"
    else
        echo "FAIL - $desc"
        FAIL=1
    fi
}

expect_grep () {
    desc="$1"; want="$2"; shift 2
    out="$("$@" 2>&1)"
    if printf '%s' "$out" | grep -q "$want"; then
        echo "ok   - $desc"
    else
        echo "FAIL - $desc"
        echo "       expected to find: $want"
        FAIL=1
    fi
}

echo "== language: direct mode =="
expect_ok "t_lang on the bootstrap seed" python3 tools/seed.py tests/t_lang.arc

echo "== language: self-hosted mode =="
expect_ok "t_lang on archive-in-archive" python3 tools/seed.py --self archive/inter.arc tests/t_lang.arc

echo "== engine: direct mode =="
SESSION='scribe To forgive is to set a prisoner free
erase prisoner
erase free
ghosts
surface
narrate
quit'

expect_grep "engine: archivist narrates the erasure" "traces the gap where" \
    sh -c "printf '%s\n' '$SESSION' | python3 tools/seed.py palimpsest/main.arc"
expect_grep "engine: ghosts render as plain marks" "(prisoner)" \
    sh -c "printf '%s\n' '$SESSION' | python3 tools/seed.py palimpsest/main.arc"
expect_grep "engine: ledger recounted" "obliterated: \"prisoner\"" \
    sh -c "printf '%s\n' '$SESSION' | python3 tools/seed.py palimpsest/main.arc"

echo "== engine: self-hosted mode =="
expect_grep "engine: self-hosted session works" "the vellum remembers" \
    sh -c "printf '%s\n' '$SESSION' | ./arc palimpsest/main.arc"

echo "== engine: peel, recover, seal and unseal =="
DEEP='scribe To forgive is to set a prisoner free
erase prisoner
peel
peel 0
recover prisoner
surface
save /tmp/palimpsest_test.pal
quit'
expect_grep "engine: peel reveals the layer beneath" "beneath the surface" \
    sh -c "printf '%s\n' '$DEEP' | python3 tools/seed.py palimpsest/main.arc"
expect_grep "engine: recovery presses the ghost back" "pressing \"prisoner\" back" \
    sh -c "printf '%s\n' '$DEEP' | python3 tools/seed.py palimpsest/main.arc"

expect_grep "engine: reopening a sealed ledger restores the deeds" "3 deed(s) restored" \
    sh -c "printf 'open /tmp/palimpsest_test.pal\nquit\n' | python3 tools/seed.py palimpsest/main.arc"
expect_grep "engine: reopened ledger still narrates" "obliterated: \"prisoner\"" \
    sh -c "printf 'open /tmp/palimpsest_test.pal\nnarrate\nquit\n' | python3 tools/seed.py palimpsest/main.arc"
expect_grep "engine: recovered surface after reopening" "To forgive is to set a prisoner free" \
    sh -c "printf 'open /tmp/palimpsest_test.pal\nrecover\nsurface\nquit\n' | python3 tools/seed.py palimpsest/main.arc"

if [ "$FAIL" -eq 0 ]; then
    echo "all strata hold."
else
    echo "some checks failed."
    exit 1
fi
