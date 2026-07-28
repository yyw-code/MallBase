#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../.." && pwd)
VERSION=
OUTPUT_DIR=
SOURCE_REF=
BASE_PACKAGE=
ADMIN_PACKAGE=
CLIENT_PACKAGE=
VENDOR_PACKAGE=
RELEASE_PACKAGER_BIN=${RELEASE_PACKAGER_BIN:-}
WORK_ROOT=
SOURCE_TREE=
ZIP_TEMP=
CHECKSUM_TEMP=

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

usage() {
    cat >&2 <<'EOF'
usage:
  build-full-release.sh \
    --version X.Y.Z \
    --output-dir PATH \
    [--source-ref REF] \
    [--base-package mallbase-full-vOLD.zip] \
    [--admin-package mallbase-admin-vX.Y.Z.zip] \
    [--client-package mallbase-client-vX.Y.Z.zip] \
    [--vendor-package mallbase-vendor-vX.Y.Z.zip]

Each omitted component is reused from --base-package. Without a base package,
all three component packages are required.
EOF
    exit 2
}

cleanup() {
    [ -z "$ZIP_TEMP" ] || rm -f "$ZIP_TEMP"
    [ -z "$CHECKSUM_TEMP" ] || rm -f "$CHECKSUM_TEMP"
    [ -z "$WORK_ROOT" ] || rm -rf "$WORK_ROOT"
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
        --base-package)
            [ "$#" -ge 2 ] || usage
            BASE_PACKAGE=$2
            shift 2
            ;;
        --admin-package)
            [ "$#" -ge 2 ] || usage
            ADMIN_PACKAGE=$2
            shift 2
            ;;
        --client-package)
            [ "$#" -ge 2 ] || usage
            CLIENT_PACKAGE=$2
            shift 2
            ;;
        --vendor-package)
            [ "$#" -ge 2 ] || usage
            VENDOR_PACKAGE=$2
            shift 2
            ;;
        *) usage ;;
    esac
done

