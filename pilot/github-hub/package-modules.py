#!/usr/bin/env python3
"""Private pilot: embed existing checksum-pinned modules; never publish or install."""
import argparse
import base64
import hashlib
from pathlib import Path
import re
import subprocess
import tempfile

SPECS = (
    ('SNELL6', 'modules/snell-v6.sh', 'snell6', 'OFFICIAL_SURGE_SNELL6_V1', 'Snell v6'),
    ('HY2', 'modules/hysteria2.sh', 'hy2', 'OFFICIAL_HYSTERIA2_V1', 'HY2'),
)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def package(source, output):
    main = source / 'ss2022.sh'
    require(main.is_file() and not main.is_symlink(), 'main missing')
    text = main.read_bytes().decode('utf-8')
    require('# 项目名称: vps-bootstrap / ss2022.sh\n' in text, 'wrong project')
    for var, path, function, marker, label in SPECS:
        module = source / path
        require(module.is_file() and not module.is_symlink(), 'module missing')
        data = module.read_bytes()
        require(0 < len(data) <= 2_000_000, 'module size rejected')
        digest = re.findall(r'^' + var + r'_MODULE_SHA256="([a-f0-9]{64})"$', text, re.M)
        require(len(digest) == 1 and hashlib.sha256(data).hexdigest() == digest[0], 'module digest mismatch')
        require(('# MODULE: ' + marker).encode() in data.splitlines(), 'module marker mismatch')
        subprocess.run(['bash', '-n', str(module)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        # Match the existing loader's precise download block, not protocol logic.
        block = (f'    if ! curl -4 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "${var}_MODULE_URL"; then\n'
                 '        rm -f "$tmp"\n'
                 f'        tmp=$(mktemp /tmp/ss2022-{function}-module.XXXXXX) || return 1\n'
                 f'        if ! curl -6 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "${var}_MODULE_URL"; then\n'
                 f'            rm -f "$tmp"; echo "[错误] {label} 模块下载失败。"; return 1\n'
                 '        fi\n'
                 '    fi\n')
        require(text.count(block) == 1, 'loader changed; review required')
        encoded = base64.encodebytes(data).decode('ascii')
        replacement = ("    if ! base64 -d > \"$tmp\" <<'HUB_EMBEDDED_MODULE'\n" + encoded +
                       'HUB_EMBEDDED_MODULE\n'
                       '    then\n'
                       '        rm -f "$tmp"; return 1\n'
                       '    fi\n')
        text = text.replace(block, replacement, 1)
    # Until signed updates are integrated, fail closed rather than using old raw URLs.
    entry = 'check_script_update() {\n'
    require(text.count(entry) == 1, 'update entry changed; review required')
    text = text.replace(entry, entry +
        '    echo "[GitHub-Hub] 私有签名更新入口尚未启用；旧版本保持不变。"\n'
        '    pause\n'
        '    return 0\n', 1)
    # Original module digest/marker/syntax/source checks remain intact.
    require(not output.exists() and not output.is_symlink(), 'output already exists')
    with tempfile.TemporaryDirectory() as tmp:
        candidate = Path(tmp) / 'ss2022.sh'
        candidate.write_bytes(text.encode('utf-8'))
        subprocess.run(['bash', '-n', str(candidate)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with output.open('xb') as f:
            f.write(candidate.read_bytes())
    print('HUB_MODULE_PACKAGE_CANDIDATE_PASS')


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('source', type=Path)
    p.add_argument('output', type=Path)
    args = p.parse_args()
    package(args.source, args.output)
