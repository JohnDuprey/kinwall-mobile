# Publishing to the App Store and Google Play

How a release of the Kinwall app gets into the stores. The unsigned test builds on GitHub Releases
are separate (see the README); store builds are signed with the publisher's accounts.

Identifiers: iOS bundle ID and Android package are both `family.kinwall.app`.

Before merging the release-please PR, run the TypeScript and JavaScript checks, `swift test
--package-path KinwallKit`, and a clean Expo prebuild. The Checks workflow runs these on pushes
and pull requests (prebuild uses `--no-install`; full native builds run in App builds). Review
the generated version changes together: the manifest, app config, package and lockfile must agree.
Store uploads also depend on account access; a successful app build alone does not confirm it.

## Apple App Store (iPhone, iPad, Apple Watch)

**Once**

1. Apple Developer Program membership (the individual enrollment).
2. In App Store Connect, create the app with bundle ID `family.kinwall.app` (register the App IDs for
   the widgets, share extension and Watch app too; Xcode or EAS can do this).
3. Fill in the app record: name, subtitle, description, keywords, support and privacy policy URLs,
   category (Productivity or Lifestyle), age rating questionnaire (4+ expected), and the App
   Privacy "nutrition label" (match `docs/PRIVACY-MANIFEST.md`: family data sent to the family's own
   server, linked to the user, not used for tracking).
4. Review the current export compliance answer (`ITSAppUsesNonExemptEncryption` is false)
   and any reporting obligations before release. The app now uses system CryptoKit for sealed push in addition to HTTPS.
5. Signing: let EAS manage certificates and profiles (`eas credentials`), or Xcode's automatic
   signing with the paid team.

**Notification service**

Push builds also need the explicit App ID `family.kinwall.app.notifications` and development
and distribution profiles with the same Keychain access group as the phone
(`$(AppIdentifierPrefix)family.kinwall.shared`). Verify automatic signing created them, or create
them manually on the same team. Keep Push and Time Sensitive on the phone. The service
requires no filtering entitlement. Keep the existing Routine group intact. Check the
extension is embedded in the signed app and test Focus and Watch forwarding before release.

**Live Activity key**

