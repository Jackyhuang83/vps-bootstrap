#!/bin/bash
set -euo pipefail
# No real sysctls, service manager or host writes. Restrict the command set.
umask 077
src="$(cd "$(dirname "$0")/../scripts" && pwd)"
here=$(mktemp -d)
trap 'rm -rf -- "$here"' EXIT
cd "$here"
mkdir bin mock state state/run
for bin in env bash awk xargs cat rm echo stat flock mktemp mv; do cp -L /usr/bin/"$bin" ./bin/; done
cat > mock/stub <<'SH'
#!/bin/bash
mode=$(</state/mode)
case "${0##*/}" in
    sysctl)
        [[ $2 == net.ipv4.tcp_rmem* || $2 == net.ipv4.tcp_wmem* ]] || exit 88
        file=/state/${2%%=*}
        if [[ $1 == -n ]]; then cat "$file"; exit; fi
        [[ $1 == -qw && -f /run/vps-tcp-buffer-basic.saved ]] || exit 77
        [[ $mode != fail_second || $2 != net.ipv4.tcp_wmem=* ]] || exit 2
        echo "${2#*=}" >"$file" ;;
    systemctl)
        if [[ "$*" == "stop vps-tcp-buffer-restore.timer" ]]; then
            echo STOP >>/state/actions
            [[ $mode != stopfail ]] || exit 1
            rm -f /state/armed
            exit 0
        fi
        if [[ $1 != show || $3 != -p || $5 != --value ]]; then echo OTHER >>/state/actions; exit 99; fi
        case "$2 $4" in
            'vps-tcp-buffer-restore.timer ActiveState')
                if [[ $mode == no_bus ]]; then exit 1
                elif [[ -f /state/armed ]]; then echo active; else echo inactive; fi ;;
            'vps-tcp-buffer-restore.service ActiveState')
                if [[ $mode == firing ]]; then echo activating; else echo inactive; fi ;;
            'vps-tcp-buffer-restore.timer Transient')
                if [[ $mode == static ]]; then echo no; else echo yes; fi ;;
            'vps-tcp-buffer-restore.timer Unit')
                if [[ $mode == foreign ]]; then echo other.service; else echo vps-tcp-buffer-restore.service; fi ;;
            *) echo OTHER >>/state/actions; exit 99 ;;
        esac ;;
    *) echo BAD >>/state/actions; exit 99 ;;
esac
SH
chmod 700 mock/stub
for n in sysctl systemctl systemd-run; do cp mock/stub mock/"$n"; done
run_test(){
    local f=$1 expected=$2 status=$3 rc=0
    shift 3
    bwrap --unshare-user --uid 0 --gid 0 --unshare-pid --cap-drop ALL \
      --ro-bind "$here/bin" /usr/bin --symlink usr/bin /bin --ro-bind "$here/mock" /usr/sbin \
      --ro-bind /usr/lib /usr/lib --ro-bind /usr/lib64 /usr/lib64 --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
      --dev /dev --ro-bind "$here/state/meminfo" /proc/meminfo --bind "$here/state" /state \
      --bind "$here/state/run" /run --ro-bind "$src/$f.sh" /script.sh /bin/bash /script.sh "$@" >result 2>&1 || rc=$?
    if ! grep -Fxq "$expected" result || [[ $rc != "$status" ]]; then
        echo "FAIL $m $f rc=$rc"; cat result; exit 1
    fi
}
values(){ cat state/net.ipv4.tcp_?mem; }
for m in fail_second legacy no_bus badformat lowmem success higher conflict static foreign stopfail firing cancel expired; do
    rm -f state/armed state/run/vps-tcp-buffer-basic.saved
    : > state/actions
    echo "$m" >state/mode
    echo '4096 131072 6291456' > state/net.ipv4.tcp_rmem
    echo '4096 16384 4194304' > state/net.ipv4.tcp_wmem
    echo 'MemAvailable: 400000 kB' >state/meminfo
    expected_actions=
    case $m in
       lowmem) echo 'MemAvailable: 30000 kB' >state/meminfo ;;
       badformat) echo "bad" >state/net.ipv4.tcp_rmem ;;
       higher) echo '4096 131072 33554432' >state/net.ipv4.tcp_rmem ;;
       legacy|static|foreign|stopfail|cancel) echo 1 >state/armed ;;
    esac
    before=$(values)
    case "$m" in
      fail_second) run_test tcp-basic RESULT=ROLLED_BACK 2; [[ ! -e state/run/vps-tcp-buffer-basic.saved ]] ;;
      legacy) run_test tcp-basic BLOCKED=LEGACY_RESTORE 1 ;;
      no_bus) run_test tcp-basic BLOCKED=UNIT_CHECK 1; run_test cancel-tcp-restore BLOCKED=TIMER_STATE 1 ;;
      badformat) run_test tcp-basic BLOCKED=FORMAT 1 ;;
      lowmem) run_test tcp-basic BLOCKED=LOW_MEMORY 1 ;;
      success|higher|conflict)
        run_test tcp-basic RESULT=APPLIED_NO_TIMER 0
        [[ $(stat -c %a state/run/vps-tcp-buffer-basic.saved) == 600 ]]
        run_test tcp-basic RESULT=UNCHANGED 0
        if [[ $m == higher ]]; then grep -q 33554432 state/net.ipv4.tcp_rmem; fi
        if [[ $m == conflict ]]; then
            echo '4096 16384 8388608' >state/net.ipv4.tcp_wmem
            run_test tcp-basic RESULT=CHECK_REQUIRED 1 --restore
            grep -q 8388608 state/net.ipv4.tcp_wmem
            echo '4096 16384 16777216' >state/net.ipv4.tcp_wmem
        fi
        run_test tcp-basic RESULT=ROLLED_BACK 0 --restore
        run_test tcp-basic RESULT=NO_BACKUP 0 --restore ;;
      static) run_test cancel-tcp-restore BLOCKED=NOT_TRANSIENT 1 ;;
      foreign) run_test cancel-tcp-restore BLOCKED=OTHER_UNIT 1 ;;
      stopfail) expected_actions=STOP; run_test cancel-tcp-restore BLOCKED=STOP 1 ;;
      firing) run_test cancel-tcp-restore BLOCKED=SERVICE_CHECK 1 ;;
      cancel) expected_actions=STOP; run_test cancel-tcp-restore TIMER=OFF 0; run_test cancel-tcp-restore TIMER=OFF 0 ;;
      expired) run_test cancel-tcp-restore TIMER=OFF 0 ;;
    esac
    [[ $(values) == "$before" && $(cat state/actions) == "$expected_actions" ]]
    echo "PASS $m"
done
