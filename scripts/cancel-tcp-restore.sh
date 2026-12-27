#!/usr/bin/env bash
env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C bash <<'CANCEL'
set -eu
u=vps-tcp-buffer-restore
fail(){ echo "BLOCKED=$1"; exit 1; }
(( EUID == 0 )) || fail ROOT
prop(){ systemctl show "$u.$1" -p "$2" --value; }
case "$(prop timer ActiveState)" in
    active|activating)
        [[ $(prop timer Transient) == yes ]] || fail NOT_TRANSIENT
        [[ $(prop timer Unit) == "$u.service" ]] || fail OTHER_UNIT
        systemctl stop "$u.timer" || fail STOP ;;
    inactive|failed) ;;
    *) fail TIMER_STATE ;;
esac
[[ $(prop timer ActiveState) == inactive ]] || fail TIMER_CHECK
[[ $(prop service ActiveState) == inactive ]] || fail SERVICE_CHECK
echo TIMER=OFF
for k in tcp_rmem tcp_wmem; do
    v=$(sysctl -n "net.ipv4.$k") || fail READ
    read -r _ _ n <<< "$v"
    [[ $n =~ ^[0-9]+$ ]] || fail FORMAT
    echo "$k MAX=$n"
done
CANCEL
