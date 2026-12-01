#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
RELEASE_SCRIPT=$SCRIPT_DIR/../release.sh
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-release-test.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' 0
trap 'exit 130' HUP INT TERM
FIXTURE=$TEST_ROOT/source
OUTPUT=$TEST_ROOT/output
TEST_BIN=$TEST_ROOT/bin

mkdir -p "$FIXTURE/backend/public" "$FIXTURE/frontend/admin/apps/web-antd/src" \
    "$FIXTURE/frontend/uniapp" "$FIXTURE/data" "$FIXTURE/upgrade/backups" "$TEST_BIN"
printf '%s\n' '{"version":"1.2.3","notes":["测试版本"]}' > "$FIXTURE/.version"
printf '%s\n' '<?php // backend' > "$FIXTURE/backend/think"
printf '%s\n' '<?php // backend entry' > "$FIXTURE/backend/public/index.php"
printf '%s\n' 'console.log("admin source")' > "$FIXTURE/frontend/admin/apps/web-antd/src/main.ts"
printf '%s\n' 'console.log("uniapp source")' > "$FIXTURE/frontend/uniapp/main.js"
printf '%s\n' 'open_basedir=/fixture/public:/tmp' > "$FIXTURE/backend/public/.user.ini"
printf '%s\n' '<html>fixture error page</html>' > "$FIXTURE/backend/public/404.html"
printf '%s\n' fake-project-env > "$FIXTURE/.env"
printf '%s\n' fixture-data > "$FIXTURE/data/mysql"
printf '%s\n' fixture-backup > "$FIXTURE/upgrade/backups/database.sql"
mkdir -p "$FIXTURE/backend/public/uploads/gallery" "$FIXTURE/backend/runtime/install" "$FIXTURE/backend/public/static/demo"
printf '%s\n' fixture-photo > "$FIXTURE/backend/public/uploads/gallery/photo.jpg"
printf '%s\n' fixture-lock > "$FIXTURE/backend/runtime/install/install.lock"
printf '%s\n' fixture-demo > "$FIXTURE/backend/public/static/demo/image.jpg"

export TEST_SOURCE_ARCHIVE=$TEST_ROOT/source.tar
export TEST_BUILD_LOG=$TEST_ROOT/build.log
tar -cf "$TEST_SOURCE_ARCHIVE" -C "$FIXTURE" .

cat > "$TEST_BIN/git" <<'EOF'
#!/bin/sh
set -eu
[ "$1" = -C ]
shift 2
case "$1" in
    rev-parse)
        printf '%s\n' 1111111111111111111111111111111111111111
        ;;
    show)
        printf '%s\n' 1730000000
        ;;
    archive)
        cat "$TEST_SOURCE_ARCHIVE"
        ;;
    *) exit 1 ;;
esac
EOF

cat > "$TEST_BIN/composer" <<'EOF'
#!/bin/sh
set -eu
[ "$1" = --working-dir ]
[ "$3" = install ]
[ "$4" = --no-dev ]
mkdir -p "$2/vendor/nested/package/embedded/.git"
printf '%s\n' '<?php // autoload' > "$2/vendor/autoload.php"
printf '%s\n' fixture-vendor-env > "$2/vendor/nested/.env.production"
printf '%s\n' 'gitdir: /fixture/git' > "$2/vendor/nested/package/.git"
printf '%s\n' 'ref: refs/heads/main' > "$2/vendor/nested/package/embedded/.git/HEAD"
printf '%s\n' vendor >> "$TEST_BUILD_LOG"
EOF

cat > "$TEST_BIN/pnpm" <<'EOF'
#!/bin/sh
set -eu
[ "$1" = --dir ]
case "$3" in
    install)
        [ "$4" = --frozen-lockfile ]
        mkdir "$2/node_modules"
        ;;
    run)
        [ "$4" = build:antd ]
        dist=$2/apps/web-antd/dist
        mkdir -p "$dist"
        printf '%s\n' '<html>admin</html>' > "$dist/index.html"
        printf '%s\n' 'console.log("admin")' > "$dist/admin.js"
        printf '%s\n' admin >> "$TEST_BUILD_LOG"
        ;;
    *) exit 1 ;;
esac
EOF

cat > "$TEST_BIN/npm" <<'EOF'
#!/bin/sh
set -eu
[ "$1" = --prefix ]
case "$3" in
    ci)
        mkdir "$2/node_modules"
        ;;
    run)
        [ "$4" = build:h5 ]
        dist=$2/dist/build/h5
        mkdir -p "$dist"
        printf '%s\n' '<html>client</html>' > "$dist/index.html"
        if [ "${TEST_INCOMPLETE_OUTPUT:-0}" = 0 ]; then
            printf '%s\n' 'console.log("client")' > "$dist/client.js"
        fi
        printf '%s\n' client >> "$TEST_BUILD_LOG"
        ;;
    *) exit 1 ;;
