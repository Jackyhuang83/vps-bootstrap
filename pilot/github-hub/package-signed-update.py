#!/usr/bin/env python3
"""Candidate adapter: replace legacy fetch only; reuse project update logic."""
import argparse
import base64
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

BOOTSTRAP_SHA256 = '60349a77e0992a3ac3662cd0056f91fae9f3feadf9664312c6f517bf2e528576'
BLOCK = ('    echo "[GitHub-Hub] 私有签名更新入口尚未启用；旧版本保持不变。"\n'
         '    pause\n'
         '    return 0\n')
ENTRY = 'check_script_update() {\n'
START = '    cache_bust=$(date +%s)\n'
END = '    # 只接受本项目脚本，避免 URL / CDN 异常返回 HTML 或其它内容后被直接执行。\n'
VERSION = '    remote_hash=$(sha256sum "$tmp" | awk \'{print $1}\')\n'


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def patch_update(text, bootstrap, public_key):
    require(hashlib.sha256(bootstrap).hexdigest() == BOOTSTRAP_SHA256, 'bootstrap digest mismatch')
    # Canonical public key only; reject private key material and extraneous input.
    require(public_key.startswith(b'-----BEGIN PUBLIC KEY-----\n'), 'public signing key required')
    normalized = subprocess.run(['openssl', 'pkey', '-pubin', '-pubout'], input=public_key,
                                check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
    require(normalized == public_key, 'noncanonical public key')
    for anchor in (ENTRY + BLOCK, START, END, VERSION):
        require(text.count(anchor) == 1, 'update source changed; review required')
    require(text.index(ENTRY) < text.index(START) < text.index(END) < text.index(VERSION), 'update anchors out of order')
    helper = '''hub_fetch_signed_update() (
    umask 077
    local stage actual
    stage=$(mktemp -d /tmp/hub-update.XXXXXXXX) || exit 1
    trap 'rm -rf -- "$stage"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    base64 -d > "$stage/bootstrap.sh" <<'HUB_UPDATE_BOOTSTRAP' || exit 1
''' + base64.encodebytes(bootstrap).decode('ascii') + '''HUB_UPDATE_BOOTSTRAP
    actual=$(sha256sum "$stage/bootstrap.sh") || exit 1
    [[ ${actual%% *} == ''' + BOOTSTRAP_SHA256 + ''' ]] || exit 1
    base64 -d > "$stage/public.pem" <<'HUB_UPDATE_PUBLIC_KEY' || exit 1
''' + base64.encodebytes(public_key).decode('ascii') + '''HUB_UPDATE_PUBLIC_KEY
    env -i PATH="$PATH" HOME="$stage" TERM="${TERM:-dumb}" bash --noprofile --norc \\
        "$stage/bootstrap.sh" Jackyhuang83/vps-bootstrap "$1" "$2" "$stage/public.pem" \\
        release/manifest.json release/manifest.sig --download
)

'''
    fetch = '''    local hub_ref hub_version
    echo "仅允许安装受信任签名的正式版本。"
    if ! read -rp "发布 Commit SHA: " hub_ref || ! read -rp "正式版本号: " hub_version ||
       [[ ! $hub_ref =~ ^[a-f0-9]{40}$ || ! $hub_version =~ ^v[0-9]{1,8}\\.[0-9]{1,8}\\.[0-9]{1,8}$ ]]; then
        rm -f "$tmp"; echo "[GitHub-Hub] 无效发布版本。"; pause; return
    fi
    if ! hub_fetch_signed_update "$hub_ref" "$hub_version" > "$tmp"; then
        rm -f "$tmp"; echo "[GitHub-Hub] 签名下载失败，旧版本未修改。"; pause; return
    fi

'''
    guard = '''    # Compare the signed version against both current and installed files.
    local hub_base hub_hash hub_relation
    if [[ "$remote_version" != "$hub_version" || -L "$SCRIPT_INSTALL_PATH" || -L "$SCRIPT_BACKUP_PATH" ]]; then
        rm -f "$tmp"; echo "[GitHub-Hub] 版本不匹配或不安全的安装路径。"; pause; return
    fi
    for hub_base in running installed; do
        if [[ $hub_base == running ]]; then
            hub_hash=$running_hash; hub_base=$running_version
        else
            [[ -e "$SCRIPT_INSTALL_PATH" ]] || continue
            hub_hash=$installed_hash; hub_base=$installed_version
        fi
        if [[ ! $hub_base =~ ^v[0-9]{1,8}\\.[0-9]{1,8}\\.[0-9]{1,8}(-dev[0-9]{1,8})?$ || ! $hub_hash =~ ^[a-f0-9]{64}$ ]]; then
            rm -f "$tmp"; echo "[GitHub-Hub] 无法确认现有版本。"; pause; return
        fi
        hub_relation=$(compare_script_versions "$hub_base" "$remote_version")
        if [[ $hub_relation != remote_newer && ( $hub_relation != equal || $hub_hash != "$remote_hash" ) ]]; then
            rm -f "$tmp"; echo "[GitHub-Hub] 拒绝降级或同版本不同内容。"; pause; return
        fi
    done
'''
    text = text.replace(ENTRY + BLOCK, helper + ENTRY, 1)
    start = text.index(START); end = text.index(END)
    text = text[:start] + fetch + text[end:]
    text = text.replace(VERSION, VERSION + guard, 1)
    return text.replace('echo "更新源 : ${SCRIPT_UPDATE_URL}"', 'echo "更新源 : GitHub-Hub 签名发布"', 1)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('source', type=Path)
    p.add_argument('bootstrap', type=Path)
    p.add_argument('public_key', type=Path)
    p.add_argument('output', type=Path)
    a = p.parse_args()
    require(not a.output.exists() and not a.output.is_symlink(), 'output exists')
    with tempfile.TemporaryDirectory() as tmp:
        bundle = Path(tmp) / 'bundle.sh'
        subprocess.run([sys.executable, str(Path(__file__).with_name('package-modules.py')),
                        str(a.source), str(bundle)], check=True)
        bundle.write_text(patch_update(bundle.read_text(), a.bootstrap.read_bytes(), a.public_key.read_bytes()))
        subprocess.run(['bash', '-n', str(bundle)], check=True)
        with a.output.open('xb') as out:
            out.write(bundle.read_bytes())
    print('HUB_SIGNED_UPDATE_CANDIDATE_PASS')


if __name__ == '__main__':
    main()
