#!/usr/bin/env bash
# Private pilot: synchronize one signed release to a local read-only origin.
set -euo pipefail
umask 077
[[ $# == 5 ]] || { printf 'usage: sync-release OWNER/REPO TAG PUBLIC_KEY STAGING_ROOT ORIGIN_ROOT\n' >&2; exit 2; }
repo=$1 tag=$2 pub=$3 stage=$4 root=$5
[[ $repo =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9][A-Za-z0-9_.-]*$ && $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
[[ ${GH_TOKEN:-} && -f $pub && -d $stage && -d $root ]] || exit 2
for cmd in gh jq openssl sha256sum flock stat realpath; do command -v "$cmd" >/dev/null || exit 2; done
stage=$(realpath -- "$stage"); root=$(realpath -- "$root"); pub=$(realpath -- "$pub")
[[ $stage != "$root" && $stage != "$root/"* && $root != "$stage/"* ]] || exit 2
[[ $(stat -c %d "$stage") == "$(stat -c %d "$root")" ]] || exit 2
work=$(mktemp -d "$stage/sync.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -m 700 "$work/gh" "$work/assets"
export GH_CONFIG_DIR="$work/gh" GH_PROMPT_DISABLED=1 GH_HOST=github.com
unset GH_DEBUG GITHUB_DEBUG GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
# No interactive gh login, no logging of credentials or remote response bodies.
download() { gh release download "$tag" --repo "$repo" --dir "$work/assets" "$@" >/dev/null 2>&1; }
download --pattern manifest.json --pattern manifest.sig
cd "$work/assets"
[[ -f manifest.json && ! -L manifest.json && -f manifest.sig && ! -L manifest.sig ]] || exit 1
openssl dgst -sha256 -verify "$pub" -signature manifest.sig manifest.json >/dev/null 2>&1
jq -es --arg repo "$repo" --arg tag "$tag" 'length == 1 and (.[0] | type == "object" and .schema == 1 and .project == $repo and .version == $tag and (.asset | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")) and (.asset != "manifest.json" and .asset != "manifest.sig") and (.sha256 | type == "string" and test("^[a-f0-9]{64}$")))' manifest.json >/dev/null
asset=$(jq -r .asset manifest.json); digest=$(jq -r .sha256 manifest.json)
download --pattern "$asset"
unset GH_TOKEN
[[ -f $asset && ! -L $asset ]] || exit 1
actual=$(sha256sum -- "$asset"); [[ ${actual%% *} == "$digest" ]] || exit 1
# Only the dedicated writer may modify the staging and origin directories.
exec 9>"$stage/.publish.lock"; flock -x 9
parent="$root/$repo"; dest="$parent/$tag"
[[ ! -L "$root/${repo%/*}" && ! -L "$parent" ]] || exit 1
[[ -d $parent ]] || exit 1
[[ ! -e $dest && ! -L $dest ]] || exit 1
chmod 0444 -- manifest.json manifest.sig "$asset"
chmod 0755 -- "$work/assets"
# Same filesystem and exclusive lock: publish verified files as a directory.
mv -T -- "$work/assets" "$dest"
printf 'verified release synchronized\n'
