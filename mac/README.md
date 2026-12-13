# Kinwall Helper for Mac

An administrator-installed, non-sandboxed macOS 13+ Free time helper. This is a plain Xcode
project, independent of Expo. It compiles `modules/kinwall-native/ios/RoutineSchedule.swift`
directly alongside the iOS targets; there is no copied calendar implementation.

## Build and checks

```sh
mac/test.sh
xcodebuild -project mac/KinwallMac.xcodeproj -scheme KinwallMac -configuration Debug \
  -derivedDataPath /tmp/kinwall-mac CODE_SIGNING_ALLOWED=NO build
npm test
npx tsc --noEmit
```

The checked-in Xcode project needs no generator to build. After editing `project.yml`, regenerate
with `xcodegen generate --spec mac/project.yml`. An unsigned build is for compilation and the
explicit visual preview only; it cannot connect to the privileged service. Nothing in these
commands installs a launchd job or touches a paired iPhone, iPad or Android device.

## Administrator install and pairing

Use a separate test Mac with an administrator account and a **standard** child account. Never
run the installer on a development Mac merely to check a build.

1. Build a Developer ID package using the **same** `TEAM` as the existing mobile signing setup:
   `TEAM=… APP_SIGN_IDENTITY='Developer ID Application: …' PKG_SIGN_IDENTITY='Developer ID Installer: …' mac/package.sh`.
   Supply existing identities from the administrator's keychain; no signing files are committed.
   The script builds both architectures and stops on any build/signing failure. It only creates
   a local signed package; it does not notarize, upload or install it.
2. Before distribution, an authorized release operator submits the resulting pkg with
   `xcrun notarytool submit /path/Kinwall-Helper.pkg --keychain-profile PROFILE --wait`, then
   `xcrun stapler staple /path/Kinwall-Helper.pkg`, `xcrun stapler validate /path/Kinwall-Helper.pkg`
   and `spctl --assess --type install --verbose /path/Kinwall-Helper.pkg`. These are manual
   follow-up release steps, not something CI or this branch runs.
3. On the test Mac, open the notarized package and authenticate as its administrator. Install
   on the startup disk. Sign out and back in if a GUI launchd domain was not available during
   installation. Open **Kinwall Helper** from Applications in the administrator session.
4. Enter the family's HTTPS Kinwall origin. For each standard account, click **Pair account**.
   In the existing Kinwall **Settings → Family** pairing flow, approve the displayed code as
   **a kid's device**, owned by the intended child. Use the suggested “Mac name – account” name.
   A wall/grown-up pairing is rejected and its newly issued key is revoked.
5. Click **Choose allowed apps…** for that account. Choosing apps replaces the local list;
   **Use essential apps only** clears it. Finder, loginwindow, System Settings, Kinwall, and the
   helper always remain available. Neither app inventory nor allowed bundle IDs leave the Mac.
   Allow the family's browser if Kinwall is accessed through the web rather than its own app.
6. Sign into the child's standard account. The menu bar shows chores remaining or the time
   left. **Check now** refreshes the authenticated decision immediately (rate limited to five
   seconds). Parent schedule/chores editing stays in the web app.

Install the companion server PR before testing: strict older `/device` schemas reject `platform`.
Decision reads and local enforcement continue if a report fails, but Settings then lacks reports.

## What runs and where

| Component | Location / ownership |
| --- | --- |
| Root LaunchDaemon | `/Library/LaunchDaemons/family.kinwall.mac.daemon.plist` |
| Root executable | `/Library/PrivilegedHelperTools/family.kinwall.mac.daemon` |
| Per-GUI-session LaunchAgent | `/Library/LaunchAgents/family.kinwall.mac.agent.plist` |
| Menu bar / minimal admin UI | `/Applications/Kinwall Helper.app` (root-owned, not child-writable) |
| Mapping and cached decisions | `/Library/Application Support/Kinwall` (root 0700, files 0600) |
| Paired device keys | System keychain, ACL restricted to the daemon |

The daemon owns account-to-child mappings and API keys. OpenDirectory enumerates local users;
Apple's nested-group membership API checks administrators. Mapping binds both UID and account
UUID, so deleting/recreating a local account cannot inherit the old child's mapping. Admin and
unmapped sessions receive `managed:false` and the agent exits. Promotion to administrator is
**exclusion**, never tampering, and reports `authorized:false`. The administrator UI shows it.

NSXPC scopes reads to the connection's effective UID, never a client-supplied UID. Setup writes
require current administrator membership. Every message must satisfy the app's Developer ID
team and signing identifier requirement, and the app verifies the daemon's identity in return.
The team is read from each signed binary, not hard-coded or changed. The child receives no keys,
pairing tokens, sibling decisions or account inventory. Redirects are rejected to avoid sending
credentials to a different origin. HTTPS is required in v1.