Every iOS build needs the App Group `group.family.kinwall.push`, assigned to `family.kinwall.app`
and `family.kinwall.app.widgets` only. Before the first build that has it, register the group on
the paid team, add it to both App IDs (App Store Connect's API can't assign groups, so automatic
signing in CI isn't expected to), and regenerate their development and distribution profiles. The
app keeps the key that opens sealed Live Activities in a file there: iOS doesn't let a Live
Activity's drawing code use the Keychain. Without the group the app announces no Live Activity key.

**Routine mode (Screen Time)**

Routine mode requires the App Group `group.family.kinwall.routine`, assigned to
`family.kinwall.app`, `family.kinwall.app.routine-monitor` and `family.kinwall.app.routine-shield`
on the paid team. All three identifiers need Family Controls distribution approval. Regenerate provisioning profiles after
assigning the group. The widgets, share and Watch widget targets keep their entitlements in a
`.entitlements` file beside `expo-target.config.js` (the shared Keychain, plus the widgets' Live
Activity key group), so they don't inherit the Routine group. Don't give them an `entitlements`
object in the config instead: that copies the app's App Groups in, and an empty `com.apple.security.application-groups` list stops the extension from
launching on a Mac (the provisioning profile doesn't provision the key, so it never runs).

**App icons and App Intents**

The Watch target must declare `icon` in `targets/watch/expo-target.config.js`. An
`AppIcon.appiconset` on its own is not enough: apple-targets uses that declaration to set
`ASSETCATALOG_COMPILER_APPICON_NAME`, and the asset compiler generates the icon metadata
(`CFBundleIconName` and `CFBundleIcons`) required by App Store Connect.

App Intent descriptions must not contain the reserved name "Apple" (App Store validation
error ITMS-90626). Describe the behavior in plain words instead. Apple may report this
validation error by email after a successful upload; confirm the build finishes processing
in App Store Connect before inviting testers.

Official TestFlight builds now enable `KINWALL_PUSH=1`, `KINWALL_APNS_ENV=production`,
`KINWALL_TIME_SENSITIVE=1`, and `KINWALL_ASSOCIATED_DOMAINS=1`. The local TestFlight script uses the
same flags. The plugin sets the matching entitlements and the native capability indicators.

Before uploading, enable Push Notifications, Time Sensitive Notifications, and Associated Domains
for the app's identifier on the paid team. Automatic signing must regenerate a profile carrying
those capabilities. The Kinwall server that sends direct push needs all four `APNS_*` values set
(kinwall `docs/self-hosting/configuration.md`). No private APNs key belongs in the app, build artifacts or Git.
The ordinary push registration is `PUT /api/push/native`; Live Activity tokens use their existing
endpoint. Verify both independently on a real phone after Apple finishes processing the build.

Check notification taps with the app both running and closed: an evening check-in opens the
person's Journal, a morning check-in opens their check-in on Home, and an Upkeep reminder opens
its item or job. Notification links keep their query parameters and must belong to the current
family; a notification from a different family must not navigate the app.

Associated domains cover `kinwall.family` and its subdomains. Each known family, the apex
and `app.` serve `/.well-known/apple-app-site-association` directly as JSON. Apple may cache this
association; installing a build before the association file is live can delay links and passkeys.
Self-hosted sign-in continues through the system authentication sheet.

**TestFlight runner selection:** `testflight.yml` defaults to **auto**: a Linux controller
starts the signed `testflight-worker.yml` build on `xcode-27` (Apple Silicon, Xcode 27 and the
iOS 27 SDK, which App Store Connect requires from April 2027). If its upload job
has no runner after three minutes in the queue, the controller cancels that attempt and waits
for confirmed cancellation before starting `macos-26-intel`. GitHub has no Intel image with Xcode 27,
so an Intel build still uses Xcode 26: App Store Connect accepts it with a warning until April 2027,
and refuses it after that. A runner-acquisition failure reported
by GitHub also permits fallback. Once an ARM runner starts, it is allowed to finish. Compilation,
signing, upload, permission, and API failures are reported without an Intel retry. Manual runs
can select **arm** or **intel** explicitly.

Both attempts check out the same resolved app commit, even if the selected branch advances while
waiting. The controller uses an Actions token with dispatch/cancel permission and has no Apple
secrets. The signed worker retains the release environment and existing signing identity. It
checks that its parent controller is still running before signing and before upload, refusing to
begin those operations after the parent has stopped. Cancelling the controller also requests cancellation
of its workers. A controller rerun resumes its correlated worker instead of dispatching another
upload; start a new TestFlight run to request a fresh build after an actual build failure.

The controller and worker appear as separate Actions runs, with links in the controller log.
Checks and unsigned Apple builds continue to use Intel. CocoaPods caches remain separated by
runner architecture. A completed upload still needs Apple's processing before it appears in TestFlight.

**CI signing secrets (once)**

The TestFlight workflow needs the repository secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`
(the `.p8` contents) and `APPLE_TEAM_ID`. Make the key under App Store Connect → Users and Access →
Integrations with the **Admin** role, so signing can manage profiles and upload through App Store
Connect. The release environment also requires `APPLE_SIGNING_P12_BASE64` and
`APPLE_SIGNING_P12_PASSWORD`. Export one existing **Apple Development** identity (certificate
and private key) for the paid team as a password-protected `.p12`, encode it as base64, and
store both values as GitHub environment secrets. Do not commit the P12, password, private key,
or base64 text. An exported certificate without its private key cannot sign an archive.

Each runner imports that identity into an isolated temporary keychain and verifies its team and
validity. Every archive target uses Xcode's automatic **Apple Development** selector, which reuses
the imported identity. A literal fingerprint conflicts with automatic signing. Missing or invalid signing secrets stop the
workflow before Xcode can request another development certificate. Automatic provisioning still
updates profiles; App Store export uses Apple's existing managed distribution signing. The
runner removes the P12 immediately after import and deletes the keychain after upload or failure.
Rotate the saved identity deliberately before it expires. Repeatedly revoking CI-created
certificates only clears the immediate limit and does not fix fresh-runner certificate churn.

**Each release**

1. Build and upload: each release runs `.github/workflows/testflight.yml` (from release-please; or
   run it by hand from the Actions tab, with a tag or on a branch). It archives with automatic
   signing through an App Store Connect API key and uploads. It's skipped until the
   CI signing secrets (above) are set. The workflow writes the key only after the
   npm and CocoaPods installs (npm runs no install scripts) and hands it only to the archive and
   upload steps; its actions are pinned to commit SHAs. From a Mac instead: `TEAM=<team ID>
   scripts/testflight.sh`. The local script stops if either the archive or export fails, including
   when Xcode output is piped through the log summary. Build numbers are
   `<major*10000 + minor*100 + patch>.<minutes since 1970>` in both, so they always go up within a
   version. The unsigned GitHub builds use the first part only and are never uploaded (README,
   Releases and build numbers).

2. (EAS instead: `eas build --platform ios --profile production`, then `eas submit --platform ios`.)
3. TestFlight: the build appears after processing; test internally, then add external testers
   (external testing needs a short beta review).
4. Submit for review in App Store Connect with:
   - screenshots (6.9" and 6.5" iPhone, 13" iPad, Apple Watch; generated from the demo),
   - review notes: "No account needed: tap **Try the demo** on the first screen" (the demo family),
     and a line on what the widgets, Live Activities and Watch app do,
   - "What's New" text from the changelog.

   Screen Time (Guideline 2.1) review note: "Kinwall uses Screen Time (FamilyControls,
   DeviceActivity, ManagedSettings; extensions family.kinwall.app.routine-monitor and
   family.kinwall.app.routine-shield) for routine mode: a child's chosen apps stay paused until
   their chores are done. To try it on an iPad: Try the demo → Chores → Free time, tap **Approve
   Screen Time with a grown-up**, then **Choose apps for Maya** (Apple's picker), then **See it as
   Maya** to see Free time on Maya's own iPad with the chosen apps paused. Finishing her chores (or
   **Back to the parent view** to tick them off and approve them) unlocks them. The demo uses individual authorization so one
   iPad plays both the parent and the child; real families use child authorization on the
   child's device in Family Sharing. Leaving the demo removes every restriction it made."
5. After approval, release manually or automatically.

Before each release, also check pairing links on a real device. Pairing QR links (`https://<family>.kinwall.family/#/pair?code=<six digits>`) must open the
connected family’s approval page in the app. Test both a cold launch and an already-running app.
Links for other families and malformed or duplicate codes are ignored. Opening the page never
approves a pairing; parent authentication and confirmation remain required.

Things review looks at for Kinwall: guideline 4.2 (more than a website; the native features cover
it), account deletion info (in iPhone Settings → Kinwall), no purchases or prices in the app
(payments are web only), and the push entitlement only in builds that use push (`KINWALL_PUSH=1`).

## Google Play (Android)

**Once**

1. A Google Play developer account (one-time fee; identity verification).
2. **Personal accounts must run a closed test first:** new personal developer accounts need a closed
   test with at least 12 testers opted in for 14 days in a row before they can publish to
   production. Plan for this; an organization account doesn't have the rule.
3. In Play Console, create the app with package `family.kinwall.app`.
4. Turn on Play App Signing (Google holds the app signing key; you keep an upload key). Make the
   upload key once with the `keytool` line at the top of `scripts/play-bundle.sh`, at
   `~/.kinwall/kinwall-upload.jks`, and back it and its password up: every upload must be signed
   with it. Lost or leaked, Play Console → App integrity → **Request upload key reset**.
5. Store listing: title, short and full description, icon, feature graphic, phone and tablet
   screenshots, privacy policy URL.
6. App content forms:
   - Data safety (match the iOS privacy label),
   - Content rating questionnaire,
   - Target audience: a family organizer used by parents and kids; if under-13s are a target, the
     Families policy applies, so answer carefully,
   - Health apps declaration (medications, check-ins and the Health tracker count; on Android also
     the medicine reminders and the Take now widget, which shows a count, never names),
   - Exact alarms: the app declares `USE_EXACT_ALARM` (Android 13 and later, granted at install) and
     `SCHEDULE_EXACT_ALARM` capped at Android 12L (`maxSdkVersion` 32). Play allows
     `USE_EXACT_ALARM` only for apps whose core function is a calendar, alarm clock or reminders,
     and asks for a declaration in App content → **Exact alarm permission**: say Kinwall is a
     family calendar whose event, leave-by and medicine reminders and cooking timers must fire at
     the set time. If Play turns it down, drop `USE_EXACT_ALARM` from `app.json` and
     `plugins/withKinwallNative.js` (withExactAlarms) and remove the `maxSdkVersion` cap; the alarms
     then fall back to inexact ones (possibly minutes late) unless the person allows **Alarms &
     reminders**,
   - No `SYSTEM_ALERT_WINDOW` (blocked in `app.json`), no full-screen intents, no
     `ACCESS_NOTIFICATION_POLICY`: Do Not Disturb for medicine is the person's own channel switch,
   - Ads: none.

For native Android FCM alerts, both the test APK and Play bundle workflows accept the optional
repository Actions secret `KINWALL_GOOGLE_SERVICES_JSON`: the Firebase Android **client** file for
`family.kinwall.app`, separate from the Play service account and server FCM private key. Without
it, builds keep local reminders. Local/EAS builds use the file variable
`KINWALL_GOOGLE_SERVICES_FILE`. See [configuration and rollout checks](CHORE-NOTIFICATIONS.md).
The Play bundle workflow also takes the optional repository **variable**
`KINWALL_PLAY_INTEGRITY_PROJECT_NUMBER` (the Cloud project number linked in Play Console → App
integrity), which turns on self-hosted push through the gateway; without it, Play builds skip it.

**Each release**

1. Automatic: merging the release PR runs `.github/workflows/play.yml`, which builds the bundle and
   uploads it to the internal testing track, or the track named by the repository variable
   `PLAY_TRACK` (the closed testing track's name, such as `alpha`, sends releases straight to closed
   testers with no promoting by hand). It goes up as a draft until the app's first review; then set the
   repository variable `PLAY_RELEASE_STATUS` to `completed`. It's skipped until the secrets listed at
   its top are set: the upload key (base64), its password, and a service account's JSON key.
2. By hand: `scripts/play-bundle.sh` writes a signed `.aab` to the Desktop (it asks for the upload
   key password); upload it in Play Console to a track. Play version codes are minutes since 1970 in
   both the workflow and the script, so they always go up. This differs from the GitHub Release
   builds, whose version code comes from the app version (README, Releases and build numbers).
3. Tracks: internal testing, then closed testing, then production (staged rollout is a good
   default).
4. Release notes from the changelog; submit for review (usually hours to a few days).

## Not in the stores

- Unsigned iOS builds and a throwaway-key Android test APK (`kinwall-<version>-android-test.apk`)
  on GitHub Releases, for testers and self-hosters (`.github/workflows/build.yml`).
- `Kinwall-<version>.apk`, the APK to sideload, signed with the **upload key** by
  `.github/workflows/apk.yml` (from release-please, or by hand with a release tag). It needs the
  `ANDROID_UPLOAD_KEYSTORE` and `ANDROID_UPLOAD_PASSWORD` secrets that `play.yml` uses, and is
  skipped with a notice until they're set. It's built unsigned in a job without secrets and signed
  with `apksigner` in a separate job in the `release` environment; the key is written to
  `RUNNER_TEMP` and deleted in the same step. The release gets `Kinwall-<version>.apk.sha256` and
  `Kinwall-<version>.apk.cert-sha256.txt` (the signing certificate's SHA-256) beside it.

### Sideloaded APKs and Play

Android only installs an update signed with the same key as the installed app. With Play App
Signing on (Once, step 4), Google re-signs every Play install with the **app signing key** it
holds; the upload key never reaches a device through Play. So:

- `Kinwall-<version>.apk` updates earlier `Kinwall-<version>.apk` installs, and nothing else.
- It can't update a Play install, and Play can't update it. Moving between them means
  uninstalling (and signing in again).
- The test APK updates nothing and can't be updated.

To have one APK that updates in both directions, publish Google's signed build instead: Play
Console → App bundle explorer → the release → **Downloads** → **Signed, universal APK**, attached
to the GitHub Release by hand. That APK carries the app signing key, so it and Play installs
update each other; it isn't automated here because it needs a Play release first. Compare the
fingerprints in Play Console → App integrity → App signing: `Kinwall-<version>.apk.cert-sha256.txt`
matches the **upload key certificate**, never the app signing key certificate.

## Build dependencies

### Build dependency isolation

The dispatched TestFlight worker installs CocoaPods dependencies fresh rather than saving or
restoring `ios/Pods` or the CocoaPods download directory in GitHub Actions caches. Its source SHA
may be a feature commit, so files from that build must not enter a cache used by a later signed
build. The npm download cache remains integrity-checked against `package-lock.json`.

### Build-tool security dependencies

The app is on Expo SDK 57. The overrides update its CLI without changing the app's Expo or React Native
versions. `glob` and `minimatch` overrides select patched releases for the older ranges still
requested by Expo fingerprinting and Apple target generation. Keep these overrides until all
upstream consumers request patched versions, and check prebuild plus both platform bundles when
changing them. Updating the Expo CLI removes its old Zod dependency.

The legacy XML-parser override targets `@expo/plist` directly rather than nesting below
`@bacons/xcode`. This keeps clean installs consistent across npm versions when plist packages
are hoisted, while preserving the newer parser required by `plist`.

The remaining `deepmerge` advisory (GHSA-gcqx-w48m-w2h4) has no patched release. It is pulled in by
`@bacons/apple-targets`, which still depends on the older Expo 55 `@expo/prebuild-config` and
`@expo/config` (they merge local build configuration). Keep that alert open until the Apple targets plugin updates its
prebuild dependency; do not force an Expo SDK major upgrade or downgrade `deepmerge` just to
hide the advisory.

## Push gateway minimum build

The push gateway (CHORE-NOTIFICATIONS.md) needs a minimum Android version code. Set it to the first
Firebase-configured, gateway-enabled Play build from `main`, after Play Integrity linking and the
release checks are verified. Earlier draft builds and non-gateway builds from `main` don't count,
even when their version codes are close.
