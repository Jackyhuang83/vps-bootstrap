#!/usr/bin/env bash
set -euo pipefail
umask 077
# Linux amd64 Debian 13 fixture. Run from repository root. Only the child
# process receives a simulated filesystem. All routing and tc calls are stubs.
for cmd in bwrap timeout diff sed; do
    command -v "$cmd" >/dev/null || { echo "BLOCKED: missing $cmd"; exit 1; }
done
file="$PWD/tests/network-dev8-field-preflight.sh"
script="$PWD/ss2022.sh"
[[ -f "$file" && -f "$script" ]] || exit 1
dir=$(mktemp -d)
trap 'rm -rf -- "$dir"' EXIT
cat > "$dir/mock" <<'MOCK'
#!/bin/bash
n=${0##*/}
mode=$(</fixture)
printf '%s %s\n' "$n" "$*" >>/results/calls
case "$n $*" in
    'sysctl -n net.ipv4.tcp_congestion_control') echo bbr ;;
    'sysctl -n net.core.default_qdisc') echo fq ;;
    'ip -4 route get 1.1.1.1'|'ip -6 route get 2606:4700:4700::1111')
        [[ "$mode" != no_routes ]] || exit 1
        [[ "$mode $1" != 'v4 -6' && "$mode $1" != 'v6 -4' ]] || exit 1
        nic=userhidden0
        [[ "$mode $1" != 'dual_split -6' ]] || nic=userhidden1
        [[ "$mode" != tunnel ]] || nic=wgprivate
        [[ "$mode" != unsafe ]] || nic=../priv
        echo "$3 via 192.0.2.1 dev $nic src 192.0.2.7 uid 0"
        echo ' cache'
        ;;
    'ip -4 route show default'|'ip -6 route show default')
        echo 'default via 192.0.2.1 dev userhidden0' ;;
    'ip -o -4 addr show dev '*)
        echo '1: userhidden0 inet 192.0.2.7/27 brd 192.0.2.255 scope global userhidden0' ;;
    'ip -o -6 addr show dev '*)
        echo '1: userhidden1 inet6 2001:db8::abcd/64 scope global' ;;
    'tc qdisc show dev '*)
        case "$mode" in
            unknown) echo 'qdisc noqueue 0: root refcnt 2' ;;
            fq) echo 'qdisc fq 0: root refcnt 2' ;;
            mq) echo 'qdisc mq 0: root' ;;
            clsact) printf 'qdisc fq_codel 0: root\nqdisc clsact ffff: parent ffff:fff1\n' ;;
            broken_qdisc) exit 1 ;;
            miss_root) echo 'qdisc fq_codel 0: parent 1:1' ;;
            *) echo 'qdisc fq_codel 0: root refcnt 2 limit 10240p ecn' ;;
        esac ;;
    'tc class show dev '*)
        [[ "$mode" != broken_class ]] || exit 1
        if [[ "$mode" == class ]]; then echo 'class htb 1:1 root rate 10Mbit'; fi ;;
    'tc filter show dev '*)
        [[ "$mode" != broken_filter ]] || exit 1
        if [[ "$mode" == filter ]]; then echo 'filter parent 1: protocol ip'; fi ;;
    'systemctl is-active '*)
        case "$2" in
            ssh.service|sing-box.service) echo active ;;
            snell-v5.service) echo failed; exit 3 ;;
            NetworkManager.service) echo "secret-host-alias"; exit 4 ;;
            *) echo inactive; exit 3 ;;
        esac ;;
    *) echo forbidden >> /results/calls; exit 95 ;;
esac
MOCK
chmod 700 "$dir/mock"
# Verify equivalence against the three reviewed Dev8 functions, ignoring comments.
for func in network_tuning_get_iface network_tuning_probe_iface_guard network_tuning_qdisc_audit; do
    diff -u <(sed -n "/^$func() {/,/^}/p" "$script"|sed '/^[[:space:]]*#/d') <(sed -n "/^$func() {/,/^}/p" "$file")
done
for nic in userhidden0 userhidden1 wgprivate; do
    mkdir -p "$dir/sys/class/net/$nic/statistics" "$dir/sys/class/net/$nic/device"
    printf '1000\n' > "$dir/sys/class/net/$nic/statistics/tx_bytes"
    ln -sfn ../../../drivers/virtio_net "$dir/sys/class/net/$nic/device/driver"
done
printf 'ID=debian\nVERSION_ID="13"\nOTHER="secret-host-alias"\n' >"$dir/os-release"
mkdir -p "$dir/bin" "$dir/no-tc"
for n in ip tc sysctl systemctl iperf3 ping jq flock setsid nohup systemd-run; do
    cp "$dir/mock" "$dir/bin/$n"
    [[ $n == tc || $n == ping || $n == iperf3 ]] || cp "$dir/mock" "$dir/no-tc/$n"
