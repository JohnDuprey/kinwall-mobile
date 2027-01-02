// node --test test/ (npm test). https links the system hands the app (src/links.ts webLink): universal
// links on iPhone, verified app links on Android. Any message can carry one, so they only navigate.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { appClaims, publicRecipePage, routeFor, sharedRecipeRoute, webLink } from '../src/links.ts'

const server = 'https://our-family.kinwall.family'
const other = 'https://another.kinwall.family'

test('own family: a recipe opens as #/r/<x>, /open and /#/ as they do today', () => {
  assert.deepEqual(webLink(`${server}/r/grandmas-lasagna`, server), { route: 'r/grandmas-lasagna' })
  assert.deepEqual(webLink(`${server}/r/Ab3_x-9/`, server), { route: 'r/Ab3_x-9' })
  assert.deepEqual(webLink(`${server}/r/abc?p=Xy12-z`, server), { route: 'r/abc' }, 'the preview code stays out of the app')
  assert.deepEqual(webLink(`${server}/#/lists?list=l1`, server), { route: 'lists?list=l1' })
  assert.deepEqual(webLink(`${server}/open?to=chores&done=c1`, server), { route: 'chores?done=c1' })
  assert.deepEqual(webLink(`${server}/open?to=pair&code=123456`, server), { route: 'pair?code=123456' })
  // What routeFor accepted from these links before, unchanged.
  for (const u of [`${server}/#/lists?list=l1`, `${server}/open?to=chores&done=c1`, `${server}/#/pair?code=123456`])
    assert.equal((webLink(u, server) as { route: string }).route, routeFor(u, server), u)
})

test('own family: a page the app does not open goes to the browser, not nowhere', () => {
  for (const u of [`${server}/#/api/keys`, `${server}/open?to=settings`, `${server}/#/pair?code=12`, `${server}/r/a.b`, `${server}/oauth/callback?code=x`])
    assert.deepEqual(webLink(u, server), { browser: u }, u)
})

test('recipe names in other scripts arrive percent-encoded and open safely', () => {
  // कढ़ी (Hindi), as Messages sends it and as typed.
  const enc = '%E0%A4%95%E0%A4%A2%E0%A4%BC%E0%A5%80'
  assert.deepEqual(webLink(`${server}/r/${enc}`, server), { route: `r/${enc}` })
  assert.deepEqual(webLink(`${server}/r/कढ़ी`, server), { route: `r/${enc}` })
  assert.deepEqual(webLink(`${server}/r/cr%c3%a8me-br%c3%bbl%c3%a9e`, server), { route: 'r/cr%C3%A8me-br%C3%BBl%C3%A9e' }, 'one spelling')
  assert.deepEqual(webLink(`${server}/r/%41bc`, server), { route: 'r/Abc' })
  assert.deepEqual(webLink(`${other}/r/${enc}`, server), { shared: `${other}/r/${enc}`, browser: `${other}/r/${enc}` })
  // Anything the server wouldn't take as a code: the browser, never page script.
  for (const bad of ['%E0%A4', '%2F..%2Fsettings', 'a%22b', 'a%3Cb', '%00', 'a%20b', '%F0%9F%8D%95'])
    assert.deepEqual(webLink(`${server}/r/${bad}`, server), { browser: `${server}/r/${bad}` }, bad)
})

test('another family: a recipe is looked up without ?p=, anything else opens in the browser', () => {
  assert.deepEqual(webLink(`${other}/r/abc`, server), { shared: `${other}/r/abc`, browser: `${other}/r/abc` })
  assert.deepEqual(webLink(`${other}/r/abc?p=Xy12-z`, server), { shared: `${other}/r/abc`, browser: `${other}/r/abc?p=Xy12-z` })
  // These did nothing before (routeFor's null): now the browser.
  assert.equal(routeFor(`${other}/#/lists`, server), null)
  for (const u of [`${other}/#/lists`, `${other}/open?to=chores&done=c1`, `${other}/open?to=upkeep&receipt=1&cost=5`, `${other}/`, `${other}/#/pair?code=123456`])
    assert.deepEqual(webLink(u, server), { browser: u }, u)
})

