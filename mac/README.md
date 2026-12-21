# Kinwall Helper for Mac

Kinwall Helper brings routine mode to a Mac: while a child's Free time is locked (chores not done,
or bedtime), it hides the apps they open and shows a Kinwall shield instead, and a menu-bar
countdown shows how much Free time is left. It works with the same chores, schedule and decision as
routine mode on iPhone and iPad ([ROUTINE-MODE.md](../docs/ROUTINE-MODE.md)). A Mac administrator
installs it, and each child uses a standard (non-administrator) macOS account.

It runs on macOS 13 or later, outside the App Sandbox. It's a plain Xcode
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

The checked-in Xcode project needs no generator to build. It's described by `mac/project.yml`
(the Mac helper still uses XcodeGen, unlike the iOS app); after editing that file, regenerate with
`xcodegen generate --spec mac/project.yml`. An unsigned build is for compilation and the
explicit visual preview only; it cannot connect to the privileged service. Nothing in these
commands installs a launchd job or touches a paired iPhone, iPad or Android device.

## Package releases

Release Please calls [Mac Helper package](../.github/workflows/mac-pkg.yml) for each release.
It builds a universal package, signs it with Developer ID, submits it to Apple, and staples and
verifies the ticket. The resulting `Kinwall-Helper-<version>.pkg` is attached to the GitHub Release.

To make a test package, open **Actions → Mac Helper package → Run workflow**, choose the branch
and leave the tag empty. Download the **Kinwall-Helper.pkg** artifact and extract the package from
the downloaded archive. To rebuild an existing release asset, enter its exact `vX.Y.Z` tag.
The workflow uses the same signed runner labels as TestFlight. It defaults to ARM with Xcode 27.
Select **intel** when dispatching if the ARM runner is unavailable. Set the repository variable
`MAC_PKG_RUNNER=intel` to use the Intel runner for release calls.

### Release environment setup

Keep the following secrets in GitHub's `release` environment. The workflow skips with a notice
if any are missing. Restrict this environment to branches and tags trusted to sign releases.
Branch dispatches need access to that environment to produce a package.

| Secret | Value |
| --- | --- |
| `MAC_DEVELOPER_ID_P12_BASE64` | One base64-encoded PKCS#12 file with both Developer ID identities and their private keys |
| `MAC_DEVELOPER_ID_P12_PASSWORD` | The password chosen when exporting the PKCS#12 file |
| `APPLE_TEAM_ID` | The existing Apple Developer team ID used by TestFlight |
| `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` | The existing TestFlight App Store Connect team API key contents, key ID and issuer ID |

The Apple Developer **Account Holder** creates the two certificates for this team. On the Mac
that will hold the private keys, generate certificate signing requests in Keychain Access using
**Certificate Assistant → Request a Certificate From a Certificate Authority**, saving each
request to disk. In [Apple Developer Certificates](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/),
create **Developer ID Application** and **Developer ID Installer**, uploading the matching
request for each. Download and open both certificates on the Mac where the requests were created.

In Keychain Access, open **My Certificates** and confirm that each certificate expands to show
its private key. Select both certificate entries together and use **File → Export Items** to
export a single **Personal Information Exchange (.p12)** file with a password. Encode the file
into the secret with `base64 -i /path/to/kinwall-developer-id.p12 | gh secret set MAC_DEVELOPER_ID_P12_BASE64 --env release`.
Set the password secret separately. Keep the export and credentials out of the repository.

### Manual package fallback

Use the existing Apple team and Developer ID identities on a Mac with Xcode and Node installed.
The package script verifies the app seal and checks each architecture of every bundled Mach-O
and the daemon for the expected team, a secure timestamp, hardened runtime, and absence of
the debug `get-task-allow` entitlement and the restricted `com.apple.application-identifier`
entitlement, which would need an embedded provisioning profile. It then records 755 directories,
644 files and 755 executables owned by `root:wheel`, whatever the umask, sets
`overwrite-permissions="false"` ([PackageInfo](Packaging/PackageInfo)) so Installer leaves
existing `/Applications` and `/Library` directories alone, and runs `mac/check-pkg.sh`, which
expands the package and fails on any other mode or owner. A failing check stops packaging.
CI runs the same payload check with `umask 077 && ADHOC=1 mac/package.sh /tmp/kinwall-mac-adhoc.pkg`,
which builds an ad-hoc signed, unsigned package that must never be distributed. On a rejected submission,
the Actions run prints Apple's notarization log when the service makes it available.

