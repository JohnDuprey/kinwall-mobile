# Kinwall links

The app opens three kinds of links.

- **`family.kinwall.app:`** is the app's own: widgets, Live Activities, Siri and the Controls,
  Spotlight, the Watch, the share sheet, and sign-in (`family.kinwall.app:/oauth`,
  `family.kinwall.app:/provider-return`). These can act: tick a chore, check what was shared, fill in a receipt.
- **`kinwall:`** is for links from anywhere else, such as a web page, a message or a QR code. Any
  app can claim a short scheme and any web page can fire one, so these links only open a page. They
  never tick or save anything, and sign-in never uses them. A Village invite can fill in a review.
- **`https://<family>.kinwall.family/…`**, a family's own web addresses, tapped in Messages, Mail
  or anywhere else: recipe links (`/r/<name>`), stay links (`/stay-link`), `/open` and `/#/` pages. They open the app instead
  of the browser (see below).

## Family web addresses

The iPhone app claims `kinwall.family` and `*.kinwall.family` (Associated Domains, with the paths
the site's `apple-app-site-association` lists: `/open`, `/#/…` and, once it lists it, `/r/*`). The
Android app claims `/r/`, `/open` and `/stay-link` on the same hosts, verified (`autoVerify`, in `app.json`),
which needs the site's `assetlinks.json` to carry `handle_all_urls` and the app's signing key.

| Link | Signed in to that family | Signed in to another family | Signed out, or the demo |
|---|---|---|---|
| `/r/<name>` | The recipe (`#/r/<name>`) | Public: the recipe in the import sheet, with **Add recipe**. Family-only, stopped or unknown: the browser | The browser |
| `/stay-link#/stay-link?code=…` | The place in Trips | The place in Trips when this family can see it | Keeps the link until sign-in. In the demo, only links from the demo open in the app. |
| `/open?to=…` | That page, as a widget link would | The browser | The browser |
| `/#/<page>` | That page | The browser | The browser |

- **Whether another family's recipe is public** is looked up by fetching its page once, without the
  `?p=` preview code: a public page carries its recipe for other Kinwalls (`id="kinwall-recipe"`),
  and every family-only, stopped or unknown link answers 404. No answer within a few seconds, or
  offline, counts as not public. The import sheet (`#/recipes/import?url=<the page, no ?p=>`)
  reads it on this family's server, shows it whole and says whose Kinwall it came from; nothing is
  saved until **Add recipe**. A kid's or wall device gets "Ask a grown-up" with **See the recipe**.
- **The browser** gets the address whole, `?p=` included, so a family-only link still shows its
  name and photo. On iPhone it's Safari inside the app; on Android it's the phone's browser by name,
  since a plain link would come straight back to the app once Android has verified its links.
- **Recipe names in any script** arrive percent-encoded (`/r/%E0%A4%95…`). Codes the server could
  hold (letters, marks, digits, `_` and `-`) open; anything else goes to the browser.
- **Only plain https `<family>.kinwall.family` addresses** count as another family's recipe: one
  label, no port, no punycode look-alike. Another self-hosted server's `/r/` is just a web page.
- Links only navigate: `done=`, `receipt=`, `shared=` and the like from another family's `/open`
  are never read, and `/open` on your own family accepts what widget links accept, as before.

## kinwall:// links

| Link | What it opens |
|---|---|
| `kinwall://open?to=<page>` | A page: `home`, `calendar` (Home), `chores`, `lists`, `meals`, `contacts`, `upkeep`, `groceries` or `groceries/shop`. `list=`, `recipe=` and `contact=` pick one, as the widgets do (`to=lists&list=<id>`). |
| `kinwall://open?link=<URL-encoded address>` | A Kinwall page or Village invite by its web address. |

Actions like `done=`, `shared=`, `receipt=`, `checkin=` and `pair=` are ignored.

With `link=`:

- **On the server the app is signed in to**, the page opens in the app. A shared recipe,
  `https://<server>/r/<code or name>`, opens as the family's recipe (the web app's `#/r/<x>`; a family-only link's `?p=` preview code is left off). Other
  pages open when they're one of the pages above.
- **Another family's recipe** on kinwall.family opens as in the table above: the import sheet when
  it's public, else the browser.
- **Anywhere else**, the original address opens in the browser, whole (with its `?p=`): another Kinwall server, the app
  signed out or in the demo, or a page on this server the app doesn't open. The browser can't hand
  it back to the app (above), and the same address again within a few seconds is dropped. A
  foreign address never loads in the app or gets its sign-in.
- **Only plain `http` and `https` addresses** count, matched on the exact scheme, host and port.
  Addresses with a user name (`@`), a percent-encoded or non-ASCII host, a backslash or spaces do nothing.
- **An older server** that doesn't have the shared-recipe page yet: the recipe's public page opens in
  the browser instead of the app landing on Home.

## Village invites

On a phone, tap **Open in the Kinwall app** on the invite page. The app opens **Settings → Family →
Village** on the Kinwall where you're signed in, with the invite filled in. A parent reviews it and
taps **Join**. Your own family's invite opens the invite page with a message that it's yours.

If you're signed out, in the demo, changing servers, or your Kinwall can't open the Village handoff,
the original invite opens in the browser with its fragment intact. Tap **Continue in the browser**
or **Copy invite** on the invite page. If your Kinwall is older, paste the link into **Village** on
your own Kinwall. On an older invite page, copy the whole address, including the part after `#`.

The app accepts a single `link=` argument containing the URL-encoded HTTP or HTTPS invite. The
address ends in `/#/village?code=<code>` with an optional base64url `&name=<name>`. The app keeps
its current server and sign-in, hands the invite over in memory, and leaves invite details out of
its restart route and error details. A cross-family invite is passed to Settings on your own
Kinwall. The browser handles visits to the other family's server.

## Stay links

A place shared from Trips has an address ending in `/stay-link#/stay-link?code=<uuid>`.
A shared trip link can also have `&group=<uuid>`. The app accepts either the HTTPS address
or `kinwall://open?link=<encoded address>` from the browser's **Open in the Kinwall app** button.
For direct HTTPS delivery on iPhone, the family's `apple-app-site-association` must list
`/stay-link`.

The app keeps the link in memory through sign-in and waits for the configured Kinwall's
`stay-link` token in `<html data-routes>`. It passes the original address to `/#/open-stay?link=…`.
The web app checks who can see the place and navigates to Trips. An older server opens the
original address in the browser, including the whole fragment. The app keeps its configured server
throughout.

## Health links

Notifications and links on your signed-in Kinwall can open `/#/health` or a specific visit with
`/#/health?visit=<id>`. The app uses the compatible `/#/trackers/health` route in the WebView,
keeping the visit. Current Kinwall redirects it to Health after checking access, and older Kinwall
opens Health under Trackers. Health links from another family's address open in the browser.

## For developers

- `src/links.ts` `schemeLink` parses `kinwall:` links (tests: `test/schemeLink.test.ts`) and
  `webLink` family web addresses (`test/webLink.test.ts`), both with the widgets' `routeFor` for
  the pages. `src/App.tsx` sends a route to the web view, looks up another family's recipe
  (`publicRecipePage`) and opens the import sheet (`sharedRecipeRoute`), or opens the browser
  (`openBrowser`: `KinwallNative.openInBrowser` on Android, `expo-web-browser` on iPhone). A link
  tapped in the in-app browser closes it on iOS. `src/WebShell.tsx` opens links the app claims
  (`appClaims`) the same way on Android, since a Custom Tab would hand them back.
- Both schemes are in `app.json` (`"scheme": ["family.kinwall.app", "kinwall"]`): iOS
  `CFBundleURLTypes`, and Android's `MainActivity` intent filter. `family.kinwall.app` stays first,
  so it stays expo-linking's default; sign-in uses the fixed `REDIRECT_URI` in `src/oauth.ts`.
- The web app says it has the recipe route with `<html data-routes="… r …">`, set at startup.
  WebShell (`recipeRouteScript`) checks it once the page has loaded, for `r/<x>` and the import
  sheet alike; without it the page posts `routeMissing` and the app opens the recipe's page
  (`missingRouteUrl`) in the browser.
- The web app advertises the `village-invite` token in `<html data-routes>`. The WebView waits
  up to five seconds for that attribute after load, for recipes and Village invites. A published
  list without the token falls back immediately. The script checks the origin before acting
  and cancels on page departure or when the native handoff ends. Settings takes the
  invite from `#/settings?tab=family&section=village&invite=…` and replaces the hash with the
  ordinary Village route. The WebView bridge reports only the handoff ID and whether it applied.
- Try one: `xcrun simctl openurl booted 'kinwall://open?to=chores'`, or
  `adb shell am start -a android.intent.action.VIEW -d 'kinwall://open?to=chores'`. For Android's
  verified links before the site lists the app's key, approve them on an emulator:
  `adb shell pm set-app-links --package family.kinwall.app STATE_APPROVED all`, then
  `adb shell am start -a android.intent.action.VIEW -d 'https://<family>.kinwall.family/r/<name>'`.
  The simulator can't verify universal links; use `kinwall://open?link=` there.
