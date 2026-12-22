#!/bin/bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
test_root=$(mktemp -d "${TMPDIR:-/tmp}/memex-reindex-paths.XXXXXXXX")
trap 'rm -rf -- "$test_root"' EXIT

export HOME="$test_root/test home"
export PATH="$test_root/bin:$PATH"
export MEMEX_TEST_LOG="$test_root/cli-calls"
unset MEMEX_DB MEMEX_SOURCES MEMEX_BACKUP

canonical_sources="$HOME/.rmcp-servers/rmcp-memex/sources"
legacy_sources="$HOME/.ai-memories/sources"
canonical_db="$HOME/.rmcp-servers/rmcp-memex/lancedb"
legacy_db="$HOME/.ai-memories/lancedb"
backups="$HOME/.rmcp-servers/rmcp-memex/backups"
env_sources="$test_root/env sources"
arg_sources="$test_root/arg sources"
arg_db="$test_root/argument db"
missing="$test_root/missing sources"

mkdir -p "$test_root/bin" "$legacy_db" "$legacy_sources" "$env_sources" "$arg_sources" "$arg_db"
printf '%s\n' legacy > "$legacy_db/record"
printf '%s\n' explicit > "$arg_db/record"
touch "$legacy_sources/legacy.md" "$arg_sources/conversations-merged.jsonl"
cat > "$test_root/bin/rmcp-memex" <<'STUB'
#!/bin/bash
if [[ "$1" != "--db-path" || "$2" != "${MEMEX_TEST_DB:-}" ]]; then
    printf 'Unexpected database arguments: %s\n' "$*" >> "$MEMEX_TEST_LOG"
    exit 99
fi
shift 2
case "$1" in
    purge)
        [[ "$4" == "--force" ]] || exit 99
        printf '%s\n' "$1" >> "$MEMEX_TEST_LOG"
        exit 99
        ;;
    index)
        printf '%s\n' "$1" >> "$MEMEX_TEST_LOG"
        ;;
    search)
        [[ "$6" == "-l" && "$7" == "1" ]] || exit 99
        printf '%s\n' "$1" >> "$MEMEX_TEST_LOG"
        printf '%s\n' "$5"
        ;;
    *) exit 99 ;;
esac
STUB
chmod +x "$test_root/bin/rmcp-memex"

reindex() {
    bash "$repo_root/scripts/reindex-memories.sh" "$@"
}

expect_paths() {
    local expected_db=$1 expected_sources=$2 output
    shift 2
    output=$(reindex --dry-run "$@")
    if ! grep -Fxq "  LanceDB:    $expected_db" <<< "$output" ||
        ! grep -Fxq "  Sources:    $expected_sources" <<< "$output" ||
        ! grep -Fxq "$(printf '  rmcp-memex --db-path %q purge -n conversations --force' "$expected_db")" <<< "$output"; then
        printf 'Expected database %s and sources %s, got:\n%s\n' "$expected_db" "$expected_sources" "$output" >&2
        exit 1
    fi
}

expect_paths "$legacy_db" "$legacy_sources"
mkdir -p "$canonical_db" "$canonical_sources"
printf '%s\n' current > "$canonical_db/record"
expect_paths "$canonical_db" "$canonical_sources"
# shellcheck disable=SC2088 # The script must expand a literal tilde.
MEMEX_DB='~/.ai-memories/lancedb' MEMEX_SOURCES="$env_sources" expect_paths "$legacy_db" "$env_sources"
MEMEX_DB="$legacy_db" MEMEX_SOURCES="$env_sources" \
    expect_paths "$arg_db" "$arg_sources" --db "$arg_db" --sources "$arg_sources"
expect_paths "$canonical_db" "$missing" --sources "$missing"

if reindex --force --sources "$missing" > "$test_root/rejected" 2>&1; then
    echo "Reindexing unexpectedly accepted missing sources" >&2
    exit 1
fi
grep -Fq "No source directory found at $missing" "$test_root/rejected"
[[ ! -e "$MEMEX_TEST_LOG" && ! -e "$backups" && $(cat "$canonical_db/record") == current ]]

MEMEX_TEST_DB="$arg_db" reindex --force --db "$arg_db" --sources "$arg_sources" > "$test_root/reindexed" 2>&1
grep -q 'purge failed' "$test_root/reindexed"
[[ $(cat "$MEMEX_TEST_LOG") == $'purge\nindex\nsearch\nsearch' ]]
grep -Fxq 'explicit' "$backups"/lancedb.backup.*/record

printf '%s\n' 'Reindex path and missing-directory checks passed.'
