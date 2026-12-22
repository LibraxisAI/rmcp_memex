#!/usr/bin/env bash
# Every sync must go back to the directory loaded on this mount.
set -euo pipefail
action=$1
mount=$2
disk=$3
ram=${4:?missing RAM database path}
origin=$mount/.memex-origin

fail() {
    echo "RAM disk: $*. Keep any existing volume mounted and back it up separately." >&2
    exit 1
}

identity() {
    # Detect both redirected symlinks and directories replaced in place.
    (
        cd -P "$1" || exit 1
        pwd -P
        if [[ $OSTYPE == darwin* ]]; then
            stat -f '%d:%i' .
        else
            stat -c '%d:%i' .
        fi
    )
}

[[ "$disk" == /* && "$mount" == /* && -d "$mount" ]] || fail "expected local absolute paths and a mounted volume"
root=$(cd -P "$mount" && pwd -P)
[[ "$ram" == /* && ! -L "$ram" && "$ram" != */ && "${ram##*/}" != .memex-origin ]] || fail "invalid RAM database path"
parent=$(cd -P "$(dirname "$ram")" && pwd -P) || fail "missing RAM database parent"
[[ "$parent/" == "$root/"* && "${ram##*/}" != . && "${ram##*/}" != .. ]] || fail "RAM database outside volume"
case "$action" in
    preflight|load)
        [[ ! -e "$ram" && ! -e "$origin" && ! -L "$origin" ]] || fail "refusing to reload an existing copy"
        [[ "$action" == load ]] || exit 0
        mkdir -p "$disk"
        target=$(cd -P "$disk" && pwd -P)
        [[ "$target/" != "$root/"* && "$root/" != "$target/"* && "$target" != / ]] || fail "overlapping paths"
        source_id=$(identity "$disk")
        mkdir "$ram"
        rsync -a "$disk/" "$ram/"
        ram_id=$(identity "$ram")
        printf '%s\n' "$source_id" "$ram_id" > "$origin"
        ;;
    check|snapshot)
        [[ -d "$ram" && -d "$disk" && -f "$origin" ]] || fail "missing load record or database"
        expected=$(identity "$disk")
        ram_id=$(identity "$ram")
        [[ $(cat "$origin") == "$expected"$'\n'"$ram_id" ]] || fail "different snapshot source or destination"
        if [[ "$action" == snapshot ]]; then
            rsync -a --delete "$ram/" "$disk/"
        fi
        ;;
    *) exit 2 ;;
esac
