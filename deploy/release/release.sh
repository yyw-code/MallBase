#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../.." && pwd)
RELEASE_PACKAGER_BIN=${RELEASE_PACKAGER_BIN:-}

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

usage() {
    cat >&2 <<'EOF'
usage:
  release.sh plan --from REF [--to REF] [--migration-id ID --migrations DIR] [--output FILE]
  release.sh build-components (--plan FILE | --baseline-version X.Y.Z [--source-ref REF]) --output-dir PATH
  release.sh build-full <build-full-release.sh arguments>

environment:
  RELEASE_PACKAGER_BIN  Platform release-packager 的绝对路径
EOF
    exit 2
}

require_packager() {
    [ -n "$RELEASE_PACKAGER_BIN" ] || fail RELEASE_PACKAGER_BIN_REQUIRED
    case "$RELEASE_PACKAGER_BIN" in
        /*) ;;
        *) fail RELEASE_PACKAGER_BIN_INVALID ;;
    esac
    [ -f "$RELEASE_PACKAGER_BIN" ] && [ -x "$RELEASE_PACKAGER_BIN" ] \
        || fail RELEASE_PACKAGER_BIN_INVALID
}

run_plan() {
    FROM_REF=
    TO_REF=HEAD
    OUTPUT=
    MIGRATION_ID=
    MIGRATIONS=

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --from)
                [ "$#" -ge 2 ] || usage
                FROM_REF=$2
                shift 2
                ;;
            --to)
                [ "$#" -ge 2 ] || usage
                TO_REF=$2
                shift 2
                ;;
            --output)
                [ "$#" -ge 2 ] || usage
                OUTPUT=$2
                shift 2
                ;;
            --migration-id)
                [ "$#" -ge 2 ] || usage
                MIGRATION_ID=$2
                shift 2
                ;;
            --migrations)
                [ "$#" -ge 2 ] || usage
                MIGRATIONS=$2
                shift 2
                ;;
            *) usage ;;
        esac
    done

    [ -n "$FROM_REF" ] || usage
    if { [ -n "$MIGRATION_ID" ] && [ -z "$MIGRATIONS" ]; } \
        || { [ -z "$MIGRATION_ID" ] && [ -n "$MIGRATIONS" ]; }; then
        fail RELEASE_MIGRATION_PAIR_REQUIRED
    fi
    require_packager

    set -- plan \
        --repo "$PROJECT_ROOT" \
        --from "$FROM_REF" \
        --to "$TO_REF" \
        --format json
    if [ -n "$MIGRATION_ID" ]; then
        set -- "$@" \
            --migration-id "$MIGRATION_ID" \
            --migrations "$MIGRATIONS"
    fi

    if [ -n "$OUTPUT" ]; then
        OUTPUT_DIRECTORY=$(dirname "$OUTPUT")
        mkdir -p "$OUTPUT_DIRECTORY"
        [ -d "$OUTPUT_DIRECTORY" ] && [ ! -L "$OUTPUT_DIRECTORY" ] \
            || fail RELEASE_PLAN_OUTPUT_INVALID
        OUTPUT_DIRECTORY=$(CDPATH= cd -P "$OUTPUT_DIRECTORY" && pwd) \
            || fail RELEASE_PLAN_OUTPUT_INVALID
        OUTPUT=$OUTPUT_DIRECTORY/$(basename "$OUTPUT")
        [ ! -L "$OUTPUT" ] || fail RELEASE_PLAN_OUTPUT_INVALID
        [ ! -d "$OUTPUT" ] || fail RELEASE_PLAN_OUTPUT_INVALID
        TEMP_OUTPUT=$(mktemp "$OUTPUT_DIRECTORY/.release-plan.XXXXXX") \
            || fail RELEASE_PLAN_OUTPUT_INVALID
        trap 'rm -f "$TEMP_OUTPUT"' 0 HUP INT TERM
        if ! "$RELEASE_PACKAGER_BIN" "$@" > "$TEMP_OUTPUT"; then
            fail RELEASE_PLAN_FAILED
        fi
        [ -s "$TEMP_OUTPUT" ] || fail RELEASE_PLAN_EMPTY
        mv -f "$TEMP_OUTPUT" "$OUTPUT"
        trap - 0 HUP INT TERM
        printf '%s\n' "$OUTPUT"
        return
    fi

    exec "$RELEASE_PACKAGER_BIN" "$@"
}

[ "$#" -ge 1 ] || usage
COMMAND=$1
shift

case "$COMMAND" in
    plan)
        run_plan "$@"
        ;;
    build-components)
        exec "$SCRIPT_DIR/build-release-components.sh" "$@"
        ;;
    build-full)
        exec "$SCRIPT_DIR/build-full-release.sh" "$@"
        ;;
    *)
        usage
        ;;
esac
