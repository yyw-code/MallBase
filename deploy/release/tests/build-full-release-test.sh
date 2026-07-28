#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../../.." && pwd)
BUILDER=$PROJECT_ROOT/deploy/release/build-full-release.sh
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-release-test.XXXXXX")
trap 'rm -rf "$ROOT"' 0 HUP INT TERM

SOURCE=$ROOT/source
MOCK_BIN=$ROOT/mock-bin
COMPONENTS=$ROOT/components
OUTPUT_ONE=$ROOT/output-one
OUTPUT_TWO=$ROOT/output-two
OUTPUT_REUSED=$ROOT/output-reused
VERIFY_LOG=$ROOT/verify-log
mkdir -p \
    "$SOURCE/upgrade/bin" \
    "$SOURCE/backend/app" \
    "$SOURCE/backend/public/static/demo" \
    "$SOURCE/backend/runtime/cache" \
    "$SOURCE/backend/public/uploads" \
    "$SOURCE/frontend/admin/node_modules" \
    "$SOURCE/frontend/admin/apps/web-antd/dist" \
    "$SOURCE/frontend/uniapp/node_modules" \
    "$SOURCE/frontend/uniapp/dist/build/h5" \
    "$SOURCE/data/mysql" \
    "$SOURCE/upgrade/backups" \
    "$SOURCE/deploy/docker" \
    "$SOURCE/deploy/release" \
    "$MOCK_BIN" \
    "$COMPONENTS" \
    "$OUTPUT_ONE" \
    "$OUTPUT_TWO" \
    "$OUTPUT_REUSED"

printf '%s\n' '{"version":"1.0.0","released_at":"2026-04-23 12:00:00","notes":[]}' \
    > "$SOURCE/.version"
printf '%s\n' '<?php return [];' > "$SOURCE/backend/app/config.php"
printf '%s\n' 'SECRET=must-not-ship' > "$SOURCE/.env"
printf '%s\n' 'EXAMPLE=true' > "$SOURCE/.env.example"
printf '%s\n' demo-runtime-data > "$SOURCE/backend/public/static/demo/README.md"
printf '%s\n' runtime > "$SOURCE/backend/runtime/cache/state"
printf '%s\n' upload > "$SOURCE/backend/public/uploads/file"
printf '%s\n' dependency > "$SOURCE/frontend/admin/node_modules/dependency"
printf '%s\n' old-dist > "$SOURCE/frontend/admin/apps/web-antd/dist/old.js"
printf '%s\n' dependency > "$SOURCE/frontend/uniapp/node_modules/dependency"
printf '%s\n' old-dist > "$SOURCE/frontend/uniapp/dist/build/h5/old.js"
printf '%s\n' database > "$SOURCE/data/mysql/state"
printf '%s\n' backup > "$SOURCE/upgrade/backups/state"
printf '%s\n' runtime-control-file > "$SOURCE/upgrade/.gitignore"
cp "$PROJECT_ROOT/deploy/docker/host-preflight.sh" "$SOURCE/deploy/docker/host-preflight.sh"
chmod 0775 "$SOURCE/deploy/docker/host-preflight.sh"
chmod 0775 "$SOURCE/backend" "$SOURCE/backend/app"
chmod 0664 "$SOURCE/backend/app/config.php"
printf '%s\n' release-tool > "$SOURCE/deploy/release/tool"

printf '%s\n' amd64 > "$SOURCE/upgrade/bin/mallbase-agent-linux-amd64"
printf '%s\n' arm64 > "$SOURCE/upgrade/bin/mallbase-agent-linux-arm64"
mkdir -p "$SOURCE/upgrade/bin/active"
printf '%s\n' must-not-ship > "$SOURCE/upgrade/bin/active/mallbase-agent"
chmod 0755 \
    "$SOURCE/upgrade/bin/mallbase-agent-linux-amd64" \
    "$SOURCE/upgrade/bin/mallbase-agent-linux-arm64" \
    "$SOURCE/upgrade/bin/active/mallbase-agent"
AMD64_SHA=$(shasum -a 256 "$SOURCE/upgrade/bin/mallbase-agent-linux-amd64" | awk '{print $1}')
ARM64_SHA=$(shasum -a 256 "$SOURCE/upgrade/bin/mallbase-agent-linux-arm64" | awk '{print $1}')
printf '%s  %s\n%s  %s\n' \
    "$AMD64_SHA" mallbase-agent-linux-amd64 \
    "$ARM64_SHA" mallbase-agent-linux-arm64 \
    > "$SOURCE/upgrade/bin/checksums.sha256"