```sh
TEAM=… APP_SIGN_IDENTITY='Developer ID Application: …' \
  PKG_SIGN_IDENTITY='Developer ID Installer: …' mac/package.sh /tmp/Kinwall-Helper.pkg
xcrun notarytool submit /tmp/Kinwall-Helper.pkg --keychain-profile PROFILE --wait
xcrun stapler staple /tmp/Kinwall-Helper.pkg
xcrun stapler validate /tmp/Kinwall-Helper.pkg
spctl --assess --type install --verbose /tmp/Kinwall-Helper.pkg
```

Use a configured notarytool keychain profile and confirm Apple accepted the submission before
stapling. [Apple notarization guide](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## Try it locally

From the repository root, with Xcode installed, build and run an unsigned Debug app:

```sh
xcodebuild -project mac/KinwallMac.xcodeproj -scheme KinwallMac \
  -configuration Debug -derivedDataPath /tmp/kinwall-mac-simulator \
  CODE_SIGNING_ALLOWED=NO build
"/tmp/kinwall-mac-simulator/Build/Products/Debug/Kinwall Helper.app/Contents/MacOS/Kinwall Helper" --simulate
```

No package installation, daemon, pairing, server or administrator password is needed. The same
`--simulate` mode works in Release. The helper's own **Simulator** window (not Xcode's iOS
Simulator) drives the shipping menu bar and shield
with fictional Maya/Leo data. Choose **Chores left**, **Waiting for a grown-up**, **Free time earned**,
**Bonus time added (+15)**, the **10/5/1-minute warnings**, **Free time ended**, or **Bedtime**.
Bonus adds 15 minutes to the current countdown; choosing it while locked starts an 11-minute
grant plus the bonus. At **60×**, the 11-minute earned countdown finishes in 11 seconds; **1×** and
**10×** are also available. A warning scenario starts one simulated second above its threshold.
Warnings use real macOS notifications when permitted, and also appear in the Simulator window.

To check automatic presentation without opening a blocked app, choose **Free time earned**,
then **Bedtime** or **Free time ended** while the Simulator stays in front. The shield appears
on every display. Choose **Free time ended**, then **Bedtime** while it is visible to check
that the title updates in place.

While locked, opening a blocked app in your own session hides it and shows the real shield.
**Show shield** lets you inspect it directly. Apps are never quit or killed. Finder, System
Settings, Kinwall and the helper always remain available; Terminal and Xcode are selected by
default. **Edit allowed apps…** opens the same picker as Settings, using your own installed apps.
The demo **Copy from Leo** action adds Preview. Changes affect only this run.

Choose **End simulation** in the window or menu bar, close the Simulator window, or press **Esc**
or **⌘⌥Q** on the shield. Ending removes the overlays and unhides every still-running app that
this simulation hid; apps that were already hidden stay hidden. Nothing is written to the daemon
or to an installed child account. The signed-app identity checks are the same as installed mode,
so an unsigned app cannot claim a built-in Kinwall or Apple exception.

[All simulator scenarios](Screenshots/simulation/) · [App picker, light](Screenshots/allowed-apps-light.png) ·
[App picker, dark](Screenshots/allowed-apps-dark.png).

### How the shield behaves

The shield keeps one native panel per display and updates its content in place. Repeated timer,
activation and Spaces events leave unchanged panels alone; display resizing updates their frames.
Activation bursts are coalesced for 150 ms. Each new lock (including the first known locked
state, routine start with chores left, Free time ending, and bedtime) shows the full shield once
on every display, whatever app is in front. After an intentional dismissal, polling and changes
to the lock reason leave allowed apps usable; an unlock followed by another lock shows it again.
A changed lock reason updates a visible shield in place. Incidental activations of Finder or
the helper after a blocked app hides cannot dismiss the shield. Use the shield's **Open Finder** or allowed-app
buttons (or **Simulator…** in the menu) to dismiss it intentionally. **Open Kinwall** opens the
installed app above a backdrop while locked. The backdrop sits above the desktop and below app
windows; clicking it returns to Kinwall, so a stray desktop click doesn't take the child away.
Open Kinwall hides other regular apps' windows (and the Simulator window) first, so they cannot
sit above the backdrop. Apps are never quit. Ending simulation restores apps hidden by this run;
apps that were already hidden stay hidden. A stray Finder activation keeps the backdrop and
hides Finder's windows again. **Open Finder** removes it intentionally, as does opening another
allowed app; a blocked app restores the shield.
This uses only the helper's own windows and needs no Accessibility permission. Unlocking and
ending simulation also dismiss it; hidden apps remain hidden until you reopen them or end simulation.

