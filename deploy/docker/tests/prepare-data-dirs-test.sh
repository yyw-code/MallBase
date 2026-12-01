#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../../.." && pwd)
PREPARE_SCRIPT=$PROJECT_ROOT/deploy/docker/prepare-data-dirs.sh
COMPOSE_FILE=$PROJECT_ROOT/docker-compose.dev.yml
PRODUCTION_COMPOSE=$PROJECT_ROOT/docker-compose.yml
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-prepare-data-dirs-test.XXXXXX")
TRACE_FILE=$TEST_ROOT/trace.log
FIXTURE=$TEST_ROOT/project
CURRENT_UID=$(id -u)
CURRENT_GID=$(id -g)
TEST_UID=$CURRENT_UID
TEST_GID=$CURRENT_GID
if [ "$CURRENT_UID" -eq 0 ]; then
    # Root 环境可真实覆盖“旧 root:root 目录 -> 开发容器 UID/GID”的迁移场景。
    TEST_UID=10001
    TEST_GID=10001
fi
trap 'chmod -R u+rwx "$TEST_ROOT" 2>/dev/null || true; rm -rf "$TEST_ROOT"' 0 HUP INT TERM

mode_of() {
    if stat -f '%Lp' "$1" >/dev/null 2>&1; then
        stat -f '%Lp' "$1"
        return
    fi
    stat -c '%a' "$1"
}

uid_of() {
    if stat -f '%u' "$1" >/dev/null 2>&1; then
        stat -f '%u' "$1"
        return
    fi
    stat -c '%u' "$1"
}

gid_of() {
    if stat -f '%g' "$1" >/dev/null 2>&1; then
        stat -f '%g' "$1"
        return
    fi
    stat -c '%g' "$1"
}

mkdir -p \
    "$FIXTURE/backend/runtime/install" \
    "$FIXTURE/backend/public/static/demo" \
    "$FIXTURE/upgrade/config" \
    "$FIXTURE/upgrade/run"
printf '%s\n' existing-state > "$FIXTURE/upgrade/config/instance.json"
chmod 0600 "$FIXTURE/upgrade/config/instance.json"
upgrade_owner_before=$(uid_of "$FIXTURE/upgrade/config")
upgrade_group_before=$(gid_of "$FIXTURE/upgrade/config")
printf '%s\n' tracked-readme > "$FIXTURE/backend/public/static/demo/README.md"
chmod 0644 "$FIXTURE/backend/public/static/demo/README.md"
printf '%s\n' existing-install-state > "$FIXTURE/backend/runtime/install/existing-state"
chmod 0600 "$FIXTURE/backend/runtime/install/existing-state"
install_state_uid_before=$(uid_of "$FIXTURE/backend/runtime/install/existing-state")
install_state_gid_before=$(gid_of "$FIXTURE/backend/runtime/install/existing-state")
printf '%s\n' existing-install-lock > "$FIXTURE/backend/runtime/install/install.lock"
printf '%s\n' existing-install-guard > "$FIXTURE/backend/runtime/install/.install.lock.guard"
chmod 0600 \
    "$FIXTURE/backend/runtime/install/install.lock" \
    "$FIXTURE/backend/runtime/install/.install.lock.guard"

WORKDIR=$FIXTURE \
DATA_UID=$TEST_UID \
DATA_GID=$TEST_GID \
MALLBASE_DEV_UID=$TEST_UID \
MALLBASE_DEV_GID=$TEST_GID \
    sh -x "$PREPARE_SCRIPT" >"$TRACE_FILE" 2>&1

expected_mode=2770
[ "$(uname -s)" = Darwin ] && expected_mode=770
for directory in \
    backend/runtime \
    backend/runtime/install \
    backend/.mallbase-env \
    backend/public/uploads \
    backend/public/static/demo \
    backend/vendor; do
    directory_path=$FIXTURE/$directory
    [ -d "$directory_path" ]
    [ ! -L "$directory_path" ]
    [ "$(uid_of "$directory_path")" = "$TEST_UID" ]
    [ "$(gid_of "$directory_path")" = "$TEST_GID" ]
    [ "$(mode_of "$directory_path")" = "$expected_mode" ]
    grep -F "chown ${TEST_UID}:${TEST_GID} ${directory_path}" "$TRACE_FILE" >/dev/null

    sentinel=$directory_path/.mallbase-existing-state
    printf '%s\n' "${directory}-state" > "$sentinel"
    chmod 0600 "$sentinel"
done

WORKDIR=$FIXTURE \
DATA_UID=$TEST_UID \
DATA_GID=$TEST_GID \
MALLBASE_DEV_UID=$TEST_UID \
MALLBASE_DEV_GID=$TEST_GID \
    sh -x "$PREPARE_SCRIPT" >>"$TRACE_FILE" 2>&1

for directory in \
    backend/runtime \
    backend/runtime/install \
    backend/.mallbase-env \
    backend/public/uploads \
    backend/public/static/demo \
    backend/vendor; do
    directory_path=$FIXTURE/$directory
    sentinel=$directory_path/.mallbase-existing-state
    [ -d "$directory_path" ]
    [ ! -L "$directory_path" ]
    [ "$(uid_of "$directory_path")" = "$TEST_UID" ]
    [ "$(gid_of "$directory_path")" = "$TEST_GID" ]
    [ "$(mode_of "$directory_path")" = "$expected_mode" ]
    grep -Fx "${directory}-state" "$sentinel" >/dev/null
    [ "$(mode_of "$sentinel")" = 600 ]
