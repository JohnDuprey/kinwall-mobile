# What the app adds to the web page

The app shows the family's Kinwall web app in a web view. This page covers the native features the web app uses through the app, and how the two talk. It's for contributors; families only see the result in Kinwall's own screens.

The web app knows it's inside the app from `window.kinwallNative`, which lists what this build can do. A page posts messages through `window.webkit.messageHandlers.kinwall.postMessage`. On both platforms the app's own main-frame shim forwards them to `window.ReactNativeWebView.postMessage` with a nonce made at each launch (Android gets a shimmed `window.webkit.messageHandlers` object). The shell ignores messages with a missing or wrong nonce, from a different origin, or from a plugin page (`src/bridge.ts`). Unknown message types do nothing. The app answers with `kinwall-native` (or `kinwallnative`) events on the page.

A feature that needs both sides shows only when the web app is new enough to use it and the app build advertises it. Older apps leave the flag out, so the web app hides the button.

## Status bar

**Settings → General → This screen → Hide status bar** controls the time, battery and signal icons at the top of the app. It changes immediately and is saved on this device across relaunches, sign-outs and server changes (`src/statusBar.ts`, SecureStore). It's off by default on iOS and Android, so the status bar shows; a saved choice takes precedence.

- The settings row needs an updated web app and a shell advertising `window.kinwallNative.statusBar` with its boolean `statusBarHidden` state. The trusted `{ type: 'statusBar', hidden: boolean }` message saves the choice; the shell acknowledges it with `kinwallnative`.
- iOS lays out using WebKit's safe-area insets and the acknowledged visibility. Android keeps SafeAreaView around the web view so system bars and camera cutouts remain clear.
- The optional appearance field `statusBarColors` supplies light and dark accent surfaces, saved with the appearance. A native strip paints the shown status-bar area, with white or black icons picked by WCAG contrast against that surface. Older web apps fall back to their frame color; the Night screen supplies black.
- The native sign-in and address screens keep their own visible status bar.

## The demo

**Try the demo** on the first screen opens the demo family (demo.kinwall.family) with no sign-in. Nothing is saved there, and **Leave demo** in its top bar goes back to the first screen. The demo shows the Live Activities too: Sam's next leave-by, a cooking timer and a shopping trip.

The demo also shows what's native, with sample data built into the app (no server):

