#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d "${TMPDIR:-/tmp}/memex-service.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
export HOME="$root/test home" PATH="$root/bin:$PATH" CALLS="$root/calls"
agents="$HOME/Library/LaunchAgents"
mkdir -p "$agents" "$root/bin"
cat > "$root/bin/launchctl" <<'STUB'
#!/bin/bash
echo "$*" >> "$CALLS"
case "$1" in
    bootstrap) exit 1 ;;
    bootout) [[ $2 == */ai.libraxis.* && -z ${STUCK:-} ]] ;;
    print) [[ $2 == */ai.libraxis.* && -n ${STUCK:-} ]] ;;
    kickstart) exit 0 ;;
esac
STUB
printf '#!/bin/bash\nexit 1\n' > "$root/bin/lsof"
for cmd in sleep pkill; do
    printf '#!/bin/bash\nexit 0\n' > "$root/bin/$cmd"
done
chmod +x "$root/bin/"*
domain=gui/$(id -u)
old=ai.libraxis.rmcp-memex
new=com.vetcoders.rmcp-memex
touch "$agents/$old.plist"
make -s restart
grep -Fx "bootout $domain/$new" "$CALLS"
grep -Fx "bootout $domain/$old" "$CALLS"
grep -Fx "bootstrap $domain $agents/$old.plist" "$CALLS"
grep -Fx "kickstart $domain/$old" "$CALLS"
touch "$agents/$new.plist"
make -s start
grep -Fx "kickstart $domain/$new" "$CALLS"
if STUCK=1 make -s stop > "$root/output" 2>&1; then exit 1; fi
grep -F "Could not unload $old" "$root/output"
echo "Service upgrade checks passed"
