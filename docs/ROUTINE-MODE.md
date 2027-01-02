# Routine mode: development and device testing

Routine mode pauses a child's apps until their chores are done, using Apple's Screen Time on
iPhone and iPad. This page is for contributors: how the app enforces it, how to try it in the
simulator and on a device, and what still needs testing on real hardware. For setting it up as a
family, see Kinwall's [Routine mode](https://github.com/JohnDuprey/kinwall/blob/main/docs/using/routine-mode.md).

The names used on this page:

- **Routine mode** is the parent's setup, in **Settings → Family → Routine mode**.
- **Free time** is what the child sees, in **Chores → Free time**: whether apps are open, and the chores still to do.
- **Screen Time** is Apple's framework the app uses to pause apps (FamilyControls, ManagedSettings
  and DeviceActivity). The approval a child's device gives is **Screen Time authorization**.

The web app (in the kinwall repo) owns the pages, the parent's settings and the server's
decision. This repo adds the native side: the Screen Time bridge in `modules/kinwall-native/ios`,
the Device Activity monitor extension (`targets/routine-monitor`) and the shield extension
(`targets/routine-shield`). It ships in the App Store and TestFlight builds; each Apple
enforcement path still needs testing on real hardware (listed below).

## Simulator

In a kinwall checkout, serve the web app's mock build:

```sh
cd web
VITE_MOCK=1 npx vite --host 127.0.0.1 --port 5197 --strictPort
```

In this repo (Node 24):

```sh
npm ci
CI=1 npx expo prebuild --clean --platform ios
EXPO_PUBLIC_DEMO_URL=http://127.0.0.1:5197 EXPO_PUBLIC_ROUTINE_PREVIEW=1 npx expo start --localhost --port 8097
```

In a separate terminal, build using the desired simulator UUID (the dedicated test simulator is
named **Kinwall routine mode**):

```sh
xcodebuild -workspace ios/Kinwall.xcworkspace -scheme Kinwall -configuration Debug \
  -destination 'id=SIMULATOR_UUID' -derivedDataPath /tmp/kinwall-routine-derived \
  CODE_SIGNING_ALLOWED=NO RCT_METRO_PORT=8097 build
xcrun simctl install SIMULATOR_UUID /tmp/kinwall-routine-derived/Build/Products/Debug-iphonesimulator/Kinwall.app
xcrun simctl launch SIMULATOR_UUID family.kinwall.app
```

Do not force `-sdk iphonesimulator` globally: the app also embeds Watch targets that require the
Watch simulator SDK. The debug-only preview flag opens the fictional demo family's Free time
screen directly. Release builds ignore both preview environment variables.

In **Settings → Family → Routine mode**, Choose apps opens a native sheet with sample Games/Videos switches in the simulator. Completing
Maya's sample chores changes the preview from paused to available. Set a past cutoff and wait for Saved to
try bedtime; turn routine mode off to try the parent release. The simulator never claims to
shield actual installed apps. Demo state resets on reload.

## The demo on a real iPhone or iPad

**Try the demo** on a physical device lets one iPad play both roles for the sample child Maya, so
App Review (or anyone) can try Screen Time without a family. The web demo's walkthrough (Free
time in the kinwall repo's mock build) frames it: "pretend this iPad belongs to Maya", **Approve
Screen Time with a grown-up**, then "now you're the parent" and **Choose apps for Maya**, then
**See it as Maya**: the demo becomes Maya's own device (any sample bonus Free time ends, so the
apps pause) until **Back to the parent view**. Finishing her chores unlocks them. Every routine page
the web shows posts its sample decision, and the app enforces it for Maya in either view.

Settings → Family → Routine mode shows the app choices and device state from the app's own
`kinwall:routine` reports (the demo has no server); the web keeps them on the device until Leave
demo, and drops them when the app reports it no longer has the choices (a relaunch clears the
demo natively). The web's sample app preview shows only when Apple's picker isn't in use (before
approval, or after a declined prompt).

- Approval asks Apple for `.individual` authorization (Apple's own prompt; Kinwall never imitates
  or restyles it). Choosing apps first asks too. Real families always use `.child`.
- If the prompt is declined or authorization fails, the demo keeps going with the sample
  Games/Videos sheet and nothing is blocked; no error is shown.
