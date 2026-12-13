# Kinwall mobile

iPhone, iPad, Apple Watch and Android apps for [Kinwall](https://github.com/JohnDuprey/kinwall), the family life organizer, on your wall and every phone. Not in the app stores yet: build it yourself and install it on your own devices (see below). TestFlight comes with a paid Apple Developer membership, which the project doesn't have yet. [docs/PLAN.md](docs/PLAN.md) has the plan and the milestones.

The phone and tablet app is one [Expo](https://expo.dev) ([React Native](https://reactnative.dev)) app for iOS and Android: the household's own Kinwall web app, full screen in a native frame, plus what a web page can't do (reminders as local notifications, home-screen widgets, the Watch app, Siri). The iOS widgets, the Watch app, its complications and the Siri intents stay native Swift on top of `KinwallKit`.

**Settings → General → This phone / This screen → Hide status bar** controls the time, battery and signal icons at the top of the web app. It changes immediately and is saved on this device across relaunches, sign-outs and server changes (`src/statusBar.ts`, SecureStore). Hide status bar is off by default on both iOS and Android; a saved choice takes precedence. The web settings row needs both an updated web app and a shell advertising `window.kinwallNative.statusBar` with its boolean `statusBarHidden` state. The trusted `{ type: 'statusBar', hidden: boolean }` bridge message saves the choice; the shell acknowledges it with `kinwallnative`. iOS lays out using WebKit's safe-area insets and the acknowledged visibility; Android keeps SafeAreaView around the web view so system bars and camera cutouts remain clear. The optional validated appearance field `statusBarColors` supplies light/dark accent surfaces, saved with the appearance. A native strip paints the shown status-bar safe area, with white or black icons selected by WCAG contrast against that surface. Older web apps fall back to their frame color; the Night screen supplies black. Native sign-in and address screens keep their own visible status bar.

The first screen asks for the family's Kinwall address, or **Try the demo** opens the demo family (demo.kinwall.family) with no sign-in. Nothing is saved there, and **Leave demo** in its top bar goes back to the first screen. To try web changes that aren't live yet, a debug build can open a local copy instead: serve the kinwall repo's `npm run build:demo` output and start Metro with `EXPO_PUBLIC_DEMO_URL=http://localhost:4173 npx expo start` (release builds ignore it). The demo shows the Live Activities too: Sam's next leave-by, a cooking timer and a shopping trip.

The demo also shows what's native, with sample data built into the app (no server): on iPhone and iPad the widgets show the demo family ("Our Family", marked **Demo**: today's events, Maya's and Leo's chores, Groceries), and on both platforms two sample reminders arrive about 20 and 60 seconds after entering (Soccer Practice, then Leo's chores), each opening the demo's calendar or chores when tapped. The first time, a short tip says how to add a widget. `src/demo.ts` sets a flag in the shared Keychain group (`family.kinwall.demo`, KinwallKit's `SharedKeychain.demoStore`) that the widgets read; they ignore it whenever a real family is connected. Leaving the demo, connecting a server, or relaunching the app clears the flag and cancels the demo's reminders (identifiers `demo:…`; real reminders are `rem:…` and are never touched). The Android widgets show the demo family too while the demo is open (a tap opens the demo instead of ticking); the Watch has no demo data.

## Layout

| Path | What |
|---|---|
| `src/` | The shared TypeScript shell: address screen, sign-in (OAuth or pairing), the web view, reminders, widget and Watch keys, the Android widgets |
| `index.ts`, `app.json`, `app.config.js`, `eas.json` | Expo entry point, app config (plus the release build number) and EAS build profiles |
| `modules/kinwall-native/` | A small local Expo module (iOS): Keychain access in `KinwallKit`'s layout, WidgetKit reloads, the Watch link |
| `plugins/withKinwallNative.js` | Config plugin: adds the native targets, links `KinwallKit` to every target, compiles `native/ios` into the app, keeps versions in step |
| `native/ios/` | Swift compiled into the iOS app itself (Siri and Shortcuts App Intents: lists, chores, what's on, what's for dinner, log reading, vote in a poll, add an event; see [docs/WIDGETS-AND-WATCH.md](docs/WIDGETS-AND-WATCH.md#siri-shortcuts-and-spotlight-app-intents)). Anything that changes the family's Kinwall needs an unlocked iPhone; asking what's on works while locked ([Locked iPhone](docs/WIDGETS-AND-WATCH.md#locked-iphone)) |
| `targets/widgets/` | WidgetKit extension (Home Screen, Lock Screen, StandBy) |
| `targets/watch/`, `targets/watch-widgets/` | The Apple Watch app and its complications |
| `targets/share/` | Share extension: **Kinwall** in the iOS share sheet: a link, place, photo or text to Kinwall, or a contact to import |
| `KinwallKit/` | Swift package shared by every native target: API client, models, pairing, Keychain storage. No UI. |
| `scripts/` | Build and install on a device, TestFlight upload |
| `.github/workflows/` | Commit check, release-please and the unsigned release builds |

`ios/` and `android/` are generated by `npx expo prebuild` and not committed. The native targets are added by [`@bacons/apple-targets`](https://github.com/EvanBacon/expo-apple-targets) from each `targets/*/expo-target.config.js`.

## Set up

Node 20 or later, then:

```bash
npm install
npm run typecheck
```

### iOS

Xcode (with the iOS and watchOS simulators) and CocoaPods. CocoaPods needs a UTF-8 locale; if `pod` is installed with `gem install --user-install`, put its `bin` folder on `PATH`.

```bash
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
npx expo prebuild -p ios --clean
npx expo run:ios                # builds, installs on a simulator, starts Metro
```

`npx expo run:ios --device <udid>` picks the simulator. Siri, Shortcuts and the Controls need a build signed with a team, even in the Simulator: re-sign the build with `IDENTITY=<your Apple Development identity> scripts/sign-simulator.sh <path>/Kinwall.app` and install it with `xcrun simctl install`. A Debug build for them also needs `ENABLE_DEBUG_DYLIB=NO` on the `xcodebuild` line. The Watch app is embedded in the iPhone app; to try it on a paired Watch simulator, install `Kinwall.app/Watch/KinwallWatch.app` from the build products with `xcrun simctl install <watch udid> …`.

Official production iOS builds can receive push from a self-hosted Kinwall server through
`push.kinwall.family`. The app verifies its installation with Apple App Attest and gives the server
a credential scoped to that phone token, server origin and push type. Credentials stay in secure
device storage, renew during refresh, and are revoked on sign-out. Hosted instances keep direct
APNs delivery. Configure `PUBLIC_URL` on a self-hosted server to match the address used in the app.
Builds without App Attest keep local medicine reminders; gateway expiry permits local scheduling
again at the next refresh. Local reminders use the phone's signed-in person, including a parent's
personal medicine schedule; the widgets keep their shared family access. The gateway and Apple
can read push text; medicine names stay off unless enabled for that device. Opening a notification
still requires access to the family's server.

Official Google Play Android builds can do the same through `push.kinwall.family` when the
server has no FCM credentials of its own. A Play Integrity verdict bound to the gateway's challenge,
and a signature from a key kept in the Android Keystore, get a credential scoped to the raw FCM
token, server origin and alert type (`src/androidPushGateway.ts`, `PushGateway.kt`). Debug,
sideloaded and unconfigured builds keep local medicine and daily reminders. Setup and the protocol
are in [docs/CHORE-NOTIFICATIONS.md](docs/CHORE-NOTIFICATIONS.md).

If a Live Activity’s push registration fails, the app keeps it and retries after 5 seconds, then
increases the automatic retry delay up to one minute while the app can run. Pending activity tokens are also
retried when the connection refreshes. A newer token replaces the older one; signing out, changing
servers, or turning off activity push cancels pending retries. Apple still controls delivery once
the registration succeeds.

On iPhone, reminders have buttons that work without opening the app: **Snooze** and **Open** on event reminders, **Taken** and **Snooze** on medicine reminders (a person's own iPhone), and **Done** on the chore nudge (off until turned on in iPhone Settings → Kinwall). A **Kinwall Focus filter** (Settings → Focus) can quiet other people's reminders and hide the health widgets. Leave-by and medicine reminders break through a Focus only in a build prebuilt with `KINWALL_TIME_SENSITIVE=1` (or `KINWALL_PUSH=1`), since a free Apple ID can't sign that entitlement. See [docs/WIDGETS-AND-WATCH.md](docs/WIDGETS-AND-WATCH.md#status).

### Android

JDK 17 and the Android SDK (Android Studio installs both; set `ANDROID_HOME`), then:

```bash
npx expo prebuild -p android --clean
npx expo run:android            # an emulator or a connected device
```

The Live Activities show on Android as ongoing notifications on their own **Timers and countdowns** channel: a cooking timer, a shopping trip (with **Got it** and **Open**) and the next leave-by or start-prep time, with countdowns that tick on their own. Android 16 promotes them to Live Updates (the status bar chip and the top of the Lock Screen). A cooking timer rings when it's up on its own **Cooking timers** channel, with the alarm sound until **Stop**. Leave-by and prep-by times are also scheduled ahead as exact alarms (`USE_EXACT_ALARM`, granted at install), so they appear on time with the app closed and no push. See [docs/PLAN.md](docs/PLAN.md#android-countdowns-built-2026-09-29).

**New chore notifications:** supported iOS push builds expose the web’s per-device **New chores**
switch (off by default), and tapping a message opens Chores. Firebase-configured Android builds
use the same server-owned switch through `PUT /api/push/android` with the matching Kinwall backend
and FCM credentials. Older servers and builds without Firebase keep local reminders. CI accepts
optional `KINWALL_GOOGLE_SERVICES_JSON` client configuration; no Firebase config or server key is
committed. See [setup, contract and rollout status](docs/CHORE-NOTIFICATIONS.md); these backend
changes still need deployment and physical-device delivery checks. No local poll or daily reminder
substitutes for immediate push.

**Anyone chore reminders:** in Kinwall’s Notifications settings, **Include Anyone chores** adds shared chores to this device’s daily chore reminder. It starts off, including on existing installs; personal reminders are unchanged. Enable the daily reminder separately in iPhone Settings → Kinwall, or Android’s Chores notification channel (8:00 AM). The choice is saved on this device and applies to background scheduling too. A shared-chore reminder opens Chores so you can choose who did it. Supported push-enabled iOS builds use the same option on their server subscription instead. The mobile and web updates are both needed to show the local reminder switch.

Also on Android (built 2026-09-30, [docs/WIDGETS-AND-WATCH.md](docs/WIDGETS-AND-WATCH.md#android)): a notification channel per purpose (Event reminders, Leave-by, Medicine, Chores, New chores, Timers and countdowns, Cooking timers), buttons on reminders (Snooze, Open, Taken, Done) that work without opening the app, four home-screen widgets (Now & Next, Chores, List, Take now) in the family's colors, launcher shortcuts, and Quick Settings tiles.

**Video call** on a contact's sheet (Android's counterpart to FaceTime there): the web app shows it when `window.kinwallNative.videoCall` is set, with an `intent:` link for Google Meet's call intent (`com.google.android.apps.tachyon.action.CALL`, `tel:` data, the one Google's Contacts and Phone apps start). `meetCall` in `src/links.ts` accepts only that link and `KinwallNative.videoCall` starts it, or opens Google Meet in the Play Store when it isn't installed. Chrome won't start that intent from a page, so the browser doesn't show the button.

## Sharing to Kinwall

Links, Maps places, photos and text can be shared to Kinwall from any app with a Share button (see Kinwall's [Add to Kinwall from your iPhone](https://github.com/JohnDuprey/kinwall/blob/main/docs/using/share-to-kinwall.md#with-the-kinwall-app)).

- **iOS:** a share extension (`targets/share/`, added by `@bacons/apple-targets`) sends what's shared to the family's `POST api/share` (KinwallKit `Share.swift`) and shows its one-line answer. A link goes as it is (the server tells a recipe from a restaurant, or with Outings on an event's or a place's page, which comes back as a "Check the outing" card). An Apple or Google Maps place (`Share.isMapsPlace`, mirroring the server's `mapsPlace`: maps.apple.com, google.<tld>/maps, maps.google.<tld>, maps.app.goo.gl, goo.gl/maps; shared as a link, or as text with the link in it, which Google Maps on iPhone does) asks "Restaurant or place?" first (Restaurant, Place, or **Place to visit** for Outings) and goes with `kind: restaurant`, `kind: place` or `kind: outing` and what the place's card says (`Share.PlaceCard`): Apple's location vCard gives `name`, `phone`, `address` (one line, no country) and `website` (its first URL that isn't a Maps link, `Share.placeCard(vCard:)`); Google's text gives `name` (the first line that isn't a link) and `address` (the next line, when it has a number or a comma, `Share.placeCard(text:)`). The server fills only a restaurant's or a contact's empty fields with them. A place comes back as a "Check the place" card (SharePreview) and saves a contact of kind place; a place to visit as a "Check the outing" card that saves to Outings → Places. A photo or text is read on the device (`native/ios/ShareReader.swift`, compiled into the extension and the app): an ISBN barcode is a book, sent straight away; otherwise Vision reads the words, then again in four overlapping quarters for small text a whole-page read misses (`Share.merged`), in Vision's order, a column at a time, put back together where Vision split them: a price read on its own goes on the most level name to its left along the photo's tilt, a row's pieces go on one line, and a name over two lines with its price on the second is one line (`Share.readingOrder`), and any QR code (a menu's QR code becomes an `Order online:`, `Menu link:` or `Website:` line when the words beside it say what it's for, else `QR code:`, which the server only shows; social media, review, payment and Wi-Fi codes are dropped, `Share.linkLines`) and, on iOS 26 with Apple Intelligence, the on-device FoundationModels model guesses the kind and rewrites the words in Kinwall's lines in one prompt. Several photos (up to 10, in the order shared) are read one at a time, each shrunk first to stay under the extension's memory limit ("Reading photo 2 of 3…"), and joined with `--- Page 2 ---` lines into one text; a barcode on any of them means a book. The kind guess and the tidy-up run once on the joined text, but the on-device model's context is small, so text over 4,000 characters (`Share.chunks`) goes part by part: whole pages together while they fit, a page over the limit split between lines. The model reads only the first part. For a menu it gives only the `Name:`, `Cuisine:`, `Phone:`, `Address:` and `Website:` lines, sent over all the words as read (`Share.menuText`): rewriting a whole menu took the model over 20 s a part and lost sections, while the server reads a photo's words well. The server skips the page lines. Several photos with no model guess are guessed a menu. A guess goes straight on as that kind, with "Not a menu?" (or "Not a book?") on what comes next; with no model, an unsure one, or one slower than 20 s it asks "What is this?" (Restaurant, Book, Event) and sends the words as read. A recipe, restaurant or book is sent with `preview: true` first, and the answer's `preview` fills a card in the sheet (`targets/share/SharePreview.swift`, laid out like the event form): the photo or cover, the name, the server's short lines (servings, ingredient and step counts, time and site; cuisine, phone, address and menu counts; author, format and shelf), and its `already` line when it's in Kinwall ("Already in Kinwall: 12 new items will be added."). Its title is "Check the recipe" (or restaurant, book), or "Looks like a menu" for a guess, which keeps "Not a menu?" under the button. **Add to Kinwall** sends the same share without `preview`, with the preview's `token` for a link so the server doesn't read the page again (`Share.Request.saving`); the ✕ closes the sheet without adding anything. A Kinwall too old for previews saves on the first send, as before. An event is sent as the model's lines, a `---` line, then the words as read (so the server can take a street the model left out), and its answer's `event` fills a SwiftUI form in the sheet (`targets/share/EventReview.swift`): Title, Date, All day, Starts, Ends (with no end read, the family's usual event length after the start, `GET api/settings` `defaultEventMinutes`, an hour on older servers), Place, Notes, and **Calendar** (the writable calendars from `GET api/calendars`, the family's default calendar for new events, `default: true`, first). **Add to calendar** sends it back with `save: true` and `calendarId`; **Save to Outings** sends it as `kind: outing` with the event as checked and the words it was read from (`Share.Request.outing`), so the server also reads the cost, ticket dates and ages (the event prompt's `Cost:`, `Ends:`, `Tickets:` and `Ages:` lines, or the words); the ✕ at the top right closes the sheet without adding anything. With no calendar the phone can add to, the event goes to the app to check instead. FoundationModels needs no entitlement and is weak-linked automatically (the iOS 17 target still launches). Something to check in the app (that event, or a book to pick, `review: true`) is tried at `family.kinwall.app:/open?to=shared&link=…` (`src/links.ts`); a share extension usually isn't allowed to open its app, so the link waits in the shared Keychain (`family.kinwall.link`, an hour), the sheet says "Open Kinwall to check it.", and `PendingLink` hands the link to the web app the next time the app comes forward. Anything saved (an event too) shows Kinwall's one line, and the sheet closes after about 3 s unless it's touched; there's no Open button, since the extension can't open its app. The **Add to Kinwall** App Intent (`native/ios/SiriIntents.swift`) does the same in Shortcuts, but saves straight away with no card (its **Photos** parameter takes one photo or several; it has no Siri phrase, since Siri can't take a photo or text by voice); with its optional **Calendar** parameter an event is saved there, without it the answer is the review link. It signs in with what the app keeps in the shared Keychain group `family.kinwall.shared`, the same group the widgets use: the OAuth tokens (`src/oauth.ts`; the extension refreshes them when they're about to lapse and saves the new ones back, one refresh at a time even when the calendars and the event are asked for together (a second refresh would use a spent refresh token and sign the phone out)). The app, its Siri actions and the share sheet each refresh in their own process (`src/tokenRefresh.ts`, KinwallKit `TokenRefresh`, Android `Share.freshTokens`): each starts from the saved tokens, the server hands the same new pair to the same refresh token sent twice within 30 seconds, and a refresh turned down reads the saved tokens again before signing out, since another process may have just rotated them. A new pair is saved before use, and the tokens and keys stay on this device (never in a backup), or on a paired device the page's key (`src/sharedKey.ts`, `family.kinwall.share`). Sign-out clears both. It needs full access: on a kid's phone or a wall device it says "Open Kinwall and sign in as a grown-up, then share again." Keychain sharing is available to a free Personal Team (unlike App Groups); the extension is one more App ID, `family.kinwall.app.share`, toward a free team's limit. If Kinwall isn't in the share sheet's row, tap **More** and turn it on.
- **Android:** `ShareActivity` in `modules/kinwall-native` (its own `SEND` filters for `text/plain` and `image/*`, `SEND_MULTIPLE` for images, all of them up to 10 in the order shared) is a small sheet over the app that shared, in the app's colors, light and dark. It does what the iOS sheet does with `POST api/share` (`Share.kt`, tested in `src/test/.../ShareTest.kt`; run `./gradlew :kinwall-native:testReleaseUnitTest` after a prebuild). Text with a Maps link in it (Google Maps shares "Name\nAddress\nhttps://maps.app.goo.gl/…") asks "Restaurant or place?" (with Place to visit) as on iOS and goes with `kind`, the first line as `name` and the next as `address` when it has a number or a comma (`Share.mapsPlace`). Other text that is a link (or one link with a title) goes as a link. A recipe, restaurant or book shows the same card as on iOS (`previewCard`: the photo or cover, loaded and shrunk on the phone, the name, the lines and the already-there line) with **Add to Kinwall** (filled, 48dp), "Not a menu?" after a guess, and **Cancel**, in the sheet's light and dark colors. A photo or other text is read on the device with ML Kit (`ShareReader.kt`): barcode scanning (the bundled model expo-camera already ships) sends an ISBN as a book and reads a menu's QR codes (`Share.linkLines`, as on iOS); text recognition (Latin, through Google Play services, model downloaded with the app via the manifest's vision `DEPENDENCIES`) reads the words, again in quarters, put back together from the lines' boxes and corners as on iOS (`Share.merged`, `Share.readingOrder`); entity extraction (English model, ~5 MB, downloaded the first time) finds dates, times, addresses, phone numbers, websites and ISBNs and turns them into Kinwall's header lines (`Date:`/`Time:`/`Place:`, with `Time:` only when it says AM or PM, since a bare "3:00" comes back as 3 AM; an address keeps its later lines only when they're whole lines of the words, since ML Kit runs one on into the next line's first word (`Share.address`), and an event's `Place:` takes the venue named before it on its line, "Riverside Park, 400 River Rd" (`Share.venue`); `Phone:`/`Address:`/`Website:`, `ISBN:`); and where the phone has Gemini Nano (ML Kit GenAI Prompt API, checked with `checkStatus` and never downloaded by the app; 20 s limit) it guesses the kind and tidies the words with the iOS prompts. Without the model, a menu's first line (when it's words, not a price) becomes its `Name:` and the lines its name, phone and address came from are left out of the menu (`Share.withHeaders`); the card shows it before anything is saved. Without the model, a day and no phone number guesses an event, prices or a phone number with an address a menu, an ISBN a book; otherwise it asks "What is this?". Several photos go as on iOS: read one at a time ("Reading photo 2 of 3…"), joined with page lines, the first 4,000 characters read by Gemini Nano (a menu's header lines over the words as read, `Share.menuText`), guessed a menu when nothing else can tell, and the card says what's new when the binder has the restaurant. An event goes as on iOS (the model's lines, `---`, the words as read) and fills the sheet's own fields (Title, the date, All day, Starts, Ends (the family's usual event length after the start when none was read, as on iOS), Place, Notes and a **Calendar** spinner starting on the family's default calendar, with the platform date and time pickers), with **Add to calendar**, **Save to Outings** (`Share.Request.outing`, as on iOS) and **Open in Kinwall**. A book to pick, or Open in Kinwall, opens in the app at `family.kinwall.app:/open?to=shared&link=…`; anything saved shows the line with **Open** and closes after about 3 s unless the sheet is touched. It signs in with the app's OAuth tokens from `Keychain.kt` (refreshed and saved back like iOS, one at a time) or a paired device's `family.kinwall.share` key. Entity extraction and Gemini Nano need Android 8 (their minSdk is overridden in the app manifest and the code checks first). Entity extraction's native library adds about 3.7 MB per ABI (the universal APK grows about 16 MB; a Play download about 4 to 5 MB).

A contact can be shared to Kinwall the same way, from the phone's Contacts app or any app that shares a vCard (see Kinwall's [Contacts docs](https://github.com/JohnDuprey/kinwall/blob/main/docs/using/contacts.md#share-a-contact-from-your-phone)). Photos are dropped first: Kinwall ignores them and they're most of a card's size.

- **iOS:** the share extension's activation rule (an `NSExtensionActivationRule` predicate in `targets/share/Info.plist`) also accepts `public.vcard`. A vCard shared as plain text counts as a contact too. While it works out what was shared the sheet says "Opening in Kinwall…", then "Reading contact…". `targets/share/ContactImport.swift` sends the vCard to `POST api/contacts/import/preview` and lays each contact out like its contact sheet: initials, name, nickname, title and company, marked **New contact** or **Already in Kinwall?**, then its phones, emails, addresses, websites, dates, tags and notes with their labels, and a choice like the web app's review (**Add this contact** or **Skip it**; for a duplicate **Skip it**, **Update the saved contact** or **Add as a separate contact**). **Save** (or **Update**) saves them with `POST api/contacts/import` (`strategy: create`, then `merge` with the matched contact). It stays in the sheet, signed in the same way as the recipe import, because an extension can't hand data to its app without an App Group, which a free Personal Team doesn't have. On a kid's phone or a wall device it says "Ask a parent to add contacts to Kinwall."
- **Android:** `ACTION_SEND` and `ACTION_SEND_MULTIPLE` intent filters for `text/x-vcard`, `text/vcard` and `text/directory`. Shared plain text that holds a vCard reaches `ShareActivity`, which hands it on to `MainActivity`. `MainActivity` hands the shared vCards to `SharedContacts.kt`, which reads them off the main thread (`EXTRA_STREAM` `content:` URIs only, or `EXTRA_TEXT`; 2 MB at most, a bigger share is dropped) into `shared-contacts.vcf` in the app's cache and rewrites the intent to `family.kinwall.app:/open?to=contacts/import&n=<time>`. `routeFor` passes `contacts/import` on, and `src/WebShell.tsx` takes the vCard once from the native module (`takeSharedContacts`) and fires the page's `kinwall:import-contacts` event (`importContactsScript` in `src/links.ts`), which opens Contacts on the web app's import review. On a device without parent access the page says to ask a parent.

## Scanning a barcode

The web app's **📷 Scan** buttons (the Reading tracker's Add a book, and shopping lists' add bar) show only in the app, which says it can scan with `window.kinwallNative.barcodeScanner`. The page posts `{ type: 'scanBarcode' }`; `src/Scanner.tsx` opens the back camera full screen (`expo-camera`, which reads EAN-13, EAN-8, UPC-A and UPC-E itself) and the first barcode it reads, as digits (`src/barcode.ts`), goes back to the page as a `kinwall:barcode` event, or `null` on Cancel. The back camera opens unless the page asks for the front one (`facing: 'front'`, a wall tablet); **🔄 Flip** switches. The camera permission is asked the first time; if it was turned down, the screen offers **Open Settings**. No microphone. A successful scan taps (`expo-haptics`) and beeps (`expo-audio`, `assets/sounds/scan-beep.wav`, a tone made for Kinwall); **🔊 Beep** on the scanner turns the sound off on this device. The beep is soft and low (about 800 Hz). On iPhone it's "ambient" audio: it mixes with music rather than pausing it, never pulls AirPods over from another device, and follows the silent switch; the app holds the audio only while it beeps. `expo-audio`'s config plugin is left out of `app.json` on purpose: it would add a microphone permission and background audio, which a beep doesn't need.

Activity plugins speak words with `Kinwall.speak()`. Android's WebView has no Web Speech, so in the app the page asks the system voice instead: the app says it can with `window.kinwallNative.speech`, the page posts `{ type: 'speak', id, text, rate, lang }` (or `{ type: 'stopSpeaking' }`), `expo-speech` says it (at most 500 characters), and the app answers with a `kinwall-native` event, `{ type: 'spoken', id }`, once it's finished, stopped or failed. On iPhone the app takes the audio only while it speaks: other audio ducks rather than pauses, and the app lets the audio go (so it comes back up) once nothing is left to say. Nothing claims the audio when the app opens.

Recipe preview cards on both platforms let you check and change a detected **Type** before
adding the recipe. See [Check a recipe before adding it](docs/SHARE-RECIPES.md), including
compatibility with older servers.

## Test the shared core

```bash
cd KinwallKit && swift test
```

With a throwaway local server, the live test also pairs and exercises chores and lists:

```bash
cd ../kinwall/server && DATA_DIR=$(mktemp -d) ADMIN_API_KEY=test-admin-key PORT=8177 npm start
cd KinwallKit && KINWALL_TEST_URL=http://127.0.0.1:8177 KINWALL_TEST_ADMIN_KEY=test-admin-key swift test
```

If `swift test` fails to code-sign with "resource fork, Finder information, or similar detritus not allowed", build outside `~/Documents`: `swift test --scratch-path /tmp/kinwallkit-build`.

## Install a test build

Each [GitHub Release](https://github.com/JohnDuprey/kinwall-mobile/releases) has builds made by CI, none signed with a real key (`.github/workflows/build.yml`):

| File | What it's for |
|---|---|
| `kinwall-<version>-android.apk` | Install on an Android phone or tablet: open it there and allow installs from your browser or file manager. Signed with a throwaway key made for that build, so it can't update, or be updated by, any other build (an earlier release, your own build, a future Play Store version): uninstall the old one first and sign in again. |
| `kinwall-<version>-android-unsigned.apk` | The same build unsigned, to sign with your own key (`apksigner`). Android won't install it as is. |
| `kinwall-<version>-ios-unsigned.ipa` | iPhone and iPad, with the widgets, share extension and Watch app inside. It has to be signed before it installs: re-sign it and its extensions with your own Apple ID in a re-signing tool, or build it yourself (below). A free Apple ID's signature lasts 7 days. Built without the push entitlement, so push notifications and Live Activity push don't work; the Live Activities the app starts itself do. |
| `kinwall-<version>-ios-simulator.app.zip` | For the iOS Simulator in Xcode: unzip, then `xcrun simctl install booted Kinwall.app`. |
| `SHA256SUMS.txt` | Checksums: `sha256sum -c SHA256SUMS.txt`. |

**Releases** are made by [release-please](https://github.com/googleapis/release-please) (`release-please-config.json`): it keeps a `chore: release x.y.z` pull request open with the next version and `CHANGELOG.md`, from the Conventional Commits on `main`. Merging it tags `vX.Y.Z`, makes the release, bumps `app.json` and `package.json`, and runs the builds, which attach the files above. The app's versions are its own, not the server's. A test build of any branch: **Actions → App builds → Run workflow** with no tag (the files stay on the run, as `kinwall-<version>-<commit>-android` and `…-ios`); with a release's tag it rebuilds that release's files.

**Build numbers** come from the version: iOS `buildNumber` and Android `versionCode` are `major*10000 + minor*100 + patch` (0.2.0 is 200), so each release's are higher than the last. CI passes the number as `KINWALL_BUILD_NUMBER`, which `app.config.js` puts over `app.json`'s; local builds keep `app.json`'s. Minor and patch stay under 100.

## Install on your own devices

**iPhone and iPad:** sign in to Xcode with your Apple ID (**Xcode → Settings → Accounts**), pair the device (by cable once, then Wi-Fi works) and turn on **Developer Mode** on it. Then:

```bash
TEAM=<your team ID> scripts/install-device.sh
```

The script runs `expo prebuild` and installs a Release build with the JavaScript bundled in (`CONFIG=Debug` for one that loads from `npx expo start`).

- **Free Apple ID:** the first time, trust your developer account on the device (**Settings → General → VPN & Device Management**). The build stops opening after 7 days; run the script again to renew it.
- **Apple Watch:** the Watch app comes inside the iPhone app. For a development build the Watch has to be paired with Xcode too (it connects over the network, so a firewall blocking incoming connections stops it). Then install it from the iPhone's **Watch** app → **Available Apps**.
- **Paid membership (not enrolled yet):** each release uploads to TestFlight from GitHub Actions (`testflight.yml`, once its secrets are set; docs/PUBLISHING.md), and `TEAM=<team ID> scripts/testflight.sh` does the same from a Mac.

**Android:** turn on USB debugging on the phone and run `npx expo run:android --variant release`.

## EAS builds

`eas.json` has three profiles: `development` (a dev client; iOS simulator build), `preview` (internal distribution: an Android APK and an ad-hoc iOS build) and `production` (store builds, build numbers kept by EAS). With an Expo account and the EAS CLI:

```bash
npx eas-cli build -p android --profile preview
npx eas-cli build -p ios --profile production
```

## License

[AGPL-3.0](LICENSE), like Kinwall itself. Kinwall is built by John Duprey with Claude Code, with UI/UX design decisions by Ashley Duprey.

Built on open source: [Expo](https://github.com/expo/expo) and [React Native](https://github.com/facebook/react-native), [react-native-webview](https://github.com/react-native-webview/react-native-webview), [react-native-android-widget](https://github.com/sAleksovski/react-native-android-widget) by Stefan Aleksovski and [`@bacons/apple-targets`](https://github.com/EvanBacon/expo-apple-targets) by Evan Bacon (all MIT). Thank you. The web app inside has its own [credits](https://github.com/JohnDuprey/kinwall/blob/main/docs/contributing/credits.md).

### Recovering a connection

A temporary page-load connection failure retries automatically twice (after one and three
seconds) before showing **Can't reach Kinwall**. If the app is in the background, the retry
waits until it opens again. **Try again** starts a fresh page at the last Kinwall address.
Certificate errors still appear immediately. Only a page that renders successfully resets the retry
count. Checks for a blank or unresponsive page stop when the app goes into the background
or starts another load; old checks cannot restart a replacement page.

## Web/native bridge: printing

Updated iPhone, iPad and Android builds expose `window.kinwallNative.print = true` when the
native printing module and the system's printing support are available. Older builds omit it.
The recipe reader sends `{ type: 'print', title: 'Tacos' }` through
`window.webkit.messageHandlers.kinwall.postMessage`. The existing main-frame shim forwards
that call to `window.ReactNativeWebView.postMessage` on **both platforms**, adding this launch's
nonce; Android gets a shimmed `window.webkit.messageHandlers` object. The shell ignores messages
with a missing/wrong nonce, a different origin, or a plugin page, as it does for other native actions.
Unknown message types do nothing. A missing, non-string or blank title uses **Kinwall recipe**.

The shell tags a non-collapsable native View containing only its WebView. Expo's native view
lookup resolves that React tag on the UI thread, then a public subview traversal finds the live
`WKWebView`/`android.webkit.WebView` inside it. This works across React Native's Fabric wrappers
without reaching into react-native-webview's private fields or searching another screen's views.
iOS uses `viewPrintFormatter()` with `UIPrintInteractionController` (a popover anchored to the
WebView on iPad); Android uses `PrintManager.print` and `createPrintDocumentAdapter(title)`.
Both print the current document using the engine's print layout, including the recipe's
`@media print` rules for recipe-only, black-on-white output. The app neither serializes HTML
nor fetches another copy. Print layout belongs to the web app; both updates are needed for its
Print button. The system owns printer/PDF choices; repeated taps during an active job are ignored.

## Development checks

Run `npm run typecheck`, `npm test`, `swift test --package-path KinwallKit`, and
`CI=1 npx expo prebuild --clean --no-install`; remove generated `ios/` and `android/` afterward.
The Checks workflow also uses the existing Expo/Gradle setup on Ubuntu with JDK 17 and the Android
SDK to run `cd android && ./gradlew :kinwall-native:testReleaseUnitTest`. This compiles the real
native module and runs its JUnit tests, including `PushGatewayTest`'s P-256 signature verification
and malformed DER rejection. CI requires the gateway JUnit report to contain executed, passing
tests and retains the XML/HTML reports as artifacts. This job has no release environment or
secrets and does not sign, upload, publish, or send notifications. To run it locally, prebuild
Android first and use the same Gradle command with a JDK and Android SDK installed.

## Mac Free time helper

[`mac/`](mac/README.md) contains a separate plain Xcode project for an administrator-installed
macOS helper. It pairs standard Mac accounts to existing child devices and shows a menu-bar
countdown with a hide-only Free time shield. Build, package and standard-account QA instructions
are in its README; it is independent of Expo and the mobile App Store release targets.
