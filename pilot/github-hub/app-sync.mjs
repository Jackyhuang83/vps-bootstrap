// Private pilot adapter: delegate authentication to the official Octokit SDK.
import { createAppAuth } from '@octokit/auth-app';
import { constants, openSync, fstatSync, readFileSync, closeSync, mkdtempSync, rmSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

function positiveId(name) {
  const n = Number(process.env[name]);
  if (!Number.isSafeInteger(n) || n <= 0) throw new Error('invalid identifier');
  return n;
}
function readProtectedKey(path) {
  const fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const s = fstatSync(fd);
    if (!s.isFile() || (s.mode & 0o077) !== 0 || s.uid !== process.getuid()) throw new Error('unsafe key file');
    return readFileSync(fd, 'utf8');
  } finally { closeSync(fd); }
}
async function main() {
  const args = process.argv.slice(2);
  if (args.length !== 5 || !/^[A-Za-z0-9_-]+\/[A-Za-z0-9][A-Za-z0-9_.-]*$/.test(args[0]) || !/^v\d+\.\d+\.\d+$/.test(args[1])) throw new Error('invalid arguments');
  const appId = positiveId('HUB_APP_ID');
  const installationId = positiveId('HUB_INSTALLATION_ID');
  const repoId = positiveId('HUB_REPOSITORY_ID');
  const privateKey = readProtectedKey(process.env.HUB_APP_KEY_FILE);
  const config = mkdtempSync(join(tmpdir(), 'hub-gh-'));
  const env = { PATH: process.env.PATH, HOME: config, GH_CONFIG_DIR: config, GH_HOST: 'github.com', GH_PROMPT_DISABLED: '1' };
  let minted = false;
  try {
    const auth = createAppAuth({ appId, installationId, privateKey });
    const grant = await auth({ type: 'installation', repositoryIds: [repoId], permissions: { contents: 'read' } });
    if (typeof grant.token !== 'string' || !grant.token) throw new Error('missing token');
    env.GH_TOKEN = grant.token;
    minted = true;
    const expiry = Date.parse(grant.expiresAt);
    if (!Number.isFinite(expiry) || expiry <= Date.now() || expiry > Date.now() + 3660000) throw new Error('invalid expiry');
    if (grant.permissions?.contents !== 'read' || Object.entries(grant.permissions).some(([name, value]) => !['contents', 'metadata'].includes(name) || value !== 'read')) throw new Error('unexpected permissions');
    const check = spawnSync('gh', ['api', 'repos/' + args[0], '--jq', '[.id,.private] | @tsv'], { env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    if (check.status !== 0 || check.stdout.trim() !== `${repoId}\ttrue`) throw new Error('repository mismatch');
    const result = spawnSync('bash', [join(dirname(fileURLToPath(import.meta.url)), 'sync-release.sh'), ...args], { env, stdio: ['ignore', 'ignore', 'ignore'] });
    if (result.status !== 0) throw new Error('synchronization failed');
    console.log('private release synchronized');
  } finally {
    if (minted) {
      const revoke = spawnSync('gh', ['api', '--method', 'DELETE', 'installation/token'], { env, stdio: 'ignore' });
      delete env.GH_TOKEN;
      if (revoke.status !== 0) { console.error('installation token revocation not confirmed'); process.exitCode = 1; }
    }
    rmSync(config, { recursive: true, force: true });
  }
}
main().catch(() => { console.error('private release synchronization failed'); process.exitCode = 1; });