### Shield stability checks

`mac/test.sh` covers the enforcement state machine, including 100 duplicate activations. For the
native panel-lifetime regression, run this in a logged-in GUI session:

```sh
mac/test-shield.sh
```

It briefly shows test panels without hiding other apps or connecting to a service, and verifies
that 100 identical updates, 20 changed states, and hide/show retain the same native window IDs,
that a child's shield has no exit key, and that **Esc** and **⌘W** close a preview.
See [live GUI evidence](Screenshots/flicker/README.md) for before/after traces and frames.

### Choose allowed apps

In the administrator window, choose **Edit allowed apps…** for a paired child account. The sheet
lists apps from `/Applications`, `/System/Applications`, `/Applications/Utilities`, and that
child account's `~/Applications` when readable. Search by app name and tick the apps to keep
available. **Always available** apps are checked and disabled. Installed schoolwork apps appear
under **Suggested**, with no automatic selections. The selected count excludes always-available
apps. Existing selections, including unavailable apps, remain until explicitly unchecked.

**Add other app…** adds to the selection. If another child account is paired, **Copy from…** adds
its choices without clearing yours. **Save** stores the bundle IDs through the existing local
allowlist operation; **Cancel** discards the draft. The account row shows names and icons for
its first four selections, followed by **+N more**. App inventory and allowlists stay on the Mac.

## Administrator install and pairing

Use a separate test Mac with an administrator account and a **standard** child account.
Download the notarized package from the workflow or the GitHub Release. The helper needs Kinwall
server 1.6.0 or later: older servers reject its device reports (decisions and local enforcement
still work, but Settings shows no reports for the Mac).

1. On the test Mac, open the notarized package and authenticate as its administrator. Install
   on the startup disk. Sign out and back in if a GUI launchd domain was not available during
   installation. Open **Kinwall Helper** from Applications in the administrator session.
