#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
PROJECT_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../../.." && pwd)
RELEASE=$PROJECT_ROOT/deploy/release/release.sh
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-release-plan-test.XXXXXX")
trap 'rm -rf "$ROOT"' 0 HUP INT TERM

MOCK_PACKAGER=$ROOT/release-packager
CALLS=$ROOT/calls
OUTPUT=$ROOT/plan.json

cat > "$MOCK_PACKAGER" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_RELEASE_PLAN_TEST_CALLS:?}"
printf '%s\n' "$@" > "$MALLBASE_RELEASE_PLAN_TEST_CALLS"
printf '%s\n' '{"schema_version":1,"required_artifacts":[]}'
SH
chmod 0755 "$MOCK_PACKAGER"

if RELEASE_PACKAGER_BIN= "$RELEASE" plan --from v1.0.0 >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_RELEASE_PACKAGER_REQUIRED >&2
    exit 1
fi

if RELEASE_PACKAGER_BIN=relative/release-packager \
    "$RELEASE" plan --from v1.0.0 >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_ABSOLUTE_RELEASE_PACKAGER >&2
    exit 1
fi

MALLBASE_RELEASE_PLAN_TEST_CALLS=$CALLS \
RELEASE_PACKAGER_BIN=$MOCK_PACKAGER \
    "$RELEASE" plan --from v1.0.0 --to HEAD --output "$OUTPUT"

[ -s "$OUTPUT" ]
python3 - "$CALLS" "$PROJECT_ROOT" <<'PY'
import sys
from pathlib import Path

calls = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
project_root = sys.argv[2]
assert calls == [
    "plan",
    "--repo",
    project_root,
    "--from",
    "v1.0.0",
    "--to",
    "HEAD",
    "--format",
    "json",
]
PY

MALLBASE_RELEASE_PLAN_TEST_CALLS=$CALLS \
RELEASE_PACKAGER_BIN=$MOCK_PACKAGER \
    "$RELEASE" plan --from v1.0.0 >/dev/null
python3 - "$CALLS" <<'PY'
import sys
from pathlib import Path

calls = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
assert calls[-4:] == ["--to", "HEAD", "--format", "json"]
assert "--output" not in calls
PY

MALLBASE_RELEASE_PLAN_TEST_CALLS=$CALLS \
RELEASE_PACKAGER_BIN=$MOCK_PACKAGER \
    "$RELEASE" plan \
        --from v1.0.0 \
        --migration-id 202607240001 \
        --migrations "$ROOT/migrations" >/dev/null
python3 - "$CALLS" "$ROOT/migrations" <<'PY'
import sys
from pathlib import Path

calls = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
assert calls[-4:] == [
    "--migration-id",
    "202607240001",
    "--migrations",
    sys.argv[2],
]
PY

if MALLBASE_RELEASE_PLAN_TEST_CALLS=$CALLS \
    RELEASE_PACKAGER_BIN=$MOCK_PACKAGER \
    "$RELEASE" plan --from v1.0.0 --migration-id 202607240001 \
    >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_MIGRATION_PAIR_FAILURE >&2
    exit 1
fi

if MALLBASE_RELEASE_PLAN_TEST_CALLS=$CALLS \
    RELEASE_PACKAGER_BIN=$MOCK_PACKAGER \
    "$RELEASE" plan --from v1.0.0 --migrations "$ROOT/migrations" \
    >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_MIGRATION_PAIR_FAILURE >&2
    exit 1
fi

if MALLBASE_RELEASE_PLAN_TEST_CALLS=$CALLS \
    RELEASE_PACKAGER_BIN=$MOCK_PACKAGER \
    "$RELEASE" plan --to HEAD >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FROM_REF_REQUIRED >&2
    exit 1
fi

FIRST_PROJECT=$ROOT/first-project
FIRST_PLATFORM=$ROOT/platform
FIRST_BIN=$ROOT/bin
FIRST_OUTPUT="$ROOT/output with spaces"
FIRST_CALLS=$ROOT/first-calls
mkdir -p \
    "$FIRST_PROJECT/deploy/release" \
    "$FIRST_PLATFORM/cmd/release-packager" \
    "$FIRST_BIN"
