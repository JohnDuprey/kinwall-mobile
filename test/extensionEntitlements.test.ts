import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
const require = createRequire(import.meta.url)
// An `entitlements` object makes @bacons/apple-targets copy in Routine Mode's App Group, and the empty
// list that blocks it is a claim the profile doesn't provision: macOS then refuses to launch the extension.
test('only the app and the widgets share the Live Activity key group', () => {
  assert.equal(require('../targets/widgets/expo-target.config.js').entitlements, undefined)
  const plist = readFileSync(new URL('../targets/widgets/KinwallWidgets.entitlements', import.meta.url), 'utf8')
  assert.match(plist, /<key>keychain-access-groups<\/key>\s*<array>\s*<string>\$\(AppIdentifierPrefix\)family\.kinwall\.shared<\/string>/)
  assert.match(plist, /<key>com\.apple\.security\.application-groups<\/key>\s*<array>\s*<string>group\.family\.kinwall\.push<\/string>\s*<\/array>/)
  assert.deepEqual(require('../app.json').expo.ios.entitlements['com.apple.security.application-groups'], ['group.family.kinwall.routine', 'group.family.kinwall.push'])
})

for (const [dir, name] of [['notifications', 'KinwallNotifications'], ['share', 'KinwallShare'], ['watch-widgets', 'KinwallWatchWidgets']]) {
  test(`${name} claims only the shared Keychain, not an App Group`, () => {
    assert.equal(require(`../targets/${dir}/expo-target.config.js`).entitlements, undefined)
    const plist = readFileSync(new URL(`../targets/${dir}/${name}.entitlements`, import.meta.url), 'utf8')
    assert.match(plist, /<key>keychain-access-groups<\/key>\s*<array>\s*<string>\$\(AppIdentifierPrefix\)family\.kinwall\.shared<\/string>/)
    assert.doesNotMatch(plist, /application-groups/)
  })
}

test('the routine shield reads the routine App Group under Family Controls, like the monitor', () => {
  const monitor = require('../targets/routine-monitor/expo-target.config.js'), shield = require('../targets/routine-shield/expo-target.config.js')
  assert.equal(shield.type, 'shield-config')
  assert.deepEqual(shield.entitlements, monitor.entitlements)
})
