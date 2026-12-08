// Publishes the staged Android release to the `apk` branch on GitHub as its only commit, replacing the previous
// one, so the repository always holds just the latest APK. The cPanel build takes the APK from that branch.
//   node scripts/publish-apk.mjs        (after scripts/stage-android-release.ps1)
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const root = join(import.meta.dirname, '..');
const publicDir = join(root, 'apps', 'web', 'public');
const release = JSON.parse(readFileSync(join(publicDir, 'android-release.json'), 'utf8'));
const apk = readFileSync(join(publicDir, 'Talkie.apk'));
if (release.sizeBytes !== apk.length || release.sha256 !== createHash('sha256').update(apk).digest('hex')) {
  throw new Error('apps/web/public/Talkie.apk does not match android-release.json. Stage the release first.');
}

const git = (args, cwd = root) => execFileSync('git', args, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] }).trim();
const remote = git(['remote', 'get-url', 'origin']);
const name = git(['config', 'user.name']);
const email = git(['config', 'user.email']);

const dir = mkdtempSync(join(tmpdir(), 'talkie-apk-'));
try {
  git(['init', '--quiet', '-b', 'apk'], dir);
  copyFileSync(join(publicDir, 'Talkie.apk'), join(dir, 'Talkie.apk'));
  git(['add', 'Talkie.apk'], dir);
  git(['-c', `user.name=${name}`, '-c', `user.email=${email}`, 'commit', '--quiet', '-m', `Talkie for Android ${release.versionName ?? ''} (build ${release.version})`.replace('  ', ' ')], dir);
  git(['push', '--quiet', '--force', remote, 'apk:apk'], dir);
  console.log(`Published build ${release.version} to the apk branch (the previous APK is gone from it).`);
} finally {
  rmSync(dir, { recursive: true, force: true });
}
