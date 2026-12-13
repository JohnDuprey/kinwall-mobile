import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'

test('Mac package verifies timestamp and hardened runtime for every architecture', () => {
  const dir = mkdtempSync(join(tmpdir(), 'kinwall-mac-signature-'))
  try {
    writeFileSync(join(dir, 'lipo'), '#!/bin/sh\necho "arm64 x86_64"\n', { mode: 0o755 })
    writeFileSync(join(dir, 'codesign'), `#!/bin/sh
if [ "$1" = --verify ]; then exit 0; fi
arch=$3
if [ "$2" = --xml ] && [ "$3" = --entitlements ]; then
  arch=$6
  if [ "$arch" = x86_64 ] && [ "$DEFECT" = entitlement ]; then
    printf '%s\n' '<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.get-task-allow</key><true/></dict></plist>'
  fi
  exit 0
fi
echo 'TeamIdentifier=ABCDE12345' >&2
if [ "$arch" = x86_64 ] && [ "$DEFECT" = runtime ]; then
  echo 'CodeDirectory v=20500 flags=0x0(none)' >&2
else
  echo 'CodeDirectory v=20500 flags=0x10000(runtime)' >&2
fi
if [ "$arch" = x86_64 ] && [ "$DEFECT" = timestamp ]; then
  echo 'Signed Time=Dec 13, 2026' >&2
else
  echo 'Timestamp=Dec 13, 2026' >&2
fi
`, { mode: 0o755 })
    const verify = (defect: string) => spawnSync('bash', ['mac/verify-signing.sh', 'fixture'], {
      env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, TEAM: 'ABCDE12345', DEFECT: defect },
      encoding: 'utf8',
    })
    const valid = verify('')
    assert.equal(valid.status, 0, valid.stderr)
    assert.match(valid.stdout, /arm64.*Timestamp=/)
    assert.match(valid.stdout, /x86_64.*Timestamp=/)
    for (const [defect, message] of [['timestamp', /secure timestamp/], ['runtime', /hardened runtime/]] as const) {
      const invalid = verify(defect)
      assert.equal(invalid.status, 1)
      assert.match(invalid.stderr, message)
    }
    if (process.platform === 'darwin') {
      const debug = verify('entitlement')
      assert.equal(debug.status, 1)
      assert.match(debug.stderr, /get-task-allow/)
    }
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
