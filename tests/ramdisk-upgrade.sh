#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d "${TMPDIR:-/tmp}/memex-upgrade.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
export HOME="$root/test home"
legacy=$HOME/.ai-memories/lancedb
canonical=$HOME/.rmcp-servers/rmcp-memex/lancedb
mount="$root/RAM disk"
mkdir -p "$legacy" "$mount/lancedb" "$root/bin"
export PATH="$root/bin:$PATH"
export CALLS="$root/calls"
for cmd in hdiutil launchctl pkill sleep; do
    cat > "$root/bin/$cmd" <<'STUB'
#!/bin/bash
echo "$0 $*" >> "$CALLS"
exit 0
STUB
    chmod +x "$root/bin/$cmd"
done
run() { make -s LEGACY_MOUNT="$root/previous" RAMDISK_MOUNT="$mount" "$@"; }
reject() {
    if run "$@" >"$root/output" 2>&1; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
    grep -q 'RAM disk:' "$root/output"
}

# An unmarked pre-upgrade copy must never be bound to a new destination.
echo old > "$legacy/record"
echo modified > "$mount/lancedb/record"
mkdir -p "$canonical"
echo independent > "$canonical/only"
for target in snapshot ramdisk-down auto-snapshot ramdisk-load ramdisk-up start restart; do
    reject "$target"
done
[[ ! -e "$CALLS" && $(cat "$canonical/only") == independent ]]
[[ $(cat "$mount/lancedb/record") == modified ]]

# Reject paths outside the volume before stopping the service.
mount="$root/custom"
mkdir "$mount"
mkdir "$root/previous"
reject ramdisk-up
mv "$root/previous" "$root/detached"
ln -s "$root" "$mount/escape"
reject ramdisk-up DB_PATH_RAM="$mount/escape/foreign"
reject ramdisk-up DB_PATH_RAM="$root/foreign"
[[ ! -e "$CALLS" ]]
run ramdisk-load DB_PATH_RAM="$mount/user db"
echo session > "$mount/user db/record"
reject ramdisk-down
[[ ! -e "$CALLS" ]]
run ramdisk-down DB_PATH_RAM="$mount/user db"
[[ $(cat "$canonical/record") == session ]]

# A legacy-only load stays bound when a new default appears later.
mv "$canonical" "$root/other"
mount="$root/fresh"
mkdir "$mount"
run ramdisk-load
[[ $(cat "$mount/lancedb/record") == old ]]
echo updated-data > "$mount/lancedb/record"
mv "$root/other" "$canonical"
reject snapshot
reject ramdisk-down
[[ $(cat "$canonical/only") == independent && $(cat "$legacy/record") == old ]]
run snapshot DB_PATH_DISK="$legacy"
[[ $(cat "$legacy/record") == updated-data ]]
mv "$legacy" "$root/prior"
mkdir "$legacy"
reject snapshot DB_PATH_DISK="$legacy"

# A failed load must never make a partial copy eligible for sync.
mount="$root/partial"
mkdir "$mount"
printf '#!/bin/bash\nexit 1\n' > "$root/bin/rsync"
chmod +x "$root/bin/rsync"
if run ramdisk-load 2>/dev/null; then exit 1; fi
mv "$root/bin/rsync" "$root/failed-copy"
reject snapshot
[[ $(cat "$canonical/only") == independent ]]

mount="$root/current"
mkdir "$mount"
run ramdisk-load
[[ $(cat "$mount/lancedb/only") == independent ]]
echo new > "$mount/lancedb/extra"
run ramdisk-down
[[ $(cat "$canonical/extra") == new ]]
grep -q 'hdiutil detach' "$CALLS"
echo "RAM disk upgrade checks passed"