test('signed out or in the demo: everything opens in the browser', () => {
  for (const s of [null, undefined]) for (const u of [`${server}/r/abc?p=x`, `${server}/#/lists`, `${server}/open?to=chores&done=c1`, `${other}/r/abc`])
    assert.deepEqual(webLink(u, s), { browser: u }, u)
})

test('only plain https kinwall.family addresses count as another family\'s recipe', () => {
  for (const u of ['https://our-family.kinwall.family.evil.com/r/abc', 'https://our-family.kinwall.family:8443/r/abc', 'https://xn--our-famly-3ib.kinwall.family/r/abc', 'https://a.b.kinwall.family/r/abc', 'https://kinwall.family/r/abc'])
    assert.deepEqual(webLink(u, server), { browser: new URL(u).href }, u)
  for (const u of ['https://evil.com@another.kinwall.family/r/abc', 'https://another%2Ekinwall.family/r/abc', 'https://another.kinwall.family/r/abc x', 'http://another.kinwall.family/r/abc', 'family.kinwall.app:/open?to=home', 'kinwall://open?to=home'])
    assert.equal(webLink(u, server), null, u)
})

test('a self-hosted server: its own recipe links open, other servers stay web pages', () => {
  const home = 'https://kinwall.example.org'
  assert.deepEqual(webLink(`${home}/r/abc`, home), { route: 'r/abc' })
  assert.deepEqual(webLink(`${home}/#/lists`, home), { browser: `${home}/#/lists` }, 'routeFor only reads kinwall.family addresses')
  assert.deepEqual(webLink(`${other}/r/abc`, home), { shared: `${other}/r/abc`, browser: `${other}/r/abc` })
})

test('a public recipe page is one with its recipe data; family-only, stopped and unknown are not', () => {
  const page = '<html><head><script type="application/json" id="kinwall-recipe">{"kinwall":1}</script></head></html>'
  assert.equal(publicRecipePage(200, page), true)
  assert.equal(publicRecipePage(404, page), false)
  assert.equal(publicRecipePage(200, '<html><h1>Open this in Kinwall</h1></html>'), false)
  assert.equal(publicRecipePage(429, ''), false)
  assert.equal(publicRecipePage(200, '<p>id="kinwall-recipe"</p>'), false)
})

test('the import sheet route carries the address, encoded', () => {
  assert.equal(sharedRecipeRoute(`${other}/r/abc`), 'recipes/import?url=https%3A%2F%2Fanother.kinwall.family%2Fr%2Fabc')
})

test('Android claims kinwall.family\'s /r/, /open and /stay-link, verified; sign-in stays on its own scheme', async () => {
  const { readFile } = await import('node:fs/promises')
  const app = JSON.parse(await readFile(new URL('../app.json', import.meta.url), 'utf8'))
  assert.deepEqual(app.expo.android.intentFilters, [{
    action: 'VIEW', autoVerify: true, category: ['BROWSABLE', 'DEFAULT'],
    data: [
      { scheme: 'https', host: 'kinwall.family', pathPrefix: '/r/' }, { scheme: 'https', host: 'kinwall.family', path: '/open' },
      { scheme: 'https', host: 'kinwall.family', path: '/stay-link' },
      { scheme: 'https', host: '*.kinwall.family', pathPrefix: '/r/' }, { scheme: 'https', host: '*.kinwall.family', path: '/open' },
      { scheme: 'https', host: '*.kinwall.family', path: '/stay-link' },
    ],
  }])
  assert.deepEqual(app.expo.scheme, ['family.kinwall.app', 'kinwall'])
})

test('the links Android hands the app, which must open in the browser by name', () => {
  for (const u of [`${other}/r/abc`, `${other}/r/abc?p=x`, `${other}/open?to=chores`, 'https://kinwall.family/r/abc', 'https://kinwall.family/open', 'https://a.b.kinwall.family/r/abc'])
    assert.equal(appClaims(u), true, u)
  for (const u of [`${other}/`, `${other}/#/r/abc`, `${other}/opener`, `${other}/recipes/r/abc`, 'http://another.kinwall.family/r/abc', 'https://another.kinwall.family:8443/r/abc', 'https://www.seriouseats.com/r/abc', 'https://kinwall.family.evil.com/r/abc'])
    assert.equal(appClaims(u), false, u)
})
