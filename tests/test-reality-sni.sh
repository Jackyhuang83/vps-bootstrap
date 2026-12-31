#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export SS2022_LIB_ONLY=1
# shellcheck disable=SC1091
source ./ss2022.sh

report=$'New, TLSv1.3, Cipher is TLS_AES_128_GCM_SHA256\nServer Temp Key: X25519, 253 bits\nALPN protocol: h2\nVerify return code: 0 (ok)'
reality_sni_tls_ok "$report" || { echo 'FAIL: valid full OpenSSL handshake rejected'; exit 1; }
if reality_sni_tls_ok "${report/ALPN protocol: h2/No ALPN negotiated}"; then
    echo 'FAIL: missing HTTP/2 accepted'; exit 1
fi
if reality_sni_tls_ok "${report/TLSv1.3/TLSv1.2}"; then
    echo 'FAIL: TLS 1.2 accepted'; exit 1
fi
if reality_sni_tls_ok "${report/Server Temp Key: X25519/Server Temp Key: P-256}"; then
    echo 'FAIL: unsuitable curve accepted'; exit 1
fi
if reality_sni_tls_ok "${report/Verify return code: 0 (ok)/Verify return code: 62 (hostname mismatch)}"; then
    echo 'FAIL: invalid certificate accepted'; exit 1
fi
brief=$'Protocol version: TLSv1.3\nTemp Key: X25519\nALPN protocol: h2\nVerification: OK'
reality_sni_tls_ok "$brief" || { echo 'FAIL: supported alternate OpenSSL output rejected'; exit 1; }

# Source the embedded standard-library adapter for fixture-only verification.
if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PYTEST'
import pathlib
import ipaddress as ip
from unittest.mock import patch

source = pathlib.Path("ss2022.sh").read_text().split("<<'REALITY_SCREEN_PY'\n", 1)[1].split("\nREALITY_SCREEN_PY", 1)[0]
ns = {"__name__": "fixture"}
exec(compile(source, "<reality-screen>", "exec"), ns)
a = ip.ip_address
n = ip.ip_network
feeds = {"Cloudflare": [n("104.16.0.0/13"), n("2606:4700::/32")],
         "Fastly": [n("151.101.0.0/16"), n("2a04:4e42::/32")],
         "CloudFront": [n("13.32.0.0/15"), n("2600:9000::/28")]}
risk = ns["risk"]
assert risk({a("104.16.1.1")}, feeds) == "CDN:Cloudflare"
assert risk({a("2606:4700::1"), a("8.8.8.8")}, feeds) == "CDN:Cloudflare"
assert risk({a("151.101.1.1")}, feeds) == "CDN:Fastly"
assert risk({a("2a04:4e42::1")}, feeds) == "CDN:Fastly"
assert risk({a("13.32.0.1"), a("2600:9000::1")}, feeds) == "CDN:CloudFront"
assert risk({a("104.24.0.0")}, feeds) == "CLEAR"
assert risk({a("8.8.8.8")}, dict(feeds, Fastly=None)) == "UNKNOWN"
assert risk({a("104.16.1.1")}, dict(feeds, Fastly=None)) == "CDN:Cloudflare"
assert risk(set(), feeds) == "UNKNOWN"
assert ns["asn_status"]({a("8.8.8.8")}, {a("8.8.8.8"): {123}}, {4: 123}) == "SAME"
assert ns["asn_status"]({a("8.8.8.8")}, {a("8.8.8.8"): {123, 456}}, {4: 123}) == "DIFFERENT"
assert ns["asn_status"]({a("8.8.8.8"), a("2001:4860::1")}, {a("8.8.8.8"): {123}}, {4: 123}) == "ASN_UNKNOWN"
with patch.dict(ns, get_json=lambda *args: {"success": True, "result": {"ipv4_cidrs": ["104.16.0.0/13"], "ipv6_cidrs": ["2606:4700::/32"]}}):
    assert ns["feed"]("Cloudflare") == feeds["Cloudflare"]
