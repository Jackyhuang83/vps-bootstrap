#!/usr/bin/env python3
"""Real signing and download-only transport with isolated updater fixtures."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import pexpect

ADAPTER = runpy.run_path(str(Path(__file__).with_name('package-signed-update.py')))
MOCK = r'''#!/usr/bin/env python3
import os, sys
from pathlib import Path
base = Path(__file__).parent
args = sys.argv[1:]
fixture = 'github_' + 'pat_' + 'SyntheticFixtureNotARealCredential'
assert sys.stdin.read() == 'Authorization: Bearer ' + fixture + '\n'
assert fixture not in ' '.join(args) + str(os.environ)
assert args[-1].startswith('https://api.github.com/repos/Jackyhuang83/vps-bootstrap/contents/')
assert args[-1].endswith('?ref=' + 'a'*40)
name = args[-1].split('/contents/')[1].split('?')[0]
if base.name == 'denied': print('404', end=''); sys.exit(0)
Path(args[args.index('--output')+1]).write_bytes((base/name).read_bytes())
print('200', end='')
'''
# Minimal fixture reproducing the real updater anchors and staging contract.
FIXTURE = '''#!/bin/bash
pause() { :; }
extract_script_version() { sed -nE 's/^SCRIPT_VERSION="([^"]+)"$/\\1/p' "$1"; }
compare_script_versions() {
    if [[ $1 == "$2" ]]; then echo equal
    elif [[ $(printf '%s\\n' "$1" "$2" | sort -V | tail -1) == "$2" ]]; then echo remote_newer
    else echo remote_older; fi
}
check_script_update() {
''' + ADAPTER['BLOCK'] + '''    local tmp remote_version remote_hash running_version running_hash installed_version installed_hash cache_bust
    running_version=$(extract_script_version "$RUNNING")
    running_hash=$(sha256sum "$RUNNING" | awk '{print $1}')
    if [[ -f "$SCRIPT_INSTALL_PATH" ]]; then
        installed_version=$(extract_script_version "$SCRIPT_INSTALL_PATH")
        installed_hash=$(sha256sum "$SCRIPT_INSTALL_PATH" | awk '{print $1}')
    fi
    tmp=$(mktemp)
''' + ADAPTER['START'] + '''    echo LEGACY_NETWORK_SHOULD_NOT_RUN
''' + ADAPTER['END'] + '''    remote_version=$(extract_script_version "$tmp")
''' + ADAPTER['VERSION'] + '''    local ans
    read -rp "确认安装 / 更新？[y/N]: " ans
    if [[ $ans != y ]]; then rm -f "$tmp"; return; fi
    if [[ -f "$SCRIPT_INSTALL_PATH" ]]; then cp -a "$SCRIPT_INSTALL_PATH" "$SCRIPT_BACKUP_PATH" || return; fi
    install -m 0755 "$tmp" "$SCRIPT_INSTALL_PATH"
    rm -f "$tmp"
    echo FIXTURE_INSTALL_PASS
}
check_script_update
'''


def payload(version, label):
    return f'#!/bin/bash\n# 项目名称: vps-bootstrap / ss2022.sh\nSCRIPT_VERSION="{version}"\n# {label}\n'.encode()


def main():
    bootstrap = Path(sys.argv[1]).read_bytes()
    cases = ('valid','denied','tampered','version_mismatch','running_newer','installed_newer',
             'same_version_changed','cancel','invalid_installed','symlink_backup','first_install')
    with tempfile.TemporaryDirectory(prefix='hub-update-test-') as tmp:
        root = Path(tmp)
        key, pub = root/'fixture-key.pem', root/'fixture-pub.pem'
        subprocess.run(['openssl','genpkey','-algorithm','RSA','-pkeyopt','rsa_keygen_bits:2048','-out',str(key)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(['openssl','pkey','-in',str(key),'-pubout','-out',str(pub)], check=True, stdout=subprocess.DEVNULL)
        generated = ADAPTER['patch_update'](FIXTURE, bootstrap, pub.read_bytes())
        driver = root/'driver.sh'; driver.write_text(generated)
        subprocess.run(['bash','-n',str(driver)],check=True)
        assert 'LEGACY_NETWORK_SHOULD_NOT_RUN' not in generated
        for bad_text, bad_boot, bad_key in ((FIXTURE, bootstrap+b'x', pub.read_bytes()),
            (FIXTURE.replace(ADAPTER['START'],'# changed\n'),bootstrap,pub.read_bytes()),
            (FIXTURE,bootstrap,key.read_bytes())):
            try: ADAPTER['patch_update'](bad_text,bad_boot,bad_key)
            except (ValueError, subprocess.CalledProcessError): pass
            else: raise AssertionError('invalid packaging input accepted')
        print('packaging_guards: PASS')
        fake = 'github_' + 'pat_' + 'SyntheticFixtureNotARealCredential'
        for case in cases:
            base = root/case; base.mkdir(); (base/'release').mkdir()
            (base/'curl').write_text(MOCK); (base/'curl').chmod(0o700)
            running, installed, backup = base/'running',base/'installed',base/'backup'
            running.write_bytes(payload('v2.0.0' if case=='running_newer' else 'v1.0.0','running'))
            if case != 'first_install':
                installed.write_bytes(payload({'installed_newer':'v2.0.0','same_version_changed':'v1.2.3','invalid_installed':'unknown'}.get(case,'v1.0.0'),'installed'))
            original = installed.read_bytes() if installed.exists() else None
            if case == 'symlink_backup': backup.symlink_to(running)
            candidate = payload('v1.2.4' if case=='version_mismatch' else 'v1.2.3','candidate')
            (base/'release'/'payload.sh').write_bytes(candidate)
            m={'schema':1,'project':'Jackyhuang83/vps-bootstrap','version':'v1.2.3','asset':'release/payload.sh','sha256':hashlib.sha256(candidate).hexdigest()}
            manifest=base/'release'/'manifest.json'; manifest.write_text(json.dumps(m))
            subprocess.run(['openssl','dgst','-sha256','-sign',str(key),'-out',str(base/'release'/'manifest.sig'),str(manifest)],check=True)
            if case=='tampered': (base/'release'/'payload.sh').write_bytes(candidate+b'# changed\n')
            env=os.environ.copy(); env.update(PATH=str(base)+':'+env['PATH'],RUNNING=str(running),SCRIPT_INSTALL_PATH=str(installed),SCRIPT_BACKUP_PATH=str(backup))
            child=pexpect.spawn('bash',[str(driver)],env=env,encoding='utf-8',timeout=15)
            child.expect_exact('发布 Commit SHA: '); child.sendline('a'*40)
            child.expect_exact('正式版本号: '); child.sendline('v1.2.3')
            child.expect_exact('Fine-grained read-only PAT (hidden): '); child.sendline(fake)
            idx=child.expect_exact(['确认安装 / 更新？[y/N]: ',pexpect.EOF]); log=child.before
            if idx==0:
                assert case in ('valid','cancel','first_install'),case
                child.sendline('n' if case=='cancel' else 'y'); child.expect(pexpect.EOF); log+=child.before
            child.close(); assert fake not in log
            good=case in ('valid','first_install')
            assert ('FIXTURE_INSTALL_PASS' in log)==good,case
            assert (installed.read_bytes() if installed.exists() else None)==(candidate if good else original),case
            if case=='valid': assert backup.read_bytes()==original
            elif case!='symlink_backup': assert not backup.exists(),case
            print(case+': PASS')


if __name__=='__main__':
    main()
