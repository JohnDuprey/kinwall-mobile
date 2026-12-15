import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
const require = createRequire(import.meta.url)
// An `entitlements` object makes @bacons/apple-targets copy in Routine Mode's App Group, and the empty
// list that blocks it is a claim the profile doesn't provision: macOS then refuses to launch the extension.
for (const [dir, name] of [['widgets', 'KinwallWidgets'], ['share', 'KinwallShare'], ['watch-widgets', 'KinwallWatchWidgets']]) {
  test(`${name} claims only the shared Keychain, not an App Group`, () => {
    assert.equal(require(`../targets/${dir}/expo-target.config.js`).entitlements, undefined)
    const plist = readFileSync(new URL(`../targets/${dir}/${name}.entitlements`, import.meta.url), 'utf8')
    assert.match(plist, /<key>keychain-access-groups<\/key>\s*<array>\s*<string>\$\(AppIdentifierPrefix\)family\.kinwall\.shared<\/string>/)
    assert.doesNotMatch(plist, /application-groups/)
  })
}