with patch.dict(ns, get_json=lambda *args: {"addresses": ["151.101.0.0/16"], "ipv6_addresses": ["2a04:4e42::/32"]}):
    assert ns["feed"]("Fastly") == feeds["Fastly"]
with patch.dict(ns, get_json=lambda *args: {"prefixes": [{"service": "CLOUDFRONT", "ip_prefix": "13.32.0.0/15"}, {"service":"EC2", "ip_prefix":"8.8.8.0/24"}], "ipv6_prefixes": [{"service":"CLOUDFRONT","ipv6_prefix":"2600:9000::/28"}]}):
    assert ns["feed"]("CloudFront") == feeds["CloudFront"]
with patch.dict(ns, get_json=lambda *args: {"addresses": ["151.101.0.0/16"], "ipv6_addresses": []}):
    assert ns["feed"]("Fastly") is None
with patch.dict(ns, get_json=lambda *args: {"ip":"8.8.8.8", "org":"AS123 Fixture"}):
    assert ns["self_asn"]("-4", {a("8.8.8.8")}) == (4, 123)
    assert ns["self_asn"]("-4", {a("8.8.4.4")}) is None
with patch.dict(ns, get_json=lambda *args: {"status":"ok","data":{"prefix":"8.8.8.0/24","asns":[123]}}):
    assert ns["origin"](a("8.8.8.8")) == {123}
    assert ns["origin"](a("8.8.4.4")) == set()
with patch("socket.getaddrinfo", return_value=[(0, 0, 0, "", ("127.0.0.1", 443))]):
    assert ns["resolve"]("fixture.example") == set()
print("PASS: official feed schemas, IPv4/IPv6 boundaries, mixed DNS, partial feed failure, ASN and local-egress checks")
PYTEST
else
    echo 'FAIL: Python3 required for CDN adapter regression'; exit 1
fi

# Test deterministic menu ranking with no network calls.
reality_sni_screen() {
    for h in "$@"; do
        case "$h" in
            addons.mozilla.org) echo "$h|CDN:Cloudflare|ASN_UNKNOWN";;
            www.python.org) echo "$h|CLEAR|DIFFERENT";;
            www.arm.com) echo "$h|CLEAR|SAME";;
            *) echo "$h|UNKNOWN|ASN_UNKNOWN";;
        esac
    done
}
reality_sni_probe() {
    case "$1" in
        addons.mozilla.org) echo 'FAIL: known CDN TLS probe invoked' >&2; exit 1;;
        www.python.org) REALITY_SNI_PROBE_MS=12;;
        www.arm.com) REALITY_SNI_PROBE_MS=26;;
        www.sony.com) REALITY_SNI_PROBE_MS=1;;
        *) return 1;;
    esac
}
select_reality_sni "" <<<"1" >/dev/null
[[ "$REALITY_SELECTED_SNI" == "www.arm.com" ]] || {
    echo "FAIL: same-ASN confirmed candidate not ranked first"; exit 1
}
select_reality_sni "" <<<"2" >/dev/null
[[ "$REALITY_SELECTED_SNI" == "www.python.org" ]]
select_reality_sni "" <<< $'3\ny' >/dev/null
[[ "$REALITY_SELECTED_SNI" == "www.sony.com" ]]
select_reality_sni "" <<< $'3\nn\n0' >/dev/null && {
    echo 'FAIL: unverified candidate accepted without confirmation'; exit 1
}
select_reality_sni "existing.example.org" <<<"1" >/dev/null
[[ "$REALITY_SELECTED_SNI" == "existing.example.org" ]]
select_reality_sni "" <<<"0" >/dev/null && {
    echo 'FAIL: cancellation accepted'; exit 1
}
# All failures: no fabricated five-domain fallback.
reality_sni_probe() { return 1; }
fallback=$(select_reality_sni "" <<<"0" || true)
[[ "$fallback" == *"不补入未验证站点"* && "$fallback" != *"TLS 基础通过"* ]]
echo 'PASS: Reality SNI output parser, known CDN exclusion, same-ASN ranking, unknown confirmation and no fabricated fallback'

