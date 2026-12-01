#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../.." && pwd)
CHECK_ONLY=0
BACKEND_UID=10000

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

usage() {
    printf '%s\n' 'usage: host-preflight.sh [--check] [--project-root PATH]' >&2
    exit 2
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --project-root)
            [ "$#" -ge 2 ] || usage
            PROJECT_ROOT=$2
            shift 2
            ;;
        *) usage ;;
    esac
done

PROJECT_ROOT=$(CDPATH= cd -P "$PROJECT_ROOT" && pwd) || fail HOST_PREFLIGHT_PROJECT_ROOT_INVALID
ROOT_ENV=$PROJECT_ROOT/.env

# 与 Compose 使用相同的后端 GID，允许保留旧部署数据文件的组权限。
BACKEND_GID=${MALLBASE_BACKEND_GID:-}
if [ -z "$BACKEND_GID" ] && [ -f "$ROOT_ENV" ]; then
    BACKEND_GID=$(awk '
        /^[[:space:]]*MALLBASE_BACKEND_GID[[:space:]]*=/ {
            sub(/^[^=]*=[[:space:]]*/, "")
            sub(/[[:space:]]+#.*/, "")
            sub(/[[:space:]]*$/, "")
            if ($0 ~ /^"[0-9]+"$/ || $0 ~ /^\047[0-9]+\047$/) {
                $0 = substr($0, 2, length($0) - 2)
            }
            value = $0
        }
        END { print value }
    ' "$ROOT_ENV")
fi
BACKEND_GID=${BACKEND_GID:-10000}
case "$BACKEND_GID" in
    *[!0-9]*) fail HOST_PREFLIGHT_BACKEND_GID_INVALID ;;
esac
[ "$BACKEND_GID" -gt 0 ] 2>/dev/null || fail HOST_PREFLIGHT_BACKEND_GID_INVALID

# 仅处理挂载目录本身。已有证书、配置、上传文件与旧版备份保留原样。
prepare_directory() {
    directory=$PROJECT_ROOT/$1
    requested_mode=$2
    [ ! -L "$directory" ] || fail "HOST_PREFLIGHT_DIRECTORY_INVALID:$1"
    if [ "$CHECK_ONLY" -eq 0 ]; then
        mkdir -p "$directory"
        chown "$BACKEND_UID:$BACKEND_GID" "$directory"
        chmod "$requested_mode" "$directory"
    fi
    [ -d "$directory" ] || fail "HOST_PREFLIGHT_DIRECTORY_INVALID:$1"
    [ "$(stat -c '%u:%g' "$directory")" = "$BACKEND_UID:$BACKEND_GID" ] \
        || fail "HOST_PREFLIGHT_OWNER_INVALID:$1"
    [ "$(stat -c '%a' "$directory")" = "$requested_mode" ] \
        || fail "HOST_PREFLIGHT_MODE_INVALID:$1"
}

prepare_directory data 750
prepare_directory data/backend 750
prepare_directory data/backend/env 2770
prepare_directory data/backend/cert 2770
prepare_directory data/backend/demo 2770
prepare_directory data/backend/public-storage 2770

printf '%s\n' HOST_PREFLIGHT_OK
