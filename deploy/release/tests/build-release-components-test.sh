#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
SOURCE_ROOT=$(CDPATH= cd -P "$SCRIPT_DIR/../../.." && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mallbase-components-test.XXXXXX")
trap 'rm -rf "$ROOT"' 0 HUP INT TERM

PROJECT_ROOT=$ROOT/project
BUILDER=$PROJECT_ROOT/deploy/release/build-release-components.sh
MOCK_BIN=$ROOT/mock-bin
OUTPUT=$ROOT/output
CALLS=$ROOT/calls
PLAN=$ROOT/plan.json
COMMIT=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
mkdir -p \
    "$MOCK_BIN" \
    "$OUTPUT" \
    "$PROJECT_ROOT/deploy/release" \
    "$PROJECT_ROOT/frontend/admin/apps/web-antd" \
    "$PROJECT_ROOT/frontend/uniapp" \
    "$PROJECT_ROOT/backend/public"
cp "$SOURCE_ROOT/deploy/release/build-release-components.sh" "$BUILDER"
chmod 0755 "$BUILDER"
printf '%s\n' '{"version":"1.1.0"}' > "$PROJECT_ROOT/.version"
: > "$CALLS"

cat > "$PLAN" <<JSON
{
  "schema_version": 1,
  "app_code": "mallbase",
  "target": {
    "ref": "HEAD",
    "version": "1.1.0",
    "commit": "$COMMIT"
  },
  "required_artifacts": ["admin", "client", "vendor", "agent", "patch"]
}
JSON

cat > "$MOCK_BIN/git" <<'SH'
#!/bin/sh
set -eu
case "$*" in
    *"rev-parse --verify HEAD"*) printf '%s\n' bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ;;
    *"status --porcelain --untracked-files=normal"*) ;;
    *"show -s --format=%ct"*) printf '%s\n' 1713830400 ;;
    *) exit 2 ;;
esac
SH

cat > "$MOCK_BIN/pnpm" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_COMPONENT_TEST_CALLS:?}"
printf 'pnpm' >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf ' <%s>' "$@" >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf '\n' >> "$MALLBASE_COMPONENT_TEST_CALLS"
case "$*" in
    *"run build:antd"*)
        mkdir -p "$MALLBASE_COMPONENT_TEST_PROJECT/frontend/admin/apps/web-antd/dist/assets"
        printf '%s\n' '<html>admin</html>' \
            > "$MALLBASE_COMPONENT_TEST_PROJECT/frontend/admin/apps/web-antd/dist/index.html"
        printf '%s\n' admin \
            > "$MALLBASE_COMPONENT_TEST_PROJECT/frontend/admin/apps/web-antd/dist/assets/app.js"
        ;;
esac
SH

cat > "$MOCK_BIN/npm" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_COMPONENT_TEST_CALLS:?}"
printf 'npm' >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf ' <%s>' "$@" >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf '\n' >> "$MALLBASE_COMPONENT_TEST_CALLS"
case "$*" in
    *"run build:h5"*)
        mkdir -p "$MALLBASE_COMPONENT_TEST_PROJECT/frontend/uniapp/dist/build/h5/assets"
        printf '%s\n' '<html>client</html>' \
            > "$MALLBASE_COMPONENT_TEST_PROJECT/frontend/uniapp/dist/build/h5/index.html"
        printf '%s\n' client \
            > "$MALLBASE_COMPONENT_TEST_PROJECT/frontend/uniapp/dist/build/h5/assets/app.js"
        ;;
esac
SH

cat > "$MOCK_BIN/composer" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_COMPONENT_TEST_CALLS:?}"
printf 'composer' >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf ' <%s>' "$@" >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf '\n' >> "$MALLBASE_COMPONENT_TEST_CALLS"
mkdir -p \
    "$MALLBASE_COMPONENT_TEST_PROJECT/backend/vendor" \
    "$MALLBASE_COMPONENT_TEST_PROJECT/backend/vendor/topthink/think-swoole/tests/stub/config"
printf '%s\n' '<?php return true;' \
    > "$MALLBASE_COMPONENT_TEST_PROJECT/backend/vendor/autoload.php"
printf '%s\n' 'APP_ENV=test' \
    > "$MALLBASE_COMPONENT_TEST_PROJECT/backend/vendor/topthink/think-swoole/tests/stub/.env"
printf '%s\n' 'APP_ENV=test' \
    > "$MALLBASE_COMPONENT_TEST_PROJECT/backend/vendor/topthink/think-swoole/tests/stub/config/.env.production"
SH

cat > "$MOCK_BIN/release-packager" <<'SH'
#!/bin/sh
set -eu
: "${MALLBASE_COMPONENT_TEST_CALLS:?}"
printf 'release-packager' >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf ' <%s>' "$@" >> "$MALLBASE_COMPONENT_TEST_CALLS"
printf '\n' >> "$MALLBASE_COMPONENT_TEST_CALLS"
case "$1" in
    frontend-receipt)
        root=$3
        case "$5" in
            admin) receipt=$root/backend/public/admin/.mallbase-build-receipt.json ;;
            h5) receipt=$root/backend/public/client/.mallbase-build-receipt.json ;;
            *) exit 2 ;;
        esac
        printf '%s\n' '{"fixture":"frontend"}' > "$receipt"
        ;;
    component-receipt)
        archive=
        previous=
        for argument in "$@"; do
            if [ "$previous" = "--archive" ]; then
                archive=$argument
            fi
            previous=$argument
        done
        [ -n "$archive" ] || exit 2
        printf '%s\n' '{"fixture":"component"}' > "$archive.receipt.json"
        ;;
    *) exit 2 ;;
