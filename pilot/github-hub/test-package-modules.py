#!/usr/bin/env python3
"""Pilot tests with synthetic modules and original loader structure."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

PACKAGER = Path(__file__).with_name('package-modules.py')


def fixture(root, case):
    (root / 'modules').mkdir(parents=True)
    text = '#!/usr/bin/env bash\n# 项目名称: vps-bootstrap / ss2022.sh\n'
    for var, name, fn, marker, label in (
        ('SNELL6', 'snell-v6.sh', 'snell6', 'OFFICIAL_SURGE_SNELL6_V1', 'Snell v6'),
        ('HY2', 'hysteria2.sh', 'hy2', 'OFFICIAL_HYSTERIA2_V1', 'HY2'),
    ):
        data = f'# MODULE: {marker}\n{var}_RESULT=loaded\n'.encode()
        if var == 'HY2' and case == 'bad_marker':
            data = b'# MODULE: wrong\nHY2_RESULT=loaded\n'
        if var == 'HY2' and case == 'bad_syntax':
            data += b'if then\n'
        (root / 'modules' / name).write_bytes(data)
        text += f'{var}_MODULE_SHA256="{hashlib.sha256(data).hexdigest()}"\n'
        if var == 'HY2' and case == 'tampered':
            (root / 'modules' / name).write_bytes(data + b'# changed\n')
        text += f'''{fn}_load() {{
    [[ "${{{var}_MODULE_LOADED:-0}}" == 1 ]] && return 0
    local tmp sha
    tmp=$(mktemp /tmp/ss2022-{fn}-module.XXXXXX) || return 1
    if ! curl -4 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "${var}_MODULE_URL"; then
        rm -f "$tmp"
        tmp=$(mktemp /tmp/ss2022-{fn}-module.XXXXXX) || return 1
        if ! curl -6 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "${var}_MODULE_URL"; then
            rm -f "$tmp"; echo "[错误] {label} 模块下载失败。"; return 1
        fi
    fi
    sha=$(sha256sum "$tmp" | awk '{{print $1}}')
    if [[ "$sha" != "${var}_MODULE_SHA256" ]] ||
       ! grep -Fqx '# MODULE: {marker}' "$tmp" ||
       ! bash -n "$tmp"; then
        rm -f "$tmp"; return 1
    fi
    source "$tmp"
    rm -f "$tmp"
    {var}_MODULE_LOADED=1
}}
'''
    text += '''pause() { :; }
curl() { printf 'UNEXPECTED_NETWORK\\n'; return 99; }
check_script_update() {
    curl legacy-update
}
set -eu
snell6_load
hy2_load
snell6_load
hy2_load
[[ $SNELL6_RESULT == loaded && $HY2_RESULT == loaded ]]
check_script_update
printf 'MODULES_OFFLINE_PASS\\n'
'''
    if case == 'changed_loader':
        text = text.replace('max-time 50', 'max-time 51', 1)
    if case == 'wrong_project':
        text = text.replace('vps-bootstrap / ss2022.sh', 'other')
    (root / 'ss2022.sh').write_text(text)


def main():
    with tempfile.TemporaryDirectory() as tmp:
        for case in ('valid', 'tampered', 'bad_marker', 'bad_syntax', 'changed_loader', 'wrong_project', 'existing_output'):
            root = Path(tmp) / case
            fixture(root, case)
            output = root / 'bundle.sh'
            if case == 'existing_output':
                output.write_text('preserve')
            result = subprocess.run([sys.executable, str(PACKAGER), str(root), str(output)], capture_output=True)
            assert (result.returncode == 0) == (case == 'valid'), case
            if case == 'valid':
                executed = subprocess.run(['bash', str(output)], capture_output=True, check=True)
                assert b'MODULES_OFFLINE_PASS' in executed.stdout
                assert b'UNEXPECTED_NETWORK' not in executed.stdout
            elif case == 'existing_output':
                assert output.read_text() == 'preserve'
            else:
                assert not output.exists(), case
            print(case + ': PASS')


if __name__ == '__main__':
    main()
