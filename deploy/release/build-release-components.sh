#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../.." && pwd)
RELEASE_PACKAGER_BIN=${RELEASE_PACKAGER_BIN:-}
PLAN=
BASELINE_VERSION=
SOURCE_REF=HEAD
OUTPUT_DIR=
WORK_ROOT=

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        'usage: build-release-components.sh (--plan FILE | --baseline-version X.Y.Z [--source-ref REF]) --output-dir PATH' >&2
    exit 2
}

cleanup() {
    [ -z "$WORK_ROOT" ] || rm -rf "$WORK_ROOT"
}
trap cleanup 0
trap 'exit 130' HUP INT TERM

while [ "$#" -gt 0 ]; do
    case "$1" in
        --plan)
            [ "$#" -ge 2 ] || usage
            PLAN=$2
            shift 2
            ;;
        --output-dir)
            [ "$#" -ge 2 ] || usage
            OUTPUT_DIR=$2
            shift 2
            ;;
        --baseline-version)
            [ "$#" -ge 2 ] || usage
            BASELINE_VERSION=$2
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

[ -n "$OUTPUT_DIR" ] || usage
if { [ -n "$PLAN" ] && [ -n "$BASELINE_VERSION" ]; } \
    || { [ -z "$PLAN" ] && [ -z "$BASELINE_VERSION" ]; }; then
    usage
fi
[ -z "$PLAN" ] || { [ -f "$PLAN" ] && [ ! -L "$PLAN" ]; } \
    || fail RELEASE_PLAN_INVALID
