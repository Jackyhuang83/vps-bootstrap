#!/usr/bin/env bash
# Apply to the running kernel, or explicitly undo this boot's application.
env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C bash -s -- "$@" <<'TCP_BASIC'
set -euo pipefail
umask 077
stop(){ echo "BLOCKED=$1"; exit 1; }
(( EUID == 0 )) || stop ROOT
[[ $# == 0 || ( $# == 1 && $1 == --restore ) ]] || stop ARGUMENT
for c in sysctl xargs awk systemctl flock stat mktemp mv rm; do
    command -v "$c" >/dev/null || stop "$c"
done
state=/run/vps-tcp-buffer-basic.saved
[[ ! -L $state && ! -L $state.lock ]] || stop UNSAFE_PATH
exec 9>>"$state.lock"
flock -n 9 || stop BUSY
# Never claim success while a previous version can still restore the values.
for unit in timer service; do
    status=$(systemctl show "vps-tcp-buffer-restore.$unit" -p ActiveState --value) || stop UNIT_CHECK
    [[ $status == inactive ]] || stop LEGACY_RESTORE
done
get(){ sysctl -n "$1" | xargs; }
valid(){
    local a b m
    [[ $1 =~ ^[0-9]{1,10}\ [0-9]{1,10}\ [0-9]{1,10}$ ]] || return 1
    read -r a b m <<< "$1"
    (( 10#$a <= 10#$b && 10#$b <= 10#$m ))
}
keys=() old=()
restore(){
    local i k v current rc=0
    for i in "${!keys[@]}"; do
        k=${keys[i]}
        v=${old[i]}
        current=$(get "$k") || { rc=1; continue; }
        [[ $current != "$v" ]] || continue
        if [[ $current != "${v% *} 16777216" ]]; then
            rc=1
            continue
        fi
        if ! sysctl -qw "$k=$v" || [[ $(get "$k") != "$v" ]]; then rc=1; fi
    done
    if (( rc == 0 )) && rm -f -- "$state"; then
        echo RESULT=ROLLED_BACK
    else
        echo RESULT=CHECK_REQUIRED
        return 1
    fi
}
if [[ ${1:-} == --restore ]]; then
    [[ -e $state ]] || { echo RESULT=NO_BACKUP; exit 0; }
    [[ -f $state && $(stat -c %u:%a "$state") == 0:600 ]] || stop BACKUP
    while read -r key v; do
        [[ $key == net.ipv4.tcp_rmem || $key == net.ipv4.tcp_wmem ]] || stop BACKUP
        valid "$v" || stop BACKUP
        (( 10#${v##* } < 16777216 )) || stop BACKUP
        keys+=("$key")
        old+=("$v")
    done < "$state"
    (( ${#keys[@]} == 1 || ${#keys[@]} == 2 )) || stop BACKUP
    restore
    exit 0
fi
for k in net.ipv4.tcp_rmem net.ipv4.tcp_wmem; do
    v=$(get "$k") || stop READ
    valid "$v" || stop FORMAT
    echo "$k MAX=${v##* }"
    (( 10#${v##* } < 16777216 )) || continue
    keys+=("$k")
    old+=("$v")
done
(( ${#keys[@]} )) || { echo RESULT=UNCHANGED; exit 0; }
[[ ! -e $state ]] || stop EXISTING_BACKUP
awk '/^MemAvailable:/{ok=($2>=131072)} END{exit !ok}' /proc/meminfo || stop LOW_MEMORY
tmp=$(mktemp "$state.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
for i in "${!keys[@]}"; do printf '%s %s\n' "${keys[i]}" "${old[i]}"; done > "$tmp"
mv -T -- "$tmp" "$state"
trap restore EXIT
for i in "${!keys[@]}"; do
    k=${keys[i]}
    target="${old[i]% *} 16777216"
    [[ $(get "$k") == "${old[i]}" ]] || exit 1
    sysctl -qw "$k=$target"
    [[ $(get "$k") == "$target" ]] || exit 1
    echo "$k MAX=16777216 VERIFIED"
done
trap - EXIT HUP INT TERM
echo RESULT=APPLIED_NO_TIMER
TCP_BASIC