2. Enter the family's HTTPS Kinwall address. For each standard account, click **Pair account**.
   In Kinwall on a parent's device, open **Settings → Access → Paired devices → Add a device with
   a code**, enter the displayed code, and under **Who uses this device?** pick the intended child
   (a kid's device). Use the suggested “Mac name – account” name.
   A wall/grown-up pairing is rejected and its newly issued key is revoked.
3. Click **Edit allowed apps…** for that account. Save the checked apps in the searchable sheet;
   **Use essential apps only** clears it. Finder, loginwindow, System Settings, Kinwall, and the
   helper always remain available. Neither app inventory nor allowed bundle IDs leave the Mac.
   Allow the family's browser if Kinwall is accessed through the web rather than its own app.
4. Sign into the child's standard account. The menu bar shows chores remaining or the time
   left. **Check now** refreshes the authenticated decision immediately (rate limited to five
   seconds). Parent schedule/chores editing stays in the web app.

### Preview the lock screen

To see what a child sees when Free time is locked, click **Preview lock screen** under a paired
child account. If no child is paired yet, the button sits next to **Refresh accounts** and uses
sample chores. The shield covers every display exactly as it does for the child, with a
**Preview** badge and a **Close preview** button; **Esc** and **⌘W** also close it, and so do the
shield's own buttons.

The preview reads the child's current state from the helper service. If the child's shield is up
now, you see their real chores, **Waiting for a grown-up**, or **Free time is over**. Otherwise,
or if the service has no answer yet, it shows sample chores. The arrow beside the button shows
**Chores left**, **Waiting for a grown-up**, **Free time ended** or **Bedtime**; a message that
doesn't match the child's state right now uses sample chores and the child's allowed apps.

A preview hides no apps, locks nothing, sends nothing to Kinwall and leaves the child's session
alone. The service's read-only `preview` request is refused for standard accounts.

[Settings](Screenshots/preview/settings.png) · [Settings, dark](Screenshots/preview/settings-dark.png) ·
[Chores left](Screenshots/preview/chores.png) · [Chores left, dark](Screenshots/preview/chores-dark.png) ·
[Waiting](Screenshots/preview/waiting.png) · [Free time ended](Screenshots/preview/ended.png) ·
[Bedtime](Screenshots/preview/bedtime.png)

### Quit or uninstall

**Quit Kinwall Helper** (or **⌘Q**, or **⌘W** to close the window) closes this settings window
only. The service keeps running and children's Free time stays on.

**Uninstall Kinwall Helper…**, at the bottom of the window, removes everything after you
confirm. The service accepts it only from a Mac administrator account, like every setup change.
It unpairs every child and revokes their device keys in Kinwall; if Kinwall can't be reached it
carries on and says so, and you remove those keys in **Settings → Family** later. Then the
packaged `/Library/PrivilegedHelperTools/family.kinwall.mac.uninstall` script, started by the
service in its own session, stops the menu bar app in every signed-in account and removes the
app, the LaunchAgent, the LaunchDaemon and its executable, `/Library/Application Support/Kinwall`,
the paired keys in the System keychain and the package receipt. It stops the service last.

[Settings](Screenshots/uninstall/settings.png) · [Confirmation](Screenshots/uninstall/confirm.png)

If the app or service is already damaged, remove it by hand in Terminal as an administrator.
Unpair the child devices in Kinwall **Settings → Family** first, since this can't revoke keys:

```sh
for uid in $(dscl . -list /Users UniqueID | awk '$2 >= 501 && $2 < 65534 {print $2}'); do
  sudo launchctl bootout "gui/$uid/family.kinwall.mac.agent" 2>/dev/null
done
sudo launchctl bootout system/family.kinwall.mac.daemon
sudo rm -rf '/Applications/Kinwall Helper.app' '/Library/Application Support/Kinwall'
sudo rm -f /Library/LaunchAgents/family.kinwall.mac.agent.plist /Library/LaunchDaemons/family.kinwall.mac.daemon.plist \
  /Library/PrivilegedHelperTools/family.kinwall.mac.daemon /Library/PrivilegedHelperTools/family.kinwall.mac.uninstall
while sudo security delete-generic-password -s family.kinwall.mac.daemon /Library/Keychains/System.keychain >/dev/null 2>&1; do :; done
sudo pkgutil --forget family.kinwall.mac.pkg
```

### Repair a Mac that installed the 1.5.0 package

The 1.5.0 package recorded owner-only modes, so macOS reports Kinwall Helper as damaged and may
have applied `drwx------` to the folders it installs into. In Terminal as an administrator, make
the installed files readable again and check the parent folders:

```sh
sudo chmod -R a+rX '/Applications/Kinwall Helper.app'
sudo chmod 755 /Library/PrivilegedHelperTools/family.kinwall.mac.daemon
sudo chmod 644 /Library/LaunchDaemons/family.kinwall.mac.daemon.plist /Library/LaunchAgents/family.kinwall.mac.agent.plist
ls -ld /Applications /Library /Library/LaunchAgents /Library/LaunchDaemons /Library/PrivilegedHelperTools
```

macOS defaults are `drwxrwxr-x root admin` for `/Applications`, `drwxr-xr-x root wheel` for
`/Library`, `/Library/LaunchAgents` and `/Library/LaunchDaemons`, and `drwxr-xr-t root wheel`
for `/Library/PrivilegedHelperTools`. Restore any that differ:

```sh
sudo chown root:admin /Applications && sudo chmod 775 /Applications
sudo chown root:wheel /Library /Library/LaunchAgents /Library/LaunchDaemons /Library/PrivilegedHelperTools
sudo chmod 755 /Library /Library/LaunchAgents /Library/LaunchDaemons
sudo chmod 1755 /Library/PrivilegedHelperTools
```

Then install the fixed package over it, which also replaces the 1.5.0 daemon signed with the
restricted entitlement. Pairing and allowed apps are kept.

## What runs and where

| Component | Location / ownership |
| --- | --- |
| Root LaunchDaemon | `/Library/LaunchDaemons/family.kinwall.mac.daemon.plist` |
| Root executable | `/Library/PrivilegedHelperTools/family.kinwall.mac.daemon` |
| Uninstall script, started only by the daemon | `/Library/PrivilegedHelperTools/family.kinwall.mac.uninstall` |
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
approvals never unlock another day.

Losing the internet changes nothing the child sees: the daemon keeps its last server decision
(schedule, bedtime, chores, earned or bonus countdown) and the allowlist is local, so the
countdown keeps running and locks at the cached expiry or bedtime. The daemon saves that decision
with its continuous-clock reading and boot session to `/Library/Application Support/Kinwall`, so
a daemon restart in the same boot, offline, keeps the countdown. After the Mac restarts the anchor
is gone: the cached calendar still applies, but an old earned or bonus grant is never recreated;
reconnect to restore it. The restored calendar uses the later of cached server time and the Mac
clock; an administrator who changes the clock is outside the standard-child threat model. If
this account has never had a successful check, it stays locked on “Checking Free time…”.

If the agent can't reach the daemon, it keeps the last state it received: a lock stays as it
was and a countdown keeps running to its known end, then locks. An unlock with no known end
locks at once.

The daemon checks every mapped UID, including switched-away logged-in sessions. Each session
agent watches its own frontmost app, Spaces and displays. A new lock presents the shield once,
including when Finder, Kinwall, or an allowed app is in front. When locked it **hides only** a
non-allowed frontmost app using `NSRunningApplication.hide()` and shows a full-display Kinwall
panel on each display with `canJoinAllSpaces` and `fullScreenAuxiliary`. The shield buttons
return to Kinwall, Finder or an allowed app; incidental activations do not dismiss it. Applications are never quit, killed or closed.
Allow checks use a validated signing identifier, with Apple anchors for system exceptions and
the helper's team for Kinwall; unsigned/ad-hoc impersonations cannot claim a built-in exception.
Kinwall's iPhone/iPad app (`family.kinwall.app`) must have an Apple-anchored signature and a
signing-info TeamIdentifier matching the helper's own team. This accepts Developer ID, TestFlight
and App Store builds, including Apple's re-signed certificates. The helper and daemon's XPC
checks still require the team's certificate leaf OU.
If the app isn't installed, **Open Kinwall** opens the web URL only when the default browser is
allowed. Otherwise the shield and menu say **Add your browser to allowed apps to use Kinwall on
the web.** Browsers keep their normal window behavior; the backdrop is only for the installed app.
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
  and use Check now. Test notification thresholds and expired grants while offline/asleep, and
  restart the daemon offline mid-countdown: the countdown must continue and lock on time.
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
of the iOS selected-app setting. Download newer notarized packages from GitHub Releases to update.

## Visual preview

The committed [shield preview](Screenshots/shield.png) and [menu-bar countdown](Screenshots/menu-bar.png)
use fictional sample chores. They were rendered with the actual native views/button, without
installing a daemon or pairing any device. To regenerate safely from an unsigned build:

```sh
KINWALL_PREVIEW_OUT=/tmp/kinwall-mac-preview \
  '/tmp/kinwall-mac/Build/Products/Debug/Kinwall Helper.app/Contents/MacOS/Kinwall Helper' --render-preview
```

This draws the shield and a 12-case layout matrix offscreen (1280×800 and 2560×1440, light/dark,
0/1/6 long chores), briefly creates a menu-bar item, then exits. `--preview`
instead opens the interactive full-display shield with sample data and no enforcement or server
connection; use **Quit preview** in its menu to leave it. Neither mode verifies Spaces or installed
standard-account enforcement. The native UI uses system typography, semantic colors, SF Symbols,
and standard keyboard-accessible controls, preserving the app's restrained interface.

To render the lock screen preview screenshots in `Screenshots/preview/` (files are prefixed
with `preview-`):

```sh
KINWALL_PREVIEW_OUT=/tmp/kinwall-lock-preview \
  '/tmp/kinwall-mac/Build/Products/Debug/Kinwall Helper.app/Contents/MacOS/Kinwall Helper' --render-lock-preview
```

To render all simulation scenarios and both picker appearances without hiding any apps:

```sh
KINWALL_PREVIEW_OUT=/tmp/kinwall-mac-simulation \
  "/tmp/kinwall-mac-simulator/Build/Products/Debug/Kinwall Helper.app/Contents/MacOS/Kinwall Helper" --simulate --render-simulation
```

The helper uses the unmodified Kinwall logo kit vectors in its asset catalog: appearance-aware
marks on the shield and a monochrome template in the menu bar. Locked menu text explicitly says
**Locked**. The macOS app icon scales the iOS artwork into the kit's rounded 824/1024 inset body
without an embedded shadow, matching the iOS logo's proportion within the tile.
See [Brand assets](Brand/README.md) for provenance and regeneration.
