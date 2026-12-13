import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'

test('Mac helper: decision, countdown, mapping and local allowlist', { skip: process.platform !== 'darwin' }, () => {
  assert.match(execFileSync('bash', ['mac/test.sh'], { encoding: 'utf8', timeout: 120000 }), /29 Mac checks passed/)
})
