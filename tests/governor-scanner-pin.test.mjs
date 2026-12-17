import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('OneShot executes only the approved scanner', {
  skip: process.platform !== 'win32' ? 'Windows PowerShell required' : false
}, () => {
  const testScript = fileURLToPath(new URL('./governor-scanner-pin.test.ps1', import.meta.url));
  const source = fileURLToPath(new URL('../local-agent/governor/ChromeExtensionGovernorOneShot.ps1', import.meta.url));
  let output;
  try {
    output = execFileSync('powershell.exe', [
      '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'RemoteSigned',
      '-File', testScript, '-SourcePath', source
    ], { encoding: 'utf8', windowsHide: true, stdio: 'pipe' });
  } catch (error) {
    throw new Error('PowerShell fixture failed. stdout: ' + error.stdout + ' stderr: ' + error.stderr, { cause: error });
  }
  const result = JSON.parse(output.trim());
  assert.equal(result.total, 7);
  assert.equal(result.failed, 0);
});