FIRST_PLATFORM_CANONICAL=$(CDPATH= cd -P "$FIRST_PLATFORM" && pwd)
cp "$RELEASE" "$FIRST_PROJECT/deploy/release/release.sh"
cat > "$FIRST_PROJECT/.version" <<'JSON'
{"version":"1.0.0"}
JSON
cat > "$FIRST_PLATFORM/go.mod" <<'EOF'
module platform
EOF

cat > "$FIRST_BIN/git" <<'SH'
#!/bin/sh
set -eu
[ "$1" = "-C" ] || exit 2
repository=$2
shift 2
case "$1" in
    rev-parse)
        case "$2" in
            --show-toplevel)
                printf '%s\n' "$repository"
                ;;
            --verify)
                printf '%s\n' 1111111111111111111111111111111111111111
                ;;
            *) exit 2 ;;
        esac
        ;;
    status)
        case "${MALLBASE_FIRST_RELEASE_TEST_DIRTY_REPO:-}" in
            "$repository") printf '%s\n' ' M dirty-file' ;;
        esac
        ;;
    *) exit 2 ;;
esac
SH
chmod 0755 "$FIRST_BIN/git"

cat > "$FIRST_BIN/go" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_FIRST_RELEASE_TEST_CALLS:?}"
printf '%s\n' go >> "$MALLBASE_FIRST_RELEASE_TEST_CALLS"
[ "$1" = build ] || exit 2
shift
output=
while [ "$#" -gt 0 ]; do
    case "$1" in
        -trimpath)
            shift
            ;;
        -mod=readonly)
            shift
            ;;
        -o)
            output=$2
            shift 2
            ;;
        ./cmd/release-packager)
            shift
            ;;
        *) exit 2 ;;
    esac
done
[ -n "$output" ] || exit 2
cat > "$output" <<'PACKAGER'
#!/bin/sh
exit 0
PACKAGER
chmod 0755 "$output"
SH
chmod 0755 "$FIRST_BIN/go"

cat > "$FIRST_PROJECT/deploy/release/build-release-components.sh" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_FIRST_RELEASE_TEST_CALLS:?}"
: "${RELEASE_PACKAGER_BIN:?}"
printf '%s\n' components >> "$MALLBASE_FIRST_RELEASE_TEST_CALLS"
printf '%s\n' "$@" > "$MALLBASE_FIRST_RELEASE_TEST_CALLS.components"
[ "${MALLBASE_FIRST_RELEASE_TEST_COMPONENTS_FAIL:-0}" = 0 ] || exit 9
version=
output=
while [ "$#" -gt 0 ]; do
    case "$1" in
        --baseline-version)
            version=$2
            shift 2
            ;;
        --source-ref)
            shift 2
            ;;
        --output-dir)
            output=$2
            shift 2
            ;;
        *) exit 2 ;;
    esac
done
mkdir -p "$output"
for artifact in admin client vendor; do
    archive=$output/mallbase-$artifact-v$version.zip
    printf '%s\n' "$artifact" > "$archive"
    printf '%s\n' '{}' > "$archive.receipt.json"
done
SH
chmod 0755 "$FIRST_PROJECT/deploy/release/build-release-components.sh"

cat > "$FIRST_PROJECT/deploy/release/build-full-release.sh" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_FIRST_RELEASE_TEST_CALLS:?}"
: "${RELEASE_PACKAGER_BIN:?}"
printf '%s\n' full >> "$MALLBASE_FIRST_RELEASE_TEST_CALLS"
full_count=$(grep -c '^full$' "$MALLBASE_FIRST_RELEASE_TEST_CALLS")
printf '%s\n' "$@" > "$MALLBASE_FIRST_RELEASE_TEST_CALLS.full.$full_count"
[ "${MALLBASE_FIRST_RELEASE_TEST_FULL_FAIL:-0}" = 0 ] || exit 10
version=
output=
base=
while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            version=$2
            shift 2
            ;;
        --source-ref|--admin-package|--client-package|--vendor-package)
            shift 2
            ;;
        --base-package)
            base=$2
            shift 2
            ;;
        --output-dir)
            output=$2
            shift 2
            ;;
        *) exit 2 ;;
    esac
