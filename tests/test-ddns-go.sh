#!/usr/bin/env bash
set -euo pipefail

export SS2022_LIB_ONLY=1
# shellcheck disable=SC1091
source "$(dirname "$0")/../ss2022.sh"

fail() { echo "DDNS_GO_TEST_FAIL: $*" >&2; exit 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "expected '$2', got '$1'"; }

# Platform/architecture guard: no implicit Alpine/OpenRC support.
PLATFORM_INIT=systemd
PLATFORM_OS=debian
ddns_go_platform_ok || fail "Debian/systemd rejected"
PLATFORM_OS=alpine
if ddns_go_platform_ok; then fail "Alpine incorrectly accepted"; fi
PLATFORM_OS=debian
PLATFORM_INIT=openrc
if ddns_go_platform_ok; then fail "OpenRC incorrectly accepted"; fi
PLATFORM_INIT=systemd

assert_eq "$(ddns_go_asset_name x86_64 6.18.0)" "ddns-go_6.18.0_linux_x86_64.tar.gz"
assert_eq "$(ddns_go_asset_name aarch64 6.18.0)" "ddns-go_6.18.0_linux_arm64.tar.gz"
if ddns_go_asset_name mips 6.18.0 >/dev/null 2>&1; then fail "unknown arch accepted"; fi

t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
DDNS_GO_MARKER="$t/owned"
DDNS_GO_BIN="$t/ddns-go"
DDNS_GO_SERVICE="ddns-go"

# The generic unit must point to our exact binary even when marker exists.
systemctl() {
    if [[ "$1" == cat ]]; then
        if [[ -f "$t/unit-foreign" ]]; then echo "ExecStart=/usr/bin/ddns-go"; return 0; fi
        [[ -f "$t/unit-ours" ]] || return 1
        echo "ExecStart=$DDNS_GO_BIN -l 127.0.0.1:9876"
        return 0
    fi
    return 1
}
if ddns_go_owned; then fail "no marker treated as owned"; fi
printf 'v1\n' > "$DDNS_GO_MARKER"
printf '#!/bin/sh\nexit 0\n' > "$DDNS_GO_BIN"
chmod +x "$DDNS_GO_BIN"
touch "$t/unit-foreign"
if ddns_go_owned; then fail "foreign unit treated as owned"; fi
if ddns_go_install </dev/null; then fail "foreign install was overwritten"; fi
if ddns_go_upgrade; then fail "foreign unit upgrade was allowed"; fi
if ddns_go_remove </dev/null; then fail "foreign unit delete was allowed"; fi
rm "$t/unit-foreign"
touch "$t/unit-ours"
ddns_go_owned || fail "owned unit rejected"
rm "$DDNS_GO_MARKER"

# Official download failure must not touch binaries, configs, service or proxy.
curl() { return 22; }
if ddns_go_fetch_upstream >/dev/null 2>&1; then fail "failed upstream fetch passed"; fi
[[ -z "$DDNS_GO_WORKDIR" && -z "$DDNS_GO_CANDIDATE" ]] || fail "temp cleanup missing"
[[ -x "$DDNS_GO_BIN" ]] || fail "failed fetch mutated binary"
[[ ! -f "$DDNS_GO_MARKER" ]] || fail "failed fetch claimed ownership"

# Route remains inside the pre-existing IPv4/IPv6 submenu, with no new main menu.
src="$(dirname "$0")/../ss2022.sh"
grep -Fq '7) ddns_go_menu ;;' "$src"
grep -Fq '7. DDNS-go 动态域名管理' "$src"
grep -Fq '6) server_tool_set_ip_family_mode dual; pause ;;' "$src"
grep -Fq '127.0.0.1:9876' "$src"
grep -Fq 'DDNS_GO_BIN="/usr/local/lib/vps-bootstrap-ddns/ddns-go"' "$src"
# Full uninstall deletes /usr/local/lib/ss2022; DDNS's own path must survive.
grep -Fq 'rm -rf /etc/ss2022-xray /etc/ss2022-realm "$STATE_DIR" /usr/local/lib/ss2022 /var/log/ss2022' "$src"
echo "DDNS_GO_OFFLINE_REGRESSION_PASS"
