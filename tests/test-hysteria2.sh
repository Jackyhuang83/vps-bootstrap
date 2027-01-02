#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export SS2022_LIB_ONLY=1
# shellcheck disable=SC1091
source ./ss2022.sh
# shellcheck disable=SC1091
source ./modules/hysteria2.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
HY2_BIN="$tmp/hysteria"
HY2_CONF_DIR="$tmp/hy2"
HY2_CONF="$HY2_CONF_DIR/config.json"
HY2_SERVICE="$tmp/hy2.service"
HY2_MANAGED_MARKER="$tmp/managed"
mkdir -p "$HY2_CONF_DIR"
PLATFORM_INIT=systemd
platform_is_alpine() { return 1; }
service_is_active() { return 1; }
service_restart() { return 1; }
touch "$HY2_BIN"
if hy2_ownership >/dev/null 2>&1; then
    echo "FAIL: overwrote externally owned HY2 binary"; exit 1
fi
rm -f "$HY2_BIN"
hy2_ownership
touch "$HY2_MANAGED_MARKER"
hy2_ownership

hy2_validate_domain 'hy2.example.com'
hy2_validate_domain 'a-b.example.com'
if hy2_validate_domain '127.0.0.1' || hy2_validate_domain 'example..com' ||
   hy2_validate_domain 'bad domain.com' || hy2_validate_domain '-foo.example.com'; then
    echo "FAIL: unsafe/invalid domain accepted"; exit 1
fi
[[ "$(hy2_listen ipv4 34443)" == '0.0.0.0:34443' ]]
[[ "$(hy2_listen ipv6 34443)" == '[::]:34443' ]]
[[ "$(hy2_listen dual 34443)" == ':34443' ]]
if hy2_listen dual 65536 >/dev/null 2>&1; then
    echo "FAIL: invalid port accepted"; exit 1
fi

hy2_candidate "$tmp/v4.json" ipv4 34443 hy2.example.com "0123456789abcdef0123456789abcdef"
jq -e '.listen=="0.0.0.0:34443" and .auth.type=="password" and
  .acme.type=="http" and .masquerade.type=="proxy" and
  (.tls|not) and (.obfs|not)' "$tmp/v4.json" >/dev/null
hy2_candidate "$tmp/v6.json" ipv6 34443 hy2.example.com "0123456789abcdef0123456789abcdef"
jq -e '.listen=="[::]:34443"' "$tmp/v6.json" >/dev/null
hy2_candidate "$tmp/dual.json" dual 34443 hy2.example.com "0123456789abcdef0123456789abcdef"
jq -e '.listen==":34443"' "$tmp/dual.json" >/dev/null

for fn in deploy_hy2 update_hy2 delete_hy2 view_hy2_config hy2_apply; do
    declare -F "$fn" >/dev/null || { echo "FAIL: missing function $fn"; exit 1; }
done
if grep -Eq '(^|[[:space:]])(select_network_mode|setup_keepalive|disable_keepalive_for_ipv4)([[:space:]]|$)' modules/hysteria2.sh; then
    echo "FAIL: HY2 module changes global network or keepalive"; exit 1
fi
if grep -Eq 'skip-cert-verify=true|insecure[[:space:]]*:[[:space:]]*true' modules/hysteria2.sh; then
    echo "FAIL: unsafe TLS verification"; exit 1
fi
echo "PASS: HY2 ownership, IPv4/IPv6/dual JSON configs, independent service"

# No VM, production files or real credentials are used in these tests.
HY2_GROUP=$(id -gn)
STATE_DIR="$tmp/state"
STATE_FILE="$STATE_DIR/state.json"
hy2_prompt_tls <<<""
[[ -z "$HY2_DOMAIN" ]]
hy2_prompt_tls <<<'2
hy2.example.com'
[[ "$HY2_DOMAIN" == hy2.example.com ]]
hy2_prompt_host "" <<<'192.0.2.10'
hy2_prompt_public_port 34443 <<<'50001'
[[ "$HY2_HOST" == 192.0.2.10 && "$HY2_PUBLIC_PORT" == 50001 ]]
for bad in '' '192.0.2.1:1234' '10.0.0.999' 'bad@host' 'a.example/?x' '::::'; do
    if hy2_valid_host "$bad"; then exit 1; fi
done
ss() { echo 'UNCONN 0 0 0.0.0.0:55000 0.0.0.0:*'; }
if hy2_port_free 55000 >/dev/null; then exit 1; fi
hy2_port_free 55001
# CI uses a local OpenSSL test fixture. Set HY2_TEST_CORE to exercise the
# verified official binary and the actual QUIC client/server on loopback.
if [[ -n "${HY2_TEST_CORE:-}" ]]; then
    HY2_BIN="$HY2_TEST_CORE"
    [[ "$(sha256sum "$HY2_BIN" | cut -d' ' -f1)" == "$HY2_SHA256_AMD64" ]]
