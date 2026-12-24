import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

test('Live Activity: a button\'s failure line outlasts the page\'s next update, for its item, for a minute', { skip: process.platform !== 'darwin' }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'kinwall-activity-failure-'))
  try {
    const path = (p: string) => decodeURIComponent(new URL(p, import.meta.url).pathname)
    const binary = join(dir, 'checks')
    execFileSync('xcrun', ['swiftc', '-parse-as-library', '-module-cache-path', join(dir, 'cache'), path('../modules/kinwall-native/ios/KinwallActivityAttributes.swift'), path('./swift/activity-failure-line/main.swift'), '-o', binary], { timeout: 120000, stdio: 'pipe' })
    assert.match(execFileSync(binary, { encoding: 'utf8' }), /activity failure line checks passed/)
  } finally { rmSync(dir, { recursive: true, force: true }) }
})