done

grep -Fx existing-install-state "$FIXTURE/backend/runtime/install/existing-state" >/dev/null
[ "$(mode_of "$FIXTURE/backend/runtime/install/existing-state")" = 600 ]
[ "$(uid_of "$FIXTURE/backend/runtime/install/existing-state")" = "$install_state_uid_before" ]
[ "$(gid_of "$FIXTURE/backend/runtime/install/existing-state")" = "$install_state_gid_before" ]
[ "$(uid_of "$FIXTURE/upgrade/config")" = "$upgrade_owner_before" ]
[ "$(gid_of "$FIXTURE/upgrade/config")" = "$upgrade_group_before" ]
[ ! -e "$FIXTURE/upgrade/run/requests" ]
[ ! -e "$FIXTURE/upgrade/jobs" ]

for directory in \
    backend/runtime \
    backend/runtime/install \
    backend/.mallbase-env \
    backend/public/uploads \
    backend/public/static/demo \
    backend/vendor; do
    label=$(printf '%s' "$directory" | tr '/' '-')
    symlink_fixture=$TEST_ROOT/symlink-$label
    mkdir -p "$symlink_fixture/$(dirname "$directory")" "$symlink_fixture/outside"
    ln -s "$symlink_fixture/outside" "$symlink_fixture/$directory"

    if WORKDIR=$symlink_fixture \
        DATA_UID=$TEST_UID \
        DATA_GID=$TEST_GID \
        MALLBASE_DEV_UID=$TEST_UID \
        MALLBASE_DEV_GID=$TEST_GID \
        sh "$PREPARE_SCRIPT" >/dev/null 2>&1; then
        printf '%s\n' "BACKEND_WRITABLE_SYMLINK_ACCEPTED:${directory}" >&2
        exit 1
    fi
done

for state_file in install.lock .install.lock.guard; do
    symlink_state_fixture=$TEST_ROOT/symlink-state-$state_file
    mkdir -p "$symlink_state_fixture/backend/runtime/install" "$symlink_state_fixture/outside"
    printf '%s\n' outside-state > "$symlink_state_fixture/outside/$state_file"
    ln -s "$symlink_state_fixture/outside/$state_file" \
        "$symlink_state_fixture/backend/runtime/install/$state_file"

    if WORKDIR=$symlink_state_fixture \
        DATA_UID=$TEST_UID \
        DATA_GID=$TEST_GID \
        MALLBASE_DEV_UID=$TEST_UID \
        MALLBASE_DEV_GID=$TEST_GID \
        sh "$PREPARE_SCRIPT" >/dev/null 2>&1; then
        printf '%s\n' "BACKEND_INSTALL_STATE_SYMLINK_ACCEPTED:${state_file}" >&2
        exit 1
    fi
    grep -Fx outside-state "$symlink_state_fixture/outside/$state_file" >/dev/null

    hardlink_state_fixture=$TEST_ROOT/hardlink-state-$state_file
    mkdir -p "$hardlink_state_fixture/backend/runtime/install" "$hardlink_state_fixture/outside"
    printf '%s\n' outside-state > "$hardlink_state_fixture/outside/$state_file"
    if ln "$hardlink_state_fixture/outside/$state_file" \
        "$hardlink_state_fixture/backend/runtime/install/$state_file" 2>/dev/null; then
        if WORKDIR=$hardlink_state_fixture \
            DATA_UID=$TEST_UID \
            DATA_GID=$TEST_GID \
            MALLBASE_DEV_UID=$TEST_UID \
            MALLBASE_DEV_GID=$TEST_GID \
            sh "$PREPARE_SCRIPT" >/dev/null 2>&1; then
            printf '%s\n' "BACKEND_INSTALL_STATE_HARDLINK_ACCEPTED:${state_file}" >&2
            exit 1
        fi
        grep -Fx outside-state "$hardlink_state_fixture/outside/$state_file" >/dev/null
    fi
done

if grep -E 'MALLBASE_AGENT|MALLBASE_UPGRADE|(^|[[:space:]/])upgrade/' "$COMPOSE_FILE" "$PRODUCTION_COMPOSE"; then
    printf '%s\n' UPGRADE_CONTAINER_CONFIGURATION_RETAINED >&2
    exit 1
fi

grep -F 'MALLBASE_DEV_UID: "${MALLBASE_DEV_UID:-10000}"' "$COMPOSE_FILE" >/dev/null
grep -F 'MALLBASE_DEV_GID: "${MALLBASE_DEV_GID:-10000}"' "$COMPOSE_FILE" >/dev/null
count=$(grep -F 'MALLBASE_BACKEND_ENV_PATH: /app/.mallbase-env/backend.env' "$COMPOSE_FILE" | wc -l | tr -d ' ')
[ "$count" -eq 2 ]

if WORKDIR=$FIXTURE MALLBASE_DEV_UID=invalid sh "$PREPARE_SCRIPT" >/dev/null 2>&1; then
    printf '%s\n' INVALID_UID_ACCEPTED >&2
    exit 1
fi

printf '%s\n' PREPARE_DATA_DIRS_TEST_OK