else
    cat >"$HY2_BIN" <<'TEST_CERT'
#!/bin/bash
set -eu
[[ "$1" == cert && "$2" == --host && "$4" == --cert && "$6" == --key && "$8" == --valid-for ]]
[[ "$9" =~ ^[0-9]+s$ ]]
days=$(( ${9%s} / 86400 ))
((days >= 3651 && days <= 3653))
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
    -subj /CN=localhost -days "$days" -keyout "$7" -out "$5" >/dev/null 2>&1
TEST_CERT
    chmod 700 "$HY2_BIN"
fi
[[ "$(hy2_valid_seconds 2027-01-02)" == "$((3653*86400))" ]]
[[ "$(hy2_valid_seconds 2028-02-29)" == "$((3652*86400))" ]]
hy2_new_tls 127.0.0.1
expected=$(hy2_valid_seconds "$(date -u +%F)")
end=$(openssl x509 -in "$HY2_CONF_DIR/pinned/server.crt" -enddate -noout)
actual=$(( $(date -ud "${end#*=}" +%s) - $(date -u +%s) ))
(( actual >= expected-120 && actual <= expected+120 ))
pin=$(hy2_pin)
[[ $pin =~ ^[a-f0-9]{64}$ ]]
[[ "$(stat -c %a "$HY2_CONF_DIR/pinned/server.key")" == 640 ]]
[[ "$(stat -c %a "$HY2_CONF_DIR/pinned")" == 750 ]]
if hy2_new_tls 127.0.0.1; then exit 1; fi
[[ "$(hy2_pin)" == "$pin" ]]
password=$(openssl rand -hex 24)
hy2_candidate "$tmp/local.json" ipv4 34443 "" "$password"
jq -e '.tls.cert and .tls.key and (has("acme")|not) and (has("masquerade")|not)' "$tmp/local.json" >/dev/null
[[ -z "$(hy2_config_domain "$tmp/local.json")" ]]
[[ "$(hy2_config_domain "$tmp/v4.json")" == hy2.example.com ]]
hy2_save_endpoint 192.0.2.10 ipv4 test-node 50001
[[ "$(get_mode_state_field hy2 public_port)" == 50001 ]]
details=$(hy2_details 192.0.2.10 50001 "" "$password" test-node)
[[ "$details" == *"hysteria2, 192.0.2.10, 50001,"*"server-cert-fingerprint-sha256=$pin"* ]]
[[ "$details" == *"@192.0.2.10:50001?insecure=1&pinSHA256=$pin#test-node"* ]]
[[ "$details" != *skip-cert-verify* && "$details" != *sni=* ]]
details=$(hy2_details 2001:db8::1 50001 "" "$password" test-node)
[[ "$details" == *"@[2001:db8::1]:50001?"* ]]
if [[ -n "${HY2_TEST_CORE:-}" ]]; then
    hy2_details 127.0.0.1 34443 "" "$password" test-node | grep '^hysteria2://' >"$tmp/import"
    python3 tests/hy2-loopback.py "$HY2_BIN" "$tmp"
