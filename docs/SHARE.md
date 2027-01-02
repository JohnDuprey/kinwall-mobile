# The share sheet

Links, Maps places, photos, text and contacts can be shared to Kinwall from any app with a Share button, on iPhone, iPad and Android. For how families use it, see Kinwall's [Add to Kinwall from your phone](https://github.com/JohnDuprey/kinwall/blob/main/docs/using/share-to-kinwall.md#with-the-kinwall-app). This page is how the app does it.

## What happens when you share

| You share | What the sheet does |
|---|---|
| A link | Sends it to Kinwall, which tells a recipe from a restaurant, an event or (with Outings on) a place to visit |
| A place from Apple or Google Maps | Asks **Restaurant or place?** (Restaurant, Place, or **Place to visit** for Outings) |
| A photo or text | Reads it on the phone. A book's barcode is sent as a book straight away. Otherwise the phone's own AI model, where there is one, guesses what it is (a menu, an event, a book) and the sheet goes on as that, with **Not a menu?** (or **Not a book?**, **Not an event?**) to correct it. With no model, or when it's unsure, the sheet asks **What is this?** (Restaurant, Book, Event) |
| A recipe, restaurant or book | Shows a card of what will be saved first: nothing is added until you tap **Add to Kinwall** |
| An event | Shows its title, date, times and place to fix, with **Add to calendar** or **Save to Outings** |
| A contact | Shows the contact, marked **New contact** or **Already in Kinwall?**, with **Add this contact**, **Skip it** or, for a duplicate, **Update the saved contact** |

Adding things needs the app signed in with full access. Anywhere else (a phone paired with a code, a kid's phone, a wall device, or a sign-in with everyday access) the sheet says "This needs full access to Kinwall. Open Kinwall and sign in with your passkey, choosing Full access (on a phone paired with a code, sign out in Settings first), then try again." (for a contact, "Ask a parent to add contacts to Kinwall."). If Kinwall isn't in the share sheet's row on iPhone, tap **More** and turn it on.

The guess is made only on the phone, by Apple Intelligence (iOS 26 and later) or Gemini Nano (Android phones that have it), and on Android also by simple rules (below). Kinwall's server never guesses what a photo is. To check a recipe's type before adding it, see [SHARE-RECIPES.md](SHARE-RECIPES.md).

## iPhone and iPad

A share extension (`targets/share/`, added by `@bacons/apple-targets`) sends what's shared to the family's `POST api/share` (KinwallKit `Share.swift`) and shows its one-line answer.

### Links and Maps places

A link goes as it is. The server tells a recipe from a restaurant, or, with Outings on, an event's or a place's page, which comes back as a "Check the outing" card.

An Apple or Google Maps place is recognized by `Share.isMapsPlace`, mirroring the server's `mapsPlace`: maps.apple.com, google.<tld>/maps, maps.google.<tld>, maps.app.goo.gl and goo.gl/maps, shared as a link or as text with the link in it (which Google Maps on iPhone does). It asks **Restaurant or place?** first and goes with `kind: restaurant`, `kind: place` or `kind: outing`, plus what the place's card says (`Share.PlaceCard`):

- Apple's location vCard gives `name`, `phone`, `address` (one line, no country) and `website` (its first URL that isn't a Maps link, `Share.placeCard(vCard:)`).
- Google's text gives `name` (the first line that isn't a link) and `address` (the next line, when it has a number or a comma, `Share.placeCard(text:)`).

The server fills only a restaurant's or a contact's empty fields with them. A place comes back as a "Check the place" card (SharePreview) and saves a contact of kind place; a place to visit comes back as a "Check the outing" card that saves to Outings → Places.

### Photos and text

A photo or text is read on the device (`native/ios/ShareReader.swift`, compiled into the extension and the app):

