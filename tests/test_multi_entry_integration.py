#!/usr/bin/env python3
"""Verify the single-file packaging of the native multi-entry adapter."""
from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    root = Path(sys.argv[1]) if len(sys.argv) == 2 else Path(__file__).resolve().parents[1]
    src = (root / 'ss2022.sh').read_text(encoding='utf-8')
    module = (root / 'modules/multi-entry/multi_entry.py').read_text(encoding='utf-8')
    begin = '# Embedded from modules/multi-entry/multi_entry.py; keep byte-identical in tests.\n'
    end = '\nrouting_management() {\n'
    assert src.count(begin) == 1, 'missing/duplicate embedded wrapper'
    wrapper = src.split(begin, 1)[1].split(end, 1)[0]
    embedded = wrapper.split("$(cat <<'MULTI_ENTRY_PY'\n", 1)[1].split('\nMULTI_ENTRY_PY\n', 1)[0] + '\n'
    assert embedded == module, 'embedded adapter differs from standalone source'
    menu = src.split(end, 1)[1].split('\n}\n', 1)[0]
    assert 'echo "  7. 多入口配置管理（客户端原生调度）"' in menu
    assert 'read -rp "请选择 [0-7]: " c' in menu
    assert '7) multi_entry_management ;;' in menu
    with tempfile.TemporaryDirectory() as state:
        path = Path(state) / 'wrapper.sh'
        path.write_text(wrapper, encoding='utf-8')
        subprocess.run(['bash', '-n', str(path)], check=True)
        result = subprocess.run(['bash', '-c', 'source "$1"; STATE_DIR="$2"; pause() { :; }; multi_entry_management', 'test', str(path), state], input='', capture_output=True, text=True, check=True)
        assert 'BLOCKED' in result.stderr, 'noninteractive invocation did not refuse'
        assert sorted(p.name for p in Path(state).iterdir()) == ['wrapper.sh'], 'unexpected state changes'
    print('PASS: embedded adapter identity, menu hook, wrapper syntax, noninteractive refusal')


if __name__ == '__main__':
    main()