fi
(
    # Mock only privileged operations and systemd for an isolated transaction.
    chown() { :; }
    service_enable() { :; }
    service_restart() { [[ -f "$tmp/failed" ]] || { touch "$tmp/failed"; return 1; }; }
    cp "$tmp/v4.json" "$HY2_CONF"
    cp "$tmp/local.json" "$tmp/candidate"
    if hy2_apply "$tmp/candidate" >"$tmp/status"; then exit 1; fi
    grep -q 'HY2_ROLLBACK=RESTORED' "$tmp/status"
    cmp "$tmp/v4.json" "$HY2_CONF"
    service_is_active() { return 0; }
    sleep() { :; }
    pause() { :; }
    cp "$tmp/local.json" "$tmp/candidate"
    hy2_apply "$tmp/candidate"
    update_hy2 <<< $'2\n34555\n\n4\ny\n5\n192.0.2.11\n50111\n0' >/dev/null
    [[ "$(hy2_current_port)" == 34555 && "$(hy2_pin)" == "$pin" ]]
    [[ "$(jq -r .auth.password "$HY2_CONF")" != "$password" ]]
    [[ "$(get_mode_state_field hy2 public_port)" == 50111 ]]
    [[ "$(get_mode_state_field hy2 host)" == 192.0.2.11 ]]
    cp "$tmp/v4.json" "$HY2_CONF"
    update_hy2 <<< $'4\ny\n0' >/dev/null
    [[ "$(hy2_config_domain "$HY2_CONF")" == hy2.example.com ]]
)
(
    # Start with a one-year dev3 pair. No external network or systemd calls.
    chown() { :; }
    service_enable() { :; }
    service_restart() { :; }
    service_is_active() { :; }
    sleep() { :; }
    pause() { :; }
    hy2_offer_export() { :; }
    cp "$tmp/local.json" "$HY2_CONF"
    jq '.extraTestField="preserve"' "$HY2_CONF" >"$tmp/before"
    cp "$tmp/before" "$HY2_CONF"
    cp "$STATE_FILE" "$tmp/state-before"
    original="$HY2_CONF_DIR/pinned"
    alt="$HY2_CONF_DIR/pinned-alt"
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -subj /CN=localhost -days 365 -keyout "$original/server.key" -out "$original/server.crt" 2>/dev/null
    old=$(hy2_pin)
    hy2_switch_tls renew <<<n >"$tmp/decision"
    grep -q 'CANCELLED' "$tmp/decision"
    [[ ! -e "$alt" && "$(hy2_pin)" == "$old" ]]
    if HY2_BIN=/bin/false hy2_switch_tls renew <<<y >/dev/null; then exit 1; fi
    [[ ! -e "$alt" && "$(hy2_pin)" == "$old" ]]
    ln -s "$original" "$alt"
    if hy2_switch_tls renew <<<y >/dev/null; then exit 1; fi
    unlink "$alt"
    cmp "$tmp/before" "$HY2_CONF"
    service_restart() { [[ -e "$tmp/tried" ]] || { touch "$tmp/tried"; return 1; }; }
    if hy2_switch_tls renew <<<y >"$tmp/failure"; then exit 1; fi
    grep -q 'HY2_ROLLBACK=RESTORED' "$tmp/failure"
    cmp "$tmp/before" "$HY2_CONF"
    [[ "$(hy2_pin)" == "$old" ]]
    update_hy2 <<< $'8\ny\n0' >"$tmp/switched"
    grep -q 'HY2_TLS=SWITCHED' "$tmp/switched"
    [[ "$(hy2_tls_dir)" == "$alt" && "$(hy2_pin "$original")" == "$old" ]]
    fresh=$(hy2_pin)
    [[ "$old" != "$fresh" ]]
    cmp <(jq -S 'del(.tls.cert,.tls.key)' "$tmp/before") <(jq -S 'del(.tls.cert,.tls.key)' "$HY2_CONF")
    cmp "$STATE_FILE" "$tmp/state-before"
    details=$(hy2_details 192.0.2.10 50001 "" "$password" test-node)
    [[ "$details" == *"server-cert-fingerprint-sha256=$fresh"* && "$details" != *"$old"* ]]
    if [[ -n "${HY2_TEST_CORE:-}" ]]; then
        cp "$HY2_CONF" "$tmp/local.json"
        hy2_details 127.0.0.1 34443 "" "$password" test-node | grep '^hysteria2://' >"$tmp/import"
        printf '%s' "$old" >"$tmp/old-pin"
        python3 tests/hy2-loopback.py "$HY2_BIN" "$tmp"
    fi
    hy2_switch_tls renew </dev/null >"$tmp/idempotent"
    grep -q ALREADY_LONG_VALIDITY "$tmp/idempotent"
    [[ "$(hy2_pin)" == "$fresh" ]]
    hy2_candidate "$tmp/changed" ipv4 41001 "" "$password"
    [[ "$(hy2_tls_dir "$tmp/changed")" == "$alt" ]]
    update_hy2 <<< $'9\ny\n0' >"$tmp/reverted"
    [[ "$(hy2_pin)" == "$old" && "$(hy2_tls_dir)" == "$original" ]]
    jq -e '.extraTestField=="preserve"' "$HY2_CONF" >/dev/null
    cp "$tmp/v4.json" "$HY2_CONF"
    if hy2_switch_tls renew <<<y >/dev/null; then exit 1; fi
    cmp "$tmp/v4.json" "$HY2_CONF"
    rm "$HY2_CONF"
)
echo 'PASS: calendar duration, confirm/cancel, reissue, pin continuity, preserved settings, ACME isolation and rollback'
mv "$HY2_CONF_DIR/pinned/server.key" "$tmp/saved"
if hy2_details 192.0.2.10 50001 "" "$password" test-node >"$tmp/invalid"; then exit 1; fi
if grep -q 'hysteria2://' "$tmp/invalid"; then exit 1; fi
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$HY2_CONF_DIR/pinned/server.key"
if hy2_pin >/dev/null; then exit 1; fi
hy2_remove_tls
[[ ! -e "$HY2_CONF_DIR/pinned" && ! -e "$HY2_CONF_DIR/pinned-alt" ]]
mkdir "$HY2_CONF_DIR/pinned"
touch "$HY2_CONF_DIR/pinned/server.key"
hy2_remove_tls
[[ -f "$HY2_CONF_DIR/pinned/server.key" ]]
echo 'PASS: HY2 TLS selection, pin, exports, NAT remap, update, rollback, key ownership'
