#!/bin/sh
# arc -- runner for the archive language.
#
#   arc FILE [args...]          run FILE on the self-hosted interpreter
#                               (archive/inter.arc, written in archive)
#   arc --fast FILE [args...]   run FILE directly on the bootstrap seed
#                               (faster; same language)
DIR="$(cd "$(dirname "$0")" && pwd)"
if [ ! -x "$DIR/tools/seed" ]; then
    "$DIR/tools/build.sh" >&2
fi
ulimit -s unlimited 2>/dev/null
if [ "$1" = "--fast" ]; then
    shift
    exec "$DIR/tools/seed" "$@"
fi
exec "$DIR/tools/seed" --self "$DIR/archive/inter.arc" "$@"
