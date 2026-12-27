#!/usr/bin/env bash
env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C bash -s <<'DEV8_CHECK'
set -uf -o pipefail
exec 2>/dev/null
echo DEV8_BEGIN
trap 'rc=$?; ((rc==0)) || echo COLLECT=BLOCKED; echo DEV8_END' EXIT
network_tuning_get_iface() {
    local family="$1" target="$2" route line prev="" field
    command -v ip >/dev/null 2>&1 || return 1
    route=$(ip "-${family}" route get "$target" 2>/dev/null) || return 1
    line=${route%%$'\n'*}
    for field in $line; do
        if [[ "$prev" == dev ]]; then printf '%s\n' "$field"; return 0; fi
        prev="$field"
    done
    return 1
}
network_tuning_probe_iface_guard() {
    local iface="$1" route="$2"
    [[ "$iface" =~ ^[a-zA-Z0-9_.:-]+$ ]] || return 1
    case "$iface" in
        lo|wg*|tun*|tap*|tailscale*|zt*|docker*|br-*|veth*|virbr*|ifb*)
            return 1 ;;
    esac
    case " $route " in
        *" blackhole "*|*" unreachable "*|*" prohibit "*) return 1 ;;
    esac
    [[ -r "$NET_TUNE_PROBE_SYSFS/$iface/statistics/tx_bytes" ]]
}
network_tuning_qdisc_audit() {
    local iface="$1" qdisc classes filters root
    command -v tc >/dev/null 2>&1 || {
        echo "blocked|tc_unavailable"; return 1;
    }
    [[ "$iface" =~ ^[a-zA-Z0-9_.:-]+$ ]] || {
        echo "blocked|invalid_interface"; return 1;
    }
    qdisc=$(tc qdisc show dev "$iface" 2>/dev/null) || {
        echo "blocked|qdisc_unavailable"; return 1;
    }
    classes=$(tc class show dev "$iface" 2>/dev/null) || {
        echo "blocked|class_unavailable"; return 1;
    }
    filters=$(tc filter show dev "$iface" 2>/dev/null) || {
        echo "blocked|filter_unavailable"; return 1;
    }
    if [[ -n "$classes" || -n "$filters" ]]; then
        echo "blocked|external_classes_or_filters"; return 1
    fi
    if [[ "$qdisc" == *" mq "* || "$qdisc" == *" clsact "* ||
          "$qdisc" == *" ingress "* ]]; then
        echo "blocked|mq_clsact_ingress"; return 1
    fi
    root=$(awk '$1=="qdisc" && $0 ~ / root / {print $2; exit}' <<< "$qdisc")
    case "$root" in
        fq|fq_codel|pfifo_fast) echo "inspect_only|known_root_but_restore_unverified" ;;
        *) echo "blocked|unknown_root_qdisc"; return 1 ;;
    esac
}
NET_TUNE_PROBE_SYSFS=/sys/class/net
missing=
for t in awk ip tc sysctl jq iperf3 ping flock timeout setsid nohup systemctl systemd-run; do
    command -v "$t" >/dev/null || missing+="${missing:+,}$t"
done
echo "MISSING=${missing:-none}"
command -v awk >/dev/null || exit 1
os=$(awk -F= '{gsub(/"/,"",$2)} $1=="ID" && $2~/^(debian|ubuntu|alpine|rocky|almalinux|centos|fedora|arch)$/ {id=$2} $1=="VERSION_ID" && $2~/^[0-9.]+$/ {v=$2} END{print id?id v:"other"}' /etc/os-release)
kernel=$(uname -r | awk -F- '$1~/^[0-9.]+$/{print $1}')
init=other
[[ -d /run/systemd/system ]] && init=systemd
[[ -d /run/openrc ]] && init=openrc
cap=unknown
bits=$(awk '/^CapEff:/{print $2}' /proc/self/status)
[[ $bits =~ ^[a-fA-F0-9]+$ ]] && cap=$(( (16#$bits >> 12) & 1 ))
echo "OS=${os:-unknown} KERNEL=${kernel:-unknown} INIT=$init ROOT=$((EUID==0)) NET_ADMIN=$cap"
for k in net.ipv4.tcp_congestion_control net.core.default_qdisc; do
    v=$(sysctl -n "$k")
    [[ $v =~ ^[a-z0-9_]{1,24}$ ]] || v=unknown
    echo "${k##*.}=$v"
done
if [[ $init == systemd ]]; then
    for u in ssh sshd sing-box ss2022-xray snell-v5 ss2022-realm NetworkManager; do
        s=$(timeout 3 systemctl is-active "$u.service")
        case "$s" in active|inactive|failed|activating|deactivating|reloading) ;; *) s=unknown ;; esac
        printf '%s=%s ' "$u" "$s"
    done
    echo
fi
first='' seen=0 errors=0
for f in 4 6; do
    dst=1.1.1.1
    [[ $f == 6 ]] && dst=2606:4700:4700::1111
    nic=$(network_tuning_get_iface "$f" "$dst")
    [[ $nic =~ ^[a-zA-Z0-9_.:-]+$ && $nic != . && $nic != .. ]] || { echo "IPv$f=NO_ROUTE_OR_QUERY_FAILED"; continue; }
    [[ -n $first ]] || first=$nic
    tag=A
    [[ $first == "$nic" ]] || tag=B
    driver=$(readlink "/sys/class/net/$nic/device/driver")
    driver=${driver##*/}
    case "$driver" in virtio_net|xen_netfront|ena|hv_netvsc|vmxnet3|e1000|e1000e|igb|ixgbe|gve|mlx5_core) ;; *) driver=other ;; esac
    prefix=$(ip -o "-$f" addr show dev "$nic" scope global | awk -F/ '!p&&NF>1{split($2,a," ");if(a[1]~/^[0-9]+$/)p=a[1]} END{print p}')
    defaults=$(ip "-$f" route show default | awk '$1=="default"{n++} END{print n+0}') || defaults=unknown
    guard=blocked
    network_tuning_probe_iface_guard "$nic" "dev $nic" && guard=ok
    root=$(tc qdisc show dev "$nic" | awk '$1=="qdisc" && $4=="root"{print $2;exit}')
    [[ $root =~ ^[a-z0-9_]{1,24}$ ]] || { root=unknown; errors=1; }
    audit=$(network_tuning_qdisc_audit "$nic")
    case "$audit" in *unavailable*|'') errors=1 ;; esac
    echo "IPv$f=$tag DRIVER=$driver PREFIX=${prefix:-unknown} DEFAULTS=$defaults GUARD=$guard ROOT_QDISC=$root AUDIT=$audit"
    seen=1
done
echo "LOAD=NOT_RUN HTB=NOT_RUN"
((seen && !errors)) || exit 1
echo COLLECT=OK
DEV8_CHECK
