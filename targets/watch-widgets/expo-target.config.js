/** @type {import('@bacons/apple-targets/app.plugin').Config} */
module.exports = {
  type: 'watch-widget',
  name: 'KinwallWatchWidgets',
  displayName: 'Kinwall',
  bundleIdentifier: '.watchkitapp.complications',
  deploymentTarget: '10.0',
  frameworks: ['SwiftUI', 'WidgetKit', 'AppIntents', 'MapKit', 'RelevanceKit'],
  // Entitlements live in the .entitlements file beside this one: only the shared Keychain. An
  // `entitlements` object here would copy in Routine Mode's App Group, and an empty App Groups list
  // keeps the extension from launching on a Mac (the profile doesn't provision the key).
}
