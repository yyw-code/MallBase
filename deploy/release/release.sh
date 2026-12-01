#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)

if [ "$#" -gt 0 ] && [ "$1" = build-full ]; then
    shift
    exec sh "$SCRIPT_DIR/build-full-release.sh" "$@"
fi

printf '%s\n' \
    'usage: release.sh build-full --version X.Y.Z --output-dir PATH [--source-ref REF]' >&2
exit 2