1. **Barcodes:** an ISBN barcode is a book, sent straight away.
2. **Words:** Vision reads the words, then again in four overlapping quarters for small text a whole-page read misses (`Share.merged`). The pieces are put back in reading order, a column at a time (`Share.readingOrder`): a price read on its own goes on the most level name to its left along the photo's tilt, a row's pieces go on one line, and a name over two lines with its price on the second is one line.
3. **QR codes:** a menu's QR code becomes an `Order online:`, `Menu link:` or `Website:` line when the words beside it say what it's for, else `QR code:`, which the server only shows. Social media, review, payment and Wi-Fi codes are dropped (`Share.linkLines`).
4. **The guess:** on iOS 26 with Apple Intelligence, the on-device FoundationModels model guesses the kind and rewrites the words in Kinwall's lines, in one prompt. FoundationModels needs no entitlement and is weak-linked automatically, so the iOS 17 target still launches.

**Several photos** (up to 10, in the order shared) are read one at a time, each shrunk first to stay under the extension's memory limit ("Reading photo 2 of 3…"), and joined with `--- Page 2 ---` lines into one text. A barcode on any of them means a book. The guess and the tidy-up run once on the joined text. The on-device model's context is small, so text over 4,000 characters (`Share.chunks`) is split: whole pages together while they fit, and a page over the limit split between lines. The model reads only the first part. Several photos with no model guess are guessed a menu. The server skips the page lines.

**Menus:** the model gives only the `Name:`, `Cuisine:`, `Phone:`, `Address:` and `Website:` lines, sent over all the words as read (`Share.menuText`). Rewriting a whole menu took the model over 20 s a part and lost sections, while the server reads a photo's words well.

**When there's no guess:** with no model, an unsure guess, or one slower than 20 s, the sheet asks **What is this?** (Restaurant, Book, Event, Schedule, Receipt) and sends the words as read.

### Preview cards

A recipe, restaurant or book is sent with `preview: true` first, and the answer's `preview` fills a card in the sheet (`targets/share/SharePreview.swift`, laid out like the event form): the photo or cover, the name, the server's short lines (servings, ingredient and step counts, time and site; cuisine, phone, address and menu counts; author, format and shelf), and its `already` line when it's in Kinwall ("Already in Kinwall: 12 new items will be added.").

- The card's title is "Check the recipe" (or restaurant, book), or "Looks like a menu" for a guess, which keeps **Not a menu?** under the button.
- **Add to Kinwall** sends the same share without `preview`, with the preview's `token` for a link so the server doesn't read the page again (`Share.Request.saving`). The ✕ closes the sheet without adding anything.
- A Kinwall server too old for previews saves on the first send, as before.

### Add a stay to a trip

