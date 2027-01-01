# Widgets, Apple Watch and Siri

What the app does outside the web view: widgets, Controls and Live Activities on iPhone and iPad, the Apple Watch app and its complications, Siri, Shortcuts and Spotlight, and the Android widgets, reminder buttons and tiles. It started as a menu of ideas, so each row has a tag:

- **Built:** in the app now.
- **First:** planned for the first pass. Most of these are built too; [Status](#status) says what's been checked.
- **Later:** a possible follow-up, not built.

The milestones these belong to (M3 widgets, M4 Watch, M5 Siri) are in [PLAN.md](PLAN.md#milestones).

## Things that shape every feature

- **Widgets and the Watch get their own key.** An OAuth key that refreshes and rotates can't safely be shared between the app, a widget and a watch, because two refreshers would end the grant. Instead, the signed-in app creates a separate everyday-access key for its widgets ("Widgets on this iPhone") and one for the Watch. Each can be revoked on its own under Settings → Access. The Watch key is minted directly with the phone’s sign-in using `purpose: "watch"`; it follows that sign-in’s person for private check-ins. A parent’s widgets remain shared and cannot mint themselves a personal Watch connection. Changing the phone’s person replaces the Watch key; changing a chores filter on the Watch does not change private access. This needs a small server route that lets an OAuth-signed-in app mint a display key for itself.
- **Sharing that key with the widget** uses a shared Keychain group (`family.kinwall.shared`), which works on a free Personal Team, so the widgets never pair separately.
- **Local notifications work without the paid account.** The app can schedule reminders on the device from the data it already has: event reminders, leave-by times and the Chore reminder. Builds without push (a free Apple ID, or the unsigned GitHub builds) still get these reminders. The Watch mirrors iPhone notifications automatically.
- **Widgets update on a budget,** about every 15 to 60 minutes, plus right away after a tap inside the widget. Countdowns ("in 12 min") use the system's live timer text, so they tick without refreshes.
- **What the family turned off stays off.** Kinwall's Settings → Features (`GET /api/settings` `features`; a switch an older server doesn't send counts as on) reaches every native surface, with no extra cache: each widget fetch asks for the settings too, and the app redraws the widgets when it sees the switches change (`src/spotlight.ts`). Chores off: the Chores widgets and the Watch's My chores say "Chores are turned off in Kinwall", the Chores-left rings read "Off", Today and Siri's "What's on today" leave chores out, and "Mark a chore done" answers "Chores are turned off in Kinwall." Lists off: the List widgets and the Watch's Lists say so, Siri's Add to a list, Add to Groceries and Start shopping answer "Lists are turned off in Kinwall." and save nothing, the Add to Groceries and Start shopping controls (and Android's Groceries shortcut and tile) just open the app, and Spotlight drops lists. Meals and Contacts off: Spotlight drops recipes or contacts. Check-ins off: the Daily check-in and Energy battery widgets and the Watch's Check-in say "Check-ins are turned off in Kinwall", and the battery gauges read "Off". Medicine shows only with medication reminders on and the Health tracker on (settings `medications` and `features.trackersHealth`, as the server decides); otherwise Take now (iOS, Android, the Watch screen and complication) says "Medicine is turned off in Kinwall" or "Off". Rewards appear nowhere natively, so `rewardsEnabled` has nothing to hide. Cooking and shopping activities start from the web app. Leave-by and medicine activities can also start through Apple push while the app is closed; the server rechecks their feature and device choices.
- **"Who am I" on a device.** A watch, or a widget set to one person, knows whose chores to show and who gets the points for an Anyone chore. That removes the "Who did it?" question wherever the answer is obvious.

## Widgets (iPhone and iPad)

### Home Screen

| Widget | Sizes | What it shows | Tag |
|---|---|---|---|
| **Now & Next** | Small, medium | What's on now, what's next, and a live "leave in 12 min" countdown. Surfaces itself in the Smart Stack as leave-by nears. | First |
| **Today** | Medium, large | A small Board: today's events (once they're all over, "5 events earlier today", as the app's Today card says), chores left per person, what's due. | First |
| **Chores** | Small to large, interactive | Everyone, one person (with or without Anyone chores), or only Anyone chores, with a tap to tick off. Set to a person, it credits them for Anyone chores; otherwise an Anyone chore opens the app to ask who did it. A chore with an open checklist opens the checklist in the app. The small size uses the chore's emoji as the checkbox so titles get two lines. A chore that's only required on school days shows "· Optional" on a day without school, is listed after the ones left and isn't counted in "N left" (`ChoreDay.optional`, `isLeft`; Android's Chores widget too); it can still be ticked. | First |
| **List** | Medium, large, interactive | A chosen list, Groceries by default (`FamilyList.groceries`: the family's default Groceries list, else the first Groceries-type list, else one named Groceries, else the first shopping list; Siri and the controls pick the same way): tick items off in the widget. **Add** opens a quick-add in the app. | First |
| **Leaderboard** | Small, medium | This week's points and streaks. Motivating on a kid's iPad. | Later |
| **Family photo** | Small to large | A rotating picture from the family album, like the Board's photo card. Great in StandBy. | Later |
| **Countdown** | Small | Days until a chosen event or the next birthday ("Beach trip in 12 days"). | Later |
| **Week** | Large, extra large (iPad) | The next seven days as a list. | Later |

### Lock Screen

| Widget | What it shows | Tag |
|---|---|---|
| **Next event** (inline and rectangular) | "Soccer · 4:00 · leave 3:40" | First |
| **Chores left** (circular) | A ring filling as today's chores get done | First |
| **Take now** (circular, rectangular, inline) | Medicines due now: how many, and whose. Names stay "Medicine" unless the widget's **Show medicine names** is on and the server shares names with this device (a person's own device, or a wall with names on) | Built |
| **List count** (circular) | Open items on Groceries | Later |
| **Points** (circular) | My points this week | Later |

### StandBy and nightstand

**Clock & next** (small) is made for StandBy: a big clock (one timeline entry a minute from a single fetch) and what's next, with the leave-by time. The other small widgets work in StandBy too. The Family photo and Now & Next widgets suit a charging iPhone on the kitchen counter.

### Controls (Control Center, Lock Screen, Action button)

| Control | What it does | Tag |
|---|---|---|
| **Add to Groceries** | Opens Groceries in the app, at its add field (a control can't take typing). In Shortcuts its action is **Open Groceries**, so it isn't confused with Siri's Add to Groceries, which adds the item | Built |
| **Start shopping** | Opens shopping mode on Groceries | Built |
| **Night screen** | Opens the app on the dim night clock | Built |

Built 2026-09-29 in `targets/widgets/Controls.swift` (iOS 18 and later; on iOS 17 they aren't offered). Each runs an open-the-app intent from `native/ios/OpenIntents.swift`, compiled into the app and the widget extension, so iOS runs it in the app. They work from Control Center, the Lock Screen's control slots and the Action button. Checked in the Simulator: all three are offered under Kinwall in Control Center, and Night screen opens the night clock. A one-line quick-add without opening the app would need Kinwall's own small add screen; the web app's list is the add screen for now.

### Tap feedback

Every tap in a widget, Live Activity or the Watch shows at once that it landed, and says so when it doesn't save:

- **Chores, List, Take now and Daily check-in widgets:** each button is a `Toggle(isOn:intent:)`, which the system flips the moment it's tapped, before the intent runs, so the chore's tick, the item's check, **Taken** or the picked answer show at once (`TickToggleStyle`); counts dim while it saves (`invalidatableContent`) and symbols change with an animation. The intent then leaves a line under the rows (KinwallKit `WidgetTapNote`): "Ticked off Practice piano." for about 8 seconds, or, when it didn't save, "Practice piano didn't save. Kinwall said: …" (or "Can't reach Kinwall right now, so try again.") for 5 minutes, with the row back as Kinwall has it (the timeline reloads; offline, Chores and List keep their last read rows, and a List widget left on its default list remembers which list that was; KinwallKit `LastRead` keeps these only for the sign-in that read them, keyed by a digest of the server and the widgets' key, and clears them when that changes or on sign-out, so another family's or server's rows never show). A ticked chore or item stays in its row, ticked, while the done line shows (`WidgetTapNote.held`), so the rows below don't move up under a quick second tap; tapping it again then, or the system's double tap, doesn't send the save twice (`WidgetTapNote.claim`). The tap stays claimed until its save returns; the widgets' requests give up after 20 seconds (`WidgetTapNote.session`, well inside the time a widget's intent gets), and if the widget's process dies mid-save, the claim lapses after 30 seconds. A tap on a row still saving says "Still saving Milk…" instead of doing nothing. Different taps on the same thing (Taken then Snooze, two answers to one check-in question, a tick then an untick) save one after another in the order tapped (KinwallKit `TapLine`, within the widget's process), so an earlier tap can't land last; a new value takes the thing over, so Taken, Snooze, Taken sends all three and only a repeat of the latest is a double tap, and a tap that waited its turn gets a fresh claim. Each save owns its claim, so the first Taken answer cannot release the later Taken claim; an intervening undo also clears the earlier tick’s retry id when its turn comes. A save that may have been sent but got no answer (no answer in time, the connection dropped, or the system ended the tap after its 30 seconds, which a tap waiting behind slow ones can reach) may still have landed, so it never says "didn't save": "Milk may have saved. Check here before trying again.", and the row is read again; problem lines get room to wrap (with fewer rows and balanced columns in compact widgets), so the check-before-retrying instruction stays visible; a chore's retry that day, while that line shows, sends the same `operationId`, so it counts once; a later tick on an ongoing chore is a new one. A held chore re-ticked keeps whoever did it (`ChoreDay.credit(onWidgetOf:)`). A tap on another row saves as usual, and a tap that didn't save can be tried again at once. With no cached answer, an offline Chores or List widget shows "Can't reach Kinwall right now"; a successful empty answer keeps the real empty state. A Keychain that can't be read just then (before the first unlock after a restart) isn't a sign-out: the widgets say "Can't reach Kinwall right now", never "Open Kinwall to sign in", and nothing kept is cleared; but whose the kept rows are can't be checked then, so none are shown until the key can be read (`LastRead.value(_:from:_:)`). Only a Keychain error counts: an item that reads but isn't a sign-in is no sign-in. Widgets can't play haptics. Android's widgets give the same lines (see Widgets under Android).
- **Live Activities:** the intent updates the activity before it saves, so a tap shows at once, as Android's Live Updates do: **Got it** moves to the next item with "Ticking off Dish soap…", then "✓ Got Dish soap"; **Taken** says "Saving…", then shows "Taken" and "💊 Marked as taken" without buttons and ends 2 seconds later (the Lock Screen keeps it 2 seconds more; if the app closes in between, its next sweep of stale activities takes the card away); **Snooze** says "Snoozing…" and **Stop showing** "Saving…". The buttons are hidden while it saves (`busy`), so a second tap can't send it twice. When it doesn't save, the activity goes back to how it was, buttons and all, with the failure line ("Dish soap didn't save. Can't reach Kinwall right now, so try again.") in place of the line under the state. The line (`status` in the content state) stays until the next update; a failure line also stays through the app's own updates for a minute while the activity is on the item that didn't save (`statusUntil`, `keepingFailure`), because a button's wake reloads the app's page about 2 seconds later. A later **Got it** that saves replaces it at once. The server's pushes never send either.
- **Watch:** My chores and Take now play a haptic, tick the chore (or take the dose off the list) at once with a spinner while it saves, and on a failure put it back, play the failure haptic and show the reason in red at the top. Lists already queue ticks offline. A newly added list row is disabled while Kinwall is saving it, then can be ticked once its saved row returns. A refused change leaves its reason at the top of that list until **Dismiss**, even if another page started the send or refreshed during it. Reasons belong to the current Watch sign-in; sign-out during a send stops the remaining changes and cannot restore the queue.

- **Controls** only open the app, so the system's own press is their feedback.

Watch list pages also reload their rows when another page finishes sending one of their changes;
reading the rows or finding an empty queue does not start another reload. An unreachable or
timed-out send, or a proxy's 502, 503 or 504 answer, stays queued. A successful response that does
not confirm the added item leaves a reason instead of automatically posting it again, which could
create duplicates.

Chores and List widgets use their last read rows when a connection fails or a proxy answers with
502, 503 or 504 while the home server restarts. With no cached rows,
they show the connection message. A server refusal or an unreadable response instead says Kinwall
couldn't load the chores or lists; a revoked key asks for sign-in. A deleted list says it is no longer
available and asks you to choose another in **Edit Widget**, even if its old rows were cached.
A failed tap's own line stays visible even if the follow-up read also fails, including the warning
to check Kinwall before retrying a save that timed out when no rows could be loaded.

`scripts/widget-shots/run.sh` draws `Chores-tapped`, `Chores-failed`, `List-failed` and the `LAshoppingSaving`, `LAshoppingGot`, `LAshoppingFailed`, `LAmedicationSaving` and `LAmedicationTaken` Live Activities to check these lines at every size.

### Live Activities

Built (2026-09-29), in `targets/widgets/LiveActivities.swift`, started by the app from the web app's messages (`modules/kinwall-native/ios/LiveActivities.swift`; the web app decides what they say, `web/src/liveActivity.ts` in kinwall). One `KinwallActivityAttributes` type for every kind (`modules/kinwall-native/ios/KinwallActivityAttributes.swift`, compiled into the widget extension too). No Kinwall setting: iPhone **Settings → Kinwall → Live Activities** turns them off, and the web app's Notifications section says which.

| Activity | What it does | Needs |
|---|---|---|
| **Cooking timer** | Starts with a step timer in cooking mode: the timer's name as the headline ("Rice"), the recipe in full and the step ("Step 3 · Simmer · +1 more"), and a countdown (`Text(timerInterval:)`). In the expanded Dynamic Island only the icon sits beside the camera and the countdown on the right; the headline, recipe and step get the full width below (two lines, shrinking a little before they're cut). When it's up it says "Done: Chicken" (it goes stale at the timer's end, so no update is needed). Once the page says it rang, the app ends it: out of the Dynamic Island at once, and off the Lock Screen 5 minutes later (`dismissalPolicy: .after`), even if cooking mode is never opened again. **Stop** on the timer's alarm ends it at once, with the app closed too (see below). Swiped off the Lock Screen, it stays gone: the page catching up with the same timers ("Done: Chicken") doesn't bring it back; a new timer, or one paused and resumed, does. Gone too when the timer is dismissed or cooking mode closes, including a stale one or one from an earlier launch. Each running timer also rings when it's up (see [Cooking timers that ring](#cooking-timers-that-ring)). **A range** ("5–6 min", the payload's `check: { at }`) counts to its end under "Check with 1:00 left", with the timer's name moved to the step line, and its check notification rings then (KinwallKit `CookingLine`). It never counts to the check itself: iOS doesn't reliably redraw an activity at its stale date, and a countdown to the check froze at 0:00 in the Dynamic Island and on the Lock Screen. The page's `before` and `after` words are for Android. An app from before ranges ignores `check` and counts to the end. A debug build shows a sample (a range: check at 1 minute, end at 1.5) from `family.kinwall.app:/open?to=home&debug=cooking`. | Nothing: local |
| **Shopping trip** | Starts with a trip (Shop, or shopping mode): the store and how many are left on top, the item to get now in large type, and under it where that item is and what's after it ("Dairy · then Dishwasher tablets (Aisle 17)", "then Milk (same aisle)", or "Dairy · last one!"), in walking order. A long next item is shortened, never the aisle. **Got it** ticks that item (`GotItIntent`, `native/ios/LiveActivityIntents.swift`) with the widgets' own key from the shared Keychain group, then moves on to the next of the five items it carries. On a combined trip (Groceries and Shopping lists at one store) an item from the other list carries that list's `listId`, and Got it ticks it there; **Open** opens shopping mode (`family.kinwall.app:/open?to=lists/<id>/shop`). The page updates it on every change; **Done shopping (N)** or End ends it. | Nothing: the shared Keychain group, no App Group |
| **Medicine due** | A dose that's due, or still inside its late window, on the person's own phone (walls never get one): 💊 and the web app's label on top ("Maya's medicine", generic unless the device opted into names; the app never adds a name), its headline in large type ("Time for Maya's medicine", "Still time for Maya's medicine"), "Due now · still time until 8:00 PM" with a countdown to the window's end, and **Taken** / **Snooze 10 min** (`MarkDoseActivityIntent`, `POST /api/medications/{id}/doses` with `{ date, time, action }`, `time` possibly `wake`, with the widgets' key, so a person's own phone marks only theirs). Kind words only, never "missed". Both buttons end it; after a snooze, push-enabled iPhones can receive a new activity from the server when it is due again. It also goes at the window's end. Payload (kinwall `tellAppActivity('medication', …)`): `{ medicationId, date, time, memberName, label, headline, dueAt, windowEndsAt, stage: 'due' \| 'late', named: boolean }`. A debug build shows a sample (the demo family's Sam) from `family.kinwall.app:/open?to=home&debug=medication`. Checked in the Simulator with the sample; the buttons against a real dose are build-only here. | Nothing: the shared Keychain group |
| **Leave by / start prep by** | The device's person's next leave-by or start-prep time (a meal's event), from their first transition reminder until the event starts: a varied headline ("Sam, leave for Piano Lesson at 10:55 AM 🚙") and a countdown, then "Leave now" once it's time (stale date). Only on a phone that belongs to someone with transition reminders on and notifications allowed. | Local while the app is open; Apple push (paid) while it's closed |
| **School bus** | Started by the server (push to start) when a School bus reminder goes out, on grown-ups' phones and the riding kids' own: 🚌 and the kids on top ("Maya and Leo"), the time as the headline ("Bus at 8:30 AM") and a countdown, then "The bus is here." Opens Home. A grown-up's school drop-off or pickup is a leave-by (🚗). An app without this kind shows 📅 with the same countdown. | Live Activities on; the device's leave-by Live Activity switch |

**When each one goes (2026-12-23):** every kind has an end, so none waits out iOS's own limit (8 hours, then up to 4 more on the Lock Screen).

| Activity | Ends |
|---|---|
| Cooking timer | Off the Lock Screen 5 minutes after it rings; 30 minutes after its end if the page never said so |
| Shopping trip | When shopping ends; after 3 hours with no change from the page (or **Got it** on Android) |
| Leave by / start prep | At the event's start, or 5 minutes after the time if later |
| School bus | 5 minutes after the bus time (pickup or drop-off) |
| Medicine due | At the end of its window, or when the dose is marked |
| Followed event | At its end time |

The app ends them itself when it's open or comes back (`LiveActivities.endStale`). Ones the server started while the app was closed (leave by, the bus, medicine, followed events) are ended by the server at those times with the card's own push token. iOS wakes the app to get that token; until the page signs in, a leave-by or bus card's token is registered with the widgets' key (`endsOnServer`, `src/activityPushPreferences.ts`). Before this, a bus card started with the app closed never got its token to the server and stayed up for hours. Android sets the same ends as notification timeouts (`Countdowns.kt`).

**Colors and branding (2026-12-14):** Lock Screen and banner cards follow the system’s light or dark appearance (`activityBackgroundTint(nil)`) with primary and secondary text. A small Kinwall mark sits at the top right of the shared header for every activity kind: the normal color mark in both appearances, with navy braces in light mode and light braces in dark mode around the blue center. Shopping keeps its item count immediately to the left with an 8-point gap. The mark is decorative, hidden from VoiceOver and never a button; titles still truncate to one line and the action row keeps its position. Its SVG appearance variants live in the widget extension’s asset catalog with vector data preserved and render in their original colors. Kinwall’s blue accents the countdown and main action: deep peacock (`#123857`) in light mode and sky blue (`#6CB4EE`) in dark mode. Watch and CarPlay small cards retain the system appearance. The Dynamic Island is unchanged in compact, minimal and expanded presentations: its icon, countdown and actions already use the available space.

**Medicine from the web page:** after a successful dose save, `doseChanged` carries only
the dose identifiers and action through the trusted bridge. Taken/Skipped cancel matching pending
and delivered local alerts, including snoozed copies, before another refresh can requeue the dose.
The web app updates or ends its medication Live Activity immediately, independently of its short
confirmation animation. A failed save leaves reminders intact. This needs the updated web app;
local-alert cancellation also needs an updated mobile build. It does not enable remote APNs push.

On iPhone and iPad, a compatible server can show up to three medicine cards, one per person. iOS
stacks the cards on the Lock Screen and decides how many fit. The earliest due dose for each person
gets the buttons. Taken and Snooze act on that dose, and the count covers only that person's other
due doses. Android still shows one ongoing medicine notification for the earliest eligible dose,
with a count of the other due doses across the device's eligible people. Their other due doses show as "+1 more" beside "Medicine" on the Lock Screen and beside the headline in the expanded Dynamic Island, so a long name or large text never cuts it off (KinwallKit `MedicineTitle`). iOS cuts the expanded Dynamic Island off at about 160 points, so a medicine's text there stops growing at extra large, its headline is one line, and larger text drops the "still time until" line (with a status line, such as why a save failed, it stops at the default size); the Lock Screen keeps the full size. After **Taken** the island shows the card's name and "Marked as taken", with no countdown or count.

**Apple Watch and CarPlay:** from iOS 18 every activity also has a small layout (`supplementalActivityFamilies([.small])`, `SmallActivity`): the icon and subject, the state big, and one detail line. Every layout follows the system's own activities (a coffee order: "Starbucks / Got it!"): on the Lock Screen a small line saying what it is over the subject ("Medicine / Maya's medicine", "Leave for / Soccer Practice"), the state big (the countdown when time is the point, words when it isn't: "Due now", the item to get), one line under it ("Take by 12:00 PM"), and round action buttons on the right (`RoundActions`). Cooking timers include the same Pause/Start icon as the phone, reusing its Live Activity intent. Medicine has no buttons on the Watch (two full-width buttons didn't fit the Smart Stack card), so a tap opens it; **Taken** and **Snooze** stay on the phone. CarPlay disables interactive controls. Medicine uses the phone's headline and privacy choices. On iOS 17 the activities are as before. Real paired-Watch button delivery still needs device verification. Tapping one in the Smart Stack opens the Watch app (watchOS 11.1 and later, `WKSupportsLiveActivityLaunchAttributeTypes` in `targets/watch/Info.plist`) instead of the system's "Open on iPhone" card: a timer opens Timers, a shopping trip Lists, and the others Today.

Checked in the iOS 27 Simulator (iPhone 17 Pro) with the demo: the cooking timer, shopping trip and leave-by activities start and show on the Lock Screen and in the Dynamic Island (compact, minimal, expanded), countdowns tick, and **Got it** moves the trip on. In that Simulator iOS runs Got it in the widget extension rather than the app, so both copies of the intent do the whole job. `xcrun simctl push` delivered a push-to-start payload only as a plain notification (no Live Activity), so push-to-start is checked by the server's tests, not end to end.

#### Medicine activities while the app is closed

Medicine push-to-start uses the existing ActivityKit token channel, independently of `leaveByPush`.
The phone advertises `medicationPerPerson` when it can open sealed cards and register each card's
token with the same sign-in, including when iOS wakes the app in the background. OAuth reuses its
existing protected sign-in. Pairing keeps the device key in app-only, device-only Keychain storage
readable after first unlock. Sign-out and changing servers remove this enrollment, retire start
registration after in-flight writes and revoke its gateway capability.

A compatible server owns medicine cards even while the app is open. The phone retires any old
single card as it enrolls and reconciles arrivals by the opaque person value inside the sealed
card. The web page's foreground medicine messages cannot stop or replace these cards. The
phone retries each current update token independently. The web app's medicine switch, name choice,
explicit kids-on-this-phone choice and system notification permissions still apply.

An older server can keep the single-card registration. If it also rejects the event preference,
the app falls back to that server's older registration format. Without a working Live Activity key,
the foreground phone can show a generic medicine card that opens Kinwall. When the key is
available, the single foreground card seals its display details and dose just like a pushed card.
The family's choice to show medicine names defaults off. Personal snoozes apply to that grown-up's
phone. Shared snoozes apply across devices.

Requires an updated `KINWALL_PUSH=1` iOS build, iOS 17.2+, and working direct APNs or gateway delivery.
Open the updated app once to register the device. iOS controls push delivery and the activity lifetime.
Server payload and lifecycle tests cover background starts/updates/ends and failures. A physical
push-enabled phone test with the app closed remains required; simulator compilation cannot establish
that Apple delivered a push-to-start activity. No signed-device installation is part of these checks.

#### Checking Live Activity branding

`scripts/widget-shots/run.sh` compiles the widget asset catalog and renders each Live Activity kind, long medicine/store titles and the generic Free time fallback in light and dark phone appearance, plus the small and expanded island layouts. Set `SHOTS_IPHONE` and `SHOTS_WATCH` to dedicated simulator UUIDs when sharing a machine. The contact sheets also cover Home Screen widget sizes, Lock Screen accessories and Watch complications, including empty, signed-out, locked and feature-off states. It also runs the Chores and List providers against an unreadable Keychain and checks that they return a connection problem with no private rows while preserving the same sign-in's cached answers. The harness renders the SwiftUI content; system-hosted Dynamic Island geometry and Live Activity delivery still need device verification.

#### Cooking timers that ring

Built (2026-09-30), in `modules/kinwall-native/ios/CookingAlarms.swift`. The cooking payload carries `alarms`, every running timer's finish (`[{ at, title: "Time's up: Rice", body: "Chicken curry · Step 3 · Simmer" }]`, kinwall `cookingActivity()`); paused and done timers aren't in it. Each payload replaces the last set, so the page stays the source of truth: pause, reset or cancel takes a timer out, and resume puts it back with its new finish. A timer is known by its finish and title (a hash of both is its id), so a payload that didn't change it leaves it alone. The alarms go even with Live Activities turned off.

- **iOS 26 and later:** the first time a cooking timer runs, the app asks to use alarms (`NSAlarmKitUsageDescription`), and once allowed each finish is an AlarmKit alarm, which rings like the Clock app's timer through silent mode and Focus. It's an alarm at a fixed time, not an AlarmKit countdown, because the cooking Live Activity already counts down on the Lock Screen and in the Dynamic Island; a countdown would show a second one, and needs a widget of its own. So the system shows only the alert, with **Stop**, which dismisses it, tinted with the family's accent color (the colors the page sends with its Live Activities; Kinwall's own accent without them). Pause and Start are on Kinwall's own Live Activity, described below. A timer that's ringing keeps ringing until Stop, unless cooking mode is on screen (the page beeps and marks it done, and the app stops the alarm) or closes. AlarmKit needs no entitlement or capability, so it works on the free Personal Team; `AlarmKit` is weak-linked for iOS 17 to 25.
- **iOS 17 to 25, or alarms not allowed:** a local notification at each finish with the payload's title and body and the default sound (id `cook:…`; all of them are canceled and scheduled again on every payload). While the app is open they're hidden (`src/reminders.ts`), since cooking mode beeps. They follow the phone's silent switch and Focus like any notification.
- **Stop ends the Live Activity:** each alarm carries a stop intent (`StopCookingTimerIntent`, `native/ios/LiveActivityIntents.swift`, app only; the native module gets it through `CookingAlarms.stopIntent`, set at launch by `AppHooks`). iOS runs it in the app even while it's closed, and it ends the cooking activity showing that timer, which the page, suspended in the background, couldn't. Alarms set before this change have no stop intent; their activity goes when the page next says the timer rang.
- **A range's check:** the payload's `checks` (`[{ at, title: "Check it: Rice", body }]`) are always plain local notifications with the default sound, never AlarmKit alarms, since the timer keeps going to its end, which rings as above. Android posts them once on **Timers and countdowns** (`Countdowns.ring`, `soft`), not the loud Cooking timers channel. Older apps ignore `checks`.
- **Ending:** closing cooking mode (the web's end message) and sign-out cancel them all and stop one that's ringing.
- **The demo** rings its sample timers; the payload has only the recipe, timer and step names the Live Activity already shows.

**Pause and Start on the Live Activity:** current iPhone shells advertise
`window.kinwallNative.timerControls`. The web timer payload then includes `timers` with stable
IDs, absolute finish times, frozen `left` milliseconds, range durations, and localized alarm text.
The Lock Screen and expanded Dynamic Island show a pause icon, or a play icon with a frozen countdown
and “Paused” after a pause. These icon-only buttons retain the accessible labels **Pause** and **Start**
and a 44-point touch target. The paused timer stays first so Start remains reachable; all other
running timers keep their alarms. Compact, Watch and CarPlay presentations keep their time display.

`SetCookingTimerIntent` is a `LiveActivityIntent`, which Apple runs in the app process without
opening the UI ([Apple documentation](https://developer.apple.com/documentation/AppIntents/LiveActivityIntent)).
`CookingTimerControls` serializes native actions with web updates, stores timer state and pending
revisions in app-local UserDefaults, cancels the paused timer's alarm/check, and schedules shifted
finish/check times when it starts again. No network, push capability or App Group is needed.
The intent carries an explicit desired state and expected deadline/revision so duplicate or stale
buttons cannot toggle another timer or apply twice. The deadline matches within a millisecond, since
App Intents doesn't return a fractional Double exactly (an exact match left the button dead after the
first native change on a real iPhone), and native changes keep times in whole milliseconds. On the
Watch the icon sits at the trailing edge of the headline row.

The page requests `timerSync` before its first tick and whenever it becomes visible; the shell
returns pending revisions in `kinwall:timer-sync`. TimerHost waits for that reconciliation before
ringing or sending old state back. Native changes also emit `cookingTimerChanged` for a page that
is already open. The page echoes `nativeRevision` to acknowledge a change. Until then native
state wins over old payloads; cancelling a timer removes its override, and sign-out clears the
whole native store. Older pages/shells and Android keep the previous timer behavior and do not
show the native button.

Checked: the native module builds against the iOS 27 Simulator SDK. Needs a real phone: the AlarmKit prompt and alert, ringing on silent, Stop, and a timer paused or reset on the page before it's up.

### Push notifications

App Store and TestFlight builds register ordinary APNs alerts as well as Live Activity push
tokens. The server needs its APNs credentials, or the push gateway ([NOTIFICATIONS.md](NOTIFICATIONS.md)). Family
messages, summaries, list updates and other enabled notifications share the browser notification
preferences in Settings. Event reminders stay local; native registrations disable remote event
copies. Once APNs registration is confirmed, medicine and chore reminders use the server and their
old local copies are removed on refresh. Without configured APNs, local scheduling continues.
Signing out unregisters the token before revoking the sign-in; revoking an OAuth grant also removes
its subscriptions. Background leave-by/prep activities and ordinary notifications need separate
real-device checks. Simulator/prebuild success does not prove APNs delivery or passkey support.

## Apple Watch

### The app

| Screen | What it does | Tag |
|---|---|---|
| **Today** | Now & Next with the leave-by countdown, then the rest of today. Tap an event for its details, and its location opens Maps. | Built |
| **My chores** | This watch's person's chores for today. Tap to tick off. A chore with a timer has **Start · 20 min** under it, or its time left while it runs on the Watch or the iPhone (one timer per chore across both). A Watch timer rings on the Watch ("Time's up: Practice piano") with **Mark done** on the notification. Anyone chores count for them. An optional chore (only required on school days, on a day without school) says "Optional" and comes after the ones left. A chore with a checklist opens its steps (theirs and unassigned ones, as the server counts them) to tick one by one; once they're done, the chore ticks off. Pull to refresh. | Built |
| **Timers** | Mirrors the timers running in Kinwall on the iPhone (cooking, quick and chore timers) with **Pause** and **Start**, sent back over WatchConnectivity to the same revision-checked change as the Live Activity's button (`CookingTimerControls.change`); the iPhone needs to be in reach. Below them, the chore timers started on the Watch, with **Mark done** (swipe to **Cancel**). Each row is laid out like its Live Activity: the countdown big, the name under it, one round button beside them (`TimerRow.swift`). | Built |
| **Check-in** | The whole daily check-in on a person's own Watch, one question at a time: sleep, feelings (pick several, or dictate another), today's goal (or No goal today), then in the evening the goal check (with optional notes) and How drained?. Until noon, last night's open evening questions come first, with **Skip last night**. A shared Watch says check-in is only on a person's own Watch. | Built |
| **Lists** | Groceries and others. Big rows to tick off while shopping, with the phone in a pocket. Add by dictation or Scribble. Works offline and syncs when back in reach. | Built |
| **Points** | This week's points, streak and what they have to spend (hidden with rewards off). | Built |
| **Messages** | The notification feed (the bell), including family messages, as the Watch's key may see it. | Built |
| **Family** | Who has what today, one line per person: their next event and chores left. | Built |

### Complications and the Smart Stack

| Complication | Tag |
|---|---|
| **Next event** with the leave-by countdown, surfacing in the Smart Stack as it nears | First |
| **Chores left** as a gauge | First |
| **Take now:** how many medicines are due (circular, inline, corner), never their names. The rectangular one adds the first due dose's time. Tapping any of them opens Take now on the Watch, where **Taken** and **Snooze** are (two buttons didn't fit the widget). | Built |
| **Groceries** open count (circular, inline, corner); tapping opens Lists. On watchOS 26 a separate **Groceries at the store** Smart Stack widget (`RelevanceConfiguration` with `RelevantContext.location(category: .foodMarket)` from MapKit's RelevanceKit overlay) comes up at a grocery store with no location permission | Built |
| **Points this week** (circular): the Watch's person's on their own Watch (`GET /api/me`), else the family's total (its people's, never a pet's) | Built |

An unavailable server shows an unknown count instead of “Nothing due.” The widget keeps medicine
names hidden.

**Relevance (built 2026-09-30):** Next event rises in the Smart Stack over the hour before the next leave-by time (or start), and Take now while a dose is due (`TimelineEntryRelevance`, watchOS 10 and later, so watchOS 26 too). A watchOS 26 `RelevanceConfiguration` widget isn't needed for that; the grocery-store context is the separate **Groceries at the store** widget above.

### Watch-only touches

| Idea | Tag |
|---|---|
| **Double tap** (Series 9, Ultra 2 and later, watchOS 11) ticks off the top chore or list item on screen (`handGestureShortcut(.primaryAction)`) | Built |
| **Haptic transition warnings:** a tap on the wrist before the next event, like the wall's transition warnings, from local notifications | Built |
| **Handoff to the iPhone:** the page open on the Watch shows up as Kinwall in the iPhone's app switcher; tapping it opens the same page there (Today, Timers, Take now, Messages and Family open Home; My chores and Points open Chores; Lists opens Lists; Check-in opens that person's check-in). KinwallKit `Handoff`: activity type `family.kinwall.app.open` (in the app's `NSUserActivityTypes`) carrying an app link that `AppHooks.open` hands to the web app like a widget's. watchOS can't bring the iPhone app forward by itself. | Built |
| **A child's watch without an iPhone** (Apple's Family Setup): **No iPhone? Set up with a code** on the Watch's first screen takes a family name or server address (the app's rules, KinwallKit `ServerAddress`), shows a code, and a parent approves it under **Settings → Access → Paired devices → Add a device with a code**, as a kid's device for that child. The Watch then follows that child (My chores and Points don't ask whose it is). The app runs without its iPhone app (`WKRunsIndependentlyOfCompanionApp`). To remove it, revoke the device in **Settings → Access → Paired devices**. | Built |