[ -n "$VERSION" ] && [ -n "$OUTPUT_DIR" ] || usage
[ -n "$SOURCE_REF" ] || SOURCE_REF=v$VERSION
[ -n "$RELEASE_PACKAGER_BIN" ] || fail RELEASE_PACKAGER_BIN_REQUIRED
case "$RELEASE_PACKAGER_BIN" in
    /*) ;;
    *) fail RELEASE_PACKAGER_BIN_INVALID ;;
esac
[ -f "$RELEASE_PACKAGER_BIN" ] && [ -x "$RELEASE_PACKAGER_BIN" ] \
    || fail RELEASE_PACKAGER_BIN_INVALID

for command_name in git python3 tar; do
    command -v "$command_name" >/dev/null 2>&1 \
        || fail "RELEASE_DEPENDENCY_MISSING_$command_name"
done

canonical_file() {
    candidate=$1
    error=$2
    [ -f "$candidate" ] && [ ! -L "$candidate" ] || fail "$error"
    directory=$(dirname "$candidate")
    filename=$(basename "$candidate")
    directory=$(CDPATH= cd -P "$directory" && pwd) || fail "$error"
    printf '%s/%s\n' "$directory" "$filename"
}

[ -z "$BASE_PACKAGE" ] \
    || BASE_PACKAGE=$(canonical_file "$BASE_PACKAGE" RELEASE_BASE_PACKAGE_INVALID)
[ -z "$ADMIN_PACKAGE" ] \
    || ADMIN_PACKAGE=$(canonical_file "$ADMIN_PACKAGE" RELEASE_ADMIN_PACKAGE_INVALID)
[ -z "$CLIENT_PACKAGE" ] \
    || CLIENT_PACKAGE=$(canonical_file "$CLIENT_PACKAGE" RELEASE_CLIENT_PACKAGE_INVALID)
[ -z "$VENDOR_PACKAGE" ] \
    || VENDOR_PACKAGE=$(canonical_file "$VENDOR_PACKAGE" RELEASE_VENDOR_PACKAGE_INVALID)

if [ -z "$BASE_PACKAGE" ]; then
    [ -n "$ADMIN_PACKAGE" ] || fail RELEASE_ADMIN_PACKAGE_REQUIRED
    [ -n "$CLIENT_PACKAGE" ] || fail RELEASE_CLIENT_PACKAGE_REQUIRED
    [ -n "$VENDOR_PACKAGE" ] || fail RELEASE_VENDOR_PACKAGE_REQUIRED
fi

mkdir -p "$OUTPUT_DIR"
[ -d "$OUTPUT_DIR" ] && [ ! -L "$OUTPUT_DIR" ] \
    || fail RELEASE_OUTPUT_DIRECTORY_INVALID
OUTPUT_DIR=$(CDPATH= cd -P "$OUTPUT_DIR" && pwd)

SOURCE_COMMIT=$(git -C "$PROJECT_ROOT" rev-parse --verify "$SOURCE_REF^{commit}") \
    || fail RELEASE_SOURCE_REF_INVALID
SOURCE_EPOCH=$(git -C "$PROJECT_ROOT" show -s --format=%ct "$SOURCE_REF") \
    || fail RELEASE_SOURCE_REF_INVALID

WORK_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-full-release.XXXXXX")
SOURCE_TREE=$WORK_ROOT/source
SOURCE_ARCHIVE=$WORK_ROOT/source.tar
PACKAGE_ROOT=$WORK_ROOT/mallbase-v$VERSION
BASE_COMPONENTS=$WORK_ROOT/base-components
mkdir -p "$SOURCE_TREE" "$BASE_COMPONENTS"

git -C "$PROJECT_ROOT" archive --format=tar "$SOURCE_REF" > "$SOURCE_ARCHIVE" \
    || fail RELEASE_SOURCE_EXPORT_FAILED
tar -xf "$SOURCE_ARCHIVE" -C "$SOURCE_TREE" \
    || fail RELEASE_SOURCE_EXPORT_FAILED
rm -f "$SOURCE_ARCHIVE"

python3 - "$SOURCE_TREE/.version" "$VERSION" "$SOURCE_COMMIT" "$SOURCE_EPOCH" <<'PY'
import json
import re
import sys
from pathlib import Path

version_path = Path(sys.argv[1])
expected_version = sys.argv[2]
source_commit = sys.argv[3]
source_epoch = sys.argv[4]
if re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", expected_version) is None:
    raise SystemExit("RELEASE_VERSION_INVALID")
if re.fullmatch(r"[0-9a-f]{40}", source_commit) is None or not source_epoch.isdigit():
    raise SystemExit("RELEASE_SOURCE_METADATA_INVALID")
try:
    document = json.loads(version_path.read_text(encoding="utf-8"))
except (OSError, json.JSONDecodeError):
    raise SystemExit("RELEASE_VERSION_FILE_INVALID")
if not isinstance(document, dict) or document.get("version") != expected_version:
    raise SystemExit("RELEASE_VERSION_MISMATCH")
PY

python3 - "$SOURCE_TREE" <<'PY'
import shutil
import sys
from pathlib import Path

root = Path(sys.argv[1])
remove = [
    "backend/public/admin",
    "backend/public/client",
    "backend/vendor",
    "backend/public/static/demo",
    "upgrade/.gitignore",
]
for relative in remove:
    path = root / relative
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)
PY

if [ -n "$BASE_PACKAGE" ]; then
    [ -f "$BASE_PACKAGE.sha256" ] && [ ! -L "$BASE_PACKAGE.sha256" ] \
        || fail RELEASE_BASE_CHECKSUM_MISSING
    python3 - "$BASE_PACKAGE" "$BASE_PACKAGE.sha256" "$BASE_COMPONENTS" <<'PY'
import hashlib
import re
import shutil
import stat
import sys
import zipfile
from pathlib import Path, PurePosixPath

archive_path = Path(sys.argv[1])
checksum_path = Path(sys.argv[2])
output = Path(sys.argv[3])
try:
    checksum = checksum_path.read_text(encoding="utf-8")
except OSError:
    raise SystemExit("RELEASE_BASE_CHECKSUM_INVALID")
match = re.fullmatch(r"([0-9a-f]{64})  ([^\r\n/]+)\n?", checksum)
if match is None or match.group(2) != archive_path.name:
    raise SystemExit("RELEASE_BASE_CHECKSUM_INVALID")
digest = hashlib.sha256()
try:
    with archive_path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
except OSError:
    raise SystemExit("RELEASE_BASE_CHECKSUM_INVALID")
if digest.hexdigest() != match.group(1):
    raise SystemExit("RELEASE_BASE_CHECKSUM_INVALID")

try:
    archive = zipfile.ZipFile(archive_path)
except (OSError, zipfile.BadZipFile):
    raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
with archive:
    infos = archive.infolist()
    if not infos or len(infos) > 500_000:
        raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
    seen = set()
    roots = set()
    files = {}
    total = 0
    for info in infos:
        name = info.filename
        path = PurePosixPath(name)
        parts = path.parts
        if (
            not name
            or "\\" in name
            or name.startswith("/")
            or any(part in {"", ".", ".."} for part in parts)
            or any(ord(character) < 32 or ord(character) == 127 for character in name)
            or name in seen
            or info.flag_bits & 1
        ):
            raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
        seen.add(name)
        roots.add(parts[0])
        mode = info.external_attr >> 16
        file_type = stat.S_IFMT(mode)
        if info.is_dir():
            if file_type not in {0, stat.S_IFDIR}:
                raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
            continue
        if file_type not in {0, stat.S_IFREG}:
            raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
        total += info.file_size
        if info.file_size > 1_073_741_824 or total > 4_294_967_296:
            raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
        files[name] = info
    if len(roots) != 1:
        raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
    root = next(iter(roots))
    if re.fullmatch(r"mallbase-v(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", root) is None:
        raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
    inventory_name = f"{root}/release-files.sha256"
    if inventory_name not in files:
        raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
    try:
        inventory_text = archive.read(files[inventory_name]).decode("utf-8")
    except (KeyError, UnicodeDecodeError, RuntimeError, zipfile.BadZipFile):
        raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
    expected = {}
    previous = None
    for line in inventory_text.splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  ([^\r\n]+)", line)
        if match is None:
            raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
        relative = match.group(2)
        if relative in expected or (previous is not None and relative <= previous):
            raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
        previous = relative
        expected[relative] = match.group(1)
    actual_relatives = {
        name[len(root) + 1 :]
        for name in files
        if name != inventory_name
    }
    if set(expected) != actual_relatives:
        raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
    for relative, digest in expected.items():
        try:
            content = archive.read(files[f"{root}/{relative}"])
        except (KeyError, RuntimeError, zipfile.BadZipFile):
            raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")
        if hashlib.sha256(content).hexdigest() != digest:
            raise SystemExit("RELEASE_BASE_PACKAGE_INVALID")

    mapping = {
        "admin": f"{root}/backend/public/admin/",
        "client": f"{root}/backend/public/client/",
        "vendor": f"{root}/backend/vendor/",
    }
    for component, prefix in mapping.items():
        destination = output / component
        destination.mkdir(parents=True)
        matched = 0
        for name, info in files.items():
            if not name.startswith(prefix):
                continue
            relative = name[len(prefix) :]
            if not relative:
                continue
            target = destination / PurePosixPath(relative)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(archive.read(info))
            source_mode = stat.S_IMODE(info.external_attr >> 16)
            target.chmod(0o755 if source_mode & 0o111 else 0o644)
            matched += 1
        if matched == 0:
            raise SystemExit("RELEASE_BASE_COMPONENT_MISSING")
PY
fi

extract_component() {
    artifact=$1
    archive=$2
    destination=$3
    case "$artifact" in
        admin) verify_error=RELEASE_ADMIN_PACKAGE_VERIFY_FAILED ;;
        client) verify_error=RELEASE_CLIENT_PACKAGE_VERIFY_FAILED ;;
        vendor) verify_error=RELEASE_VENDOR_PACKAGE_VERIFY_FAILED ;;
        *) fail RELEASE_COMPONENT_PACKAGE_INVALID ;;
    esac
    "$RELEASE_PACKAGER_BIN" component-verify \
        --repo "$PROJECT_ROOT" \
        --app-code mallbase \
        --artifact "$artifact" \
        --version "$VERSION" \
        --source-commit "$SOURCE_COMMIT" \
        --archive "$archive" >/dev/null \
        || fail "$verify_error"
    python3 - "$archive" "$artifact" "$destination" <<'PY'
import shutil
import stat
import sys
import zipfile
from pathlib import Path, PurePosixPath

archive_path = Path(sys.argv[1])
artifact = sys.argv[2]
destination = Path(sys.argv[3])
prefix = artifact + "/"
try:
    archive = zipfile.ZipFile(archive_path)
except (OSError, zipfile.BadZipFile):
    raise SystemExit("RELEASE_COMPONENT_PACKAGE_INVALID")
temporary = destination.parent / (destination.name + ".extracting")
if temporary.exists() or temporary.is_symlink():
    if temporary.is_dir() and not temporary.is_symlink():
        shutil.rmtree(temporary)
    else:
        temporary.unlink()
temporary.mkdir(parents=True)
matched = 0
seen = set()
total = 0
try:
    with archive:
        for info in archive.infolist():
            name = info.filename
            path = PurePosixPath(name)
            if (
                not name
                or "\\" in name
                or name.startswith("/")
                or any(part in {"", ".", ".."} for part in path.parts)
                or any(ord(character) < 32 or ord(character) == 127 for character in name)
                or name in seen
                or not name.startswith(prefix)
                or info.flag_bits & 1
            ):
                raise SystemExit("RELEASE_COMPONENT_PACKAGE_INVALID")
            seen.add(name)
            mode = info.external_attr >> 16
            file_type = stat.S_IFMT(mode)
            if info.is_dir():
                if file_type not in {0, stat.S_IFDIR}:
                    raise SystemExit("RELEASE_COMPONENT_PACKAGE_INVALID")
                continue
            if file_type not in {0, stat.S_IFREG}:
                raise SystemExit("RELEASE_COMPONENT_PACKAGE_INVALID")
            relative = name[len(prefix) :]
            if not relative:
                raise SystemExit("RELEASE_COMPONENT_PACKAGE_INVALID")
            total += info.file_size
            if info.file_size > 1_073_741_824 or total > 4_294_967_296:
                raise SystemExit("RELEASE_COMPONENT_PACKAGE_INVALID")
            target = temporary / PurePosixPath(relative)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(archive.read(info))
            target.chmod(0o755 if stat.S_IMODE(mode) & 0o111 else 0o644)
            matched += 1
    if matched == 0:
        raise SystemExit("RELEASE_COMPONENT_PACKAGE_INVALID")
    if destination.exists() or destination.is_symlink():
        if destination.is_dir() and not destination.is_symlink():
            shutil.rmtree(destination)
        else:
            destination.unlink()
    temporary.replace(destination)
except BaseException:
    if temporary.exists() and temporary.is_dir():
        shutil.rmtree(temporary)
    raise
PY
}

reuse_component() {
    artifact=$1
    destination=$2
    case "$artifact" in
        admin) required_error=RELEASE_ADMIN_PACKAGE_REQUIRED ;;
        client) required_error=RELEASE_CLIENT_PACKAGE_REQUIRED ;;
        vendor) required_error=RELEASE_VENDOR_PACKAGE_REQUIRED ;;
        *) fail RELEASE_COMPONENT_PACKAGE_INVALID ;;
    esac
    source=$BASE_COMPONENTS/$artifact
    [ -n "$BASE_PACKAGE" ] && [ -d "$source" ] && [ ! -L "$source" ] \
        || fail "$required_error"
    python3 - "$source" "$destination" <<'PY'
import shutil
import sys
from pathlib import Path

source = Path(sys.argv[1])
destination = Path(sys.argv[2])
if destination.exists() or destination.is_symlink():
    if destination.is_dir() and not destination.is_symlink():
        shutil.rmtree(destination)
    else:
        destination.unlink()
shutil.copytree(source, destination)
PY
}

if [ -n "$ADMIN_PACKAGE" ]; then
    extract_component admin "$ADMIN_PACKAGE" "$SOURCE_TREE/backend/public/admin"
else
    reuse_component admin "$SOURCE_TREE/backend/public/admin"
fi
if [ -n "$CLIENT_PACKAGE" ]; then
    extract_component client "$CLIENT_PACKAGE" "$SOURCE_TREE/backend/public/client"
else
    reuse_component client "$SOURCE_TREE/backend/public/client"
fi
if [ -n "$VENDOR_PACKAGE" ]; then
    extract_component vendor "$VENDOR_PACKAGE" "$SOURCE_TREE/backend/vendor"
else
    reuse_component vendor "$SOURCE_TREE/backend/vendor"
fi

python3 - "$SOURCE_TREE" <<'PY'
import shutil
import sys
from pathlib import Path

root = Path(sys.argv[1])
for path in sorted(root.rglob("*"), key=lambda item: len(item.parts), reverse=True):
    if path.is_dir() and (
        path.name in {"node_modules", ".pnpm-store", ".turbo", ".cache"}
        or ("frontend" in path.parts and path.name == "dist")
    ):
        shutil.rmtree(path)
for path in list(root.rglob("*")):
    if path.is_file() and "frontend" in path.parts and path.name in {
        "dist.zip", "dist.tar", "dist.tar.gz", "dist.tgz",
    }:
        path.unlink()
for path in list(root.rglob("*")):
    if path.is_file() and path.name != ".env.example" and (
        path.name == ".env" or path.name.startswith(".env.")
    ):
        path.unlink()
PY

mv "$SOURCE_TREE" "$PACKAGE_ROOT"

python3 - "$PACKAGE_ROOT" "$VERSION" "$SOURCE_COMMIT" "$SOURCE_EPOCH" "${MALLBASE_AGENT_VERSION:-$VERSION}" <<'PY'
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import stat
import sys
from pathlib import Path

root = Path(sys.argv[1])
version = sys.argv[2]
source_commit = sys.argv[3]
source_epoch = int(sys.argv[4])
agent_version = sys.argv[5]

excluded = [
    ".git", ".github", ".gitee", ".codex/work", "output", "data",
    "backend/runtime", "backend/public/uploads", "backend/public/storage",
    "backend/public/static/demo", "backend/storage/cert", "upgrade/.gitignore",
    "upgrade/config", "upgrade/run", "upgrade/jobs", "upgrade/packages",
    "upgrade/staging", "upgrade/backups", "upgrade/agent-private", "upgrade/bin/active",
    "frontend/admin/node_modules", "frontend/admin/.pnpm-store", "frontend/admin/.turbo",
    "frontend/uniapp/node_modules", "frontend/uniapp/dist", "frontend/uniapp/unpackage",
    "deploy/release",
]
for relative in excluded:
    path = root / relative
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)

for path in root.rglob("*"):
    if path.is_symlink():
        raise SystemExit(f"RELEASE_SYMLINK_FORBIDDEN:{path.relative_to(root).as_posix()}")
    if "release-packager" in path.name.lower():
        raise SystemExit("RELEASE_PACKAGER_FORBIDDEN")

for path in [root, *root.rglob("*")]:
    relative = path.relative_to(root).as_posix() if path != root else "."
    if path.is_dir():
        mode = 0o750 if relative in {"upgrade", "upgrade/bin"} else 0o755
    elif path.is_file():
        if relative == "upgrade/bin/checksums.sha256":
            mode = 0o644
        elif relative in {
            "upgrade/bin/mallbase-agent-linux-amd64",
            "upgrade/bin/mallbase-agent-linux-arm64",
        }:
            mode = 0o755
        else:
            mode = 0o755 if stat.S_IMODE(path.stat().st_mode) & 0o111 else 0o644
    else:
        raise SystemExit("RELEASE_ENTRY_INVALID")
    path.chmod(mode)

version_path = root / ".version"
try:
    version_document = json.loads(version_path.read_text(encoding="utf-8"))
except (OSError, json.JSONDecodeError):
    raise SystemExit("RELEASE_VERSION_FILE_INVALID")
if not isinstance(version_document, dict) or version_document.get("version") != version:
    raise SystemExit("RELEASE_VERSION_MISMATCH")
released_at = version_document.get("released_at", "")
notes = version_document.get("notes", [])
if not isinstance(released_at, str) or not isinstance(notes, list) or not all(isinstance(note, str) for note in notes):
    raise SystemExit("RELEASE_VERSION_FILE_INVALID")

bin_root = root / "upgrade/bin"
checksums_path = bin_root / "checksums.sha256"
if re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", agent_version) is None:
    raise SystemExit("AGENT_VERSION_INVALID")
try:
    checksum_lines = checksums_path.read_text(encoding="utf-8").splitlines()
except OSError:
    raise SystemExit("AGENT_BINARY_CHECKSUM_INVALID")
checksums = {}
for line in checksum_lines:
    match = re.fullmatch(r"([0-9a-f]{64})  (mallbase-agent-linux-(?:amd64|arm64))", line)
    if match is None or match.group(2) in checksums:
        raise SystemExit("AGENT_BINARY_CHECKSUM_INVALID")
    checksums[match.group(2)] = match.group(1)
expected = [
    ("mallbase-agent-linux-amd64", "amd64"),
    ("mallbase-agent-linux-arm64", "arm64"),
]
if list(checksums) != [item[0] for item in expected]:
    raise SystemExit("AGENT_BINARY_CHECKSUM_INVALID")
agent_artifacts = []
for filename, architecture in expected:
    binary = bin_root / filename
    if not binary.is_file() or binary.is_symlink() or not os.access(binary, os.X_OK):
        raise SystemExit("AGENT_BINARY_MISSING")
    digest = hashlib.sha256(binary.read_bytes()).hexdigest()
    if checksums[filename] != digest:
        raise SystemExit("AGENT_BINARY_CHECKSUM_INVALID")
    agent_artifacts.append({
        "os": "linux",
        "arch": architecture,
        "path": f"upgrade/bin/{filename}",
        "size_bytes": binary.stat().st_size,
        "sha256": digest,
    })

for relative in ["backend/public/admin", "backend/public/client"]:
    output = root / relative
    if not (output / "index.html").is_file() or len([path for path in output.rglob("*") if path.is_file()]) < 2:
        raise SystemExit("RELEASE_FRONTEND_OUTPUT_INCOMPLETE")
for relative in [
    "backend/public/admin/.mallbase-build-receipt.json",
    "backend/public/client/.mallbase-build-receipt.json",
]:
    receipt = root / relative
    if not receipt.is_file() or receipt.is_symlink() or receipt.stat().st_size == 0:
        raise SystemExit("RELEASE_FRONTEND_RECEIPT_MISSING")
if not (root / "backend/vendor/autoload.php").is_file():
    raise SystemExit("RELEASE_VENDOR_OUTPUT_MISSING")

created_at = dt.datetime.fromtimestamp(source_epoch, tz=dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
release_manifest = {
    "schema_version": 1,
    "app_code": "mallbase",
    "version": version,
    "released_at": released_at,
    "release_notes": notes,
    "source_commit": source_commit,
    "source_date_epoch": source_epoch,
    "created_at": created_at,
    "frontend": {
        "admin_path": "backend/public/admin",
        "admin_receipt_path": "backend/public/admin/.mallbase-build-receipt.json",
        "h5_path": "backend/public/client",
        "h5_receipt_path": "backend/public/client/.mallbase-build-receipt.json",
    },
    "agent": {
        "version": agent_version,
        "artifacts": agent_artifacts,
    },
}
release_manifest_path = root / "release-manifest.json"
release_manifest_path.write_text(
    json.dumps(release_manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
release_manifest_path.chmod(0o644)

files = []
for path in root.rglob("*"):
    if path.is_file() and path.name != "release-files.sha256":
        relative = path.relative_to(root).as_posix()
        if "\n" in relative or "\r" in relative:
            raise SystemExit("RELEASE_PATH_INVALID")
        files.append((relative, hashlib.sha256(path.read_bytes()).hexdigest()))
files.sort(key=lambda item: item[0])
release_files_path = root / "release-files.sha256"
release_files_path.write_text(
    "".join(f"{digest}  {relative}\n" for relative, digest in files),
    encoding="utf-8",
)
release_files_path.chmod(0o644)
PY

ZIP_NAME=mallbase-full-v$VERSION.zip
ZIP_PATH=$OUTPUT_DIR/$ZIP_NAME
ZIP_TEMP=$OUTPUT_DIR/.$ZIP_NAME.$$.tmp

python3 - "$PACKAGE_ROOT" "$ZIP_TEMP" "$SOURCE_EPOCH" <<'PY'
import stat
import sys
import time
import zipfile
from pathlib import Path

root = Path(sys.argv[1])
output = Path(sys.argv[2])
epoch = max(315532800, min(int(sys.argv[3]), 4354819198))
timestamp = time.gmtime(epoch)[:6]

def info(name, mode, is_directory):
    entry = zipfile.ZipInfo(name, timestamp)
    entry.create_system = 3
    entry.compress_type = zipfile.ZIP_STORED
    file_type = stat.S_IFDIR if is_directory else stat.S_IFREG
    entry.external_attr = ((file_type | mode) & 0xFFFF) << 16
    if is_directory:
        entry.external_attr |= 0x10
    return entry

entries = [root] + sorted(root.rglob("*"), key=lambda path: path.relative_to(root.parent).as_posix())
with zipfile.ZipFile(output, "w", allowZip64=True) as archive:
    for path in entries:
        relative = path.relative_to(root.parent).as_posix()
        if path.is_dir():
            mode = stat.S_IMODE(path.stat().st_mode)
            archive.writestr(info(relative.rstrip("/") + "/", mode, True), b"")
            continue
        if path.is_symlink() or not path.is_file():
            raise SystemExit("RELEASE_ENTRY_INVALID")
        mode = stat.S_IMODE(path.stat().st_mode)
        archive.writestr(info(relative, mode, False), path.read_bytes())
PY

mv -f "$ZIP_TEMP" "$ZIP_PATH"
ZIP_TEMP=
CHECKSUM_NAME=$ZIP_NAME.sha256
CHECKSUM_PATH=$OUTPUT_DIR/$CHECKSUM_NAME
CHECKSUM_TEMP=$OUTPUT_DIR/.$CHECKSUM_NAME.$$.tmp
python3 - "$ZIP_PATH" "$ZIP_NAME" "$CHECKSUM_TEMP" <<'PY'
import hashlib
import sys
from pathlib import Path

path = Path(sys.argv[1])
name = sys.argv[2]
output = Path(sys.argv[3])
digest = hashlib.sha256()
with path.open("rb") as handle:
    for chunk in iter(lambda: handle.read(1024 * 1024), b""):
        digest.update(chunk)
output.write_text(f"{digest.hexdigest()}  {name}\n", encoding="utf-8")
PY
mv -f "$CHECKSUM_TEMP" "$CHECKSUM_PATH"
CHECKSUM_TEMP=

printf '%s\n' "$ZIP_PATH"
printf '%s\n' "$CHECKSUM_PATH"
