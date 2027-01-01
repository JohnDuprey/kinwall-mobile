# Reminders and notifications in the app

What the app's notifications do, and what needs push from the family's server. For what each notification says and the web settings, see Kinwall's [Notifications](https://github.com/JohnDuprey/kinwall/blob/main/docs/using/notifications.md). For the native push protocols in detail, see [CHORE-NOTIFICATIONS.md](CHORE-NOTIFICATIONS.md).

## Reminders on the device

The app schedules some reminders itself, from the data it already has, so they work with no push at all:

- **Event reminders**, at each event's reminder times.
- **Leave-by and start-prep times**, for the person the phone belongs to.
- **Medicine reminders**, on a person's own phone, without the medicine's name.
- **The Chore reminder**, once a day on a person's own phone ("2 chores left today"). It's off until you turn it on in the phone's settings (below). A chore that's only required on school days doesn't count on a day without school (`optional` from `GET /api/chores/day`, read for the day each reminder is for), so a day where that's all that's left gets no reminder, and one already scheduled is taken away at the next refresh.

They're scheduled again each time the app opens, goes to the background, or refreshes in the background. If Kinwall can't be read then, the reminders already scheduled stay as they were: event reminders when the calendar can't be read, medicine reminders when the medicines (or whose phone it is) can't be read, and a day's Chore reminder when that day's chores can't be read. A read that answers still takes away a dose that's been taken, a medicine that's been removed, or medicines turned off. A medicine or Chore reminder kept this way is still dropped once the phone belongs to someone else, and signing out clears them all.

