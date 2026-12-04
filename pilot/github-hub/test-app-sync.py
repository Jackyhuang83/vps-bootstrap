#!/usr/bin/env python3
"""Offline scope and lifecycle tests with mock SDK and mock transport; not live auth."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

SOURCE = Path(__file__).with_name('app-sync.mjs')


def main():
    with tempfile.TemporaryDirectory(prefix='p2-auth-fixture-') as d:
        base = Path(d)
        shutil.copyfile(SOURCE, base / SOURCE.name)
        sdk = base / 'node_modules/@octokit/auth-app'
        sdk.mkdir(parents=True)
        (sdk / 'package.json').write_text('{"type":"module","exports":"./index.js"}')
        (sdk / 'index.js').write_text('''export function createAppAuth(opts) {
  if (opts.appId !== 11 || opts.installationId !== 22) throw new Error('bad ids');
  return async opts => {
    if (opts.type !== 'installation' || opts.repositoryIds.join(',') !== '33' || opts.permissions.contents !== 'read') throw new Error('scope');
    return {token:'fixture-only',expiresAt:new Date(Date.now()+3600000).toISOString(),permissions:{contents:process.env.FIXTURE_WRITE === '1' ? 'write':'read',metadata:'read'}};
  };
}''')
        bin_dir = base / 'bin'
        bin_dir.mkdir()
        gh = bin_dir / 'gh'
        gh.write_text('''#!/bin/sh
[ "$GH_TOKEN" = fixture-only ] || exit 1
[ -z "$HUB_APP_KEY_FILE" ] || exit 1
case "$*" in
  "api repos/example/pilot --jq [.id,.private] | @tsv") printf '33\\ttrue\\n';;
  "api repos/example/other --jq [.id,.private] | @tsv") printf '44\\ttrue\\n';;
  "api --method DELETE installation/token") printf revoked > "$HOME/revoked";;
  *) exit 1;;
esac
''')
        gh.chmod(0o700)
        (base / 'sync-release.sh').write_text('''#!/bin/sh
[ "$GH_TOKEN" = fixture-only ] && [ -z "$HUB_APP_KEY_FILE" ] && [ "$1" = example/pilot ]
''')
        key = base / 'fixture-key'
        key.write_text('fixture-only')
        key.chmod(0o600)
        for case in ('valid', 'wrong_repository', 'write_permission', 'unsafe_key'):
            env = os.environ.copy()
            env.update(PATH=str(bin_dir)+':'+env['PATH'], HUB_APP_ID='11', HUB_INSTALLATION_ID='22', HUB_REPOSITORY_ID='33', HUB_APP_KEY_FILE=str(key))
            if case == 'write_permission': env['FIXTURE_WRITE'] = '1'
            key.chmod(0o644 if case == 'unsafe_key' else 0o600)
            repo = 'example/other' if case == 'wrong_repository' else 'example/pilot'
            p = subprocess.run(['node', str(base / SOURCE.name), repo, 'v1.2.3', 'fixture-pub', 'fixture-stage', 'fixture-root'], env=env, capture_output=True)
            assert (p.returncode == 0) == (case == 'valid'), (case, p.returncode, p.stderr)
            assert b'fixture-only' not in p.stdout + p.stderr
            print(case + ': PASS')


if __name__ == '__main__':
    main()