### A person's own Watch

For your own check-in on your Watch: on the iPhone, sign in to your family and choose yourself under **Settings → General → This device → Whose device is this?**. Return to the iPhone app, then open Kinwall on the Watch. The app replaces an older shared Watch key automatically, and the Watch reloads when its new key arrives.

Personal Watch keys stay everyday-access: they can answer their owner’s check-in, not another person’s. Shared widgets keep showing the family. The server invalidates personal derived keys when the parent sign-in changes owners, and revoking the phone sign-in revokes its Watch too.

## Siri, Shortcuts and Spotlight (App Intents)

These run on iPhone, iPad and Watch, and power the interactive widgets too.

### Locked iPhone

Anything that changes the family's Kinwall asks to unlock the iPhone first (`authenticationPolicy = .requiresAuthentication`, iOS 17 and later): someone holding a parent's locked phone can't add, tick, vote or save through Siri, a widget or a reminder. Reading stays open, since the Lock Screen widgets already show the same things.

| Needs an unlocked iPhone | Works while locked |
|---|---|
| Add to Kinwall (the parent's full sign-in), Add to a list, Add to Groceries, the iOS 27 Reminders-schema add, Mark a chore done, Log reading, Vote in a poll, Add an event | What's for dinner, What's on today, What's next |
| The Chores and List widgets' ticks, Take now's **Taken** (widget), the Daily check-in's answers | **Got it** on the shopping trip's Live Activity (a reversible tick, made for a locked phone in the store) |
| **Taken** and **Snooze** on the medicine Live Activity, **Taken** and **Done** on reminders (`isAuthenticationRequired`) | **Stop** on a cooking timer (on the device only), **Snooze** on reminders |

Start shopping, Night screen, Open Groceries and the Controls open the app, which already needs the iPhone unlocked. Android's reminder buttons and widgets are unchanged: Chores and List can tick from the Lock Screen hub, as a tap on a Home Screen widget can; Take now stays off the Lock Screen.

| Intent | Example | Tag |
|---|---|---|
| **Add to a list** | "Add to Groceries in Kinwall" or "Add to the grocery list in Kinwall", then "Eggs" (Siri asks for the item: an App Shortcut phrase can't hold free text) | First |
| **Add a grocery in one sentence** | "Add milk to the grocery list in Kinwall", for groceries the family has added before | Built |
| **Add anything in one sentence** (iOS 27, Apple Intelligence's Siri) | "Add garlic to the grocery list in Kinwall", any item, through the Reminders app schema | Built |
| **What's next** | "What's next on Kinwall?" | First |
| **What's for dinner** | "What's for dinner in Kinwall?" | Built |
| **Log reading** | "Log reading in Kinwall", then the book and the pages | Built |
| **Vote in a poll**, **Add an event** | Shortcuts actions | Built |
| **Complete a chore** | "Mark Take out trash done" | First |
| **Points** | "How many points does Maya have?" | Later |
| **What's on** a day | "What's on Kinwall tomorrow?" | Later |
| **Spotlight** | Recipes, lists and contacts searchable from the Home Screen | Built |
| **Calendar events for Siri** (iOS 27, Apple Intelligence's Siri) | "Add soccer practice to Kinwall on Saturday at 10", through the Calendar app schema (`createEvent`), and "When is the field trip?" through the semantic index | Built |
| **Action button** (iPhone 15 Pro and later, Watch Ultra) | Mapped to "Add to Groceries" | Later |

## Status

What's built, how it works and how it was checked, feature by feature.

### Built and checked in the Simulator

- Now & Next, including the Lock Screen versions.
- Today.
- Chores left, as a ring.
- Chores (interactive): Person (Everyone or one person), Include Anyone chores, and Only Anyone chores, which hides the other two. Tapping a chore completes it on the server. Set to a person, it credits them for Anyone chores; otherwise an Anyone chore opens the app on "Who did it?". A chore with an open checklist opens that checklist in the app.
- List (interactive).
- The widgets' own key, created with the server's device-key route and revoked on sign-out. The widgets' key, the Watch's key and the OAuth grant are each written down before the sign-out sends their removal, so an app closed mid-request still finishes it: in the app's own Keychain group (its application identifier, which no widget, extension or Watch can read; this device only), or Keystore-encrypted storage on Android. Each is used only to remove itself and dropped once Kinwall itself answers (200, or 400/401 for a key that is already gone; a redirect, a portal page, a rate limit or a server error is tried again), or after 30 days. They are tried again when the app opens or comes back (`src/removeLater.ts`). An https address is retried anywhere, since its certificate shows it is the same server. A plain http address (a home server on the local network) is retried only once the app signs in at that address again, because by then it may belong to someone else's device on another network, and a health check can be imitated; until then the key stays listed under **Settings → Access**, where it can be removed by hand. Earlier builds kept the Watch's key, and the flag that the app signed in by pairing with a code, in the shared group; the first read moves each to the app's own (`src/pairedFlag.ts`), writing the new copy before the old one goes, so no sign-in is lost. The OAuth tokens stay in the shared group on purpose: the share sheet and Siri use them.
- The demo: while **Try the demo** is open, every widget shows built-in sample data for the demo family, marked Demo (src/demo.ts sets `SharedKeychain.demoStore`; a real family's key always wins). Tapping a sample chore or item opens the demo instead of ticking it. Not yet checked on a device.

### Widget settings use only strings and switches

In the Simulator, a custom AppEntity or AppEnum saved in a widget's settings read back empty, so the person and the list are saved as ids chosen from a dynamic options list. Switches can hide rows (Only Anyone chores hides Person); a string or enum choice can't be relied on for that.

### Event reminders on the device

The app schedules each event's reminders (its own times, or the household default) as local notifications for the next 48 hours, with the same wording as the server's push, and a tap opens the event. It refreshes when the app opens, goes to the background, and a few times a day in the background. Permission is asked once per install, a couple of seconds after the signed-in page opens (over the family's Home, not the change from the sign-in screen); on Android 13 and later too, where the system reports "denied" until the app has asked. After a "Don't allow" it isn't asked again on each launch. A reminder arrives on time with the server's wording. Every event is included for now; the per-person filter that web push has is a follow-up (the Focus filter below can quiet other people's).

### Reminders with buttons (iPhone)

`src/reminders.ts` sets three notification categories, and `native/ios/NotificationActions.swift` runs their buttons in the background without opening the app, with the widgets' own key (a delegate of expo-notifications' `NotificationCenterManager`, registered at launch in `AppHooks`):
- **Event reminders:** **Snooze 10 min** (a copy 10 minutes later, id `snz:…`, which a refresh leaves alone and sign-out clears) and **Open** (opens the event, like a tap).
- **Medicine reminders:** new on the device. On a person's own iPhone (the widgets' key's owner, `GET /api/me`), each dose of theirs still to come today (`GET /api/members/{id}/medications?days=1`, the server's own times) and tomorrow's from the schedule, at its time: "Time for your medicine", "8:00 AM dose". Never the medicine's name: the per-device names choice lives with the web push settings, which the app can't read, so the Lock Screen stays generic. "When I start my day" doses are left out (the device can't know when the day starts). **Taken** and **Snooze 10 min** are the Live Activity's `MarkDoseActivityIntent` (`POST /api/medications/{id}/doses`), which also ends that dose's Live Activity; a snooze also brings the reminder back in 10 minutes.
- **Chore reminder:** new on the device, off by default: iPhone **Settings → Kinwall → Chore nudge** and its time (7:00 AM to 7:00 PM). Once a day, on a person's own iPhone, the server's wording ("2 chores left today", the first three titles). **Done** only when it's a single chore without an open checklist (`POST /api/chores/{id}/complete`); otherwise a tap opens Chores.
- If Taken or Done can't be saved (offline, signed out), the reminder comes straight back with "Didn't save. Try again, or open Kinwall." A saved one reloads the widgets.
- **Time Sensitive** (leave-by and medicine break through a Focus and the Scheduled Summary): needs the `com.apple.developer.usernotifications.time-sensitive` entitlement, which the Personal Team's profile doesn't carry (checked 2026-09-30: signing with it fails, "Provisioning profile … doesn't include the Time Sensitive Notifications capability"). So it's off by default: `KINWALL_PUSH=1` (a paid team) or `KINWALL_TIME_SENSITIVE=1` at prebuild adds the entitlement and sets `KinwallTimeSensitive` in Info.plist, and only then does `modules/kinwall-native/ios/Reminders.swift` mark them `.timeSensitive`. Without it they're ordinary notifications.
- Android has the same buttons, medicine reminders and Chore reminder (built 2026-09-30): see [Android](#android).
- Build-only so far; to check on an iPhone: each button from the Lock Screen with the app closed, a failed Taken in airplane mode, and the Chore reminder setting.

### Focus filter (iPhone)

In iPhone **Settings → Focus → a Focus → Add Filter → Kinwall** (`native/ios/FocusFilter.swift`, `SetFocusFilterIntent`, no entitlement). Two switches:
- **Only my reminders:** event reminders for events that have people tagged and don't include this iPhone's person are tagged `others` (`filterCriteria`, set by `Reminders.swift` after scheduling) and the filter's `notificationFilterPredicate` keeps them quiet. Family events (nobody tagged) and medicine, chore and cooking notifications always come through. Now & Next and Today show only this person's events and family ones. A shared iPhone (no person) is unaffected.
- **Hide health widgets:** Take now, Check-in and Energy show "Hidden during this Focus".
- Saved as KinwallKit `FocusSettings` in the shared Keychain group (`family.kinwall.focus`), which the widgets read; iOS runs the filter again with both off when the Focus ends, which clears it. Build-only so far.

### Smart Stack relevance (iPhone)

Now & Next (and Today and Chores left, which share its entries) rise over the hour before the next leave-by time or start; Take now is up top while a dose is due (and not while a Focus hides it); Chores rises a little while any are left (`TimelineEntryRelevance`).

### Watch app (first pass, since extended below)

The iPhone app creates an "Apple Watch" key and sends it over WatchConnectivity; the Watch keeps it in its own Keychain. Screens: Today (Now & Next with the countdown, then later today), My chores (asked whose Watch it is once; a person's own Watch now picks its person itself, below; Anyone chores count for that person, haptic on tick), Lists (tick items, add by dictation or Scribble). Checked in the Simulator: the key arrives from the iPhone, Today shows live data, a chore ticked on the Watch is credited to the Watch's person, and list items tick off.

### Watch loading

Each page reloads when it's scrolled to, keeping what it shows meanwhile. My chores, Today and Lists open with what they last loaded (KinwallKit `WatchCache`; My chores and Today only reuse today's answers, while Lists keeps its last answer across days) and refresh it, so a launch isn't blank. What's kept belongs to the sign-in that loaded it (the server and the Watch's key, as the widgets' `LastRead`): a new family, key or server drops it, and so does sign-out (changing the server or key also recreates the pages, clearing their in-memory rows), so an offline Watch never shows another family's chores, board or lists; pages an earlier build kept, with no owner, are dropped; with nothing kept yet, a page says what it's loading ("Loading chores…"). My chores shows an empty state when the family has no members. My chores and Check-in show a connection error with **Try again** when a request fails, rather than leaving the spinner running.

### Watch Lists

When there are no active lists (including when all lists are archived), the page shows “No lists yet” once loading finishes. Lists turned off and connection errors keep their own messages.

### Watch complications

Next event (rectangular with the leave-by countdown, inline, corner) and Chores left (circular gauge), reading the Board with the Watch's key from the shared Keychain group. Built and embedded; not yet placed on a watch face in the Simulator.

### Siri and Shortcuts

App Shortcuts that work without setup, in `native/ios/SiriIntents.swift`, with lists, people, today's chores and stores as entities Siri can match in a phrase (by their plain name too, without the emoji):
- **Add to a list:** "Add to Groceries in Kinwall", "Add something to Groceries in Kinwall", "Add to the grocery list in Kinwall", "Add something to the grocery list in Kinwall", "Add to my Kinwall list" or "Add something to Kinwall" (Siri asks what to add; Groceries unless you name another list).
- **Add to Kinwall (built 2026-10-07):** a Shortcuts and share action with no Siri phrase (it needs a photo or text, which Siri can't take by voice; its old phrase "Add to Kinwall with Kinwall" was dropped on 2026-10-08 to free the slot). The Shortcuts action takes **What it is** (Automatic, Recipe, Restaurant, Book, Event), a **Photo** (an `IntentFile`; Shortcuts' image-only filter is iOS 18+) **Text or link** (a `String`, which Shortcuts fills from URLs too) and an optional **Calendar** (an entity listing the calendars the app's sign-in can add to; with one, an event is saved there with `save: true`), sends them to `POST /api/share` as the share sheet does (barcode, Vision, the Apple Intelligence guess, else "What is this?"), signed in as the app is (never the widgets' key), and returns Kinwall's line as the dialog and a `family.kinwall.app:/open?to=shared&link=…` URL that opens the app at it.
- **Add a grocery in one sentence (built 2026-09-30, phrases widened the same day):** seven phrases, each adding to Groceries and saying "Added Milk to Groceries.":
  - "Add milk to Kinwall"
  - "Add milk to my Kinwall list"
  - "Add milk to the grocery list in Kinwall"
  - "Add milk to my grocery list in Kinwall"
  - "Add milk to groceries in Kinwall"
  - "Add milk to the shopping list in Kinwall"
  - "Put milk on the grocery list in Kinwall"

  Siri's flexible matching (iOS 17 and later, not on Apple Watch) also takes close wordings of these. It works only for items the family has added before: an App Shortcut phrase can hold an entity but never free text, so the item is an `ItemEntity` from the groceries catalog (`GET /api/lists/remembered`, which the widgets' key may read). Siri gets the 111 most used (`RememberedItem.siriCap`, then the most recent), each answering to its name without the emoji ("Milk 🥛" is "milk"). Apple allows 1,000 App Shortcut phrases per app and language, each parameter value counting once per phrase it's in. KinwallKit's `SiriBudget` keeps the total at 900 or less: 20 plain phrases, 2 list phrases × 20 lists, 1 store phrase × 20 stores, 1 chore phrase × 40 chores (the entity queries suggest at most those), and the 780 left over split across the 7 item phrases, 111 items each. Its phrase counts must match `KinwallShortcuts`; a test checks the sum. Siri refreshes them at launch and whenever the app comes back (`updateAppShortcutParameters()`), live from the server like the other entities. A new item, or one past the 111, uses "Add to the grocery list in Kinwall" and then the item (or, on iOS 27, the Reminders schema below). The add is the normal list add, so the server fills in the remembered store and aisle; nothing edits the catalog (a kid's device can add without changing it).
- **Any item in one sentence, iOS 27 (built 2026-09-30):** `native/ios/ReminderSchema.swift` adopts Apple's Reminders app schema (`@AppIntent(schema: .reminders.createReminder)`, with Kinwall lists as `.reminders.list` entities and items as `.reminders.reminder`). That's the one supported way for Siri to pass free text in a single sentence: Apple Intelligence's Siri understands "Add garlic to the grocery list in Kinwall" itself and hands over "garlic" and the list, matched on its name ("grocery list" finds Groceries), Groceries when no list is named. It needs iOS 27 with Apple Intelligence's Siri on; it's compiled only by Xcode 27 (Swift 6.4), so older Xcodes build the app without it. The schema's other fields (notes, due date, flags, tags, sections, location) are accepted and left out. Siri confirms on its own once the intent returns, so the intent returns only after the server hands back the new item.
- **"Added" means saved (fixed 2026-09-30):** the adds now go through `KinwallClient.addItem`, which returns only when the server answers with the item on that list and otherwise throws "Kinwall didn't confirm the save. Check Kinwall before trying again." The demo no longer says "Added": it says the item wasn't saved and to sign in. And a Keychain read that fails no longer counts as "signed out" for the demo check (`DemoFamily.isOn(family:demo:)`), so a real family's Siri add can't quietly fall into the demo. Signed out, Siri says "Kinwall isn't signed in on this iPhone." The Watch also waits for confirmation; an unconfirmed add leaves its reason on the list until Dismiss instead of being sent repeatedly.
- **No doubles (2026-09-30):** the Siri adds (both App Shortcuts and the iOS 27 schema) send `?skipExisting=1` (kinwall servers from 2026-09-30 on; older ones just add). An item already open on the list isn't added again: Siri says "Garlic is already on Groceries." A ticked one is unticked: "Added Garlic back to Groceries." So "Add water and garlic to the grocery list in Kinwall" with garlic there adds only water. The Watch's and the app's own adds are unchanged.
- **Who added it:** on a grown-up's phone the widgets' key is shared (the widgets show the whole family), so Siri's adds used to show "Widgets on iPhone". The server now credits them to the grown-up whose sign-in made the key (when their phone knows **Whose device is this?**), the Watch's too, without making the key theirs; nothing to do on the phone. A kid's phone already credited the kid.
- **How Siri hears "Kinwall" (2026-09-30):** Siri kept hearing "quinoa". The app's Info.plist (app.json `ios.infoPlist`) now has `CFBundleSpokenName` "Kin Wall" and two `INAlternativeAppNames`, "Kin Wall" (hint "kin wall") and "Kinwall app" (hint "kin wall app"). Apple: App Shortcut phrases' `${applicationName}` matches the app's name and its synonyms (WWDC22 "Implement App Shortcuts with App Intents"; Technical Q&A QA1950 for the keys, "a small number" of alternatives, never the display name itself). Apple doesn't say whether synonyms count toward the 1,000-phrase budget; if Siri drops phrases, that's the first thing to check.
- **The widgets' key follows the family (fixed 2026-09-30):** the app used to keep the widgets' key (which Siri, the widgets and the Watch use) whenever it was for the same server, so after signing in to another household on that server Siri could add to the old one. `ensureWidgetKey` (`src/sharedKey.ts`) now asks `GET /api/me` with both keys and mints a new one, revoking the old, when the `householdId`s differ (kinwall servers from 2026-09-30 on) or the old key gets a 401; the Watch's key is replaced with it. Offline or an older server without `householdId`, the key is kept. `widgetKeyFits` in `src/api.ts`, tested in `test/widgetKey.test.ts`.
- **What's on today:** "What's on today in Kinwall" says what's left of today and how many chores are left, and shows it as a list.
- **What's next**, as before.
- **Start shopping:** "Start shopping in Kinwall" or "Start shopping at Neighborhood market in Kinwall" opens shopping mode on Groceries. The store rides along as `?store=` (the web app asks for the store until it reads that).
- **Mark a chore done:** "Mark Water plants done in Kinwall", with an optional **Who did it** that gets the points for an Anyone chore. The server's rules for the widgets' key apply: a device that belongs to one person can only tick theirs, and Kinwall's refusal is read out. That key is everyday access, so a chore that needs a parent's OK waits for one: Siri says "Marked Dishes done. It's waiting for a parent's OK.", and the chore drops out of Siri's list. The Chores widget and the Watch's My chores show such a chore ticked too (`ChoreDay.pending`, `isTicked`), so it isn't ticked twice.
- **Start the night screen:** "Start the Kinwall night screen" opens the app on the dim night clock (the event the header's 🌙 button sends).
- **What's for dinner (built 2026-10-08):** "What's for dinner in Kinwall" or "What's for dinner tonight in Kinwall" (`native/ios/FamilyIntents.swift`) reads today's meals from `GET /api/board?days=1` (`Board.meals`) and says tonight's dinner: "Dinner tonight is Tacos, at 6:00 PM." On an order night it names the restaurant from the binder (`GET /api/restaurants/{id}`) and how: "Dinner tonight is pickup from Pizza Palace." (delivery, "out at" for eating there). With no dinner planned it says the next meal still ahead today ("Nothing's planned for dinner tonight. Next today: Grilled cheese for lunch."), placing a meal without its own time at the family's usual time for its slot (Settings → Meals, `GET /api/settings` `mealTimes`; brunch is 10:30 AM on servers that don't send it), else "Nothing's planned for dinner tonight." With Meals off: "Meals are turned off in Kinwall." Read-only, with the widgets' key. The wording is KinwallKit `Dinner.spoken`, tested in `FamilyActionsTests`.
- **Log reading (built 2026-10-08):** "Log reading in Kinwall" or "Log my reading in Kinwall", then the **Book** (a `BookEntity`: the books someone is reading, `GET /api/trackers?kind=reading`, with the reader's name under each; on a device that belongs to someone, only theirs) and **Pages or minutes** (Siri asks "How many pages did you read?", or minutes for an audiobook). It moves the place in the book on (`PATCH /api/trackers/{id}`; the server logs the day) and says "Logged 20 pages of Holes for Maya. Now on page 120 of 240." At the last page it marks the book finished, as the app's Log pages sheet does. With Reading off: "Reading is turned off in Kinwall."
- **Vote in a poll (Shortcuts action, built 2026-10-08):** **Poll** (the family's open polls, `GET /api/polls?status=open`), **Choice** (only that poll's choices, through `@IntentParameterDependency`) and **Who's voting**. A phone that belongs to someone (`GET /api/me`) votes for them, as the server requires; on a shared one, it asks "Who's voting?". `PUT /api/polls/{id}/vote`, then "Maya voted for Tacos in Friday dinner?". Voting again changes the vote. With Polls off: "Polls are turned off in Kinwall."
- **Add an event (Shortcuts action, built 2026-10-08):** **Title**, **Starts** (a date and time), optional **Ends** (the family's usual event length later when left out, `GET /api/settings` `defaultEventMinutes`, an hour on older servers) and **Calendar** (the calendars this phone can add to, the family's default for new events first, `GET /api/calendars` `default: true`). It uses the app's own sign-in when the phone has one (a grown-up's phone: every calendar), else the widgets' key (the calendars walls and kids may add to); with no calendar it can add to, it says that needs full access and how to get it (Share.signInMessage). `POST /api/events`, then "Added Soccer practice to Family on Saturday, October 10, 3:00 PM."
- **No Kinwall timer:** a "Start a Kinwall timer" action was considered and left out. Kinwall's timers belong to the device they're started on (kinwall's `docs/using/timers.md`): one started from Siri would never show on the wall or the Board, so it would only be a worse Clock timer.
- Signed out, each says "Kinwall isn't signed in on this iPhone. Open Kinwall and sign in first."; in the demo they read the demo family (tacos for dinner) and save nothing; a refusal from the server (another person's book on a kid's device) is read out in its own words.

- **Errors (fixed 2026-09-30):** an intent or entity query that couldn't reach the server used to crash the app: App Intents send a thrown error back over XPC, and a `URLError` carries the connection's `NWPath`, which XPC can't encode. Siri just failed, and the app also crashed at launch while Siri refreshed its list names. KinwallKit now throws `APIError.unreachable` ("Can't reach Kinwall right now.") instead, and a Keychain failure reads as one.

They run in the app's process with the widgets' key; the ones that open the app hand their link to the web app through the native module (`PendingLink`), so one that launches the app isn't lost. In the demo they answer from the demo family and save nothing (and the adds say so). Checked in the iOS 26.5 Simulator (iPhone 17 Pro): What's on today, Mark a chore done (with its chore and person pickers) and Night screen. The earlier "Couldn't find AppShortcutsProvider" came from the Simulator build being signed ad hoc, with no team; `scripts/sign-simulator.sh` re-signs it (README).

### Take now and Clock & next

Take now reads `GET /api/medications/due` with the widgets' key every 15 minutes; the Home Screen size has **Taken**, which marks the first dose (`MarkDoseIntent`). The medicines feature turned off (404) shows "Medicine is turned off in Kinwall", on Android too. A key Kinwall no longer accepts (401) says "Open Kinwall to sign in". When Kinwall can't be read (offline, the server down or erroring) it says "Can't reach Kinwall right now", never "Nothing due", which could hide a dose that is due (`KinwallClient.dueNow`, which the Watch's Take now page and complication use too). Clock & next says "Can't reach Kinwall right now" or "Open Kinwall to sign in" under the clock instead of "Nothing more today", and looks again in 15 minutes while offline. Checked in the Simulator with the demo: both on the Home Screen, and Take now and Chores left on the Lock Screen.

### Watch: event details, offline Lists, Timers and more

- Today opens an event's details (time, leave-by, who, and the place, which opens Maps). Next event and Chores left complications open Today and My chores.
- My chores: checklist steps on the Watch, pull to refresh, and a person's own Watch picks its person from `GET /api/me` instead of asking.
- Lists work offline: ticks and adds are saved on the Watch first (KinwallKit `PendingListChanges`), belonging to the current server and Watch key. Reopening the app or receiving the same sign-in keeps unsent changes; a new key or server and sign-out clear them, and the first launch after upgrading adopts an earlier build's queue for the current sign-in. All pages share one sender, so returning to Lists cannot resend an add or overwrite a newer tick. They are sent in order when Kinwall is back in reach; a change the server refuses is dropped and its reason shown in red. The last items seen are kept, so a list opens with no signal.
- Each queued add keeps one UUID before its first send, including adds saved by earlier versions. Retries send that UUID as the item's `id`, without `skipExisting`, so a lost reply on a compatible server cannot add a second item. The returned item stays visible until the next successful list read, even on older servers that assign their own IDs. Once a server returns a different ID, uncertain adds there stop with a reminder to check Kinwall before trying again; adds that never left the Watch still wait for a connection. Before any reply has identified an older server, its uncertain-add retry behavior is unchanged. A 400 or 409 is a refusal and keeps its reason until Dismiss.
- Check-in is the whole check-in, not just sleep: feelings, the goal, the evening goal check with notes and How drained?, and last night's open questions until noon (`?date=`, which the iPhone widget doesn't use). KinwallKit `TempCheckAnswer` gained `goal`, `goalSkipped`, follow-up notes and `lastNightSkipped`; `TempCheck.lastNight`.
- Timers: the iPhone app sends its timer list (`CookingTimerState`, now with each timer's `key`) to the Watch in the WatchConnectivity application context next to the key (`WatchBridge.send`, on every page update, native Pause/Start and clear); the Watch's Pause/Start is a `sendMessage` the phone applies with `CookingTimerControls.change`. Chore timers started on the Watch live on the Watch (KinwallKit `WatchTimers`): the iPhone's web app doesn't show them, since its timers are its own.
- New pages Points, Messages and Family; new complications Groceries and Points this week, plus the watchOS 26 Groceries at the store widget; double tap; pairing with a code for a Watch with no iPhone. No server changes: the Watch's everyday-access key may already read all of it.

### Watch: Take now, transition warnings, meds complication

- **Take now** is a fourth page in the Watch app: the doses due now with **Taken** and **Snooze** (10 minutes), straight to the server with the Watch's key (`POST /api/medications/{id}/doses`). A person's own Watch shows their medicines' names, as the server allows; otherwise "Medicine". When Kinwall can't be read it says "Can't reach Kinwall right now", not "Nothing due right now".
- **Transition warnings** (`targets/watch/Transitions.swift`): the Watch's person (picked on My chores) gets their transition reminders as local notifications, computed on the Watch from their next 24 hours of events (`KinwallKit TransitionWarnings`, the server's rule: before the leave-by time when they have leave-by on, else before the start). Rescheduled when the app opens and on background refresh about every 30 minutes. Limits: no push, so an event added elsewhere is only covered after the next refresh; watchOS keeps 64 pending notifications (48 used); in the background watchOS plays its own notification tap, and the distinct pattern (three rising taps) plays only while the app is frontmost; meal prep times aren't in the events API, so a meal counts from its start.
- **Take now complication:** the count of doses due, never names.
- Checked in the Simulator against a local Kinwall server with the demo family's names (a paired iPhone 17 and Watch, the phone paired as Maya's): the Watch got its own key (owner Maya), Today and My chores show her day, Check-in's one tap saved her sleep, Take now's Snooze took the dose off the due list, and a warning scheduled for 5 minutes before a new event of hers fired on time with the three-tap pattern (WatchKit logged the three haptics).

### Daily check-in and Energy battery

Built 2026-09-29. These show health data.

`targets/widgets/HealthWidgets.swift`.
- **Whose:** the widgets' key is an everyday-access device key. On a paired device it inherits the pairing's owner (**Who uses this device?**): a person's own phone gets their check-in and energy battery, as the server allows (`GET/PUT /api/members/{id}/temp-check`, `GET /api/members/{id}/battery` accept a display key whose owner is the member). After a full-access sign-in the widgets' key is always shared (owner `shared`), whoever is chosen under **Whose device is this?**: the server's rule (kinwall 8069b52d and 1c96ef2e), so the shared Keychain credential can never read a parent's private check-ins. A shared key, a wall's too, shows **Check-ins are private** with "Widgets here show the whole family, so they leave check-ins out. Yours is in Kinwall and on your Apple Watch." The Watch's key (`purpose: "watch"`) does follow the sign-in's person, so a parent who picks themselves under **Whose device is this?** gets their own check-in on the Watch (checked against a local server: a full-access key owned by a person mints a shared widgets key and a Watch key owned by that person). The on-device "Show only" filter isn't ownership.
- **Daily check-in** (medium, interactive): morning "How did you sleep?" (five faces), then a few feelings (their own first), then "Goal for today?", which opens the app (a widget can't take typing; the web app opens the check-in once it reads `#/home?checkin=<member>`). In the evening, once their evening time has passed: "Did you finish your goal?" (Yes, Partly, Not today) and, with the battery on, "How drained do you feel?" (Full, OK, Low, Empty). Then a quiet "Checked in". Each tap goes straight to the server (`TempCheckAnswerIntent`) and reloads the battery. Nothing is kept beyond the entry on show.
- **Energy battery:** small shows the level and word ("62% · Good by this evening"); medium adds the top two reasons and the heads-up for today or tomorrow. The Lock Screen (circular) is the gauge only, no reasons and no name, always: nothing to read over a shoulder, so it needs no opt-in. Off: "Turn on the Energy battery in Temp check settings." Refreshes every 3 hours and after a check-in answer. Text is privacy-sensitive, so a locked iPhone redacts it.
- **Watch:** a Check-in page with a one-tap "How did you sleep?", and an Energy complication (gauge only), both with the Watch's own key, which inherits the iPhone sign-in's owner the same way.
- In the demo, both show Maya's (the web demo's battery numbers); taps open the demo instead of saving. Checked in the Simulator with the demo: both in the widget gallery and on the Home Screen. Answering against a real server is build-only here (no paired family in the Simulator).

### Spotlight

The family's recipes, lists and contacts, by name with a short line ("Recipe · 35 min · …", "Shopping list · 12 left", "Contact · Grandparent"), never notes, phone numbers, addresses or health entries. `src/spotlight.ts` fetches them with the widgets' key when the app opens or comes back (at most every 10 minutes) and hands them to `modules/kinwall-native/ios/Spotlight.swift`, which replaces the app's items; sign-out clears them. The demo shows a few of the demo family's. Each item's identifier is its app link, so a tap opens its page (`native/ios/AppHooks.swift`). The web app opens Lists on the list (`?list=`); a recipe or contact opens Meals or Contacts until it reads `?recipe=` and `?contact=`. Checked in the Simulator: "Rosa" finds Grandma Rosa and the tap opens Contacts.

### Calendar events for Siri (iOS 27)

`native/ios/CalendarSchema.swift` gives Siri the family's events in Apple's Calendar app schema: `KinwallEvent` (`calendar.event`), its calendars and people (pets left out), and `CreateKinwallEventIntent` (`calendar.createEvent`), which adds an event through `POST api/events` (KinwallKit `NewEvent`: a timed event with no end gets the family's usual length, an all-day one ends the day after its last day, and a repeat Kinwall can't keep, like hourly, is added once and Siri says so). It needs an unlocked iPhone. The app indexes the next four weeks of events and the open lists for Siri and Spotlight's semantic search (`IndexedEntity`) when it opens or comes back, at most every 10 minutes. Each occurrence of a repeating event is its own entity (its id is the event's id and that occurrence's start, `EventInstance.occurrenceId`), so Siri finds the right week, not the first one; all-day events fall on the phone's own date; a refresh that can't reach the server keeps the last index (including timeouts and 5xx); events and lists refresh independently, keeping only the failed part when a read fails; a definite 401 clears both only while that key is still current. Refreshes share one serialized credential guard before and after writes, so sign-out or a replacement sign-in cannot leave late old-family rows or let an old 401 clear the new index; sign-out clears them with the rest of Spotlight. It's all behind `#if compiler(>=6.4)` and iOS 27, so older Xcodes and iPhones build and run as before, and the demo indexes nothing. The build validates the schemas; in the Simulator the system skipped the app's donations ("no set exists"), so asking Siri and finding events in Spotlight is still to check on an iPhone with Apple Intelligence.

### Still to check on real devices

Install on a real iPhone and Watch; check Siri, reminder taps and complications there.

## Android

Built 2026-09-30. The Android side of the widgets, reminders and Controls above, on the same API and the widgets' own key.

### Notification channels

One channel per purpose (`modules/kinwall-native/android` `Channels.kt`), each tuned in Android **Settings → Apps → Kinwall → Notifications**. Channel ids are permanent, so the existing ones kept theirs:

| Channel | Id | Starts | What's on it |
|---|---|---|---|
| **Event reminders** | `reminders` (unchanged) | High | Event reminders, with **Snooze 10 min** and **Open** |
| **Leave-by** | `leave_by` (new) | High | The leave-by and start-prep countdowns, and "Leave by…" reminders. Off on a phone that had turned off the old countdowns channel, where they used to be |
| **Medicine** | `medicine` (new) | High | Medicine reminders (**Taken**, **Snooze 10 min**) and the due-dose countdown |
| **Chores** | `chores` (new) | Off | The Chore reminder. Turning the channel on is the opt-in (iPhone uses Settings → Kinwall); it comes at 8:00 AM |
| **Timers and countdowns** | `countdowns` (unchanged) | Default | The cooking timer's countdown, a range's "Check it", and the shopping trip |
| **Cooking timers** | `cooking_timers` (unchanged) | High, alarm sound | A timer that's up |

**Medicine through Do Not Disturb:** the Medicine channel's own **Override Do Not Disturb** switch, which the person sets; no `ACCESS_NOTIFICATION_POLICY`. The channel's description says so. The page can open that channel's settings: `window.kinwallNative.notificationSettings` is true on Android, and the message `{ type: 'notificationSettings', channel: 'medicine' }` opens `Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS` (any channel id above; without one, the app's notification settings). The web app doesn't send it yet (docs/PLAN.md, web changes).

Each countdown kind posts in a notification group of its own, so Android's auto-bundling (four or more of an app's notifications) can't fold it into a summary, which can't be promoted to a Live Update.

### Reminder buttons

The same categories as iPhone (`src/reminders.ts`), now on both platforms, with the same medicine reminders and Chore reminder (`src/reminderPlans.ts`) on a person's own phone (the widgets' key's owner, `GET /api/me`). Medicine text stays generic ("Time for your medicine", "8:00 AM dose"). The buttons run in `ReminderActions.kt` without opening the app: expo-notifications sends its events to the app's highest-priority receiver for its action (its own has -1), so `ReminderActions`, a subclass of its `NotificationsService` at priority 0, gets them, handles Snooze, Taken and Done, and passes everything else on. Taken and Snooze are `POST /api/medications/{id}/doses` (the due-dose countdown for the same dose follows), Done is `POST /api/chores/{id}/complete`, with the widgets' key. A snooze is a copy 10 minutes later (`snz:…`); a Taken or Done that can't be saved comes straight back with "Didn't save. Try again, or open Kinwall." Open, and a tap, open the event as before. Each button gives a short click when pressed and a double click when it fails.

**Live Update buttons** (`Countdowns.kt`): **Taken** and **Snooze** on a due dose, and **Got it** on a shopping trip, answer on the notification at once: a click, "Saving…", "Snoozing…" or "Ticking off Dish soap…" with the buttons hidden so they can't be pressed twice, and the trip moved on to the next item before the request goes. Then "💊 Marked as taken" or "✓ Got Dish soap" (a dose's notification closes after 4 s; the trip's line goes after 4 s with a quiet redraw), or a double click, the buttons back, the trip back where it was, and "Dish soap didn't save. Try again." The Quick Settings tiles light up while they open the app.

### Widgets

Four, rendered from JavaScript (`src/widgets.tsx`, [`react-native-android-widget`](https://github.com/sAleksovski/react-native-android-widget) by Stefan Aleksovski), each with a picker preview (`assets/widgets/`) and description:

| Widget | Size | What it does |
|---|---|---|
| **Now & Next** (`Kinwall`) | 3×2 | As before: now, next with the leave-by time, chores left |
| **Chores** | 3×3 | Today's chores, ones left first. Its settings (touch and hold → the pencil) pick a person or Everyone; by default the phone's own person, else Everyone. A tap ticks it (`POST /api/chores/{id}/complete`); an Anyone chore credits the widget's person, or opens the app on "Who did it?" when it's set to Everyone; one with an open checklist opens that checklist. A chore waiting for a parent's OK (`pending`, from the widgets' key) shows ✅ with the done ones and isn't counted as left, as on iPhone, and a tap opens Chores instead of ticking it again; the Chore reminder leaves it out too |
| **List** | 3×3 | Groceries (the family's default Groceries list, else the first Groceries-type list, else one named Groceries, else the first shopping list), or a list picked in its settings. Tap an item to tick it; **+ Add** opens the list in the app, where the add field is |
| **Take now** | 2×2 | How many medicines are due now (`GET /api/medications/due`). Never their names: a count and "Medicine" only |

- **Colors:** each widget draws a light and a dark version in the family's saved colors (`src/appearance.ts` `widgetPalette`: the page's surfaces with Kinwall's text and accent), so it follows Android's dark theme, or stays in the family's light or dark when they chose one. Kinwall's own colors before the page has sent any.
- **A tap answers at once** (`tap` in `src/widgets.tsx`): a short click (`Haptics.kt`, `EFFECT_CLICK` as a notification vibration, since Android drops touch vibrations from an app in the background; the phone's notification vibration setting and silent mode turn it off), the row ✅ in place and "Saving…" under the title, before the request goes. When it saves, "✓ Ticked off Milk" for 4 s, then the fresh list. When it fails or takes over 10 s, a double click, the row back as it was, and "Milk didn't save. Kinwall said: …" or "… Can't reach Kinwall right now, so try again." (also when nothing was drawn before the tap, after reading the list again; `tapNote` in `src/widgetData.ts`, the same words as the iPhone's `WidgetTapNote`). A tick is safe to retry: a request that timed out may still have reached Kinwall, and ticking the same chore or item twice changes nothing. The last list drawn is kept per widget (`widget.<id>.shown`) so the change can be drawn without waiting for the network.
- **Offline or refused:** the widget says so ("Can't reach Kinwall right now") and the row stays.
- **Lock Screen (Android 16 QPR1 and later):** Now & Next, Chores and List can be added to the lock-screen widget hub (`widgetCategory="home_screen|keyguard"`). Take now opts out with `not_keyguard` (API 36, `res/xml-v36`), so medicine never sits on the Lock Screen. The library writes `home_screen` only, so `plugins/withKinwallNative.js` (`lockScreenWidgets`) rewrites its widget files after prebuild and stops the build if their template changes. Checked with `dumpsys appwidget` (category 3 for the three, 9 for Take now); the hub itself only shows on tablets and docked phones, so placing one there still needs a device.
- **Refresh:** every 30 minutes, after a tick (all of them), and when the app syncs (`reloadWidgets`, which sends Android's own update broadcast from `Widgets.kt`).
- **Demo:** the demo family's chores and Groceries; taps open the demo instead of ticking.

### Shortcuts and Quick Settings tiles

- **Launcher shortcuts** (touch and hold the icon; `res/xml/kinwall_shortcuts.xml`): **Add to Groceries**, **Start shopping**, **My chores**, **Night screen**. They open `family.kinwall.app:/open?to=groceries`, `?to=groceries/shop`, `?to=chores` and `?to=night`. A shortcut can't know the list's id, so the app looks up Groceries (the same pick as the List widget) with the widgets' key; signed out, offline or in the demo it opens Lists.
- **Quick Settings tiles** (`Tiles.kt`): **Add to Groceries** and **Night screen**, from the Quick Settings editor. On Android 13 and later the page can offer one: `window.kinwallNative.quickSettingsTiles` is true, and `{ type: 'addTile', tile: 'groceries' | 'night' }` asks Android (`requestAddTileService`), which shows its own prompt. Optional; the web app doesn't send it yet.

Checked on the Pixel emulator (Android 16): the channels are created (Chores off), the countdowns post on Leave-by and Timers and countdowns in their own groups and stay out of Android's auto-bundle, expo-notifications resolves `ReminderActions` ahead of its own receiver and scheduled reminders still arrive through it, the four widgets show in the picker with their previews and descriptions, the Chores widget shows the demo family and switches to the dark palette with the system's dark theme, the four shortcuts are registered, and the Groceries tile opens the app. To check on a phone with a real family: each reminder button with the app closed (and in airplane mode, to see a failed Taken come back), the Chore reminder after turning on the Chores channel, ticking in the Chores and List widgets, the Override Do Not Disturb switch on Medicine, and the Live Update chip now that the countdowns are grouped.

## A sensible first pass

- **M3 (iPhone widgets):**
  - Now & Next and Today.
  - Interactive Chores and List widgets.
  - Next event and Chores left on the Lock Screen.
  - Local notifications for reminders and leave-by.
- **M4 (Watch):**
  - Today, My chores and Lists.
  - Next event and Chores left complications.
  - Haptic transition warnings.
- **M5 (Siri):**
  - Add to a list, What's next, and Complete a chore.
  - These double as the actions behind the interactive widgets.

## Pets

Pet family members remain visible as subjects of calendar events and medicines. Widget chore-person choices, Watch chore credit and Siri people/voters include people only; servers that omit member kind retain their previous behavior. Install this version before creating pets on a compatible Kinwall server.
