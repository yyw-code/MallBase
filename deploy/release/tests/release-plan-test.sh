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

printf '%s\n' RELEASE_PLAN_TEST_OK