done
# Expose only the read-only tools used by the collector, with no real
# network utility in the test root even when a mock is deliberately absent.
mkdir -p "$dir/readers"
for cmd in env bash awk uname timeout readlink; do
    cp -L "/usr/bin/$cmd" "$dir/readers/$cmd"
done
for m in dual dual_split v4 v6 no_routes unsafe tunnel fq mq clsact class filter unknown broken_class broken_filter broken_qdisc miss_root missing_tc no_sysfs openrc; do
    d="$dir/$m"
    mkdir -p "$d"
    echo "$m" >"$dir/mode"
    : > "$d/calls"
    bin="$dir/bin"; init=/run/systemd/system; sys="$dir/sys"
    [[ $m != missing_tc ]] || bin="$dir/no-tc"
    [[ $m != openrc ]] || init=/run/openrc
    [[ $m != no_sysfs ]] || { sys="$dir/nosys"; mkdir -p "$sys"; }
    rc=0
    timeout 8 bwrap --unshare-user --unshare-pid --cap-drop ALL --ro-bind "$dir/readers" /usr/bin --ro-bind /usr/lib /usr/lib --ro-bind /usr/lib64 /usr/lib64 --ro-bind "$bin" /usr/sbin --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64 --symlink usr/sbin /sbin --dev /dev --proc /proc --ro-bind "$sys" /sys --ro-bind "$dir/os-release" /etc/os-release --tmpfs /tmp --dir "$init" --bind "$d" /results --ro-bind "$dir/mode" /fixture --ro-bind "$file" /check.sh /usr/bin/bash /check.sh > "$d/result" 2>"$d/err" || rc=$?
    result=$(cat "$d/result")
    trap 'echo "FAILED: $m rc=$rc"; exit 1' ERR
    [[ "$result" == DEV8_BEGIN*DEV8_END && "$result" == *'LOAD=NOT_RUN HTB=NOT_RUN'* && ! -s $d/err ]]
    if grep -Eq 'secret-host|192\.0|2001:db8|userhidden|wgprivate|priv|uid 0|1\.1\.1\.1|2606:|eth0|\bvia\b' "$d/result" || grep -Eq 'forbidden|^(iperf3|ping) ' "$d/calls"; then echo "unsafe $m"; exit 1; fi
    if [[ $m != openrc ]]; then [[ $result == *'ssh=active'*'sing-box=active'*'snell-v5=failed'*'NetworkManager=unknown'* ]]; fi
    case "$m" in
       no_routes|unsafe|broken_*|missing_tc|miss_root) [[ $rc == 1 && $result == *'COLLECT=BLOCKED'* ]] ;;
       *) [[ $rc == 0 && $result == *'COLLECT=OK'* ]] ;;
    esac
    case "$m" in
       dual) [[ "$result" == *'MISSING=none'*'IPv4=A DRIVER=virtio_net PREFIX=27 DEFAULTS=1 GUARD=ok ROOT_QDISC=fq_codel AUDIT=inspect_only'*'IPv6=A DRIVER=virtio_net PREFIX=64'* ]] ;;
       dual_split) [[ "$result" == *'IPv4=A'*'IPv6=B'* ]] ;;
       v4) [[ "$result" == *'IPv4=A'*'IPv6=NO_ROUTE_OR_QUERY_FAILED'* ]] ;;
       v6) [[ "$result" == *'IPv4=NO_ROUTE_OR_QUERY_FAILED'*'IPv6=A'* ]] ;;
       no_routes|unsafe) [[ "$result" == *'IPv4=NO_ROUTE_OR_QUERY_FAILED'*'IPv6=NO_ROUTE_OR_QUERY_FAILED'* ]] ;;
       fq) [[ "$result" == *'ROOT_QDISC=fq AUDIT=inspect_only'* ]] ;;
       mq) [[ "$result" == *'ROOT_QDISC=mq AUDIT=blocked|mq_clsact_ingress'* ]] ;;
       clsact) [[ "$result" == *'AUDIT=blocked|mq_clsact_ingress'* ]] ;;
       tunnel|no_sysfs) [[ "$result" == *'GUARD=blocked'* ]] ;;
       class|filter) [[ "$result" == *'AUDIT=blocked|external_classes_or_filters'* ]] ;;
       unknown) [[ "$result" == *'AUDIT=blocked|unknown_root_qdisc'* ]] ;;
       broken_*) [[ "$result" == *"AUDIT=blocked|${m#broken_}_unavailable"* ]] ;;
       missing_tc) [[ "$result" == *'MISSING=tc,iperf3,ping'*'AUDIT=blocked|tc_unavailable'* ]] ;;
       miss_root) [[ "$result" == *'ROOT_QDISC=unknown'* ]] ;;
       openrc) [[ "$result" == *'INIT=openrc'* && "$result" != *'ssh='* ]] ;;
    esac
    echo "PASS $m"
    trap - ERR
done