esac
SH
chmod 0755 \
    "$MOCK_BIN/git" \
    "$MOCK_BIN/pnpm" \
    "$MOCK_BIN/npm" \
    "$MOCK_BIN/composer" \
    "$MOCK_BIN/release-packager"

run_builder() {
    PATH="$MOCK_BIN:$PATH" \
    MALLBASE_COMPONENT_TEST_CALLS="$CALLS" \
    MALLBASE_COMPONENT_TEST_PROJECT="$PROJECT_ROOT" \
    RELEASE_PACKAGER_BIN="$MOCK_BIN/release-packager" \
        "$BUILDER" --plan "$PLAN" --output-dir "$OUTPUT"
}

if RELEASE_PACKAGER_BIN= "$BUILDER" --plan "$PLAN" --output-dir "$OUTPUT" \
    >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_RELEASE_PACKAGER_REQUIRED >&2
    exit 1
fi

run_builder >/dev/null

for component in admin client vendor; do
    archive=$OUTPUT/mallbase-$component-v1.1.0.zip
    [ -f "$archive" ] && [ -s "$archive.receipt.json" ]
    python3 - "$archive" "$component" <<'PY'
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    names = archive.namelist()
root = sys.argv[2] + "/"
assert names[0] == root
assert all(name.startswith(root) for name in names)
PY
done

unzip -Z1 "$OUTPUT/mallbase-admin-v1.1.0.zip" \
    | grep -Fx admin/.mallbase-build-receipt.json >/dev/null
unzip -Z1 "$OUTPUT/mallbase-client-v1.1.0.zip" \
    | grep -Fx client/.mallbase-build-receipt.json >/dev/null
unzip -Z1 "$OUTPUT/mallbase-vendor-v1.1.0.zip" \
    | grep -Fx vendor/autoload.php >/dev/null
if unzip -Z1 "$OUTPUT/mallbase-vendor-v1.1.0.zip" \
    | grep -E '(^|/)\.env($|[./])' >/dev/null; then
    printf '%s\n' VENDOR_ARCHIVE_CONTAINS_ENVIRONMENT_DATA >&2
    exit 1
fi

grep -F 'pnpm <-' "$CALLS" >/dev/null
grep -F 'npm <--prefix>' "$CALLS" >/dev/null
grep -F 'composer <--working-dir>' "$CALLS" >/dev/null
[ "$(grep -c '^release-packager <component-receipt>' "$CALLS")" -eq 3 ]
! grep -F docker "$CALLS" >/dev/null

NO_COMPONENTS=$ROOT/no-components.json
sed 's/\["admin", "client", "vendor", "agent", "patch"\]/["patch"]/' \
    "$PLAN" > "$NO_COMPONENTS"
: > "$CALLS"
PATH="$MOCK_BIN:$PATH" \
MALLBASE_COMPONENT_TEST_CALLS="$CALLS" \
MALLBASE_COMPONENT_TEST_PROJECT="$PROJECT_ROOT" \
RELEASE_PACKAGER_BIN="$MOCK_BIN/release-packager" \
    "$BUILDER" --plan "$NO_COMPONENTS" --output-dir "$ROOT/no-components-output" \
    | grep -Fx RELEASE_COMPONENTS_NOT_REQUIRED >/dev/null
[ ! -s "$CALLS" ]

INVALID_PLAN=$ROOT/invalid-plan.json
sed 's/\["admin", "client", "vendor", "agent", "patch"\]/["client"]/' \
    "$PLAN" > "$INVALID_PLAN"
if PATH="$MOCK_BIN:$PATH" \
    MALLBASE_COMPONENT_TEST_CALLS="$CALLS" \
    MALLBASE_COMPONENT_TEST_PROJECT="$PROJECT_ROOT" \
    RELEASE_PACKAGER_BIN="$MOCK_BIN/release-packager" \
    "$BUILDER" --plan "$INVALID_PLAN" --output-dir "$ROOT/invalid-plan-output" \
    >/dev/null 2>&1; then
    printf '%s\n' EXPECTED_PATCH_REQUIRED >&2
    exit 1
fi

BASELINE_OUTPUT=$ROOT/baseline-output
: > "$CALLS"
PATH="$MOCK_BIN:$PATH" \
MALLBASE_COMPONENT_TEST_CALLS="$CALLS" \
MALLBASE_COMPONENT_TEST_PROJECT="$PROJECT_ROOT" \
RELEASE_PACKAGER_BIN="$MOCK_BIN/release-packager" \
    "$BUILDER" \
        --baseline-version 1.1.0 \
        --source-ref HEAD \
        --output-dir "$BASELINE_OUTPUT" >/dev/null
for component in admin client vendor; do
    [ -s "$BASELINE_OUTPUT/mallbase-$component-v1.1.0.zip" ]
done

printf '%s\n' BUILD_RELEASE_COMPONENTS_TEST_OK
