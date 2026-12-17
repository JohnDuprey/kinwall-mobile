/** Kinwall's own words on the Screen Time shield over a paused app (ShieldConfigurationExtension.swift). */
module.exports = {
  type: 'shield-config',
  name: 'KinwallRoutineShield',
  displayName: 'Kinwall routine shield',
  bundleIdentifier: '.routine-shield',
  deploymentTarget: '17.0',
  frameworks: ['ManagedSettings', 'ManagedSettingsUI'],
  entitlements: {
    'com.apple.developer.family-controls': true,
    'com.apple.security.application-groups': ['group.family.kinwall.routine'],
  },
}
