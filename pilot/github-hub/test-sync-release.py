#!/usr/bin/env python3
"""Offline adapter tests: mock only gh transport; use actual OpenSSL and coreutils."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

SCRIPT = Path(__file__).with_name('sync-release.sh')


def run(*args, **kw):
    return subprocess.run(args, check=True, stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL, **kw)


def main():
    with tempfile.TemporaryDirectory(prefix='p2-fixture-') as d:
        base = Path(d)
        key, pub = base / 'fixture.pem', base / 'public.pem'
        run('openssl', 'genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048', '-out', str(key))
        run('openssl', 'pkey', '-in', str(key), '-pubout', '-out', str(pub))
        bin_dir = base / 'bin'
        bin_dir.mkdir()
        gh = bin_dir / 'gh'
        gh.write_text('''#!/usr/bin/env python3
import os, shutil, sys
from pathlib import Path
args = sys.argv[1:]
assert args[:3] == ['release', 'download', 'v1.2.3']
assert args[args.index('--repo')+1] == 'example/pilot'
assert os.environ['GH_PROMPT_DISABLED'] == '1'
assert Path(os.environ['GH_CONFIG_DIR']).is_dir()
for i, arg in enumerate(args):
    if arg == '--pattern':
        name = args[i+1]
        if os.environ.get('FIXTURE_INTERRUPT') == '1' and name == 'install.sh':
            sys.exit(1)
        shutil.copyfile(Path(os.environ['FIXTURE_DIR']) / name, Path(args[args.index('--dir')+1]) / name)
''')
        gh.chmod(0o700)
        for case in ('valid', 'wrong_project', 'wrong_version', 'tampered_asset', 'bad_signature', 'missing_signature', 'interrupted', 'path_traversal', 'missing_auth', 'existing_release'):
            case_dir = base / case
            source = case_dir / 'source'
            stage = case_dir / 'stage'
            root = case_dir / 'origin'
            dest = root / 'example/pilot/v1.2.3'
            for p in (source, stage, dest.parent):
                p.mkdir(parents=True)
            payload = b'#!/bin/sh\nprintf fixture\\n\n'
            (source / 'install.sh').write_bytes(payload)
            manifest = {'schema': 1, 'project': 'example/pilot', 'version': 'v1.2.3', 'asset': 'install.sh', 'sha256': hashlib.sha256(payload).hexdigest()}
            if case == 'wrong_project': manifest['project'] = 'example/other'
            if case == 'wrong_version': manifest['version'] = 'v9.9.9'
            if case == 'path_traversal': manifest['asset'] = '../install.sh'
            (source / 'manifest.json').write_text(json.dumps(manifest) + '\n')
            run('openssl', 'dgst', '-sha256', '-sign', str(key), '-out', str(source / 'manifest.sig'), str(source / 'manifest.json'))
            if case == 'tampered_asset': (source / 'install.sh').write_bytes(b'changed')
            if case == 'bad_signature': (source / 'manifest.json').write_text('{}')
            if case == 'missing_signature': (source / 'manifest.sig').unlink()
            if case == 'existing_release':
                dest.mkdir(); (dest / 'sentinel').write_text('unchanged')
            env = os.environ.copy()
            env.update(PATH=str(bin_dir) + ':' + env['PATH'], FIXTURE_DIR=str(source), GH_TOKEN='fixture-only')
            if case == 'interrupted': env['FIXTURE_INTERRUPT'] = '1'
            if case == 'missing_auth': env.pop('GH_TOKEN', None)
            p = subprocess.run(['bash', str(SCRIPT), 'example/pilot', 'v1.2.3', str(pub), str(stage), str(root)], env=env, capture_output=True)
            if case == 'valid':
                assert p.returncode == 0, p.stderr.decode()
                assert (dest / 'install.sh').read_bytes() == payload
                assert (dest / 'install.sh').stat().st_mode & 0o777 == 0o444
            elif case == 'existing_release':
                assert p.returncode != 0 and (dest / 'sentinel').read_text() == 'unchanged'
            else:
                assert p.returncode != 0 and not dest.exists(), case
            assert not list(stage.glob('sync.*')), case
            assert b'fixture-only' not in p.stdout + p.stderr
            print(case + ': PASS')


if __name__ == '__main__':
    main()
