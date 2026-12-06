#!/usr/bin/env bash
set +x +v +a
set -euo pipefail
umask 077
ulimit -c 0
unset HUB_PAT GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
fail() { printf 'HUB_SMOKE_BLOCKED: %s\n' "$1" >&2; exit 1; }
for cmd in bash curl jq openssl sha256sum mktemp env; do
    command -v "$cmd" >/dev/null || fail "missing dependency: $cmd"
done
work=$(mktemp -d /tmp/hub-smoke.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
public_url='https://raw.githubusercontent.com/Jackyhuang83/github-hub/9375d0d2a22e6dc98964b78cc7ffa7282e265ddb/bootstrap.sh'
private_repo='Jackyhuang83/vps-bootstrap'
private_ref='951ca6c538f2981822c37853edc7df7c48243aec'
prefix='pilot/github-hub/a-secure-smoke'
http() {
    env -i PATH="$PATH" HOME="$work" curl -q --silent --show-error --proto '=https' --tlsv1.2 --noproxy '*' --connect-timeout 10 --max-time 60 --max-filesize 1048576 --write-out '%{http_code}' "$@" 2>/dev/null
}
status=$(http --output "$work/bootstrap.sh" "$public_url") || fail 'public bootstrap unavailable'
[[ $status == 200 ]] || fail 'public bootstrap HTTP status rejected'
actual=$(sha256sum "$work/bootstrap.sh")
[[ ${actual%% *} == 49048a2dcc3804070dade23c12d8de38442c8b143d7e0a036c981ad5e6f509db ]] || fail 'public bootstrap digest mismatch'
printf 'HUB_PUBLIC_BOOTSTRAP_INTEGRITY_PASS\n'
status=$(http --output /dev/null --header 'Accept: application/vnd.github.raw+json' --header 'X-GitHub-Api-Version: 2022-11-28' "https://api.github.com/repos/$private_repo/contents/$prefix/manifest.json?ref=$private_ref") || fail 'anonymous check unavailable'
[[ $status == 404 ]] || fail 'anonymous check did not return expected 404'
printf 'HUB_ANONYMOUS_ACCESS_DENIED_PASS\n'
cat > "$work/smoke-public.pem" <<'PUBLIC_KEY'
-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAyVemxlNDPmtH/rKVDy/9
myFVmnPTiLiyUu4iqx8omA5Q4GdntVyz9huUGNzQF20AEqOWhsAqV4VFX+pQGKKH
uIwTWPooQ9EPVlh51FTH/Q4P3eHJyyvp+XVWrFueQxsojHg0MNiukuJbg4neBgqW
YknBKTbpv22xymJdOesrKDrwcnlSYoM+I+5jRVtHL3GU90uHE/t6cEpQFXshHJNc
KXgZDdjdiPv/s3/0FD3TPmZ2+VRwcSdGcqoR/z3dt0dXfKDNlN3t0xgfwVzpVgRu
hVvjZP2xt/9VzdWRtdQVtwn76QOugtFzwWs44zAZZahVP+B5Rbq1Pg9/IdnR1zdH
zQIDAQAB
-----END PUBLIC KEY-----
PUBLIC_KEY
bash --noprofile --norc "$work/bootstrap.sh" "$private_repo" "$private_ref" v0.0.1 "$work/smoke-public.pem" "$prefix/manifest.json" "$prefix/manifest.sig" --execute || fail 'signed private smoke failed'
printf 'HUB_P2_1_LIVE_SMOKE_PASS\n'