# Native fallback protection: isolated JSON/transaction tests. No real core or service calls.
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
XRAY_BIN="$fixture/xray"
XRAY_CONF="$fixture/config.json"
cat > "$XRAY_BIN" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  version) printf 'Xray %s (Xray, Penetrates Everything.)\n' "${FAKE_XRAY_VERSION:-26.3.27}" ;;
  run) [[ "${2:-}" == -test && "${FAKE_XRAY_TEST:-ok}" == ok ]] ;;
  *) exit 1 ;;
esac
SH
chmod 700 "$XRAY_BIN"
# Test fixtures intentionally use invalid placeholders, never actual credentials.
cat > "$fixture/original" <<'JSON'
{"log":{"loglevel":"warning"},"inbounds":[{"tag":"vless-reality-in","protocol":"vless","listen":"::","port":443,"settings":{"clients":[{"id":"FIXTURE_UUID"}],"decryption":"none"},"streamSettings":{"security":"reality","realitySettings":{"dest":"example.org:443","serverNames":["example.org"],"privateKey":"FIXTURE_KEY","shortIds":["00"]}}},{"tag":"other","protocol":"socks"}],"outbounds":[{"tag":"direct","protocol":"freedom"},{"tag":"route-custom","protocol":"blackhole"}],"routing":{"rules":[{"outboundTag":"route-custom","domain":["example.org"]}]}}
JSON
cp -p "$fixture/original" "$XRAY_CONF"
RESTART_COUNT=0
FAIL_RESTARTS=0
FAIL_ACTIVE_ON_RESTART=0
UNIT=yes
ACTIVE=yes
service_exists() { [[ "$1" == "$XRAY_SERVICE_NAME" && "$UNIT" == yes ]]; }
service_is_active() {
    [[ "$1" == "$XRAY_SERVICE_NAME" && "$ACTIVE" == yes ]] || return 1
    if (( FAIL_ACTIVE_ON_RESTART > 0 && RESTART_COUNT == FAIL_ACTIVE_ON_RESTART )); then return 1; fi
    return 0
}
service_restart() {
    [[ "$1" == "$XRAY_SERVICE_NAME" ]] || return 99
    RESTART_COUNT=$((RESTART_COUNT+1))
    if (( FAIL_RESTARTS > 0 )); then FAIL_RESTARTS=$((FAIL_RESTARTS-1)); return 1; fi
    return 0
}
service_stop() { [[ "$1" == "$XRAY_SERVICE_NAME" ]]; }
LISTENER=yes
service_main_pid() { printf '98765\n'; }
ss() {
    [[ "$LISTENER" != unknown ]] || return 1
    if [[ "$LISTENER" == yes ]]; then
        printf 'tcp LISTEN 0 128 *:%s *:* users:(("fixture",pid=98765,fd=3))\n' "$(get_xray_vless_port)"
    elif [[ "$LISTENER" == other ]]; then
        printf 'tcp LISTEN 0 128 *:%s *:* users:(("fixture",pid=98766,fd=3))\n' "$(get_xray_vless_port)"
    fi
}
xray_port_conflict_configured() { [[ "$1" == "$(get_xray_vless_port)" ]]; }
chown() { :; } # Tests never need root.
sleep() { :; }
expect_fail() {
    if "$@" >/dev/null 2>&1; then echo "FAIL: unexpectedly accepted operation"; exit 1; fi
}
strip_limits() {
    jq -S '.inbounds |= map(if .tag=="vless-reality-in" then .streamSettings.realitySettings |= del(.limitFallbackUpload,.limitFallbackDownload) else . end)' "$1"
}
assert_unchanged() { cmp -s "$XRAY_CONF" "$fixture/original"; }

