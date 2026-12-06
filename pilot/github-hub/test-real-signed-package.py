#!/usr/bin/env python3
"""Exercise actual updater functions; verified transport is mocked at its boundary."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def payload(version, label):
    return f'#!/bin/bash\n# 项目名称: vps-bootstrap / ss2022.sh\nSCRIPT_VERSION="{version}"\n# {label}\n'.encode()


def main():
    text = Path(sys.argv[1]).read_text()
    def function(name):
        m = re.search(r'^' + name + r'\(\) \{\n.*?^\}\n', text, re.M | re.S)
        if not m:
            raise SystemExit('HUB_REAL_UPDATE_BLOCKED: missing function ' + name)
        return m.group()
    update = function('check_script_update')
    assert 'hub_fetch_signed_update "$hub_ref" "$hub_version"' in update
    assert 'curl -fsSL' not in update and 'api.github.com' not in update
    assert 'cp -a "$SCRIPT_INSTALL_PATH" "$SCRIPT_BACKUP_PATH"' in update
    driver = '''#!/bin/bash
set -u
CYAN= RED= GREEN= YELLOW= PLAIN=
clear() { :; }
pause() { :; }
sleep() { :; }
ensure_proxy_shortcut() { :; }
script_source_path() { printf '%s\\n' "$RUNNING"; }
hub_fetch_signed_update() { [[ $CASE != denied ]] && cat "$PAYLOAD"; }
exec() { echo FIXTURE_RELAUNCH; }
install() {
    if [[ $CASE == install_fail && ! -e "$FAIL_MARKER" ]]; then
        touch "$FAIL_MARKER"; printf damaged > "$SCRIPT_INSTALL_PATH"; return 1
    fi
    command install "$@"
}
''' + function('extract_script_version') + function('compare_script_versions') + update + '\ncheck_script_update\n'
    with tempfile.TemporaryDirectory(prefix='hub-real-update-') as tmp:
        root = Path(tmp); script = root/'driver.sh'; script.write_text(driver)
        subprocess.run(['bash','-n',str(script)],check=True)
        for case in ('valid','denied','running_newer','installed_newer','same_version_changed',
                     'version_mismatch','cancel','bad_syntax','install_fail','symlink_backup'):
            base=root/case; base.mkdir()
            running,installed,backup,candidate=(base/n for n in ('running','installed','backup','candidate'))
            running.write_bytes(payload('v2.0.0' if case=='running_newer' else 'v1.0.0','running'))
            installed.write_bytes(payload({'installed_newer':'v2.0.0','same_version_changed':'v1.2.3'}.get(case,'v1.0.0'),'installed'))
            old=installed.read_bytes()
            expected=payload('v1.2.4' if case=='version_mismatch' else 'v1.2.3','candidate')
            if case=='bad_syntax': expected+=b'if then\n'
            candidate.write_bytes(expected)
            if case=='symlink_backup': backup.symlink_to(running)
            env=os.environ.copy(); env.update(CASE=case,RUNNING=str(running),PAYLOAD=str(candidate),SCRIPT_INSTALL_PATH=str(installed),SCRIPT_BACKUP_PATH=str(backup),SCRIPT_PROXY_LINK=str(base/'proxy'),FAIL_MARKER=str(base/'failure'))
            inputs='a'*40+'\nv1.2.3\n'+('n' if case=='cancel' else 'y')+'\n'
            result=subprocess.run(['bash','--noprofile','--norc',str(script)],input=inputs,text=True,capture_output=True,env=env,timeout=10)
            assert result.returncode==0,case
            assert installed.read_bytes()==(expected if case=='valid' else old),case
            assert ('FIXTURE_RELAUNCH' in result.stdout)==(case=='valid'),case
            if case in ('valid','install_fail'): assert backup.read_bytes()==old,case
            elif case!='symlink_backup': assert not backup.exists(),case
            print('HUB_REAL_UPDATE_'+case.upper()+'_PASS')
    print('HUB_REAL_SIGNED_PACKAGE_UPDATE_PASS')


if __name__=='__main__':
    main()