esac
EOF

chmod +x "$TEST_BIN/git" "$TEST_BIN/composer" "$TEST_BIN/pnpm" "$TEST_BIN/npm"
export PATH=$TEST_BIN:$PATH

sh "$RELEASE_SCRIPT" build-full --version 1.2.3 --output-dir "$OUTPUT"
ZIP_NAME=mallbase-full-v1.2.3.zip
[ "$(cat "$TEST_BUILD_LOG")" = "$(printf '%s\n' vendor admin client)" ]

python3 - "$OUTPUT/$ZIP_NAME" "$FIXTURE" <<'PY'
import hashlib
import json
import sys
import zipfile
from pathlib import Path

path = Path(sys.argv[1])
fixture = Path(sys.argv[2])
assert path.with_name(path.name + ".sha256").read_text() == f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n"
with zipfile.ZipFile(path) as archive:
    assert archive.testzip() is None
    root = "mallbase-v1.2.3/"
    names = archive.namelist()
    git_paths = [name for name in names if ".git" in name.split("/")]
    assert not git_paths, git_paths
    files = {name.removeprefix(root) for name in names if not name.endswith("/")}
    site_files = {"backend/public/.user.ini", "backend/public/404.html"}
    assert files.isdisjoint(site_files), files & site_files
    for directory in ("backend/public/uploads/", "backend/runtime/", "backend/public/static/demo/"):
        assert archive.getinfo(root + directory).is_dir()
        assert not any(name.startswith(root + directory) and name != root + directory for name in archive.namelist())
    source_files = {
        "backend/public/index.php",
        "frontend/admin/apps/web-antd/src/main.ts",
        "frontend/uniapp/main.js",
    }
    for name in source_files:
        assert archive.read(root + name) == (fixture / name).read_bytes(), name
    assert files == source_files | {
        ".version", "backend/think", "backend/public/admin/index.html",
        "backend/public/admin/admin.js", "backend/public/client/index.html",
        "backend/public/client/client.js", "backend/vendor/autoload.php",
        "release-files.sha256", "release-manifest.json",
    }
    manifest = json.loads(archive.read(root + "release-manifest.json"))
    assert manifest["version"] == "1.2.3"
    assert manifest["source_commit"] == "1" * 40
    assert manifest["frontend"] == {
        "admin_path": "backend/public/admin",
        "h5_path": "backend/public/client",
    }
    sums = archive.read(root + "release-files.sha256").decode().splitlines()
    for line in sums:
        checksum, name = line.split("  ", 1)
        assert name not in site_files, name
        assert ".git" not in name.split("/"), name
        assert checksum == hashlib.sha256(archive.read(root + name)).hexdigest()
    assert len(sums) == len(files) - 1
PY

sh "$RELEASE_SCRIPT" build-full --version 1.2.3 --output-dir "$TEST_ROOT/repeat"
cmp "$OUTPUT/$ZIP_NAME" "$TEST_ROOT/repeat/$ZIP_NAME"
cmp "$OUTPUT/$ZIP_NAME.sha256" "$TEST_ROOT/repeat/$ZIP_NAME.sha256"

if sh "$RELEASE_SCRIPT" build-full --version 1.2.3 --output-dir "$OUTPUT" > "$TEST_ROOT/error" 2>&1; then
    printf '%s\n' RELEASE_OVERWRITE_UNEXPECTED >&2
    exit 1
fi
grep -Fx RELEASE_OUTPUT_EXISTS "$TEST_ROOT/error"
cmp "$OUTPUT/$ZIP_NAME" "$TEST_ROOT/repeat/$ZIP_NAME"

if sh "$RELEASE_SCRIPT" build-full --version 1.2.4 --output-dir "$OUTPUT" > "$TEST_ROOT/error" 2>&1; then
    printf '%s\n' RELEASE_VERSION_CHECK_MISSING >&2
    exit 1
fi
grep -Fx RELEASE_VERSION_MISMATCH "$TEST_ROOT/error"

if TEST_INCOMPLETE_OUTPUT=1 sh "$RELEASE_SCRIPT" build-full --version 1.2.3 \
    --output-dir "$TEST_ROOT/incomplete" > "$TEST_ROOT/error" 2>&1; then
    printf '%s\n' RELEASE_INCOMPLETE_OUTPUT_ACCEPTED >&2
    exit 1
fi
grep -Fx RELEASE_FRONTEND_OUTPUT_INCOMPLETE:backend/public/client "$TEST_ROOT/error"
[ ! -e "$TEST_ROOT/incomplete/$ZIP_NAME" ]
[ ! -e "$TEST_ROOT/incomplete/$ZIP_NAME.sha256" ]

printf '%s\n' BUILD_FULL_RELEASE_TEST_OK