reality_fallback_supported
export FAKE_XRAY_VERSION=26.3.26
expect_fail reality_fallback_supported
expect_fail reality_fallback_apply on
assert_unchanged
[[ "$RESTART_COUNT" == 0 ]]
export FAKE_XRAY_VERSION=unknown
expect_fail reality_fallback_supported
export FAKE_XRAY_VERSION=26.3.27
[[ "$(reality_fallback_status)" == OFF ]]
profile=$(reality_fallback_profile strict)
jq -e '
  .limitFallbackUpload == {afterBytes:0,bytesPerSec:1024,burstBytesPerSec:1024}
  and .limitFallbackDownload == {afterBytes:0,bytesPerSec:1024,burstBytesPerSec:1024}
' <<< "$profile" >/dev/null
# Reject unavailable services and user cancellation before any write.
UNIT=no
expect_fail reality_fallback_apply on
UNIT=yes; ACTIVE=no
expect_fail reality_fallback_apply on
ACTIVE=yes
reality_fallback_menu <<< $'1\nn' >/dev/null
assert_unchanged
[[ "$RESTART_COUNT" == 0 ]]

# Invalid config, duplicate inbound, symlink, and failed Xray precheck never restart or alter source.
jq '.inbounds += [.inbounds[0]]' "$fixture/original" > "$XRAY_CONF"
cp "$XRAY_CONF" "$fixture/duplicate"
expect_fail reality_fallback_apply on
cmp -s "$XRAY_CONF" "$fixture/duplicate"
rm -f "$XRAY_CONF"; ln -s "$fixture/original" "$XRAY_CONF"
expect_fail reality_fallback_apply on
[[ -L "$XRAY_CONF" ]]
rm -f "$XRAY_CONF"; cp -p "$fixture/original" "$XRAY_CONF"
export FAKE_XRAY_TEST=bad
expect_fail reality_fallback_apply on
assert_unchanged
[[ "$RESTART_COUNT" == 0 ]]
export FAKE_XRAY_TEST=ok

# Failed restart restores the original byte-for-byte.
FAIL_RESTARTS=1
expect_fail reality_fallback_apply on
assert_unchanged
[[ "$RESTART_COUNT" == 2 ]]
# Valid profile only modifies the two official settings.
reality_fallback_apply on >/dev/null
[[ "$(reality_fallback_status)" == ON* ]]
cmp <(strip_limits "$XRAY_CONF") <(jq -S . "$fixture/original")
profile=$(reality_fallback_read)
cp "$XRAY_CONF" "$fixture/enabled"
[[ "$RESTART_COUNT" == 3 ]]
reality_fallback_apply on >/dev/null
cmp -s "$XRAY_CONF" "$fixture/enabled"
[[ "$RESTART_COUNT" == 3 ]]
# Ordinary full node update retains the actual limits instead of generating new values.
write_xray_vless_config '::' 8443 FIXTURE_UUID example.org FIXTURE_KEY 00 >/dev/null
[[ "$(reality_fallback_read)" == "$profile" ]]
[[ "$RESTART_COUNT" == 4 ]]
# A failed disable preserves both limits; successful disable removes only those fields.
cp "$XRAY_CONF" "$fixture/updated"
FAIL_RESTARTS=1
expect_fail reality_fallback_apply off
cmp -s "$XRAY_CONF" "$fixture/updated"
reality_fallback_apply off >/dev/null
[[ "$(reality_fallback_status)" == OFF ]]
cmp <(jq -S . "$XRAY_CONF") <(strip_limits "$fixture/updated")
[[ "$RESTART_COUNT" == 7 ]]
reality_fallback_apply off >/dev/null
[[ "$RESTART_COUNT" == 7 ]]
# Fresh deploy with no profile creates a valid unprotected configuration.
rm -f "$XRAY_CONF"
write_xray_vless_config '::' 443 FIXTURE_UUID example.org FIXTURE_KEY 00 >/dev/null
[[ "$(reality_fallback_status)" == OFF ]]
# Fresh explicit opt-in creates both native limits.
rm -f "$XRAY_CONF"
write_xray_vless_config '::' 443 FIXTURE_UUID example.org FIXTURE_KEY 00 "$profile" >/dev/null
[[ "$(reality_fallback_read)" == "$profile" ]]
# A concurrent file change detected before commit must not replace active configuration.
expected=$(sha256sum "$XRAY_CONF"); expected="${expected%% *}"
cp "$XRAY_CONF" "$fixture/stale"
printf '\n' >> "$XRAY_CONF"
cp "$XRAY_CONF" "$fixture/concurrent"
expect_fail xray_commit_config_candidate "$fixture/stale" "$expected"
cmp -s "$XRAY_CONF" "$fixture/concurrent"
[[ ! -f "$fixture/stale" ]]
# Restart may succeed but fail the activity check; the original must still be restored.
FAIL_ACTIVE_ON_RESTART=$((RESTART_COUNT+1))
out=$(reality_fallback_apply off 2>&1) && { echo 'FAIL: inactive service accepted'; exit 1; }
[[ "$out" == *ROLLBACK_PASS* && "$out" != *FIXTURE_KEY* && "$out" != *FIXTURE_UUID* ]]
cmp -s "$XRAY_CONF" "$fixture/concurrent"
# Existing nodes on a previous non-strict profile must migrate on explicit enable.
FAIL_ACTIVE_ON_RESTART=0
jq '.inbounds[0].streamSettings.realitySettings.limitFallbackUpload = {afterBytes:524288,bytesPerSec:32768,burstBytesPerSec:131072} |
    .inbounds[0].streamSettings.realitySettings.limitFallbackDownload = {afterBytes:524288,bytesPerSec:65536,burstBytesPerSec:131072}' "$fixture/original" > "$XRAY_CONF"
