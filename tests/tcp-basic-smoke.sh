#!/bin/bash
set -eu
# No live kernel writes. Bubblewrap supplies mock executables and a private state directory.
umask 077
file="$(cd "$(dirname "$0")/.." && pwd)/scripts/tcp-basic.sh"
[[ -f "$file" ]] || exit 1
here=$(mktemp -d)
trap 'rm -rf -- "$here"' EXIT
cd "$here"
mkdir bin mock state
for bin in env bash awk xargs cat rm echo; do cp -L /usr/bin/"$bin" ./bin/; done
cat > mock/stub <<'SH'
#!/bin/bash
mode=$(</state/mode)
case "${0##*/}" in
    sysctl)
        [[ $2 == net.ipv4.tcp_rmem* || $2 == net.ipv4.tcp_wmem* ]] || exit 88
        file=/state/${2%%=*}
        if [[ $1 == -n ]]; then cat "$file"; exit; fi
        [[ $1 == -qw && -f /state/armed ]] || exit 77
        [[ $mode != fail_second || $2 != net.ipv4.tcp_wmem=* ]] || exit 2
        echo "${2#*=}" >"$file"
        ;;
    systemctl)
        if [[ $1 == is-active ]]; then [[ -e /state/armed && $mode != inactive ]]; else rm -f /state/armed; fi ;;
    systemd-run)
        [[ $mode != timer_fail ]] || exit 1
        [[ $* == *'--on-active=30min'* ]] || exit 2
        echo 1 >/state/armed ;;
esac
SH
chmod 700 mock/stub
for n in sysctl systemctl systemd-run; do cp mock/stub mock/"$n"; done
for m in fail_second timer_fail inactive badformat lowmem rerun success; do
    rm -f state/armed
    echo "$m" >state/mode
    echo '4096 131072 6291456' > state/net.ipv4.tcp_rmem
    echo '4096 16384 4194304' > state/net.ipv4.tcp_wmem
    echo 'MemAvailable: 400000 kB' >state/meminfo
    [[ $m != lowmem ]] || echo 'MemAvailable: 30000 kB' >state/meminfo
    [[ $m != badformat ]] || echo "bad" >state/net.ipv4.tcp_rmem
    [[ $m != rerun ]] || echo 1 >state/armed
    before=$(cat state/net.ipv4.tcp_?mem)
    rc=0
    bwrap --unshare-user --uid 0 --gid 0 --unshare-pid --cap-drop ALL \
      --ro-bind "$here/bin" /usr/bin --symlink usr/bin /bin --ro-bind "$here/mock" /usr/sbin \
      --ro-bind /usr/lib /usr/lib --ro-bind /usr/lib64 /usr/lib64 --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
      --dev /dev --ro-bind "$here/state/meminfo" /proc/meminfo --bind "$here/state" /state \
      --ro-bind "$file" /run.sh /bin/bash /run.sh > result 2>&1 || rc=$?
    echo "$m: $(tail -1 result) rc=$rc"
    if [[ $m != success ]]; then [[ "$(cat state/net.ipv4.tcp_?mem)" == "$before" ]]; fi
    case "$m" in
      fail_second) grep -q RESULT=ROLLED_BACK result; [[ ! -e state/armed && $rc != 0 ]] ;;
      timer_fail|inactive) grep -q BLOCKED=TIMER result; [[ $rc != 0 ]] ;;
      badformat) grep -q BLOCKED=FORMAT result; [[ $rc != 0 ]] ;;
      lowmem) grep -q BLOCKED=LOW_MEMORY result; [[ $rc != 0 ]] ;;
      rerun) grep -q TRIAL=ALREADY_RUNNING result; [[ $rc == 0 ]] ;;
      success) grep -q RESULT=APPLIED_30MIN result; [[ $rc == 0 && -e state/armed ]] ;;
    esac
done
