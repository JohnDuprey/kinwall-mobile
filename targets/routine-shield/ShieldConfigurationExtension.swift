import ManagedSettings
import ManagedSettingsUI
import UIKit

// The shield iOS shows over an app routine mode paused. It reads only the demo's flags from the
// routine App Group (modules/kinwall-native/ios/RoutineDemo.swift); a family's child gets the
// general words, since no names or chores are kept on the device.
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {
    private func shield() -> ShieldConfiguration {
        let defaults = UserDefaults(suiteName: "group.family.kinwall.routine")
        let demo = defaults?.bool(forKey: "demo.active") == true && defaults?.bool(forKey: "demo.locked") == true && defaults?.bool(forKey: "locked") != true
        return ShieldConfiguration(
            backgroundBlurStyle: .systemMaterial,
            icon: UIImage(named: "KinwallMark"),
            title: .init(text: demo ? "Maya’s apps are paused until her chores are done" : "This app is paused for now", color: .label),
            subtitle: .init(text: demo ? "This is the Kinwall demo. Finish Maya’s chores in Kinwall, or leave the demo, to open this app." : "Finish today’s chores in Kinwall to unlock it. After bedtime, it opens again tomorrow.", color: .secondaryLabel),
            primaryButtonLabel: .init(text: "OK", color: .white),
            primaryButtonBackgroundColor: UIColor(red: 0xA5 / 255, green: 0x61 / 255, blue: 0x3F / 255, alpha: 1)) // the widgets' accent
    }
    override func configuration(shielding application: Application) -> ShieldConfiguration { shield() }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { shield() }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { shield() }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { shield() }
}