- On iPhone and iPad the widgets show the demo family ("Our Family", marked **Demo**: today's events, Maya's and Leo's chores, Groceries). The first time, a short tip says how to add a widget.
- On both platforms, two sample reminders arrive about 20 and 60 seconds after entering (Soccer Practice, then Leo's chores), each opening the demo's calendar or chores when tapped.
- The Android widgets show the demo family too while the demo is open; a tap opens the demo instead of ticking.
- The Watch has no demo data.

`src/demo.ts` sets a flag in the shared Keychain group (`family.kinwall.demo`, KinwallKit's `SharedKeychain.demoStore`) that the widgets read; they ignore it whenever a real family is connected. Leaving the demo, connecting a server, or relaunching the app clears the flag and cancels the demo's reminders (identifiers `demo:…`; real reminders are `rem:…` and are never touched).

For trying web changes in the demo with a debug build, see the README's [Try web changes in the demo](../README.md#try-web-changes-in-the-demo). Routine mode's demo on a real device is in [ROUTINE-MODE.md](ROUTINE-MODE.md#the-demo-on-a-real-iphone-or-ipad).

## Scanning a barcode

The web app's **📷 Scan** buttons (the Reading tracker's Add a book, and shopping lists' add bar) show only in the app, which says it can scan with `window.kinwallNative.barcodeScanner`.

- The page posts `{ type: 'scanBarcode' }`. `src/Scanner.tsx` opens the back camera full screen (`expo-camera`, which reads EAN-13, EAN-8, UPC-A and UPC-E itself). The first barcode it reads, as digits (`src/barcode.ts`), goes back to the page as a `kinwall:barcode` event, or `null` on Cancel.
- The back camera opens unless the page asks for the front one (`facing: 'front'`, a wall tablet); **🔄 Flip** switches.
- The camera permission is asked the first time. If it was turned down, the screen offers **Open Settings**. No microphone.
- A successful scan taps (`expo-haptics`) and beeps (`expo-audio`, `assets/sounds/scan-beep.wav`, a soft, low tone of about 800 Hz made for Kinwall). **🔊 Beep** on the scanner turns the sound off on this device.
- On iPhone the beep is "ambient" audio: it mixes with music rather than pausing it, never pulls AirPods over from another device, and follows the silent switch. The app holds the audio only while it beeps.
- `expo-audio`'s config plugin is left out of `app.json` on purpose: it would add a microphone permission and background audio, which a beep doesn't need.

## Speech

Activity plugins speak words with `Kinwall.speak()`. Android's WebView has no Web Speech, so in the app the page asks the system voice instead:

1. The app says it can with `window.kinwallNative.speech`.
2. The page posts `{ type: 'speak', id, text, rate, lang }` (or `{ type: 'stopSpeaking' }`), and `expo-speech` says it (at most 500 characters).
3. The app answers with a `kinwall-native` event, `{ type: 'spoken', id }`, once it's finished, stopped or failed.

On iPhone the app takes the audio only while it speaks: other audio ducks rather than pauses, and comes back up once nothing is left to say. Nothing claims the audio when the app opens.

## Video calls (Android)

**Video call** on a contact's sheet is Android's counterpart to FaceTime there. The web app shows it when `window.kinwallNative.videoCall` is set, with an `intent:` link for Google Meet's call intent (`com.google.android.apps.tachyon.action.CALL`, `tel:` data, the one Google's Contacts and Phone apps start). `meetCall` in `src/links.ts` accepts only that link, and `KinwallNative.videoCall` starts it, or opens Google Meet in the Play Store when it isn't installed. Chrome won't start that intent from a page, so the browser doesn't show the button.

## Printing

Updated iPhone, iPad and Android builds expose `window.kinwallNative.print = true` when the native printing module and the system's printing support are available. The recipe reader sends `{ type: 'print', title: 'Tacos' }`. A missing, non-string or blank title uses **Kinwall recipe**.

- The shell tags a non-collapsable native View containing only its WebView. Expo's native view lookup resolves that React tag on the UI thread, then a public subview traversal finds the live `WKWebView` or `android.webkit.WebView` inside it. This works across React Native's Fabric wrappers without reaching into react-native-webview's private fields or searching another screen's views.
- iOS uses `viewPrintFormatter()` with `UIPrintInteractionController` (a popover anchored to the WebView on iPad). Android uses `PrintManager.print` and `createPrintDocumentAdapter(title)`.
- Both print the current document using the engine's print layout, including the recipe's `@media print` rules for recipe-only, black-on-white output. The app neither serializes HTML nor fetches another copy. Print layout belongs to the web app.
- The system owns printer and PDF choices. Repeated taps during an active job are ignored.

## Recovering a connection

A temporary page-load failure retries automatically twice (after one and three seconds) before showing the error screen. If the app is in the background, the retry waits until it opens again. **Try again** starts a fresh page at the last Kinwall address.

The error screen says what went wrong in plain words (`loadProblem` in `src/loadRecovery.ts`), with the system's own message in small print for support:

- **You're offline**: the device has no connection (including a cold launch in airplane mode). Kinwall opens by itself once the device is back online.
- **Can't reach Kinwall**: the server didn't answer (timed out, address not found, refused). Kinwall keeps trying and opens once it does.
- **Can't open Kinwall securely**: the server's certificate isn't trusted. No automatic retry.

For the first two, the app asks the server's `api/health` every 3, 5, 10, 20 and then 30 seconds while it's open (`createReconnect`), and loads the page as soon as it answers. In the background it stops asking and checks again on return.

- Certificate errors appear immediately.
- Only a page that renders successfully resets the retry count.
- Checks for a blank or unresponsive page stop when the app goes into the background or starts another load; old checks can't restart a replacement page.

See [PLAN.md, M1](PLAN.md#m1-the-iphone-and-ipad-app-web-ui-in-a-native-frame) for the launch screen, key refresh and blank-page recovery.
