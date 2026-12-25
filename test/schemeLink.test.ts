// node --test test/ (npm test). kinwall:// links (src/links.ts schemeLink): any web page can fire them.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { missingRouteUrl, recipeRouteScript, routeFor, schemeLink, sharedRecipeRoute } from '../src/links.ts'

const server = 'https://our-family.kinwall.family'
const link = (to: string) => `kinwall://open?link=${encodeURIComponent(to)}`

test('to= opens the widget pages and their picks, nothing else', () => {
  assert.deepEqual(schemeLink('kinwall://open?to=home', server), { route: 'home' })
  assert.deepEqual(schemeLink('kinwall://open?to=calendar', null), { route: 'home' })
  assert.deepEqual(schemeLink('kinwall://open?to=lists&list=l1', server), { route: 'lists?list=l1' })
  assert.deepEqual(schemeLink('kinwall://open?to=meals&recipe=r_1', server), { route: 'meals?recipe=r_1' })
  assert.deepEqual(schemeLink('kinwall://open?to=groceries/shop', server), { route: 'groceries/shop' })
  assert.deepEqual(schemeLink('kinwall:open?to=chores', server), { route: 'chores' })
  assert.deepEqual(schemeLink('Kinwall://open/?to=chores', server), { route: 'chores' })
  assert.deepEqual(schemeLink('kinwall://open?to=lists&list=%27%29%3Balert(1)', server), { route: 'lists' })
})

test('to= ignores what acts or fills in a change', () => {
  assert.deepEqual(schemeLink('kinwall://open?to=chores&done=abc', server), { route: 'chores' })
  assert.deepEqual(schemeLink('kinwall://open?to=upkeep&receipt=1&cost=999', server), { route: 'upkeep' })
  assert.deepEqual(schemeLink('kinwall://open?to=lists/l1/shop&store=x', server), null)
  for (const to of ['shared', 'pair', 'checkin', 'routine', 'night', 'contacts/import', 'event', 'settings', '', 'r/abc'])
    assert.equal(schemeLink(`kinwall://open?to=${encodeURIComponent(to)}&link=x&code=123456&member=m1&event=e1`, server), null, to)
  // The family.kinwall.app form keeps its acting links (widgets), the short scheme doesn't reach it.
  assert.equal(routeFor('family.kinwall.app:/open?to=chores&done=abc'), 'chores?done=abc')
  assert.equal(routeFor('kinwall://open?to=chores&done=abc', server), null)
})

test('never sign-in or a provider return on kinwall://', () => {
  for (const l of ['kinwall://oauth?code=x&state=y', 'kinwall:/oauth?code=x', 'kinwall://provider-return?kind=google&state=s&code=c', 'kinwall://open', 'kinwall://other?to=home', 'family.kinwall.app:/open?to=home'])
    assert.equal(schemeLink(l, server), null, l)
})

test('link= on this server opens it in the app; a shared recipe as #/r/<x>', () => {
  assert.deepEqual(schemeLink(link(`${server}/r/Ab3_x-9`), server), { route: 'r/Ab3_x-9' })
  assert.deepEqual(schemeLink(link(`${server}/r/grandmas-lasagna/`), server), { route: 'r/grandmas-lasagna' })
  assert.deepEqual(schemeLink(link(`${server}:443/r/abc`), server), { route: 'r/abc' })
  // A family-only link's preview code (?p=) stays out of the app's route.
  assert.deepEqual(schemeLink(link(`${server}/r/abc?p=Xy12-z`), server), { route: 'r/abc' })
  assert.deepEqual(schemeLink(link(`${server}/#/meals?recipe=r1&orders=1`), server), { route: 'meals?recipe=r1' })
  assert.deepEqual(schemeLink(link(`${server}/#/chores?done=abc`), server), { route: 'chores' })
  assert.deepEqual(schemeLink(link('http://192.168.1.20:8080/r/abc'), 'http://192.168.1.20:8080'), { route: 'r/abc' })
})

test('link= to another family\'s recipe is looked up, without its ?p=; the browser gets it whole', () => {
  const other = 'https://another.kinwall.family/r/abc'
  assert.deepEqual(schemeLink(link(other), server), { shared: other, browser: other })
  assert.deepEqual(schemeLink(link(`${other}?p=Xy12-z`), server), { shared: other, browser: `${other}?p=Xy12-z` })
  assert.deepEqual(schemeLink(link(`${other}/`), server), { shared: other, browser: `${other}/` })
  // Only https and a kinwall.family family address: another server's /r/ is just a web page.
  for (const u of ['https://recipes.example.org/r/abc', 'http://another.kinwall.family/r/abc', 'https://kinwall.family/r/abc', 'https://a.b.kinwall.family/r/abc'])
    assert.deepEqual(schemeLink(link(u), server), { browser: u }, u)
  // Signed out or in the demo: the browser.
  assert.deepEqual(schemeLink(link(other), null), { browser: other })
})

