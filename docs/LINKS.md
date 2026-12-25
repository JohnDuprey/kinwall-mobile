# Kinwall links

The app opens two kinds of links.

- **`family.kinwall.app:`** is the app's own: widgets, Live Activities, Siri and the Controls,
  Spotlight, the Watch, the share sheet, and sign-in (`family.kinwall.app:/oauth`,
  `family.kinwall.app:/provider-return`). These can act: tick a chore, check what was shared, fill in a receipt.
- **`kinwall:`** is for links from anywhere else, such as a web page, a message or a QR code. Any
  app can claim a short scheme and any web page can fire one, so these links only open a page. They
  never tick, save or fill in anything, and sign-in never uses them.

## kinwall:// links

| Link | What it opens |
|---|---|
| `kinwall://open?to=<page>` | A page: `home`, `calendar` (Home), `chores`, `lists`, `meals`, `contacts`, `upkeep`, `groceries` or `groceries/shop`. `list=`, `recipe=` and `contact=` pick one, as the widgets do (`to=lists&list=<id>`). |
| `kinwall://open?link=<https address>` | A Kinwall page by its web address, URL-encoded. |

Other pages, and anything that acts or fills in a change (`done=`, `shared=`, `receipt=`,
`checkin=`, `pair=`…), are ignored: the link does nothing, or opens the page alone.

With `link=`:

- **On the server the app is signed in to**, the page opens in the app. A shared recipe,
  `https://<server>/r/<code or name>`, opens as the family's recipe (the web app's `#/r/<x>`; a family-only link's `?p=` preview code is left off). Other
  pages open when they're one of the pages above.
- **Anywhere else**, the original address opens in the browser, whole (with its `?p=`): another Kinwall server, the app
  signed out or in the demo, or a page on this server the app doesn't open. The app claims no
  https links, so the browser never sends it back to the app by itself, and the same address again within a
  few seconds is dropped. A foreign address never loads in the app or gets its sign-in.
- **Only plain `http` and `https` addresses** count, matched on the exact scheme, host and port.
  Addresses with a user name (`@`), a percent-encoded or non-ASCII host, a backslash or spaces do nothing.
- **An older server** that doesn't have the shared-recipe page yet: the recipe's public page opens in
  the browser instead of the app landing on Home.

## For developers

- `src/links.ts` `schemeLink` parses `kinwall:` links (tests: `test/schemeLink.test.ts`), with the
  widgets' `routeFor` for the pages. `src/App.tsx` sends a route to the web view, or the address to
  the system browser (`Linking.openURL`). A link tapped in the in-app browser closes it on iOS.
- Both schemes are in `app.json` (`"scheme": ["family.kinwall.app", "kinwall"]`): iOS
  `CFBundleURLTypes`, and Android's `MainActivity` intent filter. `family.kinwall.app` stays first,
  so it stays expo-linking's default; sign-in uses the fixed `REDIRECT_URI` in `src/oauth.ts`.
- The web app says it has the recipe route with `<html data-routes="… r …">`, set at startup.
  WebShell (`recipeRouteScript`) checks it once the page has loaded; without it the page posts
  `routeMissing` and the app opens `https://<server>/r/<x>` in the browser.
- Try one: `xcrun simctl openurl booted 'kinwall://open?to=chores'`, or
  `adb shell am start -a android.intent.action.VIEW -d 'kinwall://open?to=chores'`.