- Choose apps opens Apple's `FamilyActivityPicker`; the choices stay in this device's demo state
  and never reach the WebView. Other sample children get the sample sheet.
- Each demo sync applies the mock's sample decision (Maya's chores: done unlocks; the sample
  bonus Free time counts down and pauses apps again; bedtime pauses them) with a separate
  `ManagedSettingsStore` (`kinwall.demo`) and DeviceActivity monitor (`kinwall.demo.expiry`),
  installed before an unlock as for a family.
- Demo state uses `demo.` keys in the routine App Group (`RoutineDemo.swift`); nothing reads or
  writes a paired family's keys, store or monitors. `RoutineFlow` keeps the demo branches apart from
  the authenticated flow, which is unchanged.
- The sample decision is read as the server sends it: a demo without `start` (older demo builds)
  counts from midnight, as the server does, instead of being dropped as unreadable.
- Turning the demo's routine mode off clears its shields and stops its expiry callback
  (`demo.enabled`), so a past bedtime doesn't pause apps again.
- Leaving the demo ends its session first: an approval, sync or picker still in flight stops
  without presenting or applying anything, an open picker closes, and an approval Apple grants
  after leaving is revoked.
- Leaving the demo, connecting a family, or a fresh launch clears the demo store, monitor and keys.
  If the demo itself granted the approval and the device isn't paired as a child, it also revokes
  it; a family's existing `.child` approval is never revoked.

Needs a physical device to verify: Apple's individual prompt and decline, the real picker,
apps actually paused and unlocked, the bonus expiry callback with Kinwall closed, the shield's
words, and that leaving clears everything (including on a paired child's device).

## Shield

The `KinwallRoutineShield` extension (`targets/routine-shield`, bundle ID
`family.kinwall.app.routine-shield`) puts Kinwall's words on the Screen Time shield: "This app is
paused for now. Finish today's chores in Kinwall…" for families (no names or chores are kept on
the device), and "Maya's apps are paused until her chores are done" while the demo is the one
pausing. It reads only the demo's flags from the App Group. The shield is drawn in another process from a
flattened copy, so the extension picks the mark (light braces on dark screens) and Kinwall's button colors
(white on navy `#123857`, or night `#0B1622` on blue `#4C9FE1` in dark mode, both WCAG AA) for the
screen's appearance; title and subtitle use the adaptive system label colors. Like the monitor, it needs the Family
Controls entitlement and App Group `group.family.kinwall.routine`, **and Apple's Family Controls
distribution approval for its own bundle ID** before a distribution build can include it.

## Physical devices

The existing app minimum remains iOS/iPadOS 17. Pair the child's device first, then open
**Settings → Family → Routine mode → Approve Screen Time with a grown-up**. This requests `.child`
authorization on that child's device, using the child or teen Apple Account in Family Sharing.
It does not use individual self-control authorization.

On the parent's phone in the same Apple Family Sharing group, choose that child in
**Settings → Family → Routine mode** and tap **Choose apps for [child]**. The guardian picker
opens without requesting `.child` authorization on the parent's device and never applies
restrictions there. Apple may show apps from multiple authorized children; Kinwall sends the
saved opaque choices only to the selected child.

All-apps mode applies the server decision even before any picker choices exist: an empty
exception list is valid. Only enabled selected-app mode waits for app choices. Disabling
routine mode clears the native restrictions even if there is no saved selection.

Native code fetches and saves opaque Codable selections directly through `/api/routine-mode/:id/apps`.
The server encrypts them at rest and enforces parent-only writes and own-child reads. No opaque
selection reaches WebView or MCP. Optimistic revisions prevent one parent's old picker from
overwriting newer choices. Child devices import the choices, apply the server decision, and
report the applied revision through `/device`; Settings reads metadata only from `/devices`.
Parents cannot forge child acknowledgments. Reauthorization to a different child or server clears
the old local selection before binding the device again. Open Kinwall on the child device to
receive changes immediately; matching server and app builds also attempt background delivery.

