#!/usr/bin/env python3
"""Offline native group fragment renderer. No node credentials or live changes."""
import json
import unicodedata

GROUP = 'VPS-Entry'
RESERVED = {'DIRECT', 'REJECT', 'REJECT-DROP', 'REJECT-TINYGIF', 'REJECT-NO-DROP', 'PASS', 'COMPATIBLE', 'GLOBAL', 'PROXY', 'DNS', 'SYSTEM', 'VPS-ENTRY', 'VPS-ENTRY-SMART', 'VPS-ENTRY-BALANCE', 'VPS-ENTRY-FALLBACK'}
TEST_URL = 'https://www.gstatic.com/generate_204'


def members(raw, minimum=2):
    if not isinstance(raw, list) or not minimum <= len(raw) <= 32:
        raise ValueError('节点数量不符合要求')
    seen = set()
    for name in raw:
        if (not isinstance(name, str) or not 1 <= len(name) <= 64
                or name != name.strip() or any(unicodedata.category(c).startswith('C') for c in name)
                or any(c in name for c in ',=;#[]{}\\"\'/:@')
                or name.upper() in RESERVED or name.casefold() in seen):
            raise ValueError('节点名称非法、保留或重复；仅允许已有节点名称')
        seen.add(name.casefold())
    return list(raw)


def render(kind, raw, timeout_ms=1000):
    nodes = members(raw)
    if type(timeout_ms) is not int or not 250 <= timeout_ms <= 3000:
        raise ValueError('探测超时须为 250–3000ms 整数')
    if kind == 'surge':
        # Preserve existing per-policy test-timeout; do not change global settings.
        refs = ', '.join(nodes)
        return '\n'.join([f'{GROUP}-Smart = smart, {refs}',
                          f'{GROUP}-Balance = load-balance, {refs}, url={TEST_URL}, interval=30, evaluate-before-use=true',
                          f'{GROUP}-Fallback = fallback, {refs}, url={TEST_URL}, interval=30, evaluate-before-use=true']) + '\n'
    if kind == 'karing':
        return json.dumps({'group_name': GROUP, 'mode': 'Auto Select', 'members': nodes,
                           'format': 'manual-setup-only'}, ensure_ascii=False, indent=2) + '\n'
    if kind == 'sing-box':
        # One outbound fragment, not a complete device profile.
        return json.dumps({'type': 'urltest', 'tag': GROUP, 'outbounds': nodes,
                           'url': TEST_URL, 'interval': '1m', 'tolerance': 50,
                           'interrupt_exist_connections': False}, ensure_ascii=False, indent=2) + '\n'
    if kind == 'mihomo':
        # JSON flow mapping is valid YAML; merge under existing proxy-groups only.
        return '- ' + json.dumps({'name': GROUP, 'type': 'load-balance', 'strategy': 'round-robin',
                                  'proxies': nodes, 'url': TEST_URL, 'interval': 30,
                                  'timeout': timeout_ms, 'lazy': False, 'empty-fallback': 'REJECT'},
                                 ensure_ascii=False) + '\n'
    raise ValueError('未知客户端')


def checked_state(state):
    if not isinstance(state, dict) or set(state) != {'nodes', 'timeout_ms'}:
        raise ValueError('状态格式错误')
    nodes = members(state['nodes'], minimum=0)
    timeout = state['timeout_ms']
    if type(timeout) is not int or not 250 <= timeout <= 3000:
        raise ValueError('超时范围错误')
    return {'nodes': nodes, 'timeout_ms': timeout}


def load_state(directory):
    import os
    import stat
    from pathlib import Path
    root = Path(directory)
    st = root.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.geteuid() or st.st_mode & 0o077:
        raise ValueError('状态目录权限不安全')
    try:
        fd = os.open(root / 'multi-entry.json', os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return {'nodes': [], 'timeout_ms': 1000}
    with os.fdopen(fd, 'r', encoding='utf-8') as f:
        st = os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.geteuid() or st.st_mode & 0o077 or st.st_size > 65536:
            raise ValueError('状态文件不安全')
        return checked_state(json.load(f))


def save_state(directory, state):
    import os
    import tempfile
    from pathlib import Path
    state = checked_state(state)
    load_state(directory)  # Do not overwrite invalid state or symlinks.
    root = Path(directory)
    fd, tmp = tempfile.mkstemp(prefix='.multi-entry-', dir=root)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            json.dump(state, f, ensure_ascii=False)
            f.write('\n')
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, root / 'multi-entry.json')
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def menu(directory):
    import getpass
    import sys
    import warnings
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise ValueError('需要交互终端')
    warnings.filterwarnings('error', category=getpass.GetPassWarning)
    state = load_state(directory)
    kinds = {'5': 'surge', '6': 'karing', '7': 'sing-box', '8': 'mihomo'}
    while True:
        print(f"\n多入口配置管理 | 节点 {len(state['nodes'])} | Mihomo 探测超时 {state['timeout_ms']}ms")
        print('1. 添加节点  2. 删除节点  3. 查看节点  4. 设置 Mihomo 检测超时')
        print('5. Surge  6. Karing 设置清单  7. F50 sing-box  8. F50 Mihomo  0. 返回')
        choice = input('请选择: ').strip()
        if choice == '0':
            return
        try:
            candidate = {'nodes': list(state['nodes']), 'timeout_ms': state['timeout_ms']}
            if choice == '1':
                name = getpass.getpass('已有代理节点名称（不是链接或凭据）: ')
                candidate['nodes'].append(name)
            elif choice == '2':
                index = int(input('节点序号: '))
                if not 1 <= index <= len(candidate['nodes']):
                    raise ValueError('无效序号')
                del candidate['nodes'][index-1]
            elif choice == '3':
                for i, name in enumerate(state['nodes'], 1):
                    print(f'{i}. {name}')
                continue
            elif choice == '4':
                candidate['timeout_ms'] = int(input('250–3000ms [1000]: ').strip() or '1000')
            elif choice in kinds:
                print(render(kinds[choice], state['nodes'], state['timeout_ms']), end='')
                print('仅供手动合并；节点必须已存在且为实际代理，未改变客户端或服务端配置。')
                continue
            else:
                continue
            save_state(directory, candidate)
            state = candidate
            print('PASS: 本地节点清单已更新；服务未修改。')
        except (ValueError, OSError, getpass.GetPassWarning):
            print('BLOCKED: 输入或状态无效；未应用代理配置。', file=sys.stderr)


if __name__ == '__main__':
    import sys
    try:
        if len(sys.argv) != 2:
            raise ValueError('需要已有的受保护状态目录')
        menu(sys.argv[1])
    except (ValueError, OSError, EOFError, KeyboardInterrupt):
        print('BLOCKED: 状态或终端不可用，未应用代理配置。', file=sys.stderr)
        sys.exit(1)
