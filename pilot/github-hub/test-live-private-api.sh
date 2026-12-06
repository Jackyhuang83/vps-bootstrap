#!/usr/bin/env bash
# Pilot-only real API transport test; never use a personal access token here.
set +x +v +a
set -euo pipefail
umask 077
ulimit -c 0
fail() { printf 'HUB_LIVE_API_BLOCKED: %s\n' "$1" >&2; exit 1; }
[[ ${GITHUB_REPOSITORY:-} == Jackyhuang83/vps-bootstrap ]] || fail 'wrong repository'
[[ ${GITHUB_REF:-} == refs/heads/p2/github-hub-private-delivery-pilot ]] || fail 'wrong branch'
[[ -n ${GITHUB_TOKEN:-} ]] || fail 'missing job credential'
unset token
token=$GITHUB_TOKEN
unset GITHUB_TOKEN GH_TOKEN HUB_PAT GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
work=$(mktemp -d)
trap 'unset token; rm -rf -- "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
ref=951ca6c538f2981822c37853edc7df7c48243aec
prefix=pilot/github-hub/a-secure-smoke
base="https://api.github.com/repos/Jackyhuang83/vps-bootstrap/contents/$prefix"
key="$prefix/smoke-public.pem"
[[ $(git hash-object -- "$key") == b6534b411395152f3612d028a29baa894754a297 ]] || fail 'test key mismatch'
http() {
    local auth=$1 url=$2 dest=$3
    local -a flags=()
    if [[ $auth == yes ]]; then flags=(--header @-); fi
    {
        if [[ $auth == yes ]]; then printf 'Authorization: Bearer %s\n' "$token"; fi
    } | env -i PATH="$PATH" HOME="$work" curl -q --silent --show-error --proto '=https' --tlsv1.2 --noproxy '*' --connect-timeout 10 --max-time 60 --max-filesize 1048576 --header 'Accept: application/vnd.github.raw+json' --header 'X-GitHub-Api-Version: 2022-11-28' "${flags[@]}" --output "$dest" --write-out '%{http_code}' "$url" 2>/dev/null
}
status=$(http no "$base/manifest.json?ref=$ref" /dev/null) || fail 'anonymous request failed'
[[ $status == 404 ]] || fail 'anonymous request not denied'
printf 'HUB_LIVE_ANONYMOUS_DENIED_PASS\n'
status=$(http yes 'https://api.github.com/repos/Jackyhuang83/MiniProbe/contents/README.md' /dev/null) || fail 'scope request failed'
[[ $status == 404 ]] || fail 'other private repository not denied'
printf 'HUB_LIVE_OTHER_PRIVATE_REPO_DENIED_PASS\n'
for file in manifest.json manifest.sig smoke.sh; do
    status=$(http yes "$base/$file?ref=$ref" "$work/$file") || fail 'authenticated request failed'
    [[ $status == 200 && -s $work/$file ]] || fail 'authenticated response rejected'
done
unset token
printf 'HUB_LIVE_AUTHORIZED_READ_PASS\n'
openssl dgst -sha256 -verify "$key" -signature "$work/manifest.sig" "$work/manifest.json" >/dev/null 2>&1 || fail 'signature mismatch'
jq -es --arg asset "$prefix/smoke.sh" 'length == 1 and (.[0] | type == "object" and .schema == 1 and .project == "Jackyhuang83/vps-bootstrap" and .version == "v0.0.1" and .asset == $asset and .sha256 == "6139fa2270651e9c7015c7445505c2efe9875d277658c50b2f207f2155b18f7f")' "$work/manifest.json" >/dev/null || fail 'manifest mismatch'
actual=$(sha256sum "$work/smoke.sh")
[[ ${actual%% *} == 6139fa2270651e9c7015c7445505c2efe9875d277658c50b2f207f2155b18f7f ]] || fail 'payload mismatch'
bash -n "$work/smoke.sh" || fail 'syntax mismatch'
printf 'HUB_LIVE_SIGNATURE_AND_DIGEST_PASS\n'
result=$(env -i PATH="$PATH" HOME="$work" bash --noprofile --norc "$work/smoke.sh") || fail 'smoke execution failed'
[[ $result == HUB_PRIVATE_SMOKE_EXECUTED_PASS ]] || fail 'smoke result mismatch'
printf 'HUB_LIVE_SAME_REPO_API_PASS\n'
