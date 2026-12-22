#!/bin/bash
set -euo pipefail

command -v jq >/dev/null || { echo "jq is required to test the context hook" >&2; exit 1; }

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
test_root=$(mktemp -d "${TMPDIR:-/tmp}/memex-hook-paths.XXXXXXXX")
trap 'rm -rf -- "$test_root"' EXIT

export HOME="$test_root/home"
export TMPDIR="$test_root/cache"
export MEMEX_TEST_LOG="$test_root/db-path.log"
unset MEMEX_DB_PATH MEMEX_AUGMENT MEMEX_NAMESPACE MEMEX_LIMIT

canonical="$HOME/.rmcp-servers/rmcp-memex/lancedb"
legacy="$HOME/.ai-memories/lancedb"
override="$test_root/override db"

mkdir -p "$HOME/.cargo/bin" "$TMPDIR" "$test_root/sample-project"
touch "$MEMEX_TEST_LOG"
cat > "$HOME/.cargo/bin/rmcp-memex" <<'STUB'
#!/bin/bash
set -eu
[[ "$1" == "search" && "$6" == "--limit" && "$7" == 3 ]] || exit 1
shift
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--db-path" ]]; then
        printf '%s\n' "$2" >> "$MEMEX_TEST_LOG"
        printf '%s\n' '[combined: 0.9, vec: 0.8, bm25: 1.0] hook-path fixture'
        exit 0
    fi
    shift
done
exit 1
STUB
chmod +x "$HOME/.cargo/bin/rmcp-memex"
cd "$test_root/sample-project"

check_hook() {
    local hook=$1
    local expected_path=$2
    local code=0 output
    : > "$MEMEX_TEST_LOG"

    output=$(printf '%s\n' '{"tool_input":{"pattern":"fixture"}}' |
        bash "$repo_root/ai-hooks/memex-$hook.sh" 2>&1) || code=$?

    if [[ -z "$expected_path" ]]; then
        if [[ "$code" -eq 0 && ! -s "$MEMEX_TEST_LOG" ]]; then
            return
        fi
    elif [[ "$code" -eq 2 && "$output" == *"hook-path fixture"* &&
        "$(cat "$MEMEX_TEST_LOG")" == "$expected_path" ]]; then
        return
    fi

    printf 'Hook %s: expected database %s, got %s with status %s\n' \
        "$hook" "${expected_path:-<no search>}" "$(cat "$MEMEX_TEST_LOG")" "$code" >&2
    printf '%s\n' "$output" >&2
    exit 1
}

check_hook context ""
check_hook startup ""

mkdir -p "$legacy"
check_hook context "$legacy"
check_hook startup "$legacy"

mkdir -p "$canonical"
check_hook context "$canonical"
check_hook startup "$canonical"
check_hook startup ""

mkdir -p "$override"
export MEMEX_DB_PATH="$override"
check_hook context "$override"
check_hook startup "$override"

export MEMEX_DB_PATH="$test_root/missing-db"
check_hook context ""
check_hook startup ""

printf '%s\n' 'Hook database path and startup cache checks passed.'