done
archive=$output/mallbase-full-v$version.zip
mkdir -p "$output"
if [ -n "$base" ]; then
    cp "$base" "$archive"
else
    printf '%s\n' full > "$archive"
fi
python3 - "$archive" <<'PY'
import hashlib
import sys
from pathlib import Path

path = Path(sys.argv[1])
digest = hashlib.sha256(path.read_bytes()).hexdigest()
Path(f"{path}.sha256").write_text(f"{digest}  {path.name}\n", encoding="utf-8")
PY
if [ "${MALLBASE_FIRST_RELEASE_TEST_BAD_CHECKSUM:-0}" = 1 ]; then
    printf '%064d  %s\n' 0 "$(basename "$archive")" > "$archive.sha256"
fi
if [ -n "${MALLBASE_FIRST_RELEASE_TEST_RACING_TARGET:-}" ]; then
    mkdir -p "$MALLBASE_FIRST_RELEASE_TEST_RACING_TARGET"
fi
SH
chmod 0755 "$FIRST_PROJECT/deploy/release/build-full-release.sh"

: > "$FIRST_CALLS"
FIRST_RESULT=$(MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$FIRST_OUTPUT")
printf '%s\n' "$FIRST_RESULT" | grep -q '^RELEASE_FIRST_RELEASE_OK$'
printf '%s\n' "$FIRST_RESULT" | grep -q '^MALLBASE_SOURCE_COMMIT=1111111111111111111111111111111111111111$'
printf '%s\n' "$FIRST_RESULT" | grep -q '^PLATFORM_SOURCE_COMMIT=1111111111111111111111111111111111111111$'
[ -f "$FIRST_OUTPUT/mallbase-full-v1.0.0.zip" ]
[ -f "$FIRST_OUTPUT/mallbase-full-v1.0.0.zip.sha256" ]
python3 - "$FIRST_CALLS" "$FIRST_OUTPUT" <<'PY'
import sys
from pathlib import Path

calls = Path(sys.argv[1])
output = sys.argv[2]
component_args = Path(f"{calls}.components").read_text(encoding="utf-8").splitlines()
full_args = Path(f"{calls}.full.1").read_text(encoding="utf-8").splitlines()
verify_args = Path(f"{calls}.full.2").read_text(encoding="utf-8").splitlines()
assert calls.read_text(encoding="utf-8").splitlines() == [
    "go",
    "components",
    "full",
    "full",
]
assert component_args[:6] == [
    "--baseline-version", "1.0.0",
    "--source-ref", "HEAD",
    "--output-dir", component_args[5],
]
stage = component_args[5]
assert Path(stage).parent.resolve() == Path(output).parent.resolve()
assert Path(stage).name.startswith(".mallbase-first-release.")
assert full_args == [
    "--version", "1.0.0",
    "--source-ref", "HEAD",
    "--output-dir", stage,
    "--admin-package", f"{stage}/mallbase-admin-v1.0.0.zip",
    "--client-package", f"{stage}/mallbase-client-v1.0.0.zip",
    "--vendor-package", f"{stage}/mallbase-vendor-v1.0.0.zip",
]
assert verify_args[:6] == [
    "--version", "1.0.0",
    "--source-ref", "HEAD",
    "--output-dir", verify_args[5],
]
assert Path(verify_args[5]).name == "verify"
assert verify_args[6:] == [
    "--base-package", f"{stage}/mallbase-full-v1.0.0.zip",
]
PY

: > "$FIRST_CALLS"
FIRST_EXPLICIT_OUTPUT="$ROOT/explicit-source"
MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --source-ref release-candidate \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$FIRST_EXPLICIT_OUTPUT" >/dev/null
python3 - "$FIRST_CALLS" <<'PY'
import sys
from pathlib import Path

calls = Path(sys.argv[1])
component_args = Path(f"{calls}.components").read_text(encoding="utf-8").splitlines()
full_args = Path(f"{calls}.full.1").read_text(encoding="utf-8").splitlines()
verify_args = Path(f"{calls}.full.2").read_text(encoding="utf-8").splitlines()
assert component_args[2:4] == ["--source-ref", "release-candidate"]
assert full_args[2:4] == ["--source-ref", "release-candidate"]
assert verify_args[2:4] == ["--source-ref", "release-candidate"]
PY

: > "$FIRST_CALLS"
if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$FIRST_OUTPUT" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_EXISTING_OUTPUT_FAILURE >&2
    exit 1
fi
[ ! -s "$FIRST_CALLS" ]

: > "$FIRST_CALLS"
FIRST_LOCKED_OUTPUT=$ROOT/locked-output
mkdir "$FIRST_LOCKED_OUTPUT.lock"
if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$FIRST_LOCKED_OUTPUT" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_LOCK_FAILURE >&2
    exit 1
fi
[ ! -s "$FIRST_CALLS" ]

: > "$FIRST_CALLS"
if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    MALLBASE_FIRST_RELEASE_TEST_COMPONENTS_FAIL=1 \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$ROOT/component-failure" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_COMPONENT_FAILURE >&2
    exit 1
fi
[ "$(cat "$FIRST_CALLS")" = "$(printf 'go\ncomponents')" ]
[ ! -e "$ROOT/component-failure" ]

: > "$FIRST_CALLS"
if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    MALLBASE_FIRST_RELEASE_TEST_FULL_FAIL=1 \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$ROOT/full-failure" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_FULL_FAILURE >&2
    exit 1
fi
[ "$(cat "$FIRST_CALLS")" = "$(printf 'go\ncomponents\nfull')" ]
[ ! -e "$ROOT/full-failure" ]

: > "$FIRST_CALLS"
FIRST_BAD_CHECKSUM_OUTPUT=$ROOT/bad-checksum
if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    MALLBASE_FIRST_RELEASE_TEST_BAD_CHECKSUM=1 \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$FIRST_BAD_CHECKSUM_OUTPUT" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_CHECKSUM_FAILURE >&2
    exit 1
fi
[ "$(cat "$FIRST_CALLS")" = "$(printf 'go\ncomponents\nfull')" ]
[ ! -e "$FIRST_BAD_CHECKSUM_OUTPUT" ]
[ ! -e "$FIRST_BAD_CHECKSUM_OUTPUT.lock" ]

: > "$FIRST_CALLS"
FIRST_RACING_OUTPUT=$ROOT/racing-output
if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    MALLBASE_FIRST_RELEASE_TEST_RACING_TARGET=$FIRST_RACING_OUTPUT \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$FIRST_RACING_OUTPUT" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_RACING_OUTPUT_FAILURE >&2
    exit 1
fi
[ "$(cat "$FIRST_CALLS")" = "$(printf 'go\ncomponents\nfull\nfull')" ]
[ -d "$FIRST_RACING_OUTPUT" ]
[ ! -e "$FIRST_RACING_OUTPUT/mallbase-full-v1.0.0.zip" ]
[ ! -e "$FIRST_RACING_OUTPUT.lock" ]

if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    MALLBASE_FIRST_RELEASE_TEST_DIRTY_REPO=$FIRST_PLATFORM_CANONICAL \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.0 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$ROOT/platform-dirty" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_PLATFORM_DIRTY_FAILURE >&2
    exit 1
fi

if MALLBASE_FIRST_RELEASE_TEST_CALLS=$FIRST_CALLS \
    PATH="$FIRST_BIN:$PATH" \
    "$FIRST_PROJECT/deploy/release/release.sh" first-release \
        --version 1.0.1 \
        --platform-repo "$FIRST_PLATFORM" \
        --output-dir "$ROOT/version-mismatch" >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_FIRST_RELEASE_VERSION_MISMATCH >&2
    exit 1
fi

printf '%s\n' RELEASE_PLAN_TEST_OK
