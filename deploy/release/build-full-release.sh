#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../.." && pwd)
VERSION=
OUTPUT_DIR=
SOURCE_REF=HEAD
WORK_ROOT=
OUTPUT_STAGE=

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        'usage: release.sh build-full --version X.Y.Z --output-dir PATH [--source-ref REF]' >&2
    exit 2
}

cleanup() {
    [ -z "$WORK_ROOT" ] || rm -rf "$WORK_ROOT"
    [ -z "$OUTPUT_STAGE" ] || rm -rf "$OUTPUT_STAGE"
}
trap cleanup 0
trap 'exit 130' HUP INT TERM

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            [ "$#" -ge 2 ] || usage
            VERSION=$2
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

[ -n "$VERSION" ] && [ -n "$OUTPUT_DIR" ] || usage
printf '%s\n' "$VERSION" | grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' \
    || fail RELEASE_VERSION_INVALID
for command_name in git tar python3 composer pnpm npm; do
    command -v "$command_name" >/dev/null 2>&1 || fail "RELEASE_DEPENDENCY_MISSING_$command_name"
done

SOURCE_COMMIT=$(git -C "$PROJECT_ROOT" rev-parse --verify --end-of-options "$SOURCE_REF^{commit}") \
    || fail RELEASE_SOURCE_REF_INVALID
SOURCE_EPOCH=$(git -C "$PROJECT_ROOT" show -s --format=%ct "$SOURCE_COMMIT") \
    || fail RELEASE_SOURCE_REF_INVALID

mkdir -p "$OUTPUT_DIR"
[ ! -L "$OUTPUT_DIR" ] && [ -d "$OUTPUT_DIR" ] || fail RELEASE_OUTPUT_DIRECTORY_INVALID
OUTPUT_DIR=$(CDPATH= cd -P "$OUTPUT_DIR" && pwd)
ZIP_NAME=mallbase-full-v$VERSION.zip
ZIP_PATH=$OUTPUT_DIR/$ZIP_NAME
CHECKSUM_PATH=$ZIP_PATH.sha256
[ ! -e "$ZIP_PATH" ] && [ ! -L "$ZIP_PATH" ] \
    && [ ! -e "$CHECKSUM_PATH" ] && [ ! -L "$CHECKSUM_PATH" ] \
    || fail RELEASE_OUTPUT_EXISTS

WORK_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-full-release.XXXXXX")
OUTPUT_STAGE=$(mktemp -d "$OUTPUT_DIR/.mallbase-release.XXXXXX")
PACKAGE_ROOT=$WORK_ROOT/mallbase-v$VERSION
mkdir "$PACKAGE_ROOT"
git -C "$PROJECT_ROOT" archive --format=tar "$SOURCE_COMMIT" > "$WORK_ROOT/source.tar" \
    || fail RELEASE_SOURCE_EXPORT_FAILED
tar -xf "$WORK_ROOT/source.tar" -C "$PACKAGE_ROOT" || fail RELEASE_SOURCE_EXPORT_FAILED
rm -f "$WORK_ROOT/source.tar"

# 只使用所选提交中的源码，在临时目录构建，不改动当前工作区。
python3 - "$PACKAGE_ROOT" "$VERSION" <<'PY'
import json
import shutil
import sys
from pathlib import Path

root = Path(sys.argv[1])
try:
    document = json.loads((root / ".version").read_text(encoding="utf-8"))
except (OSError, json.JSONDecodeError):
    raise SystemExit("RELEASE_VERSION_FILE_INVALID")
if not isinstance(document, dict) or document.get("version") != sys.argv[2]:
    raise SystemExit("RELEASE_VERSION_MISMATCH")
for relative in (
    "backend/vendor",
    "backend/public/admin",
    "backend/public/client",
    "frontend/admin/apps/web-antd/dist",
    "frontend/uniapp/dist",
):
    path = root / relative
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)
PY

composer --working-dir "$PACKAGE_ROOT/backend" install \
    --no-dev --prefer-dist --optimize-autoloader --no-interaction
pnpm --dir "$PACKAGE_ROOT/frontend/admin" install --frozen-lockfile
pnpm --dir "$PACKAGE_ROOT/frontend/admin" run build:antd
npm --prefix "$PACKAGE_ROOT/frontend/uniapp" ci
npm --prefix "$PACKAGE_ROOT/frontend/uniapp" run build:h5

mv "$PACKAGE_ROOT/frontend/admin/apps/web-antd/dist" "$PACKAGE_ROOT/backend/public/admin"
mv "$PACKAGE_ROOT/frontend/uniapp/dist/build/h5" "$PACKAGE_ROOT/backend/public/client"

python3 - "$PACKAGE_ROOT" "$SOURCE_COMMIT" "$SOURCE_EPOCH" "$OUTPUT_STAGE/$ZIP_NAME" <<'PY'
import hashlib
import json
import os
import shutil
import stat
import sys
import time
import zipfile
from pathlib import Path

root = Path(sys.argv[1])
source_commit = sys.argv[2]
source_epoch = int(sys.argv[3])
output = Path(sys.argv[4])

