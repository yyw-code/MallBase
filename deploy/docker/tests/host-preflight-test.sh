#!/bin/sh
set -eu
unset MALLBASE_BACKEND_GID

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PREFLIGHT=$SCRIPT_DIR/../host-preflight.sh
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-host-preflight-test.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' 0
trap 'exit 130' HUP INT TERM
PROJECT=$TEST_ROOT/project
mkdir -p "$PROJECT/data/backend/env" "$PROJECT/upgrade/backups"
printf '%s\n' tracked-source > "$PROJECT/source"
printf '%s\n' retained-config > "$PROJECT/data/backend/env/backend.env"
printf '%s\n' retained-backup > "$PROJECT/upgrade/backups/database.sql"
printf '%s\n' 'MALLBASE_BACKEND_GID="10001" # existing storage group' > "$PROJECT/.env"
chmod 0600 "$PROJECT/data/backend/env/backend.env"
env_state=$(stat -c '%u:%g:%a' "$PROJECT/data/backend/env/backend.env")
backup_state=$(stat -c '%u:%g:%a' "$PROJECT/upgrade/backups/database.sql")
source_state=$(stat -c '%u:%g:%a' "$PROJECT/source")

# 无特权时用隔离的 chown 模拟容器 UID，目录权限仍由脚本真实执行和检查。
if [ "$(id -u)" -ne 0 ]; then
    TEST_BIN=$TEST_ROOT/bin
    mkdir "$TEST_BIN"
    cat > "$TEST_BIN/chown" <<'EOF'
#!/bin/sh
[ "$1" = 10000:10001 ] || exit 1
printf '%s\n' "$1" > "$2/.test-owner"
EOF
    cat > "$TEST_BIN/stat" <<'EOF'
#!/bin/sh
set -eu
if [ "$1" = -c ] && [ "$2" = '%u:%g' ] && [ -f "$3/.test-owner" ]; then
    cat "$3/.test-owner"
else
    /usr/bin/stat "$@"
fi
EOF
    chmod +x "$TEST_BIN/chown" "$TEST_BIN/stat"
    export PATH=$TEST_BIN:$PATH
fi

sh "$PREFLIGHT" --project-root "$PROJECT" | grep -Fx HOST_PREFLIGHT_OK
sh "$PREFLIGHT" --check --project-root "$PROJECT" | grep -Fx HOST_PREFLIGHT_OK

for directory in data data/backend; do
    [ "$(stat -c '%u:%g' "$PROJECT/$directory")" = '10000:10001' ]
    [ "$(stat -c '%a' "$PROJECT/$directory")" = 750 ]
done
for directory in env cert demo public-storage; do
    [ "$(stat -c '%u:%g' "$PROJECT/data/backend/$directory")" = '10000:10001' ]
    [ "$(stat -c '%a' "$PROJECT/data/backend/$directory")" = 2770 ]
done

[ "$(stat -c '%u:%g:%a' "$PROJECT/data/backend/env/backend.env")" = "$env_state" ]
[ "$(stat -c '%u:%g:%a' "$PROJECT/upgrade/backups/database.sql")" = "$backup_state" ]
[ "$(stat -c '%u:%g:%a' "$PROJECT/source")" = "$source_state" ]
[ ! -e "$PROJECT/upgrade/config" ]
grep -Fx 'MALLBASE_BACKEND_GID="10001" # existing storage group' "$PROJECT/.env"

chmod 755 "$PROJECT/data/backend/cert"
if sh "$PREFLIGHT" --check --project-root "$PROJECT" > "$TEST_ROOT/error" 2>&1; then
    printf '%s\n' HOST_PREFLIGHT_WRONG_MODE_ACCEPTED >&2
    exit 1
fi
grep -Fx HOST_PREFLIGHT_MODE_INVALID:data/backend/cert "$TEST_ROOT/error"

mkdir -p "$TEST_ROOT/symlink-fixture/data" "$TEST_ROOT/outside"
ln -s "$TEST_ROOT/outside" "$TEST_ROOT/symlink-fixture/data/backend"
printf '%s\n' MALLBASE_BACKEND_GID=10001 > "$TEST_ROOT/symlink-fixture/.env"
if sh "$PREFLIGHT" --project-root "$TEST_ROOT/symlink-fixture" > "$TEST_ROOT/error" 2>&1; then
    printf '%s\n' HOST_PREFLIGHT_SYMLINK_ACCEPTED >&2
    exit 1
fi
grep -Fx HOST_PREFLIGHT_DIRECTORY_INVALID:data/backend "$TEST_ROOT/error"
[ ! -e "$TEST_ROOT/outside/env" ]

printf '%s\n' HOST_PREFLIGHT_TEST_OK
