# Share sheet AI: schedules and receipts

The one source for how the share sheet's on-device model reads a **schedule** (several games,
practices, classes or dates) and a **receipt** (an upkeep cost), on iOS (Foundation Models,
`native/ios/ShareReader.swift` and KinwallKit `Share.swift`) and Android (ML Kit Prompt API / Gemini
Nano, `modules/kinwall-native/android` `ShareReader.kt` and `Share.kt`). Both platforms use the
prompt text below word for word, read the answer with the same rules, and send the same requests.
Change it here first, then on both platforms in the same change.

No server change: a schedule is a list of events, each sent to `POST /api/share` as kind `event`
(as a flyer is today), and a receipt opens Kinwall's Upkeep page with the amount filled in.
`schedule` and `receipt` are the sheet's own kinds; they are **never** sent as `kind`.

## 1. The guess

The guess prompt (Share.guessPrompt) gains two kinds. Its first paragraph becomes, exactly:

```
This is text from a photo or a share. Decide whether it is a restaurant's menu, a book (its cover or back), an event (a flyer, an invitation or a screenshot with a date), a schedule (a list of several games, practices, classes or dates), or a receipt (a store receipt or a bill with a total). On the first line write "Kind: restaurant", "Kind: book", "Kind: event", "Kind: schedule" or "Kind: receipt", or "Kind: unsure" when it's none of these or you can't tell. Then, for that kind, answer in exactly this format and nothing else, and leave out any line you can't find:
```

followed, as today, by "For a restaurant:", "For a book:" and "For an event:" with their formats,
then these two blocks, then the text (at most 6,000 characters):

```
For a schedule:
Title: the team's, class's or schedule's name, like U10 Soccer or Swim lessons
Event: one line for each game, practice, class or date on it: date | time | what | place, like Saturday, May 9, 2026 | 10:00 AM - 11:00 AM | Game vs Hawks | Riverside Field 2

For a receipt:
Store: the store's or business's name
Date: the date on the receipt as YYYY-MM-DD, like 2026-05-09
Total: the total paid as a number, like 42.17
For: what it was for in a few words, like Furnace filter or Oil change
```

## 2. Picking the kind by hand

"What is this?" (and "Not a … ?") lists **Restaurant, Book, Event, Schedule, Receipt**. A picked
schedule or receipt is tidied with Share.prompt, whose opening for each is:

| Kind | `This is text from …` |
|---|---|
| schedule | `a team, class or activity schedule` |
| receipt | `a store receipt or a bill` |

The rest of the prompt is as for the other kinds: `This is text from <what>. Answer in exactly this
format and nothing else, and leave out any line you can't find:`, the kind's format above, a blank
line, the text.

## 3. Reading the answer

The answer is lines of `Label: value`; `**` is dropped, labels match without case, and the first of
each label wins, except `Event:`, which repeats.

**Schedule.** `Title` (optional), then each `Event:` line split on `|` into up to four parts, each
trimmed: `date | time | what | place`. A line without a date part is dropped. At most **20** events,
in the order written. Each becomes one event's text, the lines Kinwall reads (empty lines left out):

```
Title: <title>: <what>        (just <title> or <what> when the other is missing; "Event" when both are)
Date: <date>
Time: <time>
Place: <place>
```

A schedule with fewer than **2** events goes on as a single event (the event sheet, as today).

**Receipt.**

| Field | From | Kept when |
|---|---|---|
| `cost` | `Total`, cents: `round(value × 100)` after dropping `$`, `,` and spaces | 0 < cents ≤ 100,000,000 |
| `date` | `Date` | it's a real `YYYY-MM-DD` date |
| `store` | `Store`, at most 100 characters | not empty |
| `for` | `For`, at most 100 characters | not empty |

A receipt with no `cost` says "Couldn't find the total" and offers **Open Upkeep** without one.

## 4. What the sheet sends

**Schedule.** The sheet reads each event first: `POST /api/share` with
`{"kind": "event", "text": "<event text>"}`, one request per event, one at a time. Each answer's
`event` (`ShareEvent`: `title`, `date`, `time`, `end`, `place`, `notes`) is a row in the review list:
its title and when, with a switch, on by default. The list's header is "Looks like a schedule:
<Title>, <n> events" for a guess, "Check the schedule" for a pick. **Add <n> to calendar** (the
calendar picker as for an event) saves the switched-on rows one at a time:
`{"kind": "event", "event": <the row's event>, "save": true, "calendarId": "<id>"}`. One that fails
stays in the list, switched on, with the server's error under it; the rest are saved. Done shows
"Added <n> events" (or "Added <n> of <m> events") with **Open**, which opens the first one's link.
A request that fails before any row is read (offline, signed out) shows its error, as an event does.

**Receipt.** No request. The sheet shows "Looks like a receipt: <store>, <$total>" (or "Check the
receipt") with **Add to Upkeep** and Cancel. Add to Upkeep opens the app on

```
family.kinwall.app:/open?to=upkeep&receipt=1&cost=<cents>&date=<YYYY-MM-DD>&store=<store>&for=<for>
```

(each parameter only when kept, URL-encoded), which the app opens as the page's
`#/upkeep?receipt=1&cost=…&date=…&store=…&for=…` (src/links.ts routeFor). The web app picks the
thing and saves the cost itself: one job matching `for` opens its Done filled in, otherwise it asks
which job (kinwall `web/src/upkeep.ts` `receiptLink`, `receiptJobs`).

## 5. Without the model

No model (a phone without Apple Intelligence or Gemini Nano, the model not downloaded, an error, or
over 20 s): nothing is guessed as a schedule or receipt. A schedule picked by hand goes on as a
single event (the event sheet). A receipt picked by hand reads the words as read:

- `cost`: the last line matching `/\btotal\b[^0-9]*\$?\s*([0-9]{1,3}(?:,[0-9]{3})*|[0-9]+)[.,]([0-9]{2})\b/i`
  (not `subtotal`); without one, none.
- `date`: the first date the platform's own date finder sees (Android entity extraction, iOS
  `NSDataDetector`), as `YYYY-MM-DD`.
- `store`: the first line with a letter in it, at most 100 characters.
- `for`: none.

## 6. Tests

Each platform tests, with these same cases: the guess prompt contains both blocks above; an answer
`Kind: schedule` with three `Event:` lines (one without a date) reads as two events with the titles
`U10 Soccer: Game vs Hawks` and `U10 Soccer: Practice`; `Total: $1,234.50` is 123450 cents;
`Date: 2026-02-30` is dropped; the fallback finds `TOTAL $42.17` but not `SUBTOTAL 39.00`.
