import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('Drive sync resolves Korean paths and verifies both copied files', {
  skip: process.platform !== 'win32' ? 'Windows PowerShell required' : false
}, () => {
  const script = fileURLToPath(new URL('./governor-drive-sync.test.ps1', import.meta.url));
  const source = fileURLToPath(new URL('../local-agent/governor/GovernorDriveSync.ps1', import.meta.url));
  let output;
  try {
    output = execFileSync('powershell.exe', [
      '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'RemoteSigned',
      '-File', script, '-SourcePath', source
    ], { encoding: 'utf8', windowsHide: true, stdio: 'pipe' });
  } catch (error) {
    throw new Error('PowerShell fixture failed. stdout: ' + error.stdout + ' stderr: ' + error.stderr, { cause: error });
  }
  const result = JSON.parse(output.trim());
  assert.equal(result.total, 7);
  assert.equal(result.failed, 0);
});