cp "$XRAY_CONF" "$fixture/legacy-profile"
before=$RESTART_COUNT
reality_fallback_apply on >/dev/null
[[ "$(reality_fallback_read)" == "$profile" ]]
cmp <(strip_limits "$XRAY_CONF") <(strip_limits "$fixture/legacy-profile")
[[ "$RESTART_COUNT" == "$((before+1))" ]]
reality_fallback_apply on >/dev/null
[[ "$RESTART_COUNT" == "$((before+1))" ]]
# Balanced profile bounds, recognition and per-node randomness, without a production dependency.
balanced=$(reality_fallback_profile)
[[ "$(reality_fallback_mode_json "$balanced")" == balanced ]]
[[ "$(reality_fallback_mode_json "$profile")" == strict ]]
[[ "$(reality_fallback_mode_json '{}')" == off ]]
[[ "$(reality_fallback_mode_json '{"limitFallbackUpload":{"bytesPerSec":123}}')" == custom ]]
different=0
for _ in {1..12}; do
    draw=$(reality_fallback_profile balanced)
    [[ "$(reality_fallback_mode_json "$draw")" == balanced ]]
    jq -e '
      .limitFallbackUpload.bytesPerSec >= 16384 and .limitFallbackUpload.bytesPerSec <= 32768 and
      .limitFallbackDownload.bytesPerSec >= 32768 and .limitFallbackDownload.bytesPerSec <= 65536 and
      ([.limitFallbackUpload,.limitFallbackDownload] | all(.afterBytes>=65536 and .afterBytes<=131072 and
       .burstBytesPerSec>=65536 and .burstBytesPerSec<=131072))' <<<"$draw" >/dev/null
    [[ "$draw" != "$balanced" ]] && different=1
