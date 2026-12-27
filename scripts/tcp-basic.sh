#!/usr/bin/env bash
env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C bash <<'TCP_TRIAL'
set -euo pipefail
u=vps-tcp-buffer-restore
stop(){ echo "BLOCKED=$1"; exit 1; }
(( EUID == 0 )) || stop ROOT
for c in sysctl xargs awk cat systemctl systemd-run; do command -v "$c" >/dev/null || stop "$c"; done
if systemctl is-active --quiet "$u.timer"; then echo TRIAL=ALREADY_RUNNING; exit 0; fi
get(){ sysctl -n "$1" | xargs; }
args=()
for k in net.ipv4.tcp_rmem net.ipv4.tcp_wmem; do
    v=$(get "$k") || stop READ
    [[ $v =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || stop FORMAT
    read -r a b m <<< "$v"
    (( a <= b && b <= m )) || stop RANGE
    echo "$k MAX=$m"
    (( m >= 16777216 )) || args+=("$k" "$v" "$a $b 16777216")
done
(( ${#args[@]} )) || { echo RESULT=UNCHANGED; exit 0; }
awk '/^MemAvailable:/{ok=($2>=131072)} END{exit !ok}' /proc/meminfo || stop LOW_MEMORY
undo=$(cat <<'RESTORE'
set -o pipefail
rc=0
while (( $# )); do
    cur=$(sysctl -n "$1" | xargs) || cur=error
    if [[ "$cur" == "$3" ]]; then
        sysctl -qw "$1=$2" && [[ $(sysctl -n "$1" | xargs) == "$2" ]] || rc=1
    elif [[ "$cur" != "$2" ]]; then rc=1
    fi
    shift 3
done
exit "$rc"
RESTORE
)
restore=(/bin/bash -c "$undo" restore "${args[@]}")
systemd-run --quiet --unit="$u" --on-active=30min --timer-property=AccuracySec=1s \
    --timer-property=RemainAfterElapse=no --service-type=oneshot "${restore[@]}" || stop TIMER
systemctl is-active --quiet "$u.timer" || stop TIMER
rollback(){
    if "${restore[@]}"; then
        systemctl stop "$u.timer" || true
        echo RESULT=ROLLED_BACK
    else
        echo RESULT=CHECK_REQUIRED
    fi
}
trap rollback EXIT
trap 'exit 1' HUP INT TERM
set -- "${args[@]}"
while (( $# )); do
    [[ $(get "$1") == "$2" ]] || exit 1
    sysctl -qw "$1=$3"
    [[ $(get "$1") == "$3" ]] || exit 1
    echo "$1 MAX=16777216 VERIFIED"
    shift 3
done
systemctl is-active --quiet "$u.timer"
trap - EXIT HUP INT TERM
echo RESULT=APPLIED_30MIN
TCP_TRIAL
