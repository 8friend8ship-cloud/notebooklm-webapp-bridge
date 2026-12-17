import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('OneShot preserves inventory rows and rejects invalid JSON', {
  skip: process.platform !== 'win32' ? 'Windows PowerShell required' : false
}, () => {
  const testScript = fileURLToPath(new URL('./governor-oneshot-inventory.test.ps1', import.meta.url));
  const source = fileURLToPath(new URL('../local-agent/governor/ChromeExtensionGovernorOneShot.ps1', import.meta.url));
  const output = execFileSync('powershell.exe', [
    '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'RemoteSigned',
    '-File', testScript, '-SourcePath', source
  ], { encoding: 'utf8', windowsHide: true });
  const result = JSON.parse(output.trim());
  assert.equal(result.total, 5);
  assert.equal(result.failed, 0);
});
