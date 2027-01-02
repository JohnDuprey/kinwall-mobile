import { routeWaitScript } from './routeWait.ts'
import { stayLinkAddress } from './stayLink.ts'
import { villageInviteAddress } from './villageInvite.ts'

// The app's own links (family.kinwall.app:/open?…) from widgets, Live Activities, reminders and
// shares, as the web app's route. No React Native imports, so test/links.test.ts runs it under node.

/** family.kinwall.app:/open?to=chores&done=abc → "chores?done=abc"; ?to=home (or an older widget's ?to=calendar) → Home; a trip's Live Activity, ?to=lists/<id>/shop → shopping mode
 * (Siri adds &store=); Siri and the Controls, ?to=lists&list=<id> and ?to=night; Spotlight,
 * ?to=meals&recipe=<id> and ?to=contacts&contact=<id>; a shared contact, ?to=contacts/import; what
 * the share sheet or Add to Kinwall added, ?to=shared&link=<Kinwall's link> (its #/ route, in
 * Calendar, Meals or the library: an event or a book to check, or what was added); a receipt the share
 * sheet read, ?to=upkeep&receipt=1&cost=…; anything else → null. */
export function routeFor(link: string, server?: string | null): string | null {
  if (server && /^https:\/\//.test(link)) {
    try {
      const u = new URL(link), own = new URL(server)
      if (u.origin !== own.origin || u.username || u.password || !u.hostname.endsWith('.kinwall.family')) return null
      if (u.pathname === '/open') return routeFor(`family.kinwall.app:/open?${u.searchParams}`, server)
      return u.pathname === '/' ? notificationRoute(link, server) : null
    } catch { return null }
  }
  const m = /^family\.kinwall\.app:\/*open\?(.*)$/.exec(link)
  if (!m) return null
  const q = new URLSearchParams(m[1])
  const to = q.get('to')?.replace(/^\//, '')
  // POST /api/share's link (targets/share, native/ios SiriIntents.swift AddToKinwallIntent, Android's
  // modules/kinwall-native ShareActivity.kt): only its
  // route, so it opens on this app's own server. WebShell sets it as location.hash, quoted.
  if (to === 'shared') {
    const route = /^https?:\/\/[^#\s]+#\/((?:calendar|meals|trackers\/library)(?:\?[^\s]*)?|trips)$/i.exec(q.get('link') ?? '')?.[1]
    return route && route.length <= 2000 ? route : null
  }
  // A contact shared on Android (plugins/withKinwallNative.js): WebShell takes its vCard from the native module.
  if (to === 'contacts/import') return to
  // Ids land in page script, so only plain id characters pass.
  const id = (v: string | null) => (v && /^[A-Za-z0-9_-]+$/.test(v) ? v : null)
  // Shopping mode; Siri's "Start shopping at <store>" adds the store (the web app picks it up once
  // it reads ?store=; until then it asks, as it always has).
  if (to && /^lists\/[A-Za-z0-9_-]+\/shop$/.test(to)) {
    const store = q.get('store')?.trim()
    return store && store.length <= 100 ? `${to}?store=${encodeURIComponent(store)}` : to
  }
  // The check-in widget's "Goal for today?": their check-in on Home (the web app opens it once it reads #/home?checkin=).
  if (to === 'checkin') { const m = id(q.get('member')); return m ? `home?checkin=${m}` : 'home' }
  if (to === 'pair') return server ? pairingRoute(q) : null
  if (to === 'routine') return 'routine'
  if (to === 'night') return 'night' // the night screen (WebShell sends the 🌙 button's event)
  // Android's shortcuts and Quick Settings tiles, which can't know the list's id: App.tsx looks up
  // Groceries (groceriesRoute) before the page opens it.
  if (to === 'groceries' || to === 'groceries/shop') return to
  if (to === 'lists') { const l = id(q.get('list')); return l ? `lists?list=${l}` : 'lists' }
  // Spotlight: a recipe or a contact (src/spotlight.ts).
  if (to === 'meals') { const r = id(q.get('recipe')); return r ? `meals?recipe=${r}` : 'meals' }
  if (to === 'contacts') { const c = id(q.get('contact')); return c ? `contacts?contact=${c}` : 'contacts' }
  // Home (Board/Newscast). Widgets and Live Activities from before Home and Calendar split still say
  // to=calendar and mean Home; events and drafts open in Calendar through to=shared or a reminder's route.
  if(to === 'event') {const event=id(q.get('event')),at=q.get('at');return event ? `calendar?${new URLSearchParams({event,...(at&&Number.isFinite(Date.parse(at))?{at}:{})})}` : null}
  // A receipt the share sheet read (docs/share-ai-contract.md): Upkeep, with its cost, day, store and
  // what it was for; the page checks them again and asks which job.
  if (to === 'upkeep') {
    if (q.get('receipt') !== '1') return 'upkeep'
    const keep = new URLSearchParams({ receipt: '1' })
    const add = (k: string, ok: (v: string) => boolean) => { const v = q.get(k)?.trim(); if (v && ok(v)) keep.set(k, v) }
    add('cost', (v) => /^\d{1,9}$/.test(v))
    add('date', (v) => /^\d{4}-\d{2}-\d{2}$/.test(v))
    add('store', (v) => v.length <= 100)
    add('for', (v) => v.length <= 100)
    return `upkeep?${keep}`
  }
  if (to === 'home' || to === 'calendar') return 'home'
  if (to !== 'chores') return null
  const done = id(q.get('done'))
  return done ? `chores?done=${done}` : to
}

const HEALTH_ROUTE = /^health(?:\?visit=[^&#]+)?$/

/** The old hash also opens Health on current Kinwall, which redirects it after checking access. */
export function compatibleHealthRoute(route: string): string {
  return HEALTH_ROUTE.test(route) ? 'trackers/' + route : route
}

function healthAddressRoute(url: URL): string | null {
  const route = url.hash.slice(2)
  if (url.pathname !== '/' || !url.hash.startsWith('#/')) return null
  return HEALTH_ROUTE.test(route) || (route.startsWith('trackers/') && HEALTH_ROUTE.test(route.slice('trackers/'.length))) ? route : null
}

/** Server notification links can only open an app page on the current family's origin. */
export function notificationRoute(link: string, server: string, source?: string): string | null {
  if (link.length > 4000 || /[\\\u0000-\u001f]/.test(link) || link.startsWith('//')) return null
  try {
    const u = new URL(link, server), own = new URL(server)
    if (source && new URL(source).origin !== own.origin) return null
    if (u.origin !== own.origin || u.username || u.password) return null
    const route = u.hash.startsWith('#/') ? u.hash.slice(2) : u.pathname.slice(1) + u.search
    if (!route) return 'home'
    if (HEALTH_ROUTE.test(route)) return route
    if (route.startsWith('pair?')) return pairingRoute(new URLSearchParams(route.slice(5)))
    return /^(?:home|calendar|chores|lists|meals|medications|contacts|trackers|settings|outings|upkeep|rewards|polls|journal|insights|newscast)(?:[/?]|$)/.test(route) ? route : null
  } catch { return null }
}

/** 'groceries' (add to it) or 'groceries/shop' (shopping mode) with the family's Groceries list
 * (src/widgetData.ts pickGroceries); Lists when there's none, or it can't be fetched. */
export function groceriesRoute(route: string, groceriesId: string | null | undefined): string {
  if (!groceriesId || !/^[A-Za-z0-9_-]+$/.test(groceriesId)) return 'lists'
  return route === 'groceries/shop' ? `lists/${groceriesId}/shop` : `lists?list=${groceriesId}`
}

/** Page script for a shared contact: opens Contacts and hands the vCard to the page's import review
 * (web/src/native.ts receiveSharedContacts), without photos (Kinwall ignores them, and they're most
 * of a card's size). Just opens Contacts when there's no vCard, or it's over the page's 2 MB. */
export function importContactsScript(vcard: string | null | undefined): string {
  const open = `location.hash = '#/contacts'; true;`
  // A photo, logo, sound or key property and its folded lines (those starting with a space or tab).
  const card = vcard?.replace(/^(PHOTO|LOGO|SOUND|KEY)[;:].*(\r?\n[ \t].*)*\r?\n/gim, '')
  if (!card || card.length > 2_000_000 || !/BEGIN:VCARD/i.test(card)) return open
  return `location.hash = '#/contacts'; window.dispatchEvent(new CustomEvent('kinwall:import-contacts', { detail: ${JSON.stringify(card)} })); true;`
}

/** The contact sheet's Video call on Android (web/src/Contacts.tsx meetHref in the kinwall repo):
 * `intent:tel:<number>#Intent;action=com.google.android.apps.tachyon.action.CALL;package=com.google.android.apps.tachyon;end`
 * → the number, for KinwallNative.videoCall. Any other intent: link (the page can't start other
 * apps' intents) → null. */
export function meetCall(url: string): string | null {
  const m = /^intent:tel:(\+?[0-9]{7,15})#Intent;action=com\.google\.android\.apps\.tachyon\.action\.CALL;package=com\.google\.android\.apps\.tachyon;end$/.exec(url)
  return m?.[1] ?? null
}

/** Opens approval only. The web screen still requires parent access and an explicit confirmation. */
function pairingRoute(query: URLSearchParams): string | null {
  const codes = query.getAll('code')
  const code = codes[0]
  return codes.length === 1 && code !== undefined && /^\d{6}$/.test(code) ? `pair?code=${code}` : null
}

/** Android: passkeys in the web view (WebView's WebAuthn "for the app", Credential Manager) work
 * only on sites whose /.well-known/assetlinks.json names this app, which kinwall.family and its
 * family addresses do. Anywhere else (a self-hosted server) they stay off, so the page keeps using
 * the system browser's sign-in instead of a passkey prompt that would fail. */
export function webPasskeys(server: string): boolean {
  try {
    const u = new URL(server)
    return u.protocol === 'https:' && (u.hostname === 'kinwall.family' || u.hostname.endsWith('.kinwall.family'))
  } catch { return false }
}

/** What a kinwall:// link does (App.tsx): a route in this app's web view, or an https page for the
 * browser. Any app or web page can claim or fire a short scheme, so these only ever navigate: no
 * done=, shared=, receipt= or sign-in (src/oauth.ts and src/providerReturn.ts keep family.kinwall.app).
 * Village invites prefill a review and stay links open a place. */
export type SchemeLink = { route: string } | { browser: string } | { villageInvite: string } | { stayLink: string }

// The pages a kinwall://open?to= link may open, and the selections it may carry (both only navigate).
const SCHEME_PAGES = new Set(['home', 'calendar', 'chores', 'lists', 'meals', 'contacts', 'upkeep', 'groceries', 'groceries/shop'])
const SCHEME_PICKS = ['list', 'recipe', 'contact']

/** kinwall://open?to=<page> (home, chores, lists, meals…; with list=, recipe= or contact= to pick
 * one) → that page. kinwall://open?link=<https address of a Kinwall page> → the page in the app
 * when it's on `server`, the server this app is signed in to (null: signed out, or the demo); else
 * the original address for the browser. A shared recipe, https://<server>/r/<x>, opens as #/r/<x>
 * (WebShell checks the page has that route: recipeRouteScript); another family's is `shared`, as
 * with webLink. Anything else → null. */
export function schemeLink(link: string, server: string | null | undefined): LinkAction | null {
  const m = /^kinwall:(?:\/\/)?open\/?\?(.*)$/i.exec(link)
  if (!m || link.length > 4000) return null
  const query = m[1]!
  const q = new URLSearchParams(query)
  if (q.has('link')) {
    const values = q.getAll('link')
    if (q.has('to') || values.length !== 1) return null
    const raw = values[0]!
    const exact = /^kinwall:\/\/open\?link=[^&#]+$/i.test(link) && !/[\\\s\p{Cc}]/u.test(link)
    const invite = exact ? villageInviteAddress(raw) : null
    const stay = exact ? stayLinkAddress(raw) : null
    return invite ? { villageInvite: invite } : stay ? { stayLink: stay } : schemeAddress(raw, server)
  }
  const route = schemePage(q.get('to'), q)
  return route ? { route } : null
}

/** Native URL events may arrive before the saved session is ready. The launch URL can also be
 * reported as an event, so deduplicate handoffs during the initial lookup. */
export function createLinkInbox(getInitialURL: () => Promise<string | null>) {
  let listener: ((url: string) => void) | null = null
  let launch: 'unread' | 'reading' | 'read' = 'unread'
  const early: string[] = []
  const drain = () => {
    if (listener) early.splice(0).forEach(listener)
  }
  return {
    receive(url: string) {
      if (!listener || launch === 'reading') early.push(url)
      else listener(url)
    },
    listen(open: (url: string) => void, openInitial: (url: string) => void) {
      listener = open
      if (launch === 'unread') {
        launch = 'reading'
        const finishLaunch = (url: string | null) => {
          launch = 'read'
          const action = url ? schemeLink(url, null) ?? webLink(url, null) : null
          const duplicate = url && early.includes(url) && action && ('villageInvite' in action || 'stayLink' in action)
          drain()
          if (url && !duplicate) openInitial(url)
        }
        getInitialURL().then(finishLaunch, () => finishLaunch(null)).catch(() => {})
      } else if (launch === 'read') drain()
      return () => { listener = null }
    },
  }
}

function schemePage(to: string | null, q: URLSearchParams): string | null {
  if (!to || !SCHEME_PAGES.has(to)) return null
  const safe = new URLSearchParams({ to })
  for (const k of SCHEME_PICKS) { const v = q.get(k); if (v) safe.set(k, v) }
  return routeFor(`family.kinwall.app:/open?${safe}`)
}

function schemeAddress(raw: string, server: string | null | undefined): LinkAction | null {
  const u = plainAddress(raw)
  if (!u) return null
  // Another page on this server: the same pages and picks as to=, else the browser.
  return addressAction(u, server, (u, own) => {
    const health = healthAddressRoute(u)
    if (health) return health
    const route = notificationRoute(u.href, own.href)
    const [page, query] = (route ?? '').split('?')
    return schemePage(page ?? null, new URLSearchParams(query))
  })
}

/** Only a plain http(s) address: no userinfo (@), percent-encoded or non-ASCII host, backslash,
 * spaces or control characters, which parsers read differently. */
function plainAddress(raw: string): URL | null {
  if (raw.length > 2000 || !/^https?:\/\/[A-Za-z0-9.-]+(?::\d{1,5})?(?:[/?#]|$)/.test(raw) || /[\\\s\u0000-\u001f\u007f]/.test(raw)) return null
  try { return new URL(raw) } catch { return null }
}

/** What a link to a web address does, for both ways in (schemeLink, webLink). `server`: the one
 * signed in to (null: signed out, or the demo). On it, a recipe link opens the family's recipe and
 * `ownPage` says which other pages open; anything else on it goes to the browser. Another family's
 * recipe link (https, <family>.kinwall.family) is `shared` for App.tsx to look up: shown with Save
 * when it's public, else `browser`. Everywhere else, and signed out: the browser, with the address
 * as it came (its ?p= preview code too). */
function addressAction(u: URL, server: string | null | undefined, ownPage: (u: URL, own: URL) => string | null): LinkAction {
  const browser = { browser: u.href }
  let own: URL
  try { if (!server) return browser; own = new URL(server) } catch { return browser }
  const code = recipePathCode(u.pathname)
  if (u.origin === own.origin) {
    if (code) return { route: `r/${code}` } // a family-only link's ?p= stays out of the route
    const route = ownPage(u, own)
    return route ? { route } : browser
  }
  return code && u.protocol === 'https:' && !u.port && FAMILY_HOST.test(u.hostname) ? { shared: `${u.origin}/r/${code}`, browser: u.href } : browser
}

/** A family's address on kinwall.family: one plain label (no punycode look-alikes). */
const FAMILY_HOST = /^(?!xn--)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.kinwall\.family$/

/** /r/<code>: the code as the server accepts it (kinwall routes/recipe-share.ts CODE: letters in
 * any script, marks, digits, _ and -), percent-encoded the one way encodeURIComponent writes it, so
 * a name in another script travels safely. Anything else → null. */
function recipePathCode(path: string): string | null {
  const m = /^\/r\/((?:[A-Za-z0-9_-]|%[0-9A-Fa-f]{2}){1,1200})\/?$/.exec(path)
  if (!m) return null
  try {
    const code = decodeURIComponent(m[1]!)
    return /^[\p{L}\p{M}\p{N}_-]{1,200}$/u.test(code) ? encodeURIComponent(code) : null
  } catch { return null }
}

/** What a link does in the app: a route in its web view; an address for the browser; or another
 * family's recipe to look up (`shared`, its address without ?p=), with `browser` when it isn't public. */
export type LinkAction = SchemeLink | { shared: string; browser: string }

/** An https link the system handed the app (a universal link on iPhone, a verified app link on
 * Android: <family>.kinwall.family/r/…, /open and /#/). `server`: the one signed in to (null:
 * signed out, or the demo). On it: a recipe as #/r/<x>, /open and /#/ as routeFor reads them
 * (what they accept today), anything else in the browser. Another family's recipe: `shared`.
 * Another family's other pages, or signed out: the browser, never nothing. Not an https link → null. */
export function webLink(link: string, server: string | null | undefined): LinkAction | null {
  if (!/^https:/i.test(link)) return null
  const stay = stayLinkAddress(link)
  if (stay) return { stayLink: stay }
  const u = plainAddress(link)
  if (!u) return null
  return addressAction(u, server, (u, own) => healthAddressRoute(u)
    ?? (own.hostname.endsWith('.kinwall.family') ? routeFor(u.href, own.href) : null))
}

/** Whether Android hands this address to the app (app.json's verified links: kinwall.family and
 * family addresses, /r/… and /open), so a Custom Tab or plain link to it would come straight back:
 * open it in the browser by name instead (App.tsx openBrowser). */
export function appClaims(url: string): boolean {
  const u = plainAddress(url)
  return !!u && u.protocol === 'https:' && !u.port && (u.hostname === 'kinwall.family' || u.hostname.endsWith('.kinwall.family'))
    && (u.pathname.startsWith('/r/') || u.pathname === '/open' || u.pathname === '/stay-link')
}

/** Whether another family's recipe page (fetched without ?p=) is one anyone may see and save: a
 * public link's page carries its recipe for other Kinwalls (kinwall routes/recipe-share.ts
 * id="kinwall-recipe"); family-only, stopped and unknown links all answer 404 with no recipe. */
export function publicRecipePage(status: number, html: string): boolean {
  return status === 200 && /<script[^>]*\bid="kinwall-recipe"/.test(html)
}

/** The web app's import sheet for another family's public recipe: read, shown, and saved only
 * when the person taps (a kid's or wall device gets "ask a grown-up"). */
export function sharedRecipeRoute(shared: string): string {
  return `recipes/import?url=${encodeURIComponent(shared)}`
}

/** A shared recipe page's address, when it's one sharedRecipeRoute may carry. */
function sharedAddress(raw: string | null): string | null {
  const u = raw ? plainAddress(raw) : null
  if (!u || u.search || u.hash || u.protocol !== 'https:' || u.port || !FAMILY_HOST.test(u.hostname)) return null
  const code = recipePathCode(u.pathname)
  return code && u.href === `${u.origin}/r/${code}` ? u.href : null
}

/** WebShell's script for a route that needs a newer web app (r/<x>, recipes/import?url= from
 * sharedRecipeRoute): opens it when the web app has the shared-recipe route (it lists "r" in
 * <html data-routes>, and has the import sheet), else asks the app to open the recipe's page in the
 * browser instead (an older server would show Home). */
export function recipeRouteScript(route: string, server: string, id: number): string | null {
  if (!missingRouteUrl(route, server)) return null
  return routeWaitScript('recipe', new URL(server).origin, 'r', `
    if (supported) location.hash = ${JSON.stringify('#/' + route)};
    else window.webkit.messageHandlers.kinwall.postMessage({ type: 'routeMissing', id: ${JSON.stringify(id)}, route: ${JSON.stringify(route)} });
  `)
}

/** The page to open in the browser when the web app lacks a recipeRouteScript route: this server's
 * recipe page, or the other family's. Anything else → null. */
export function missingRouteUrl(route: string, server: string): string | null {
  const own = /^r\/(.+)$/.exec(route)?.[1]
  if (own !== undefined) {
    if (recipePathCode(`/r/${own}`) !== own) return null
    try { return new URL(`r/${own}`, server.endsWith('/') ? server : `${server}/`).href } catch { return null }
  }
  const m = /^recipes\/import\?url=([^&]*)$/.exec(route)
  if (!m) return null
  try { const url = decodeURIComponent(m[1]!); return sharedAddress(url) && sharedRecipeRoute(url) === route ? url : null } catch { return null }
}