test('link= anywhere else, or signed out, goes to the browser untouched', () => {
  const other = 'https://another.kinwall.family/#/meals'
  assert.deepEqual(schemeLink(link(other), server), { browser: other })
  assert.deepEqual(schemeLink(link('https://another.kinwall.family/open?to=chores&done=c1'), server), { browser: 'https://another.kinwall.family/open?to=chores&done=c1' })
  assert.deepEqual(schemeLink(link(`${server}/r/abc`), null), { browser: `${server}/r/abc` })
  assert.deepEqual(schemeLink(link(`${server}/r/abc?p=Xy12-z`), null), { browser: `${server}/r/abc?p=Xy12-z` })
  assert.deepEqual(schemeLink(link(`${server}/r/abc`), undefined), { browser: `${server}/r/abc` })
  // This server, but not a page the app opens: the browser, never the web view.
  assert.deepEqual(schemeLink(link(`${server}/#/settings?tab=access`), server), { browser: `${server}/#/settings?tab=access` })
  assert.deepEqual(schemeLink(link(`${server}/r/a.b`), server), { browser: `${server}/r/a.b` })
  // Look-alikes and other origins are other servers.
  for (const u of [
    'https://our-family.kinwall.family.evil.com/r/abc', 'https://evil.com/our-family.kinwall.family/r/abc',
    'https://our-family.kinwall.family:8443/r/abc', 'http://our-family.kinwall.family/r/abc',
    'https://our-family.kinwall.family./r/abc', 'https://xn--our-famly-3ib.kinwall.family/r/abc',
  ]) assert.deepEqual(schemeLink(link(u), server), { browser: new URL(u).href }, u)
})

test('link= refuses anything but a plain http(s) address', () => {
  for (const u of [
    'javascript:alert(1)', 'data:text/html,hi', 'file:///etc/passwd', 'kinwall://open?link=x', 'family.kinwall.app:/oauth?code=x',
    `https://evil.com@our-family.kinwall.family/r/abc`, `https://our-family.kinwall.family@evil.com/r/abc`,
    'https://our-family%2Ekinwall.family/r/abc', 'https://our-famіly.kinwall.family/r/abc', 'https:\\\\evil.com/r/abc',
    'https:/our-family.kinwall.family/r/abc', '//our-family.kinwall.family/r/abc', ' https://our-family.kinwall.family/r/abc',
    'HTTPS://our-family.kinwall.family/r/abc\u0000', 'https://our-family.kinwall.family/r/abc x', `${server}/r/${'a'.repeat(2000)}`,
  ]) assert.equal(schemeLink(link(u), server), null, u)
  assert.equal(schemeLink(`kinwall://open?link=${encodeURIComponent(server + '/r/a')}&link=${encodeURIComponent('https://evil.com')}`, server), null)
  assert.equal(schemeLink(`kinwall://open?to=home&link=${encodeURIComponent(server + '/r/a')}`, server), null)
})

test('the recipe route opens only where the web app has it', () => {
  const s = recipeRouteScript('r/abc')!
  assert.match(s, /dataset\.routes/)
  assert.match(s, /location\.hash = "#\/r\/abc"/)
  assert.match(s, /type: 'routeMissing', route: "r\/abc"/)
  for (const r of ['r/a"b', 'r/', 'home', 'r/a/b', 'r/%E0%A4', 'r/a%2Fb', 'recipes/import?url=https%3A%2F%2Fevil.com%2Fr%2Fabc', 'recipes/import?url=x&y=1'])
    assert.equal(recipeRouteScript(r), null, r)
  assert.ok(recipeRouteScript('r/%E0%A4%95%E0%A4%BF'))
  assert.ok(recipeRouteScript(sharedRecipeRoute('https://another.kinwall.family/r/abc')))
  // The page side, as a browser would run it.
  const run = (routes?: string) => {
    const sent: unknown[] = []
    const location = { hash: '' }
    const document = { documentElement: { dataset: routes === undefined ? {} : { routes } } }
    const window = { webkit: { messageHandlers: { kinwall: { postMessage: (m: unknown) => sent.push(m) } } } }
    new Function('document', 'location', 'window', s)(document, location, window)
    return { hash: location.hash, sent }
  }
  assert.deepEqual(run('lists r meals'), { hash: '#/r/abc', sent: [] })
  assert.deepEqual(run(undefined), { hash: '', sent: [{ type: 'routeMissing', route: 'r/abc' }] })
  assert.deepEqual(run('recipes'), { hash: '', sent: [{ type: 'routeMissing', route: 'r/abc' }] })
})

test('family.kinwall.app stays the first scheme, so sign-in never defaults to kinwall://', async () => {
  const { readFile } = await import('node:fs/promises')
  const app = JSON.parse(await readFile(new URL('../app.json', import.meta.url), 'utf8'))
  assert.deepEqual(app.expo.scheme, ['family.kinwall.app', 'kinwall'])
  assert.match(await readFile(new URL('../src/oauth.ts', import.meta.url), 'utf8'), /REDIRECT_URI = 'family\.kinwall\.app:\/oauth'/)
})

test('a route the web app lacks opens its recipe page in the browser, and nothing else', () => {
  assert.equal(missingRouteUrl('r/abc', server), `${server}/r/abc`)
  assert.equal(missingRouteUrl('r/abc', `${server}/`), `${server}/r/abc`)
  assert.equal(missingRouteUrl('r/%C3%A9t%C3%A9', server), `${server}/r/%C3%A9t%C3%A9`)
  const other = 'https://another.kinwall.family/r/abc'
  assert.equal(missingRouteUrl(sharedRecipeRoute(other), server), other)
  for (const r of ['home', 'r/a.b', 'r/../x', `recipes/import?url=${encodeURIComponent('https://evil.com/r/abc')}`, `recipes/import?url=${encodeURIComponent(other + '?p=x')}`,
    `recipes/import?url=${encodeURIComponent('http://another.kinwall.family/r/abc')}`, `recipes/import?url=${encodeURIComponent('javascript:alert(1)')}`, `recipes/import?url=${encodeURIComponent(other)}&x=1`])
    assert.equal(missingRouteUrl(r, server), null, r)
})
