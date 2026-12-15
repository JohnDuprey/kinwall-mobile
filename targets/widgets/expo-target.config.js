/** @type {import('@bacons/apple-targets/app.plugin').Config} */
module.exports = {
  type: 'widget',
  name: 'KinwallWidgets',
  displayName: 'Kinwall',
  bundleIdentifier: '.widgets',
  deploymentTarget: '17.0',
  frameworks: ['SwiftUI', 'WidgetKit', 'AppIntents'],
  // Entitlements live in the .entitlements file beside this one: only the shared Keychain. An
  // `entitlements` object here would copy in Routine Mode's App Group, and an empty App Groups list
  // keeps the extension from launching on a Mac (the profile doesn't provision the key).
}
