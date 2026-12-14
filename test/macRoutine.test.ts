import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'

test('Mac helper: decision, simulator timer, mapping and app picker', { skip: process.platform !== 'darwin' }, () => {
  const count = Number(execFileSync('bash', ['mac/test.sh'], { encoding: 'utf8', timeout: 120000 }).match(/\b(\d+) Mac checks passed\b/)?.[1])
  assert.ok(count >= 80, `expected at least 80 Mac checks, got ${count}`)
})
