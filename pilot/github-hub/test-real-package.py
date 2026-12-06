#!/usr/bin/env python3
"""Verify the exact private baseline and offline module loading; no deployment."""
import base64
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import tempfile

BASELINE = {
    'ss2022.sh': 'e467ef91611d6c1c5481f76284bb17e7ce532568',
    'modules/snell-v6.sh': 'b1e54654559abb9760aafea9e8dd533c54fe5469',
    'modules/hysteria2.sh': '5ab2820fcdd1ae563a5c69637479ce92fcc5c8ea',
}


def require(ok, label):
    if not ok:
        raise SystemExit('HUB_REAL_PACKAGE_BLOCKED: ' + label)


def main():
    root = Path.cwd()
    out = Path(sys.argv[1])
    require(out.is_dir(), 'workspace missing')
    for path, sha in BASELINE.items():
        data = (root / path).read_bytes()
        actual = hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
        require(actual == sha, 'baseline mismatch: ' + path)
    print('HUB_REAL_BASELINE_PASS', flush=True)
    bundle = out / 'ss2022.sh'
    subprocess.run([sys.executable, str(Path(__file__).with_name('package-modules.py')), str(root), str(bundle)], check=True)
    subprocess.run(['bash', '-n', str(bundle)], check=True)
    text = bundle.read_text()
    encoded = re.findall(r"<<'HUB_EMBEDDED_MODULE'\n([A-Za-z0-9+/=\n]+)\n?HUB_EMBEDDED_MODULE\n", text)
    require(len(encoded) == 2, 'expected two embedded modules')
    for payload, path in zip(encoded, list(BASELINE)[1:]):
        actual = base64.b64decode(''.join(payload.splitlines()), validate=True)
        require(actual == (root / path).read_bytes(), 'embedded bytes mismatch: ' + path)
    print('HUB_REAL_MODULE_BYTES_AND_SYNTAX_PASS', flush=True)
    # Extract only the checked loader functions. Never enter the real main/menu.
    def function(name):
        match = re.search(r'^' + name + r'\(\) \{\n.*?^\}\n', text, re.M | re.S)
        require(match is not None, 'function missing: ' + name)
        return match.group()
    constants = re.findall(r'^(?:SNELL6|HY2)_MODULE_SHA256="[a-f0-9]{64}"$', text, re.M)
    require(len(constants) == 2, 'checksum declarations missing')
    driver = out / 'loader-test.sh'
    driver.write_text('set -eu\n' + '\n'.join(constants) + '\n' +
        'curl() { echo UNEXPECTED_NETWORK >&2; exit 98; }\npause() { :; }\n' +
        ''.join(function(n) for n in ('snell6_load', 'hy2_load', 'check_script_update')) +
        'snell6_load\nhy2_load\nsnell6_load\nhy2_load\n'
        '[[ $SNELL6_MODULE_LOADED == 1 && $HY2_MODULE_LOADED == 1 ]]\n'
        'declare -F deploy_snell_v6 deploy_hy2 >/dev/null\n'
        'check_script_update\n'
        'printf "HUB_REAL_OFFLINE_LOAD_AND_UPDATE_BLOCK_PASS\\n"\n')
    subprocess.run(['bash', '--noprofile', '--norc', str(driver)], check=True)
    # Retain no extra extracted driver for artifact publication (none is configured).
    driver.unlink()
    print('HUB_REAL_PACKAGE_FUNCTIONAL_PASS', flush=True)


if __name__ == '__main__':
    main()
