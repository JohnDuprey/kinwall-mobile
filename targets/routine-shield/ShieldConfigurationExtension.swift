import ManagedSettings
import ManagedSettingsUI
import UIKit

// The shield iOS shows over an app routine mode paused. It reads only the demo's flags from the
// routine App Group (modules/kinwall-native/ios/RoutineDemo.swift); a family's child gets the
// general words, since no names or chores are kept on the device.
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {
    // Kinwall's own colors (app.json, the app icon): navy and blue, on the light or dark screen.
    // Contrast is checked in test/routineShield.test.ts (WCAG AA for the button label).
    static let navy = 0x123857, blue = 0x4C9FE1, night = 0x0B1622
    static func color(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    private func shield() -> ShieldConfiguration {
        let defaults = UserDefaults(suiteName: "group.family.kinwall.routine")
        let demo = defaults?.bool(forKey: "demo.active") == true && defaults?.bool(forKey: "demo.locked") == true && defaults?.bool(forKey: "locked") != true
        // The shield is drawn in another process from a flattened copy, so the icon and Kinwall's
        // colors are picked for the screen's appearance here; the system colors adapt by themselves.
        let dark = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        return ShieldConfiguration(
            backgroundBlurStyle: .systemMaterial,
            icon: Self.mark(traits),
            title: .init(text: demo ? "Maya’s apps are paused until her chores are done" : "This app is paused for now", color: .label),
            subtitle: .init(text: demo ? "This is the Kinwall demo. Finish Maya’s chores in Kinwall, or leave the demo, to open this app." : "Finish today’s chores in Kinwall to unlock it. After bedtime, it opens again tomorrow.", color: .secondaryLabel),
            primaryButtonLabel: .init(text: "OK", color: dark ? Self.color(Self.night) : .white),
            primaryButtonBackgroundColor: Self.color(dark ? Self.blue : Self.navy))
    }
    /** The mark for this appearance (light braces on dark screens), drawn flat so it can't fall back to the light one. */
    private static func mark(_ traits: UITraitCollection) -> UIImage? {
        guard let image = UIImage(named: "KinwallMark", in: nil, compatibleWith: traits) else { return nil }
        let size = CGSize(width: 120, height: 120 * image.size.height / max(image.size.width, 1))
        return UIGraphicsImageRenderer(size: size, format: UIGraphicsImageRendererFormat(for: traits)).image { _ in
            traits.performAsCurrent { image.draw(in: CGRect(origin: .zero, size: size)) }
        }
    }
    override func configuration(shielding application: Application) -> ShieldConfiguration { shield() }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { shield() }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { shield() }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { shield() }
}