# 发布包只包含源码和部署产物。站点配置、业务文件和历史升级数据由部署者保管。
excluded = {
    ".github", ".gitee", ".codex", "output", "data", "upgrade",
    "deploy/release", "deploy/systemd", "backend/runtime", "backend/.mallbase-env",
    "backend/install/install.lock", "backend/install/data/upgrade", "backend/storage/cert",
    "backend/public/.user.ini", "backend/public/404.html",
    "backend/public/uploads", "backend/public/storage", "backend/public/static/demo",
    "frontend/uniapp/unpackage",
}
excluded_names = {".git", "node_modules", ".pnpm-store", ".turbo", ".cache"}
for directory, subdirectories, files in os.walk(root, topdown=True):
    base = Path(directory)
    for name in subdirectories + files:
        path = base / name
        relative = path.relative_to(root).as_posix()
        if (
            relative in excluded
            or name in excluded_names
            or (relative.startswith("frontend/") and name in {"dist", "dist.zip", "dist.tar", "dist.tar.gz", "dist.tgz"})
            or (name != ".env.example" and (name == ".env" or name.startswith(".env.")))
        ):
            if path.is_symlink() or not path.is_dir():
                path.unlink()
            else:
                shutil.rmtree(path)
            if name in subdirectories:
                subdirectories.remove(name)
        elif path.is_symlink():
            raise SystemExit(f"RELEASE_SYMLINK_FORBIDDEN:{relative}")

# 安装器需要这些目录可写。此时暂存区的上传文件、运行记录和演示文件已清除。
for relative in ("backend/public/uploads", "backend/runtime", "backend/public/static/demo"):
    (root / relative).mkdir(parents=True, exist_ok=True)

for relative in ("backend/public/admin", "backend/public/client"):
    frontend = root / relative
    if not (frontend / "index.html").is_file() or not any(
        path.is_file() and path != frontend / "index.html" for path in frontend.rglob("*")
    ):
        raise SystemExit(f"RELEASE_FRONTEND_OUTPUT_INCOMPLETE:{relative}")
if not (root / "backend/vendor/autoload.php").is_file():
    raise SystemExit("RELEASE_VENDOR_OUTPUT_MISSING")

def digest(path):
    with path.open("rb") as stream:
        checksum = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
        return checksum.hexdigest()

version = json.loads((root / ".version").read_text(encoding="utf-8"))
manifest = {
    "schema_version": 1,
    "app_code": "mallbase",
    "version": version["version"],
    "released_at": version.get("released_at", ""),
    "release_notes": version.get("notes", []),
    "source_commit": source_commit,
    "source_date_epoch": source_epoch,
    "frontend": {
        "admin_path": "backend/public/admin",
        "h5_path": "backend/public/client",
    },
}
manifest_path = root / "release-manifest.json"
inventory_path = root / "release-files.sha256"
manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")
paths = sorted(root.rglob("*"), key=lambda path: path.relative_to(root).as_posix())
inventory = []
for path in paths:
    relative = path.relative_to(root).as_posix()
    if any(ord(character) < 32 or ord(character) == 127 or character == "\\" for character in relative):
        raise SystemExit("RELEASE_PATH_INVALID")
    if path.is_file() and path != inventory_path:
        inventory.append(f"{digest(path)}  {relative}\n")
inventory_path.write_text("".join(inventory), encoding="utf-8")

epoch = max(315532800, min(source_epoch, 4354819198))
timestamp = time.gmtime(epoch)[:6]
paths = [root, *sorted({*paths, inventory_path}, key=lambda path: path.relative_to(root).as_posix())]
with zipfile.ZipFile(output, "x", allowZip64=True) as archive:
    for path in paths:
        relative = path.relative_to(root.parent).as_posix()
        is_directory = path.is_dir()
        if not is_directory and not path.is_file():
            raise SystemExit(f"RELEASE_ENTRY_INVALID:{relative}")
        entry = zipfile.ZipInfo(relative + ("/" if is_directory else ""), timestamp)
        entry.create_system = 3
        mode = 0o755 if is_directory or path.stat().st_mode & 0o111 else 0o644
        entry.external_attr = ((stat.S_IFDIR if is_directory else stat.S_IFREG) | mode) << 16
        if is_directory:
            archive.writestr(entry, b"")
        else:
            entry.file_size = path.stat().st_size
            with path.open("rb") as source, archive.open(entry, "w") as target:
                shutil.copyfileobj(source, target)

checksum = output.with_name(output.name + ".sha256")
checksum.write_text(f"{digest(output)}  {output.name}\n", encoding="utf-8")
PY

# 目标文件已存在时保留现有发布包，校验附件写入失败时撤回本次包。
ln "$OUTPUT_STAGE/$ZIP_NAME" "$ZIP_PATH" || fail RELEASE_OUTPUT_EXISTS
if ! ln "$OUTPUT_STAGE/$ZIP_NAME.sha256" "$CHECKSUM_PATH"; then
    rm -f "$ZIP_PATH"
    fail RELEASE_CHECKSUM_PUBLISH_FAILED
fi

printf '%s\n' "$ZIP_PATH" "$CHECKSUM_PATH"