create_component() {
    artifact=$1
    version=$2
    marker=$3
    archive=$COMPONENTS/mallbase-$artifact-v$version.zip
    python3 - "$archive" "$artifact" "$marker" <<'PY'
import stat
import sys
import zipfile

archive_path, artifact, marker = sys.argv[1:]
files = {}
if artifact == "admin":
    files = {
        "index.html": f"<html>{marker}</html>\n",
        "assets/app.js": marker + "\n",
        ".mallbase-build-receipt.json": '{"fixture":"admin"}\n',
    }
elif artifact == "client":
    files = {
        "index.html": f"<html>{marker}</html>\n",
        "assets/app.js": marker + "\n",
        ".mallbase-build-receipt.json": '{"fixture":"client"}\n',
    }
elif artifact == "vendor":
    files = {"autoload.php": "<?php return true;\n"}
else:
    raise SystemExit(2)
with zipfile.ZipFile(archive_path, "w") as archive:
    root = zipfile.ZipInfo(artifact + "/", (2026, 4, 23, 0, 0, 0))
    root.create_system = 3
    root.external_attr = ((stat.S_IFDIR | 0o755) & 0xFFFF) << 16 | 0x10
    archive.writestr(root, b"")
    for relative, content in sorted(files.items()):
        info = zipfile.ZipInfo(f"{artifact}/{relative}", (2026, 4, 23, 0, 0, 0))
        info.create_system = 3
        info.external_attr = ((stat.S_IFREG | 0o644) & 0xFFFF) << 16
        archive.writestr(info, content.encode())
PY
    printf '%s\n' '{"fixture":"component"}' > "$archive.receipt.json"
}

create_component admin 1.0.0 admin-v1
create_component client 1.0.0 client-v1
create_component vendor 1.0.0 vendor-v1
create_component admin 1.0.1 admin-v2

cat > "$MOCK_BIN/git" <<'SH'
#!/bin/sh
set -eu
while [ "$#" -gt 0 ]; do
    case "$1" in
        -C) shift 2 ;;
        archive)
            tar -C "$MALLBASE_RELEASE_TEST_SOURCE" -cf - .
            exit 0
            ;;
        rev-parse)
            printf '%s\n' bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
            exit 0
            ;;
        show)
            printf '%s\n' 1713830400
            exit 0
            ;;
        *) shift ;;
    esac
done
exit 2
SH

cat > "$MOCK_BIN/release-packager" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_RELEASE_TEST_VERIFY_LOG:?}"
[ "$1" = component-verify ] || exit 2
printf '%s\n' "$@" >> "$MALLBASE_RELEASE_TEST_VERIFY_LOG"
archive=
previous=
for argument in "$@"; do
    if [ "$previous" = "--archive" ]; then
        archive=$argument
    fi
    previous=$argument
done
[ -f "$archive" ] && [ -s "$archive.receipt.json" ] || exit 3
printf '%s\n' '{"fixture":"verified"}'
SH
chmod 0755 "$MOCK_BIN/git" "$MOCK_BIN/release-packager"

run_builder() {
    output=$1
    shift
    PATH="$MOCK_BIN:$PATH" \
    MALLBASE_RELEASE_TEST_SOURCE="$SOURCE" \
    MALLBASE_RELEASE_TEST_VERIFY_LOG="$VERIFY_LOG" \
    RELEASE_PACKAGER_BIN="$MOCK_BIN/release-packager" \
        "$BUILDER" \
            --version 1.0.0 \
            --source-ref v1.0.0 \
            --output-dir "$output" \
            --admin-package "$COMPONENTS/mallbase-admin-v1.0.0.zip" \
            --client-package "$COMPONENTS/mallbase-client-v1.0.0.zip" \
            --vendor-package "$COMPONENTS/mallbase-vendor-v1.0.0.zip" \
            "$@"
}

if PATH="$MOCK_BIN:$PATH" RELEASE_PACKAGER_BIN= \
    "$BUILDER" --version 1.0.0 --source-ref v1.0.0 --output-dir "$ROOT/missing-packager" \
    >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_RELEASE_PACKAGER_BIN_FAILURE >&2
    exit 1
fi

if PATH="$MOCK_BIN:$PATH" \
    MALLBASE_RELEASE_TEST_SOURCE="$SOURCE" \
    MALLBASE_RELEASE_TEST_VERIFY_LOG="$VERIFY_LOG" \
    RELEASE_PACKAGER_BIN="$MOCK_BIN/release-packager" \
    "$BUILDER" \
        --version 1.0.0 \
        --source-ref v1.0.0 \
        --output-dir "$ROOT/missing-component" \
        --admin-package "$COMPONENTS/mallbase-admin-v1.0.0.zip" \
        >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_COMPONENT_REQUIREMENT_FAILURE >&2
    exit 1
fi

: > "$VERIFY_LOG"
run_builder "$OUTPUT_ONE" >/dev/null
run_builder "$OUTPUT_TWO" >/dev/null