Background refresh uses a cold-launch receiver and includes routine refresh in
the existing periodic background task. It recovers only the paired-device credential, never an
OAuth parent login or a shared widgets key. A notification carries only
`kinwall: { type: 'routine-sync', server: '<origin>' }`; the receiver checks that origin against
the existing connection and fetches current identity, app choices and policy through the same
authenticated flow used in the foreground. Notification fields cannot grant access or select a
different child. Sign-out invalidates an in-flight credential lookup, including a cold lookup
that has not connected yet. Background work never presents authorization or the app picker.

The receiver needs a matching server/gateway sender before silent notifications can wake it.
Silent hints also require that device's native push registration; periodic refresh does not
depend on notification permission.
Periodic refresh already provides another opportunity to receive changes, independently of
reminder permission or reminder-refresh failures, but iOS controls when that task runs. No
background path guarantees instant delivery, and opening Kinwall remains the manual fallback.

The app, `family.kinwall.app.routine-monitor` and `family.kinwall.app.routine-shield` need the
Family Controls entitlement, and all three use App Group `group.family.kinwall.routine`. Request
Apple's Family Controls distribution approval for all three: the app, the monitor and the shield.

Hardware decisions are fetched from the authenticated server; bridge payloads cannot grant
access. A local monitor is installed before an unlock and restores restrictions at the cutoff.
The one-day grant expiry uses UTC; recurring calendar callbacks use the saved household timezone,
so travelling with the device does not reinterpret the family's schedule.
Failed network requests retain the last policy; a failed monitor registration keeps apps blocked.
Only opaque Apple selection tokens and local enforcement state live in the shared App Group.

The app checks the server's decision every 30 seconds while it's open (`src/WebShell.tsx`; each
check is two server reads) and whenever it comes to the front. Sign-out keeps restrictions in
place, so a child can't lift them by leaving Kinwall.

Verified on a physical child iPad: all-apps blocking, and selected chores staying saved. Still to
test on real hardware: other devices, background remote unlock, reboot and tamper behavior,
authorization revocation, and real Family Sharing authorization.

## School browser exceptions

The server policy includes `allowedWebsitesOnly` and `allowedWebDomains`. While locked, native code
uses `ManagedSettingsStore.webContent.blockedByFilter = .all(except: ...)`; when unlocked it
clears the routine store. The connected Kinwall server host is appended by the shell, so an
untrusted web bridge message cannot nominate an extra allowed host on hardware. The domains
are persisted with the selection so the monitor extension keeps school access at the cutoff.

The physical picker has **Pause** and **Keep available** selections. Only individual app tokens
are allowed in Keep available. Those tokens are subtracted from explicit blocked apps and passed
as exceptions to category shielding. Parents should select Safari/the school browser there.
When school-only website filtering is active, it replaces opaque website shielding to avoid a
second rule overriding school exceptions. Other Screen Time apps can still impose stricter rules.

The simulator picker adds a sample Safari exception, and status reports the preserved app count.
This previews configuration only. Test school SSO redirects, resource/CDN domains, browser
behavior and actual web filtering on a physical child device before treating this as enforced.

Website access is configured in Settings using **Allow all websites** or **Only allowed websites**.
The app picker accepts apps/categories to pause and individual apps to keep available, not website
blocks. Website links can be hidden individually without changing their permission.

Schedules are per child, with a daily start/end and optional weekday overrides. The native
client stores the validated weekly calendar separately from the last chore decision. The monitor
rechecks that calendar when its recurring daily, routine-window and nighttime intervals begin
or end, including first device use during those intervals. Apple invokes these callbacks while
the device is in use; they are not a general background polling timer.

Before the start, the local calendar allows access. At the start, a grant for yesterday cannot
unlock today's chores. An explicit empty required-chore list is schedule-only and repeats without
an old chore approval. Other days require a server-confirmed decision for that household date.
At the cutoff, the absolute grant expires. Per-day overrides use Sunday-first indices, matching
the server. Overnight routine windows remain unsupported.

Bonus Free time (a grown-up's grant or a used Free time reward; needs Kinwall server 1.6.0 or
later) also unlocks apps before chores are done, inside the routine window, and can run past the
cutoff. When it ends, unfinished chores pause apps again. The decision's `bonus.until` reaches native as `bonusUntil` (only while unlocked, at most a
day ahead) and is saved in the calendar snapshot; a callback before `bonusUntil` keeps access, so
the cutoff's night callback doesn't end bonus time early. The grant-expiry activity starts at
`max(validUntil, bonusUntil)`, so even a short bonus expires on time. Snapshots saved by older
builds decode without it. An older build re-shields at the cutoff, which ends a past-cutoff bonus
early but never unlocks more than the server allowed. The countdown and "includes bonus time" copy
live on the web Free time page.

