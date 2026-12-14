#!/bin/sh
# palimpsest — start the Palimpsest Engine.
#
#   palimpsest [LEDGER.pal]     open a sealed ledger, or start blank
DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$DIR/arc" "$DIR/palimpsest/main.arc" "$@"
