import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

test('CryptoKit opens the shared sealed push fixtures and checks rotation and medicine', { skip: process.platform !== 'darwin' }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'kinwall-push-'))
  try {
    const binary = join(dir, 'checks')
    const fixtures = readdirSync('test/push-fixtures').filter(file => file.endsWith('.json'))
    assert.ok(fixtures.length >= 8)
    const native = 'modules/kinwall-native/ios'
    const attributes = join(dir, 'KinwallActivityAttributes.swift')
    const shims = join(dir, 'Shims.swift')
    writeFileSync(attributes, readFileSync(join(native, 'KinwallActivityAttributes.swift'), 'utf8').replace('import ActivityKit\n', ''))
    writeFileSync(shims, 'public protocol ActivityAttributes: Codable {}\nenum PushStore { static let liveEnabled = true; static func liveRing() throws -> PushRing? { nil } }\n')
    execFileSync('xcrun', ['swiftc', attributes, shims, join(native, 'SealedPush.swift'), join(native, 'SealedActivity.swift'), 'test/swift/sealed-push/main.swift', '-o', binary])
    assert.match(execFileSync(binary, fixtures.map(file => join('test/push-fixtures', file)), { encoding: 'utf8' }), /Sealed push checks passed/)
  } finally { rmSync(dir, { recursive: true, force: true }) }
})