Details, including the buttons and the Focus filter, are in [WIDGETS-AND-WATCH.md, Status](WIDGETS-AND-WATCH.md#status) and, for Android, [WIDGETS-AND-WATCH.md, Android](WIDGETS-AND-WATCH.md#android).

### Buttons on reminders

Reminders have buttons that work without opening the app, on iPhone and Android:

| Reminder | Buttons |
|---|---|
| Event reminder | **Snooze** and **Open** |
| Medicine reminder (a person's own phone) | **Taken** and **Snooze** |
| Chore reminder | **Done**, when it's a single chore without an open checklist |

On iPhone, a **Kinwall Focus filter** (**Settings → Focus → a Focus → Add Filter → Kinwall**) can quiet other people's reminders and hide the health widgets.

### Chore reminder

Kinwall's web settings call it **Chore reminder**. In the app it's turned on in the phone's own settings:

- **iPhone:** **Settings → Kinwall → Chore nudge**, with its time (7:00 AM to 7:00 PM).
- **Android:** the **Chores** notification channel (**Settings → Apps → Kinwall → Notifications**). It comes at 8:00 AM.

**Include Anyone chores**, in Kinwall's **Settings → Notifications**, adds shared chores to this device's Chore reminder. It starts off, including on existing installs; personal chores are unchanged. The choice is saved on this device and applies to background scheduling too. A shared-chore reminder opens Chores so you can choose who did it. The switch needs both an updated app and an updated web app. Push-enabled iPhones use the same option on their server subscription instead.

### Time Sensitive reminders (iPhone)

Leave-by and medicine reminders break through a Focus only in a build prebuilt with `KINWALL_TIME_SENSITIVE=1` (or `KINWALL_PUSH=1`), since a free Apple ID can't sign that entitlement. App Store and TestFlight builds have it.

### Android channels

Android has a notification channel per purpose: Event reminders, Leave-by, Medicine, Chores, New chores, Timers and countdowns, and Cooking timers. Each is tuned in **Settings → Apps → Kinwall → Notifications**. See [WIDGETS-AND-WATCH.md, Notification channels](WIDGETS-AND-WATCH.md#notification-channels).

The Live Activities show on Android as ongoing notifications on **Timers and countdowns**: a cooking timer, a shopping trip (with **Got it** and **Open**) and the next leave-by or start-prep time, with countdowns that tick on their own. Android 16 promotes them to Live Updates (the status bar chip and the top of the Lock Screen). A cooking timer rings when it's up on its own **Cooking timers** channel, with the alarm sound until **Stop**. Leave-by and prep-by times are also scheduled ahead as exact alarms (`USE_EXACT_ALARM`, granted at install), so they appear on time with the app closed and no push. See [PLAN.md, Android countdowns](PLAN.md#android-countdowns-built-2026-09-29).

## Push from the family's server

Push lets the server send notifications while the app is closed: new chores, family messages, summaries and list updates, and Live Activities started from the server. Event reminders always stay local on the device.

### iPhone and iPad

App Store and TestFlight builds register with Apple push (APNs). Builds you make yourself without `KINWALL_PUSH=1`, and the unsigned GitHub builds, keep local reminders only.

- **A server configured with the app's own Apple push key** sends directly. Only the app's publisher holds that key.
- **Any other server**, such as one a family runs itself, can push to the official app through the push gateway at `push.kinwall.family`. The app proves it's a genuine install with Apple App Attest, and gives the server a credential scoped to that phone's token, the server's address and the push type. Set `PUBLIC_URL` on the server to match the address used in the app.

Credentials stay in the phone's secure storage, renew during refresh, and are revoked on sign-out. If the gateway credential expires, the app goes back to scheduling reminders locally at the next refresh. Builds without App Attest keep local medicine reminders.

Local reminders use the phone's signed-in person, including a parent's personal medicine schedule; the widgets keep their shared family access. The gateway and Apple can read push text, so medicine names stay off unless enabled for that device. Opening a notification still needs access to the family's server.

### Android

Google Play builds can do the same through `push.kinwall.family` when the server has no FCM (Firebase Cloud Messaging) credentials of its own. A Play Integrity verdict bound to the gateway's challenge, and a signature from a key kept in the Android Keystore, get a credential scoped to the phone's FCM token, the server's address and the alert type (`src/androidPushGateway.ts`, `PushGateway.kt`). Debug, sideloaded and unconfigured builds keep local medicine and daily reminders. Setup and the protocol are in [CHORE-NOTIFICATIONS.md](CHORE-NOTIFICATIONS.md#android-self-hosted-push-gateway).

### New chores

**New chores** is a per-device switch in Kinwall's **Settings → Notifications**, off by default. On push-enabled iPhones and Firebase-configured Android builds it sends a notification when a chore is added, and tapping it opens Chores. Older servers and builds without push keep local reminders, and nothing local stands in for it: there's no polling for new chores. See [CHORE-NOTIFICATIONS.md](CHORE-NOTIFICATIONS.md).

### Live Activity push registration

If a Live Activity's push registration fails, the app keeps the activity and retries after 5 seconds, then increases the retry delay up to one minute while the app can run. Pending activity tokens are also retried when the connection refreshes. A newer token replaces the older one. Signing out, changing servers, or turning off activity push cancels pending retries. Apple still controls delivery once the registration succeeds.

## Sealed server pushes

The signed-in phone tries a local RFC 8291 round trip with its stored key before it
registers that key. The gateway sees no registration key. The app sends an explicit
null on failure or key loss, retries a strict older server once without the field,
and deletes the subscription and keys at sign-out. Offline deletion on the server
is best effort. Keys rotate after 90 days, with seven days to receive older messages.
The phone treats alert encryption as confirmed only when the server echoes the phone's
alert key ID. Live Activities check their separate key ID. Servers that omit the
confirmation can still register tokens, and the phone retries an explicit mismatch.
If a push token still belongs to a previous sign-in, local reminders stay available
while the app waits to register. An OAuth sign-out queues grant revocation in secure
storage if the server is unreachable. When it answers the revocation, the app can
retry registration without changing the push key.
Keep the registration, envelope, text and key material out of logs.

The notification service opens alerts using the shared iOS Keychain after first unlock.
A tap can retry decryption after unlocking. Silent sync only supplies a server hint to the
existing authenticated refresh. Android keeps a Keystore-encrypted file outside backups
and handles data messages once, even in the foreground. Unreadable alerts say
“New notification” and “Open Kinwall to read it.” Repeats are quiet. Live Activity
decryption has a separate key and stays disabled pending the locked phone check.
An opened update can show its title before the widget has cached the start. The
start still supplies the activity type and any actions that require its attributes.
The generic fallback has no countdown. Its message can wrap on Apple Watch and CarPlay.
Use test households to check medicine through Focus, Watch forwarding, Android Doze,
battery saver, restart, app closed and foreground delivery before enabling a rollout.
The OS can delay background work. A successful key check alone cannot verify delivery.

On a Mac run the shared vectors from the repository root with

```sh
xcrun swiftc modules/kinwall-native/ios/SealedPush.swift test/swift/sealed-push/main.swift -o /tmp/kinwall-sealed
/tmp/kinwall-sealed test/push-fixtures/*.json
```

After a clean Expo prebuild, run Android tests with
`(cd android && ./gradlew :kinwall-native:testReleaseUnitTest :app:assembleDebug)`.
The JSON files in `test/push-fixtures` contain only test material, including RFC 8291 Appendix A.