Each mapped account has an independent server decision and continuous-clock anchor. Polling is
once a minute while locked and every five minutes otherwise, plus wake/session activation,
network changes and **Check now**. The live countdown uses server `checkedAt` plus
`mach_continuous_time` (including sleep), conservatively subtracting request latency. It never
uses the adjustable wall clock. Expiry is checked every second without a network request.
Optional `bonus.until` and `reason:bonus` work with old servers that omit them; a bonus cannot
extend beyond the authenticated `validUntil`. Warnings appear at 10, 5 and 1 minute, subject to
notification permission and the session's notification settings.

The shared household calendar keeps mornings and daily schedules working offline. After an
old grant expires, an allowed future window says “Free time is available” until a fresh server
check supplies a new countdown. Old chore
approvals never unlock another day. Cached policies survive a daemon restart, but an old earned
or bonus grant is never recreated after the monotonic anchor is lost: reconnect to restore it.
The restarted process uses the later of cached server time and the Mac clock for its calendar;
an administrator who changes the clock is outside the standard-child threat model.

The daemon checks every mapped UID, including switched-away logged-in sessions. Each session
agent watches its own frontmost app, Spaces and displays. When locked it **hides only** a
non-allowed frontmost app using `NSRunningApplication.hide()` and shows a full-display Kinwall
panel on each display with `canJoinAllSpaces` and `fullScreenAuxiliary`. Allowed apps dismiss the
shield; its buttons return to Kinwall or Finder. Applications are never quit, killed or closed.
Allow checks use a validated signing identifier, with Apple anchors for system exceptions and
the helper's team for Kinwall; unsigned/ad-hoc impersonations cannot claim a built-in exception.
The daemon restarts a missing agent after its heartbeat expires (normally within 10 seconds).

## Standard-account acceptance test

Use demo children Maya and Leo and a test server. Test each row before distribution:

- Pair two standard accounts; confirm distinct child-owned device rows labeled Mac in Settings.
  Try approving a wall device and confirm setup refuses it. Confirm local permissions are absent
  from network reports and no admin/sibling state is readable from a child session.
- While chores are incomplete, open a blocked app, Finder, and a locally allowed app. The blocked
  app hides, the others work, and documents remain open. Try a full-screen app, multiple Spaces,
  multiple displays, and plugging/unplugging a display while the shield is up.
- Complete chores, watch the countdown, grant optional bonus time across the cutoff, revoke it,
  and use Check now. Test notification thresholds and expired grants while offline/asleep.
- Fast-switch between Maya, Leo and the administrator. Decisions remain independent; no agent
  runs in the administrator or an unmapped session. Promote a mapped account and confirm the
  shield disappears, Settings receives `authorized:false`, and local setup explains exclusion.
- Force-quit the agent. Confirm root restarts it, including after Login Items is disabled.
  Try editing root files and reading the paired credential from the standard account; both
  must fail. Reboot offline; old earned/bonus time must stay locked until a fresh decision.
- Stop managing this device from Kinwall. Its next response releases restrictions and reports
  the enrollment revision with `authorized:false, locked:false`. Re-enable it and test again.
- Unpair locally and confirm server key revocation. If offline or the key was already revoked,
  local management is still removed; remove any remaining key in Kinwall Settings when online. Confirm the other sibling remains managed.

## Accepted gaps and follow-ups

Hide-only is cooperative enforcement: background audio keeps playing, apps may briefly appear
before they hide, and force-quitting the agent creates a short shield gap until restart. Apps
can resist hiding or unhide themselves; repeated checks do not make this a security boundary.
The root daemon supervises the session agent; it cannot draw a shield or hide GUI apps while
that agent is absent. The helper never claims app termination or kernel-level execution denial.

Browsers that are allowed can access any site; no website filtering ships. A child with the
administrator password, Recovery access, another unmanaged account, or an allowed app capable
of running scripts can bypass this policy. Disable Guest, use FileVault, and protect administrator
credentials on a managed test Mac. macOS Login Items behavior, notifications, package ACLs,
fast switching, multiple Spaces/full-screen behavior, and restart timing require real hardware QA.

Follow-ups: Endpoint Security, website filtering, selected-app lists, MDM profiles, APNs refresh,
and Sparkle auto-update. v1 always uses **all apps except the Mac's local allowlist**, independent
of the iOS selected-app setting. Manual notarized packages are the update path.

## Visual preview

The committed [shield preview](Screenshots/shield.png) and [menu-bar countdown](Screenshots/menu-bar.png)
use fictional sample chores. They were rendered with the actual native views/button, without
installing a daemon or pairing any device. To regenerate safely from an unsigned build:

```sh
KINWALL_PREVIEW_OUT=/tmp/kinwall-mac-preview \
  '/tmp/kinwall-mac/Build/Products/Debug/Kinwall Helper.app/Contents/MacOS/Kinwall Helper' --render-preview
```

This draws the shield offscreen and briefly creates a menu-bar item, then exits. `--preview`
instead opens the interactive full-display shield with sample data and no enforcement or server
connection; use **Quit preview** in its menu to leave it. Neither mode verifies Spaces or installed
standard-account enforcement. The native UI uses system typography, semantic colors, SF Symbols,
and standard keyboard-accessible controls, preserving the app's restrained interface.