On iPhone and iPad, share a lodging link with **Kinwall**. A message with a listing link in it, as the Vrbo app shares ("Check out this place… https://vrbo.onelink.me/…"), goes as that link with the message, when the link is on a site in `Share.listingLink(in:)` (the server's places-to-stay sites); other text with a link stays text. When the server recognizes the listing and Trips is on, **Add to a trip** shows the name and any photo, town, dates, price or capacity the listing supplied. The sheet shows the price in the listing's currency and uses a price basis only when the server provided one.

The suggested trip is already picked. Tap **Trip** to see the choices and their dates. The sheet shows the stay group or says Kinwall will make a new one. If Kinwall could not read the listing, check the shared name or enter one. While editing the name, tap **Done** or scroll to dismiss the keyboard and bring back **Add**. With no upcoming or current trips, **Open Trips** tries the server's HTTPS link. If iOS refuses the handoff, the app opens Trips when you next bring it forward.

**Add** saves the stay. If it is already in that trip, the sheet says so and you can choose another trip. If someone changed or deleted the trip while the sheet was open, Kinwall refreshes the choices and keeps the name you entered. Check the current trip and stay group before tapping **Add** again. If the refresh fails, **Try again** reloads the choices. **Choose another share type** opens the usual flow for an outing, restaurant or other kind.

Only the iOS link review sends `shareStay: true` with the preview. A stay save sends the selected trip's revision, the stay group (or `null`), and the checked listing. The photo loads separately without Kinwall credentials. Existing server responses still use their usual flows, and Android and Shortcuts keep their existing requests.

### Events

An event is sent as the model's lines, a `---` line, then the words as read, so the server can take a street the model left out. The answer's `event` fills a SwiftUI form in the sheet (`targets/share/EventReview.swift`): Title, Date, All day, Starts, Ends, Place, Notes and **Calendar**.

- With no end read, Ends is the family's usual event length after the start (`GET api/settings` `defaultEventMinutes`; an hour on older servers).
- **Calendar** lists the writable calendars from `GET api/calendars`, the family's default calendar for new events (`default: true`) first.
- **Add to calendar** sends it back with `save: true` and `calendarId`.
- **Save to Outings** sends it as `kind: outing` with the event as checked and the words it was read from (`Share.Request.outing`), so the server also reads the cost, ticket dates and ages (the event prompt's `Cost:`, `Ends:`, `Tickets:` and `Ages:` lines, or the words).
- The ✕ at the top right closes the sheet without adding anything.
- With no calendar the phone can add to, the event goes to the app to check instead.

### Schedules and receipts

The model also guesses a **schedule** (a team's games, a class's dates) and a **receipt**, with the prompt, reading rules and requests in [share-ai-contract.md](share-ai-contract.md), which Android follows word for word. Neither kind is ever sent to the server as `kind`.

- **A schedule** (`Share.schedule`): each dated `Event:` line, up to 20, is read by the server as its own event (`POST api/share`, `kind: event`, one at a time) and listed to check (`targets/share/ScheduleReview.swift`): each row's title and when, with a switch, on by default, and the **Calendar** picker. **Add 3 to calendar** saves the switched-on rows; one that fails stays with the server's reason under it, and the sheet ends with "Added 3 events" (or "Added 2 of 3 events"). Under two events, or with no model, it's the event form.
- **A receipt** (`Share.receipt`): "Looks like a receipt: Hardware Barn, $42.17" with **Add to Upkeep**, which opens the app on Upkeep with the cost (in cents), day, store and what it was for (`family.kinwall.app:/open?to=upkeep&receipt=1&…`, `src/links.ts`). Nothing is sent from the sheet; the web app picks the job and saves. Without a total it says "Couldn't find the total" and offers **Open Upkeep**. With no model, a receipt picked by hand is read from its words (`Share.receiptFromWords`): the last `Total` line (never a subtotal), the first date, and the first line with a letter as the store.
- Upkeep then opens the matching job's **Done** with the cost, day and store filled in, or asks **Which job is this receipt for?** when `for` doesn't match exactly one job. Nothing is saved until **Done** is tapped (Kinwall's [Upkeep](https://github.com/JohnDuprey/kinwall/blob/main/docs/using/upkeep.md)).

### Opening the app to check something

Something to check in the app (that event, or a book to pick, `review: true`) is tried at `family.kinwall.app:/open?to=shared&link=…` (`src/links.ts`). A share extension usually isn't allowed to open its app, so the link waits in the shared Keychain (`family.kinwall.link`, for an hour), the sheet says "Open Kinwall to check it.", and `PendingLink` hands the link to the web app the next time the app comes forward.

Anything saved (an event too) shows Kinwall's one line, and the sheet closes after about 3 s unless it's touched. There's no Open button, since the extension can't open its app.

### The Add to Kinwall Shortcuts action

The **Add to Kinwall** App Intent (`native/ios/SiriIntents.swift`) does the same in Shortcuts, but saves straight away with no card. Its **Photos** parameter takes one photo or several. It has no Siri phrase, since Siri can't take a photo or text by voice. With its optional **Calendar** parameter an event is saved there; without it, the answer is the review link. See [Siri, Shortcuts and Spotlight](WIDGETS-AND-WATCH.md#siri-shortcuts-and-spotlight-app-intents).

### Signing in

The extension signs in with what the app keeps in the shared Keychain group `family.kinwall.shared`, the same group the widgets use: the OAuth tokens (`src/oauth.ts`), or on a paired device the page's key (`src/sharedKey.ts`, `family.kinwall.share`). Sign-out clears both.

- The extension refreshes the tokens when they're about to lapse and saves the new ones back, one refresh at a time even when the calendars and the event are asked for together. A second refresh would use a spent refresh token and sign the phone out.
- The app, its Siri actions and the share sheet each refresh in their own process (`src/tokenRefresh.ts`, KinwallKit `TokenRefresh`, Android `Share.freshTokens`). Each starts from the saved tokens. The server hands the same new pair to the same refresh token sent twice within 30 seconds, and a refresh turned down reads the saved tokens again before signing out, since another process may have just rotated them.
- A new pair is saved before use. The tokens and keys stay on this device, never in a backup.
- Sharing needs full access, so it's refused on a kid's phone or a wall device (above).
- Keychain sharing works on a free Personal Team (unlike App Groups). The extension is one more App ID, `family.kinwall.app.share`, toward a free team's limit.

## Android

`ShareActivity` in `modules/kinwall-native` is a small sheet over the app that shared, in the app's colors, light and dark. It has its own `SEND` filters for `text/plain` and `image/*`, and `SEND_MULTIPLE` for images, all of them up to 10 in the order shared. It does what the iOS sheet does with `POST api/share` (`Share.kt`, tested in `src/test/.../ShareTest.kt`; run `./gradlew :kinwall-native:testReleaseUnitTest` after a prebuild).

### Links and Maps places

Text with a Maps link in it (Google Maps shares "Name\nAddress\nhttps://maps.app.goo.gl/…") asks **Restaurant or place?** (with Place to visit) as on iOS, and goes with `kind`, the first line as `name` and the next as `address` when it has a number or a comma (`Share.mapsPlace`). Other text that is a link (or one link with a title) goes as a link.

### Photos and text

A photo or other text is read on the device with ML Kit (`ShareReader.kt`):

- **Barcode scanning** (the bundled model expo-camera already ships) sends an ISBN as a book and reads a menu's QR codes (`Share.linkLines`, as on iOS).
- **Text recognition** (Latin, through Google Play services, model downloaded with the app via the manifest's vision `DEPENDENCIES`) reads the words, again in quarters, put back together from the lines' boxes and corners as on iOS (`Share.merged`, `Share.readingOrder`).
- **Entity extraction** (English model, about 5 MB, downloaded the first time) finds dates, times, addresses, phone numbers, websites and ISBNs and turns them into Kinwall's header lines: `Date:`, `Time:` and `Place:`; `Phone:`, `Address:` and `Website:`; `ISBN:`.
  - `Time:` is added only when it says AM or PM, since a bare "3:00" comes back as 3 AM.
  - An address keeps its later lines only when they're whole lines of the words, since ML Kit runs one on into the next line's first word (`Share.address`).
  - An event's `Place:` takes the venue named before it on its line, "Riverside Park, 400 River Rd" (`Share.venue`).
- **Gemini Nano**, where the phone has it (ML Kit GenAI Prompt API, checked with `checkStatus` and never downloaded by the app; 20 s limit), guesses the kind and tidies the words with the iOS prompts.

**Without Gemini Nano**, simple rules guess instead: a TOTAL line (not a subtotal) guesses a receipt; a day and no phone number an event; prices, or a phone number with an address, a menu; an ISBN a book; otherwise it asks **What is this?**. A menu's first line (when it's words, not a price) becomes its `Name:`, and the lines its name, phone and address came from are left out of the menu (`Share.withHeaders`). The card shows it before anything is saved.

**Several photos** go as on iOS: read one at a time ("Reading photo 2 of 3…"), joined with page lines, the first 4,000 characters read by Gemini Nano (a menu's header lines over the words as read, `Share.menuText`), and guessed a menu when nothing else can tell. The card says what's new when the binder already has the restaurant.

### Cards and events

A recipe, restaurant or book shows the same card as on iOS (`previewCard`: the photo or cover, loaded and shrunk on the phone, the name, the lines and the already-there line), with **Add to Kinwall** (filled, 48dp), **Not a menu?** after a guess, and **Cancel**, in the sheet's light and dark colors.

An event goes as on iOS (the model's lines, `---`, the words as read) and fills the sheet's own fields: Title, the date, All day, Starts, Ends (the family's usual event length after the start when none was read), Place, Notes and a **Calendar** spinner starting on the family's default calendar, with the platform date and time pickers. The buttons are **Add to calendar**, **Save to Outings** (`Share.Request.outing`) and **Open in Kinwall**.

A book to pick, or **Open in Kinwall**, opens in the app at `family.kinwall.app:/open?to=shared&link=…`. Anything saved shows the line with **Open** and closes after about 3 s unless the sheet is touched.

### Schedules and receipts

As on iOS, with the same prompts and fields ([share-ai-contract.md](share-ai-contract.md)). Gemini Nano can answer **schedule** (a list of `Event:` lines) or **receipt** (`Store:`, `Date:`, `Total:`, `For:`), and **What is this?** offers both.

- **A schedule** (`Share.schedule`) shows each event as a row with a check box, each one checked against Kinwall (`POST /api/share`, kind `event`), and the Calendar spinner. **Add N to calendar** saves the checked rows one at a time and says "Added 5 events", or "Added 4 of 5 events" with what went wrong on the rest, which stay checked to try again. Fewer than two events goes as one event.
- **A receipt** (`Share.receipt`) shows the store, total, day and what it was for, and **Add to Upkeep** opens the app at Upkeep with a Done filled in (`family.kinwall.app:/open?to=upkeep&receipt=1&cost=…`, see `routeFor` in `src/links.ts`). Nothing is sent to Kinwall from the sheet.
- **Without Gemini Nano** a receipt, guessed from its TOTAL line or picked by hand, still reads its total (the TOTAL line, never a subtotal), its day (entity extraction, `ShareReader.day`) and its store (the first line with letters) (`Share.receiptFallback`); a schedule goes as a single event. Checked on the emulator (no Gemini Nano): a shared receipt shows its card, and **Add to Upkeep** opens the job picker, then Done with the day, cost and store filled in (with kinwall's receipt link).

### Signing in and requirements

It signs in with the app's OAuth tokens from `Keychain.kt` (refreshed and saved back like iOS, one at a time) or a paired device's `family.kinwall.share` key.

Entity extraction and Gemini Nano need Android 8 (their minSdk is overridden in the app manifest and the code checks first). Entity extraction's native library adds about 3.7 MB per ABI: the universal APK grows about 16 MB, a Play download about 4 to 5 MB.

## Sharing a contact

A contact can be shared to Kinwall the same way, from the phone's Contacts app or any app that shares a vCard (see Kinwall's [Contacts docs](https://github.com/JohnDuprey/kinwall/blob/main/docs/using/contacts.md#share-a-contact-from-your-phone)). Photos are dropped first: Kinwall ignores them and they're most of a card's size.

### iPhone and iPad

The share extension's activation rule (an `NSExtensionActivationRule` predicate in `targets/share/Info.plist`) also accepts `public.vcard`. A vCard shared as plain text counts as a contact too.

1. While it works out what was shared, the sheet says "Opening in Kinwall…", then "Reading contact…".
2. `targets/share/ContactImport.swift` sends the vCard to `POST api/contacts/import/preview` and lays each contact out like its contact sheet: initials, name, nickname, title and company, marked **New contact** or **Already in Kinwall?**, then its phones, emails, addresses, websites, dates, tags and notes with their labels.
3. Each contact gets a choice like the web app's review: **Add this contact** or **Skip it**; for a duplicate, **Skip it**, **Update the saved contact** or **Add as a separate contact**.
4. **Save** (or **Update**) saves them with `POST api/contacts/import` (`strategy: create`, then `merge` with the matched contact).

It stays in the sheet, signed in the same way as the recipe import, because an extension can't hand data to its app without an App Group, which a free Personal Team doesn't have.

### Android

`ACTION_SEND` and `ACTION_SEND_MULTIPLE` intent filters accept `text/x-vcard`, `text/vcard` and `text/directory`. Shared plain text that holds a vCard reaches `ShareActivity`, which hands it on to `MainActivity`.

1. `MainActivity` hands the shared vCards to `SharedContacts.kt`, which reads them off the main thread (`EXTRA_STREAM` `content:` URIs only, or `EXTRA_TEXT`; 2 MB at most, a bigger share is dropped) into `shared-contacts.vcf` in the app's cache.
2. It rewrites the intent to `family.kinwall.app:/open?to=contacts/import&n=<time>`. `routeFor` passes `contacts/import` on.
3. `src/WebShell.tsx` takes the vCard once from the native module (`takeSharedContacts`) and fires the page's `kinwall:import-contacts` event (`importContactsScript` in `src/links.ts`), which opens Contacts on the web app's import review.

On a device without parent access, the page says to ask a parent.
