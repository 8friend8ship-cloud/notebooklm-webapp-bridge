import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

const scanner = fileURLToPath(new URL('../local-agent/governor/scanChromeInventory.js', import.meta.url));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'governor-scanner-test-'));
after(() => fs.rmSync(root, { recursive: true, force: true }));
const profile = path.join(root, 'normal', 'Default');
const ext = path.join(profile, 'Extensions');
const id = c => c.repeat(32);
function manifest(dir, name, version, extra = {}) {
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, 'manifest.json'), JSON.stringify({ name, version, manifest_version: 3, ...extra }));
  return dir;
}
manifest(path.join(ext, id('a'), '1.0.0_0'), 'Packed', '1.0.0');
manifest(path.join(ext, id('a'), '2.0.0_0'), 'Packed', '2.0.0');
const unpacked = manifest(path.join(root, 'unpacked'), 'Unpacked', '1.2.0');
manifest(path.join(ext, id('b'), '9.9.9_0'), 'Unpacked', '9.9.9');
const conflict1 = manifest(path.join(root, 'conflict1'), 'Conflict', '1.0.0');
const conflict2 = manifest(path.join(root, 'conflict2'), 'Conflict', '2.0.0');
manifest(path.join(ext, id('d'), '3.0.0_0'), 'Missing', '3.0.0');
manifest(path.join(ext, id('e'), '4.0.0_0'), 'Disk only', '4.0.0');
const broken = manifest(path.join(root, 'broken'), 'Broken', '1.0.0', {
  background: { service_worker: 'missing.js' }
});
const writePrefs = (name, settings) => fs.writeFileSync(path.join(profile, name), JSON.stringify({ extensions: { settings } }));
writePrefs('Preferences', {
  [id('a')]: { path: id('a') + '/1.0.0_0' },
  [id('b')]: { path: unpacked },
  [id('c')]: { path: conflict1 },
  [id('d')]: { path: path.join(root, 'missing') },
  [id('f')]: { path: path.join(root, 'component'), location: 5, manifest: { name: 'Component', version: '1' } },
  [id('g')]: { path: path.join(root, 'component-conflict'), location: 5 },
  [id('h')]: { path: broken }
});
writePrefs('Secure Preferences', {
  [id('c')]: { path: conflict2 },
  [id('g')]: { path: conflict1, location: 4 }
});
const output = path.join(root, 'inventory.json');
const meta = JSON.parse(execFileSync(process.execPath, [
  scanner, '--normalRoot', path.join(root, 'normal'),
  '--dedicatedUserData', path.join(root, 'dedicated'),
  '--dedicatedExtensionRoot', path.join(root, 'absent'), '--output', output
], { encoding: 'utf8' }));
const rows = new Map(JSON.parse(fs.readFileSync(output, 'utf8')).map(row => [row.id, row]));
test('registered packed path wins over newer disk folder', () => assert.equal(rows.get(id('a')).version, '1.0.0'));
test('registered unpacked path wins over disk folder', () => {
  assert.equal(rows.get(id('b')).version, '1.2.0');
  assert.equal(rows.get(id('b')).unpacked, true);
});
test('conflicting preferences are held', () => assert.equal(rows.get(id('c')).registrationStatus, 'HOLD_REGISTERED_PATH_CONFLICT'));
test('missing registered path is held', () => assert.equal(rows.get(id('d')).registrationStatus, 'HOLD_REGISTERED_PATH_MISSING_OR_AMBIGUOUS'));
test('disk-only extension remains unverified', () => assert.equal(rows.get(id('e')).registrationStatus, 'DISK_ONLY_REGISTRATION_UNVERIFIED'));
test('browser component is observation only', () => {
  assert.equal(rows.has(id('f')), false);
  const observation = meta.browserComponentObservations.find(x => x.id === id('f'));
  assert.equal(observation.runtimeVerified, false);
  assert.equal(observation.mutationAllowed, false);
});
test('component location conflict is held', () => assert.equal(rows.get(id('g')).registrationStatus, 'HOLD_COMPONENT_LOCATION_CONFLICT'));
test('missing service worker is reported', () => {
  assert.equal(rows.get(id('h')).fileIntegrityOk, false);
  assert.ok(rows.get(id('h')).fileErrors.some(x => x.includes('missing.js')));
});
