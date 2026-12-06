import AppIntents
import CoreSpotlight
import UIKit
import KinwallKit
internal import KinwallNative

/// The app delegate's calls into our native code (plugins/withKinwallNative.js adds them to the
/// generated AppDelegate): Siri's parameter lists, the reminders' buttons, a tapped Spotlight result,
/// and Handoff from the Watch.
enum AppHooks {
    /// Siri learns the family's list, store, people and chore names (SiriIntents.swift entities)
    /// for its phrases; again whenever the app comes back, since they change.
    static func launched() {
        NotificationActions.start() // the reminders' Snooze, Taken and Done
        CookingAlarms.stopIntent = { StopCookingTimerIntent(at: $0) } // a cooking alarm's Stop ends its Live Activity
        KinwallShortcuts.updateAppShortcutParameters()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            KinwallShortcuts.updateAppShortcutParameters()
        }
    }

    /// A Spotlight result (modules/kinwall-native Spotlight.swift): its identifier is the app link to
    /// open. Or the Watch's page, handed off (KinwallKit Handoff).
    static func open(_ activity: NSUserActivity) -> Bool {
        if let link = Handoff.link(type: activity.activityType, userInfo: activity.userInfo) { PendingLink.open(link); return true }
        guard activity.activityType == CSSearchableItemActionType,
              let link = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, link.hasPrefix("family.kinwall.app:/open?") else { return false }
        PendingLink.open(link)
        return true
    }
}