[ -n "$RELEASE_PACKAGER_BIN" ] || fail RELEASE_PACKAGER_BIN_REQUIRED
case "$RELEASE_PACKAGER_BIN" in
    /*) ;;
    *) fail RELEASE_PACKAGER_BIN_INVALID ;;
esac
[ -f "$RELEASE_PACKAGER_BIN" ] && [ -x "$RELEASE_PACKAGER_BIN" ] \
    || fail RELEASE_PACKAGER_BIN_INVALID
for command_name in git python3; do
    command -v "$command_name" >/dev/null 2>&1 \
        || fail "RELEASE_DEPENDENCY_MISSING_$command_name"
done

mkdir -p "$OUTPUT_DIR"
[ -d "$OUTPUT_DIR" ] && [ ! -L "$OUTPUT_DIR" ] \
    || fail RELEASE_OUTPUT_DIRECTORY_INVALID
OUTPUT_DIR=$(CDPATH= cd -P "$OUTPUT_DIR" && pwd)

if [ -n "$PLAN" ]; then
    PLAN_VALUES=$(python3 - "$PLAN" <<'PY'
import json
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
try:
    document = json.loads(path.read_text(encoding="utf-8"))
except (OSError, json.JSONDecodeError):
    raise SystemExit("RELEASE_PLAN_INVALID")
if not isinstance(document, dict):
    raise SystemExit("RELEASE_PLAN_INVALID")
target = document.get("target")
required = document.get("required_artifacts")
if (
    document.get("schema_version") != 1
    or document.get("app_code") != "mallbase"
    or not isinstance(target, dict)
    or set(target) != {"ref", "version", "commit"}
    or not isinstance(target["ref"], str)
    or not isinstance(target["version"], str)
    or re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", target["version"]) is None
    or not isinstance(target["commit"], str)
    or re.fullmatch(r"[0-9a-f]{40}", target["commit"]) is None
    or not isinstance(required, list)
    or any(not isinstance(item, str) for item in required)
):
    raise SystemExit("RELEASE_PLAN_INVALID")
order = ["admin", "client", "vendor", "agent", "patch"]
if (
    "patch" not in required
    or required != [item for item in order if item in required]
    or len(required) != len(set(required))
):
    raise SystemExit("RELEASE_PLAN_INVALID")
print(target["version"])
print(target["commit"])
print(",".join(item for item in required if item in {"admin", "client", "vendor"}))
PY
) || fail RELEASE_PLAN_INVALID
    TARGET_VERSION=$(printf '%s\n' "$PLAN_VALUES" | sed -n '1p')
    TARGET_COMMIT=$(printf '%s\n' "$PLAN_VALUES" | sed -n '2p')
    COMPONENTS=$(printf '%s\n' "$PLAN_VALUES" | sed -n '3p')
    [ -n "$TARGET_VERSION" ] && [ -n "$TARGET_COMMIT" ] || fail RELEASE_PLAN_INVALID
else
    TARGET_VERSION=$BASELINE_VERSION
    printf '%s\n' "$TARGET_VERSION" \
        | grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' \
        || fail RELEASE_VERSION_INVALID
    TARGET_COMMIT=$(git -C "$PROJECT_ROOT" rev-parse --verify "$SOURCE_REF^{commit}") \
        || fail RELEASE_SOURCE_REF_INVALID
    COMPONENTS=admin,client,vendor
fi

CURRENT_COMMIT=$(git -C "$PROJECT_ROOT" rev-parse --verify HEAD^{commit}) \
    || fail RELEASE_SOURCE_REF_INVALID
[ "$CURRENT_COMMIT" = "$TARGET_COMMIT" ] || fail RELEASE_PLAN_SOURCE_MISMATCH
WORKTREE_STATUS=$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=normal) \
    || fail RELEASE_SOURCE_REF_INVALID
[ -z "$WORKTREE_STATUS" ] || fail RELEASE_WORKTREE_DIRTY
python3 - "$PROJECT_ROOT/.version" "$TARGET_VERSION" <<'PY'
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
SOURCE_EPOCH=$(git -C "$PROJECT_ROOT" show -s --format=%ct "$TARGET_COMMIT") \
    || fail RELEASE_SOURCE_REF_INVALID
case "$SOURCE_EPOCH" in
    ''|*[!0-9]*) fail RELEASE_SOURCE_REF_INVALID ;;
esac

[ -n "$COMPONENTS" ] || {
    printf '%s\n' RELEASE_COMPONENTS_NOT_REQUIRED
    exit 0
}

WORK_ROOT=$(mktemp -d "$OUTPUT_DIR/.mallbase-release-components.XXXXXX") \
    || fail RELEASE_OUTPUT_DIRECTORY_INVALID

sync_tree() {
    source=$1
    destination=$2
    python3 - "$source" "$destination" <<'PY'
import shutil
import sys
from pathlib import Path

source = Path(sys.argv[1])
destination = Path(sys.argv[2])
if not source.is_dir() or source.is_symlink():
    raise SystemExit("RELEASE_COMPONENT_OUTPUT_MISSING")
if destination.is_symlink():
    raise SystemExit("RELEASE_COMPONENT_OUTPUT_INVALID")
if destination.exists():
    shutil.rmtree(destination)
destination.mkdir(parents=True)
for entry in source.iterdir():
    target = destination / entry.name
    if entry.is_symlink():
        raise SystemExit("RELEASE_COMPONENT_SYMLINK_FORBIDDEN")
    if entry.is_dir():
        shutil.copytree(entry, target, symlinks=True)
    elif entry.is_file():
        shutil.copy2(entry, target)
    else:
        raise SystemExit("RELEASE_COMPONENT_OUTPUT_INVALID")
PY
}

create_archive() {
    artifact=$1
    source=$2
    archive=$OUTPUT_DIR/mallbase-$artifact-v$TARGET_VERSION.zip
    temporary=$WORK_ROOT/mallbase-$artifact-v$TARGET_VERSION.zip
    [ ! -L "$archive" ] && [ ! -L "$archive.receipt.json" ] \
        || fail RELEASE_COMPONENT_OUTPUT_INVALID

    python3 - "$source" "$artifact" "$temporary" "$SOURCE_EPOCH" <<'PY'
import stat
import sys
import time
import zipfile
from pathlib import Path

source = Path(sys.argv[1])
artifact = sys.argv[2]
output = Path(sys.argv[3])
epoch = max(315532800, min(int(sys.argv[4]), 4354819198))
timestamp = time.gmtime(epoch)[:6]

def include_path(path):
    if artifact != "vendor":
        return True
    return all(
        segment != ".env" and not segment.startswith(".env.")
        for segment in path.relative_to(source).parts
    )

files = []
for path in source.rglob("*"):
    if path.is_symlink():
        raise SystemExit("RELEASE_COMPONENT_SYMLINK_FORBIDDEN")
    if not include_path(path):
        continue
    if path.is_file():
        files.append(path)
    elif not path.is_dir():
        raise SystemExit("RELEASE_COMPONENT_OUTPUT_INVALID")
if not files:
    raise SystemExit("RELEASE_COMPONENT_OUTPUT_MISSING")

def entry(name, mode, directory):
    info = zipfile.ZipInfo(name, timestamp)
    info.create_system = 3
    info.compress_type = zipfile.ZIP_DEFLATED
    file_type = stat.S_IFDIR if directory else stat.S_IFREG
    info.external_attr = ((file_type | mode) & 0xFFFF) << 16
    if directory:
        info.external_attr |= 0x10
    return info

with zipfile.ZipFile(output, "w", allowZip64=True) as archive:
    archive.writestr(entry(f"{artifact}/", 0o755, True), b"")
    directories = sorted(
        (path for path in source.rglob("*") if path.is_dir() and include_path(path)),
        key=lambda path: path.relative_to(source).as_posix(),
    )
    for path in directories:
        name = f"{artifact}/{path.relative_to(source).as_posix()}/"
        archive.writestr(entry(name, 0o755, True), b"")
    for path in sorted(files, key=lambda item: item.relative_to(source).as_posix()):
        relative = path.relative_to(source).as_posix()
        source_mode = stat.S_IMODE(path.stat().st_mode)
        mode = 0o755 if source_mode & 0o111 else 0o644
        archive.writestr(entry(f"{artifact}/{relative}", mode, False), path.read_bytes())
PY
    if ! "$RELEASE_PACKAGER_BIN" component-receipt \
        --repo "$PROJECT_ROOT" \
        --app-code mallbase \
        --artifact "$artifact" \
        --version "$TARGET_VERSION" \
        --source-commit "$TARGET_COMMIT" \
        --archive "$temporary" >/dev/null; then
        fail RELEASE_COMPONENT_RECEIPT_FAILED
    fi
    if [ ! -f "$temporary.receipt.json" ] || [ -L "$temporary.receipt.json" ] \
        || [ ! -s "$temporary.receipt.json" ]; then
        fail RELEASE_COMPONENT_RECEIPT_MISSING
    fi
    mv -f "$temporary" "$archive"
    mv -f "$temporary.receipt.json" "$archive.receipt.json"
    printf '%s\n' "$archive"
    printf '%s\n' "$archive.receipt.json"
}

case ",$COMPONENTS," in
    *,admin,*)
        command -v pnpm >/dev/null 2>&1 \
            || fail RELEASE_DEPENDENCY_MISSING_pnpm
        pnpm --dir "$PROJECT_ROOT/frontend/admin" install --frozen-lockfile \
            || fail RELEASE_ADMIN_DEPENDENCY_INSTALL_FAILED
        pnpm --dir "$PROJECT_ROOT/frontend/admin" run build:antd \
            || fail RELEASE_ADMIN_BUILD_FAILED
        sync_tree \
            "$PROJECT_ROOT/frontend/admin/apps/web-antd/dist" \
            "$PROJECT_ROOT/backend/public/admin"
        "$RELEASE_PACKAGER_BIN" frontend-receipt \
            -root "$PROJECT_ROOT" -artifact admin \
            || fail RELEASE_ADMIN_RECEIPT_FAILED
        create_archive admin "$PROJECT_ROOT/backend/public/admin"
        ;;
esac

case ",$COMPONENTS," in
    *,client,*)
        command -v npm >/dev/null 2>&1 \
            || fail RELEASE_DEPENDENCY_MISSING_npm
        npm --prefix "$PROJECT_ROOT/frontend/uniapp" ci \
            || fail RELEASE_CLIENT_DEPENDENCY_INSTALL_FAILED
        npm --prefix "$PROJECT_ROOT/frontend/uniapp" run build:h5 \
            || fail RELEASE_CLIENT_BUILD_FAILED
        sync_tree \
            "$PROJECT_ROOT/frontend/uniapp/dist/build/h5" \
            "$PROJECT_ROOT/backend/public/client"
        "$RELEASE_PACKAGER_BIN" frontend-receipt \
            -root "$PROJECT_ROOT" -artifact h5 \
            || fail RELEASE_CLIENT_RECEIPT_FAILED
        create_archive client "$PROJECT_ROOT/backend/public/client"
        ;;
esac

case ",$COMPONENTS," in
    *,vendor,*)
        command -v composer >/dev/null 2>&1 \
            || fail RELEASE_DEPENDENCY_MISSING_composer
        composer --working-dir "$PROJECT_ROOT/backend" install \
            --no-dev \
            --prefer-dist \
            --optimize-autoloader \
            --no-interaction \
            || fail RELEASE_VENDOR_BUILD_FAILED
        [ -f "$PROJECT_ROOT/backend/vendor/autoload.php" ] \
            || fail RELEASE_VENDOR_OUTPUT_MISSING
        create_archive vendor "$PROJECT_ROOT/backend/vendor"
        ;;
esac