ZIP_ONE=$OUTPUT_ONE/mallbase-full-v1.0.0.zip
ZIP_TWO=$OUTPUT_TWO/mallbase-full-v1.0.0.zip
[ -f "$ZIP_ONE" ] && [ -f "$ZIP_ONE.sha256" ]
[ "$(shasum -a 256 "$ZIP_ONE" | awk '{print $1}')" = \
    "$(shasum -a 256 "$ZIP_TWO" | awk '{print $1}')" ]
(cd "$OUTPUT_ONE" && shasum -a 256 -c mallbase-full-v1.0.0.zip.sha256)

LIST=$ROOT/archive-list
unzip -Z1 "$ZIP_ONE" > "$LIST"
for required in \
    mallbase-v1.0.0/release-manifest.json \
    mallbase-v1.0.0/release-files.sha256 \
    mallbase-v1.0.0/backend/public/admin/index.html \
    mallbase-v1.0.0/backend/public/admin/.mallbase-build-receipt.json \
    mallbase-v1.0.0/backend/public/client/index.html \
    mallbase-v1.0.0/backend/public/client/.mallbase-build-receipt.json \
    mallbase-v1.0.0/backend/vendor/autoload.php \
    mallbase-v1.0.0/upgrade/bin/mallbase-agent-linux-amd64 \
    mallbase-v1.0.0/upgrade/bin/mallbase-agent-linux-arm64; do
    grep -Fx "$required" "$LIST" >/dev/null
done
for forbidden in \
    .env backend/runtime backend/public/uploads backend/public/static/demo \
    node_modules frontend/admin/apps/web-antd/dist frontend/uniapp/dist \
    data/mysql upgrade/backups upgrade/bin/active deploy/release; do
    ! grep -F "$forbidden" "$LIST" >/dev/null
done
grep -Fx 'mallbase-v1.0.0/.env.example' "$LIST" >/dev/null

EXTRACTED=$ROOT/extracted
mkdir -p "$EXTRACTED"
unzip -q "$ZIP_ONE" -d "$EXTRACTED"
(cd "$EXTRACTED/mallbase-v1.0.0" && shasum -a 256 -c release-files.sha256)
python3 - "$EXTRACTED/mallbase-v1.0.0/release-manifest.json" <<'PY'
import json
import sys
from pathlib import Path

document = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert document["frontend"].keys() == {
    "admin_path", "admin_receipt_path", "h5_path", "h5_receipt_path"
}
assert [(item["os"], item["arch"]) for item in document["agent"]["artifacts"]] == [
    ("linux", "amd64"), ("linux", "arm64")
]
PY

cat > "$MOCK_BIN/chown" <<'SH'
#!/bin/sh
exit 0
SH
chmod 0755 "$MOCK_BIN/chown"
PATH="$MOCK_BIN:$PATH" \
    sh "$EXTRACTED/mallbase-v1.0.0/deploy/docker/host-preflight.sh" \
        --project-root "$EXTRACTED/mallbase-v1.0.0" \
        | grep -Fx HOST_PREFLIGHT_OK >/dev/null

printf '%s\n' '{"version":"1.0.1","released_at":"2026-04-24 12:00:00","notes":[]}' \
    > "$SOURCE/.version"
PATH="$MOCK_BIN:$PATH" \
MALLBASE_RELEASE_TEST_SOURCE="$SOURCE" \
MALLBASE_RELEASE_TEST_VERIFY_LOG="$VERIFY_LOG" \
RELEASE_PACKAGER_BIN="$MOCK_BIN/release-packager" \
    "$BUILDER" \
        --version 1.0.1 \
        --source-ref v1.0.1 \
        --output-dir "$OUTPUT_REUSED" \
        --base-package "$ZIP_ONE" \
        --admin-package "$COMPONENTS/mallbase-admin-v1.0.1.zip" \
        >/dev/null

REUSED=$ROOT/reused
mkdir -p "$REUSED"
unzip -q "$OUTPUT_REUSED/mallbase-full-v1.0.1.zip" -d "$REUSED"
grep -F admin-v2 "$REUSED/mallbase-v1.0.1/backend/public/admin/index.html" >/dev/null
grep -F client-v1 "$REUSED/mallbase-v1.0.1/backend/public/client/index.html" >/dev/null
grep -F 'return true' "$REUSED/mallbase-v1.0.1/backend/vendor/autoload.php" >/dev/null
(cd "$REUSED/mallbase-v1.0.1" && shasum -a 256 -c release-files.sha256)

[ "$(grep -c '^component-verify$' "$VERIFY_LOG")" -eq 7 ]
! grep -F docker "$VERIFY_LOG" >/dev/null

printf '%s\n' BUILD_FULL_RELEASE_TEST_OK
