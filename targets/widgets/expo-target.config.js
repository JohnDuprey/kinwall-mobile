/** @type {import('@bacons/apple-targets/app.plugin').Config} */
module.exports = {
  type: 'widget',
  name: 'KinwallWidgets',
  displayName: 'Kinwall',
  bundleIdentifier: '.widgets',
  deploymentTarget: '17.0',
  frameworks: ['SwiftUI', 'WidgetKit', 'AppIntents'],
  // Entitlements live in the .entitlements file beside this one: the shared Keychain and the group
  // holding the Live Activity key. An `entitlements` object here would copy in Routine Mode's App
  // Group too.
}