done
[[ "$different" == 1 ]]
before=$RESTART_COUNT
reality_fallback_menu <<< $'1\ny' >/dev/null
persisted=$(reality_fallback_read)
[[ "$(reality_fallback_mode_json "$persisted")" == balanced ]]
[[ "$(reality_fallback_status)" == "ON (balanced,"* ]]
[[ "$RESTART_COUNT" == "$((before+1))" ]]
cp "$XRAY_CONF" "$fixture/verify-before"
out=$(reality_fallback_menu <<<"4")
[[ "$out" == *"VPS_CONFIG_ACCEPTANCE=PASS"* && "$out" == *"XRAY_LISTENER=PASS"* ]]
[[ "$out" != *FIXTURE_UUID* && "$out" != *FIXTURE_KEY* ]]
cmp -s "$XRAY_CONF" "$fixture/verify-before"
[[ "$RESTART_COUNT" == "$((before+1))" ]]
expect_fail reality_fallback_verify strict
LISTENER=other
expect_fail reality_fallback_verify balanced
LISTENER=unknown
expect_fail reality_fallback_verify balanced
LISTENER=no
expect_fail reality_fallback_verify balanced
LISTENER=yes
ACTIVE=no
expect_fail reality_fallback_verify balanced
ACTIVE=yes
export FAKE_XRAY_TEST=bad
expect_fail reality_fallback_verify balanced
export FAKE_XRAY_TEST=ok
cmp -s "$XRAY_CONF" "$fixture/verify-before"
[[ "$RESTART_COUNT" == "$((before+1))" ]]
cp "$XRAY_CONF" "$fixture/balanced"
reality_fallback_apply balanced >/dev/null
cmp -s "$XRAY_CONF" "$fixture/balanced"
[[ "$RESTART_COUNT" == "$((before+1))" ]]
# Unrelated port or SNI updates must retain all six randomized values.
write_xray_vless_config '::' 22224 FIXTURE_UUID example.org FIXTURE_KEY 00 >/dev/null
[[ "$(reality_fallback_read)" == "$persisted" ]]
jq -e '.inbounds[0].port==22224 and .inbounds[0].streamSettings.realitySettings.dest=="example.org:443"' "$XRAY_CONF" >/dev/null
cp "$XRAY_CONF" "$fixture/balanced-updated"
FAIL_RESTARTS=1
expect_fail reality_fallback_apply strict
cmp -s "$XRAY_CONF" "$fixture/balanced-updated"
reality_fallback_menu <<< $'2\ny' >/dev/null
[[ "$(reality_fallback_read)" == "$profile" ]]
reality_fallback_menu <<< $'3\ny' >/dev/null
[[ "$(reality_fallback_read)" == '{}' ]]
# New node balanced config and strict mode remain distinct; no silent migration.
rm -f "$XRAY_CONF"
write_xray_vless_config '::' 22224 FIXTURE_UUID example.org FIXTURE_KEY 00 "$balanced" >/dev/null
[[ "$(reality_fallback_read)" == "$balanced" ]]
# Random local port picker skips current, configured and active ports; never falls back silently.
shuf() { printf '%s\n' 22221 22222 22223 22224; }
ss() { return 0; }
xray_port_conflict_configured() { [[ "$1" == 22222 ]]; }
port_in_use_by_other_process() { [[ "$1" == 22223 ]]; }
service_main_pid() { printf '98765\n'; }
# Most CI/sandbox kernels use the default ephemeral range outside the chosen test range.
if read -r ephemeral_low ephemeral_high </proc/sys/net/ipv4/ip_local_port_range &&
    (( ephemeral_low <= 22224 && ephemeral_high >= 22221 )); then
    expect_fail reality_random_high_port 22221
else
    [[ "$(reality_random_high_port 22221)" == 22224 ]]
    ask_xray_port "fixture" 443 <<<"r" >/dev/null
    [[ "$PORT" == 22221 ]]
    ask_xray_port "fixture" 22221 22221 <<<"r" >/dev/null
    [[ "$PORT" == 22224 ]]
fi
ask_xray_port "fixture" 443 <<<"" >/dev/null
[[ "$PORT" == 443 ]]
ask_xray_port "fixture" 22221 22221 <<<"" >/dev/null
[[ "$PORT" == 22221 ]]
shuf() { printf '%s\n' 22222 22223; }
expect_fail reality_random_high_port
ask_xray_port "fixture" 443 <<< $'r\n23456' >/dev/null
[[ "$PORT" == 23456 ]]
ss() { return 1; }
expect_fail reality_random_high_port
echo 'PASS: balanced bounds, modes, rollback, local port conflicts and read-only VPS acceptance'
# No transaction artifacts remain after success or successful rollback.
[[ -z "$(find "$fixture" -maxdepth 1 -name '.config.*' -print)" ]]
echo "PASS: native Reality balanced / strict / off, identity/routing preservation, core guard, rollback and idempotence"
