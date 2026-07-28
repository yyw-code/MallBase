#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../.." && pwd)
RELEASE_PACKAGER_BIN=${RELEASE_PACKAGER_BIN:-}
FIRST_RELEASE_WORK_ROOT=
FIRST_RELEASE_OUTPUT_STAGE=
FIRST_RELEASE_LOCK_DIR=

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

usage() {
    cat >&2 <<'EOF'
usage:
  release.sh plan --from REF [--to REF] [--migration-id ID --migrations DIR] [--output FILE]
  release.sh first-release --version X.Y.Z --platform-repo PATH --output-dir PATH [--source-ref REF]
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

cleanup_first_release() {
    [ -z "$FIRST_RELEASE_WORK_ROOT" ] || rm -rf "$FIRST_RELEASE_WORK_ROOT"
    [ -z "$FIRST_RELEASE_OUTPUT_STAGE" ] || rm -rf "$FIRST_RELEASE_OUTPUT_STAGE"
    [ -z "$FIRST_RELEASE_LOCK_DIR" ] \
        || rmdir "$FIRST_RELEASE_LOCK_DIR" 2>/dev/null \
        || :
}

run_first_release() {
    VERSION=
    PLATFORM_REPO=
    OUTPUT_DIR=
    SOURCE_REF=HEAD

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --version)
                [ "$#" -ge 2 ] || usage
                VERSION=$2
                shift 2
                ;;
            --platform-repo)
                [ "$#" -ge 2 ] || usage
                PLATFORM_REPO=$2
                shift 2
                ;;
            --output-dir)
                [ "$#" -ge 2 ] || usage
                OUTPUT_DIR=$2
                shift 2
                ;;
            --source-ref)
                [ "$#" -ge 2 ] || usage
                SOURCE_REF=$2
                shift 2
                ;;
            *) usage ;;
        esac
    done

    [ -n "$VERSION" ] && [ -n "$PLATFORM_REPO" ] && [ -n "$OUTPUT_DIR" ] \
        || usage
    printf '%s\n' "$VERSION" \
        | grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' \
        || fail RELEASE_VERSION_INVALID
    case "$PLATFORM_REPO" in
        /*) ;;
        *) fail RELEASE_PLATFORM_REPO_INVALID ;;
    esac
    [ -d "$PLATFORM_REPO" ] && [ ! -L "$PLATFORM_REPO" ] \
        || fail RELEASE_PLATFORM_REPO_INVALID
    PLATFORM_REPO=$(CDPATH= cd -P "$PLATFORM_REPO" && pwd) \
        || fail RELEASE_PLATFORM_REPO_INVALID
    [ -f "$PLATFORM_REPO/go.mod" ] && [ ! -L "$PLATFORM_REPO/go.mod" ] \
        || fail RELEASE_PLATFORM_REPO_INVALID
    [ -d "$PLATFORM_REPO/cmd/release-packager" ] \
        && [ ! -L "$PLATFORM_REPO/cmd/release-packager" ] \
        || fail RELEASE_PLATFORM_REPO_INVALID

    for command_name in cmp git go python3; do
        command -v "$command_name" >/dev/null 2>&1 \
            || fail "RELEASE_DEPENDENCY_MISSING_$command_name"
    done

    python3 - "$PROJECT_ROOT/.version" "$VERSION" <<'PY'
import json
import sys
from pathlib import Path

try:
    document = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
except (OSError, json.JSONDecodeError):
    raise SystemExit("RELEASE_VERSION_FILE_INVALID")
if not isinstance(document, dict) or document.get("version") != sys.argv[2]:
    raise SystemExit("RELEASE_VERSION_MISMATCH")
PY

    TARGET_COMMIT=$(git -C "$PROJECT_ROOT" rev-parse --verify "$SOURCE_REF^{commit}") \
        || fail RELEASE_SOURCE_REF_INVALID
    CURRENT_COMMIT=$(git -C "$PROJECT_ROOT" rev-parse --verify HEAD^{commit}) \
        || fail RELEASE_SOURCE_REF_INVALID
    [ "$TARGET_COMMIT" = "$CURRENT_COMMIT" ] \
        || fail RELEASE_SOURCE_REF_MISMATCH
    WORKTREE_STATUS=$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=normal) \
        || fail RELEASE_SOURCE_REF_INVALID
    [ -z "$WORKTREE_STATUS" ] || fail RELEASE_WORKTREE_DIRTY

    PLATFORM_GIT_ROOT=$(git -C "$PLATFORM_REPO" rev-parse --show-toplevel) \
        || fail RELEASE_PLATFORM_REPO_INVALID
    [ -d "$PLATFORM_GIT_ROOT" ] \
        || fail RELEASE_PLATFORM_REPO_INVALID
    PLATFORM_GIT_ROOT=$(CDPATH= cd -P "$PLATFORM_GIT_ROOT" && pwd) \
        || fail RELEASE_PLATFORM_REPO_INVALID
    [ "$PLATFORM_GIT_ROOT" = "$PLATFORM_REPO" ] \
        || fail RELEASE_PLATFORM_REPO_INVALID
    PLATFORM_COMMIT=$(git -C "$PLATFORM_REPO" rev-parse --verify HEAD^{commit}) \
        || fail RELEASE_PLATFORM_REPO_INVALID
    PLATFORM_WORKTREE_STATUS=$(git -C "$PLATFORM_REPO" status --porcelain --untracked-files=normal) \
        || fail RELEASE_PLATFORM_REPO_INVALID
    [ -z "$PLATFORM_WORKTREE_STATUS" ] || fail RELEASE_PLATFORM_WORKTREE_DIRTY

    OUTPUT_PARENT=$(dirname "$OUTPUT_DIR")
    OUTPUT_NAME=$(basename "$OUTPUT_DIR")
    case "$OUTPUT_NAME" in
        ''|.|..) fail RELEASE_OUTPUT_DIRECTORY_INVALID ;;
    esac
    mkdir -p "$OUTPUT_PARENT"
    [ -d "$OUTPUT_PARENT" ] && [ ! -L "$OUTPUT_PARENT" ] \
        || fail RELEASE_OUTPUT_DIRECTORY_INVALID
    OUTPUT_PARENT=$(CDPATH= cd -P "$OUTPUT_PARENT" && pwd) \
        || fail RELEASE_OUTPUT_DIRECTORY_INVALID
    OUTPUT_DIR=$OUTPUT_PARENT/$OUTPUT_NAME
    [ ! -e "$OUTPUT_DIR" ] && [ ! -L "$OUTPUT_DIR" ] \
        || fail RELEASE_OUTPUT_DIRECTORY_EXISTS

    FIRST_RELEASE_LOCK_DIR=$OUTPUT_DIR.lock
    [ ! -e "$FIRST_RELEASE_LOCK_DIR" ] && [ ! -L "$FIRST_RELEASE_LOCK_DIR" ] \
        || fail RELEASE_OUTPUT_LOCKED
    mkdir "$FIRST_RELEASE_LOCK_DIR" \
        || fail RELEASE_OUTPUT_LOCKED
    trap cleanup_first_release 0
    trap 'exit 130' HUP INT TERM

    FIRST_RELEASE_WORK_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-first-release.XXXXXX") \
        || fail RELEASE_OUTPUT_DIRECTORY_INVALID
    FIRST_RELEASE_OUTPUT_STAGE=$(mktemp -d "$OUTPUT_PARENT/.mallbase-first-release.XXXXXX") \
        || fail RELEASE_OUTPUT_DIRECTORY_INVALID
    FIRST_RELEASE_PACKAGER=$FIRST_RELEASE_WORK_ROOT/release-packager

    (
        cd "$PLATFORM_REPO"
        GOTOOLCHAIN=local go build \
            -mod=readonly \
            -trimpath \
            -o "$FIRST_RELEASE_PACKAGER" \
            ./cmd/release-packager
    ) || fail RELEASE_PACKAGER_BUILD_FAILED
    [ -f "$FIRST_RELEASE_PACKAGER" ] && [ -x "$FIRST_RELEASE_PACKAGER" ] \
        || fail RELEASE_PACKAGER_BUILD_FAILED
    PLATFORM_WORKTREE_STATUS=$(git -C "$PLATFORM_REPO" status --porcelain --untracked-files=normal) \
        || fail RELEASE_PLATFORM_REPO_INVALID
    [ -z "$PLATFORM_WORKTREE_STATUS" ] || fail RELEASE_PLATFORM_WORKTREE_DIRTY

    RELEASE_PACKAGER_BIN=$FIRST_RELEASE_PACKAGER \
        "$SCRIPT_DIR/build-release-components.sh" \
            --baseline-version "$VERSION" \
            --source-ref "$SOURCE_REF" \
            --output-dir "$FIRST_RELEASE_OUTPUT_STAGE" \
        || fail RELEASE_COMPONENT_BUILD_FAILED

    ADMIN_PACKAGE=$FIRST_RELEASE_OUTPUT_STAGE/mallbase-admin-v$VERSION.zip
    CLIENT_PACKAGE=$FIRST_RELEASE_OUTPUT_STAGE/mallbase-client-v$VERSION.zip
    VENDOR_PACKAGE=$FIRST_RELEASE_OUTPUT_STAGE/mallbase-vendor-v$VERSION.zip
    RELEASE_PACKAGER_BIN=$FIRST_RELEASE_PACKAGER \
        "$SCRIPT_DIR/build-full-release.sh" \
            --version "$VERSION" \
            --source-ref "$SOURCE_REF" \
            --output-dir "$FIRST_RELEASE_OUTPUT_STAGE" \
            --admin-package "$ADMIN_PACKAGE" \
            --client-package "$CLIENT_PACKAGE" \
            --vendor-package "$VENDOR_PACKAGE" \
        || fail RELEASE_FULL_BUILD_FAILED

    FULL_PACKAGE=$FIRST_RELEASE_OUTPUT_STAGE/mallbase-full-v$VERSION.zip
    FULL_CHECKSUM=$FULL_PACKAGE.sha256
    python3 - "$FULL_PACKAGE" "$FULL_CHECKSUM" <<'PY'
import hashlib
import re
import sys
from pathlib import Path

archive = Path(sys.argv[1])
checksum = Path(sys.argv[2])
if (
    not archive.is_file()
    or archive.is_symlink()
    or not checksum.is_file()
    or checksum.is_symlink()
):
    raise SystemExit("RELEASE_FULL_OUTPUT_MISSING")
line = checksum.read_text(encoding="utf-8").strip()
match = re.fullmatch(r"([0-9a-f]{64})  ([^\r\n]+)", line)
if match is None or match.group(2) != archive.name:
    raise SystemExit("RELEASE_FULL_CHECKSUM_INVALID")
digest = hashlib.sha256()
with archive.open("rb") as handle:
    for chunk in iter(lambda: handle.read(1024 * 1024), b""):
        digest.update(chunk)
if digest.hexdigest() != match.group(1):
    raise SystemExit("RELEASE_FULL_CHECKSUM_INVALID")
PY

    VERIFY_OUTPUT=$FIRST_RELEASE_WORK_ROOT/verify
    mkdir "$VERIFY_OUTPUT" \
        || fail RELEASE_FULL_VERIFY_FAILED
    RELEASE_PACKAGER_BIN=$FIRST_RELEASE_PACKAGER \
        "$SCRIPT_DIR/build-full-release.sh" \
            --version "$VERSION" \
            --source-ref "$SOURCE_REF" \
            --output-dir "$VERIFY_OUTPUT" \
            --base-package "$FULL_PACKAGE" >/dev/null \
        || fail RELEASE_FULL_VERIFY_FAILED
    VERIFIED_PACKAGE=$VERIFY_OUTPUT/mallbase-full-v$VERSION.zip
    cmp -s "$FULL_PACKAGE" "$VERIFIED_PACKAGE" \
        || fail RELEASE_FULL_REPRODUCIBILITY_FAILED
    cmp -s "$FULL_CHECKSUM" "$VERIFIED_PACKAGE.sha256" \
        || fail RELEASE_FULL_REPRODUCIBILITY_FAILED

    [ ! -e "$OUTPUT_DIR" ] && [ ! -L "$OUTPUT_DIR" ] \
        || fail RELEASE_OUTPUT_DIRECTORY_EXISTS
    mv "$FIRST_RELEASE_OUTPUT_STAGE" "$OUTPUT_DIR" \
        || fail RELEASE_OUTPUT_DIRECTORY_INVALID
    FIRST_RELEASE_OUTPUT_STAGE=
    FULL_PACKAGE=$OUTPUT_DIR/mallbase-full-v$VERSION.zip
    FULL_CHECKSUM=$FULL_PACKAGE.sha256
    cleanup_first_release
    trap - 0 HUP INT TERM
    printf '%s\n' RELEASE_FIRST_RELEASE_OK
    printf 'MALLBASE_SOURCE_COMMIT=%s\n' "$TARGET_COMMIT"
    printf 'PLATFORM_SOURCE_COMMIT=%s\n' "$PLATFORM_COMMIT"
    printf 'FULL_PACKAGE=%s\n' "$FULL_PACKAGE"
    printf 'FULL_CHECKSUM=%s\n' "$FULL_CHECKSUM"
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
    first-release)
        run_first_release "$@"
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