The callback plan has fifteen stable activities plus the existing absolute grant-expiry activity.
Short routine/nighttime intervals expand to sixteen minutes to meet Apple's minimum, and every
callback recomputes the current policy rather than treating the callback itself as an unlock.
Unchanged calendars do not reinstall all activities on every foreground poll. A partial monitor
installation remains locked and retries on a future server check. The same Foundation-only
calendar code is compiled into the app and extension; its command-line regression test runs as
part of `npm test` on macOS. Actual callbacks, reboot behavior and shielding still require hardware QA.

The per-child `appMode` is `selected` (apps and/or categories) or `all`. All mode uses
`applicationCategories = .all(except: allowed.applicationTokens)`. Explicit individual app
allowances also override selected categories and individual apps. Apple exempts Kinwall from
all mode. Safari must be selected explicitly in **Keep available** on hardware; its token cannot
be generated from the bundle identifier. With the website allowlist on, the simulator preview
keeps its sample Safari available and explains this setup requirement. Simulator selection packets
are marked as previews and rejected by physical devices. Simulator choices are stored per child
in the preview session and never uploaded to a real family.

## One-time chore requirements

One-time chore name requirements are evaluated on the server. A nonempty
`requiredOneTimeChoreNames` list prevents the local schedule from treating an empty ID list as
schedule-only; future days still require a fresh server decision about the matching chores.

## Device unenrollment

The web app owns policy editing and parent confirmations. The native shell fetches its own
paired identity and the server decision; it never trusts a page's unlock or unenrollment claim.

A parent can stop managing one device in **Settings → Family → Routine mode**: choose the child,
then **Stop managing** beside the device. The server records a command
revision separately from device reports. On its next foreground or background sync, that child
device disables Kinwall's ManagedSettings store, cancels routine DeviceActivity monitors, removes
local app selections, and revokes Family Controls authorization. It acknowledges that command
only after the native operation succeeds. Kinwall remains paired, and sibling policies and devices
are untouched. Offline devices remain pending until they connect.

Only the authenticated child flow calls `routineUnenroll`; there is no unenrollment WebView
message. A child cannot change the server's enrollment command or authorize again while that
command disables enrollment. A parent must choose Set up again, then approve Screen Time on
the child device. Revocation invalidates the old selection on this device. The server remembers its revision, and the client waits for newer app choices after re-enrollment; other devices keep their own usable choices.

Older servers omit enrollment metadata and retain the original behavior. Older native clients
receive a disabled decision from a new server when unenrolled, but need an app update to revoke
Apple authorization and acknowledge the command completely.

Checks cover parent-only commands, cross-child/device isolation, stale acknowledgments,
foreground/background flow, and sign-in changes. A simulator can compile and preview the UI;
physical iPad QA is still required for Apple's revocation callback and subsequent reauthorization.

## Mac helper

The separate [Mac helper](../mac/README.md) is an administrator-installed Developer ID app,
root LaunchDaemon and per-user LaunchAgent. It uses the existing child device pairing and
routine decision, a Mac-local allowlist, and overlay plus hide-only enforcement. It never closes
or kills applications. The Mac README covers building, signing, installation on a separate
standard-account test Mac, the QA matrix, and accepted enforcement gaps. No daemon installation,
notarization or publication happens as part of the mobile build.

## Windows proof of concept

The separate [Windows phase 0 helper](../windows/README.md) uses .NET 10/WPF, a SYSTEM service,
standard-user agents and unsigned x64/ARM64 Inno Setup installers. It has only a fake local lock
state and File Explorer allowance; it is not paired with Kinwall. Administrator accounts are
excluded, and Preview is available to them. Blocking only minimizes apps and shows persistent
per-monitor shields. Desktop-switch, recovery and full-screen coverage remain explicit
[Windows VM test gates](../windows/POC-TEST.md), not proven enforcement or production support.
