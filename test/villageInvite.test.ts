import assert from 'node:assert/strict'
import { test } from 'node:test'
import { runInNewContext } from 'node:vm'
import { createLinkInbox, recipeRouteScript, schemeLink } from '../src/links.ts'
import { cancelRouteWaitScript } from '../src/routeWait.ts'
import { createVillageInviteHandoff, villageInviteScript, safeLastRoute, safeLoadDetail } from '../src/villageInvite.ts'

const server = 'https://ours.example'
const fragment = '#/village?code=ABCDE-FGHJK-LMNPQ-RSTUV'
const oldInvite = 'http://inviter.example:8080/' + fragment
const invite = oldInvite + '&name=QWxleCAmIFNhbQ'
const deepLink = (url: string) => 'kinwall://open?link=' + encodeURIComponent(url)

test('the exact Village link keeps the original address and supports nameless invites', () => {
  const unicodeInvite = oldInvite + '&name=' + Buffer.from('Our Family 🌱').toString('base64url')
  for (const url of [invite, oldInvite, unicodeInvite, 'https://[::1]:8080/' + fragment]) {
    assert.deepEqual(schemeLink(deepLink(url), server), { villageInvite: url })
  }
})

test('hostile or inexact links never become a Village action', () => {
  for (const link of [
    deepLink('javascript:alert(1)' + fragment),
    deepLink('https://user:pass@inviter.example/' + fragment),
    deepLink('https://@inviter.example/' + fragment),
    deepLink('https://inviter.example\\evil.example/' + fragment),
    deepLink('https://inviter.example/\t' + fragment),
    deepLink('https://inviter.example:99999/' + fragment),
    deepLink(oldInvite.replace('/#', '/elsewhere#')),
    deepLink(oldInvite.replace('/#', '/?extra=1#')),
    deepLink(oldInvite.replace('/#', '/./#')),
    deepLink(oldInvite.replace('code=', 'Code=')),
    deepLink(oldInvite.replace('ABCDE', 'abc!)')),
    deepLink(oldInvite + '&code=other'),
    deepLink(oldInvite + '&name=AAAA&name=BBBB'),
    deepLink(oldInvite + '&name=%5c%00'),
    deepLink(oldInvite + '&name=AA'), // Base64url for NUL.
    deepLink(oldInvite + '&name=A'),
    deepLink(oldInvite + '&NAME=QWxleA'),
    deepLink(oldInvite + '&name=%27%29%3Balert(1)'),
    deepLink(oldInvite + '&extra=1'),
    deepLink(oldInvite).replace('://', ':'),
    deepLink(oldInvite).replace('open?', 'open/?'),
    deepLink(oldInvite) + '&extra=1',
    deepLink(oldInvite) + '&link=' + encodeURIComponent(invite),
    deepLink(oldInvite) + '&to=home',
  ]) {
    const action = schemeLink(link, server)
    assert.ok(!action || !('villageInvite' in action), link)
  }
})

function runScript(url: string, routes: string, origin = server, pathname = '/') {
  const messages: unknown[] = []
  const location = { origin, pathname, hash: '#/home' }
  runInNewContext(villageInviteScript({ id: 1, server, url }), {
    clearTimeout,
    location,
    document: { documentElement: { dataset: { routes } } },
    window: { addEventListener() {}, removeEventListener() {}, webkit: { messageHandlers: { kinwall: { postMessage: (m: unknown) => messages.push(m) } } } },
  })
  return { hash: location.hash, messages: JSON.parse(JSON.stringify(messages)) }
}

test('the web handoff goes to Settings or the own-invite page and only acknowledges by ID', () => {
  const message = { type: 'villageInviteResult', id: 1, applied: true }
  assert.deepEqual(runScript(invite, 'r village-invite'), {
    hash: '#/settings?tab=family&section=village&invite=' + encodeURIComponent(invite), messages: [message],
  })
  assert.deepEqual(runScript(server + '/' + fragment, 'village-invite'), { hash: fragment, messages: [message] })
})

test('an old, unrelated or plugin page never gets the invite in its hash', () => {
  const missing = { type: 'villageInviteResult', id: 1, applied: false }
  assert.deepEqual(runScript(invite, 'r village-invite-preview'), { hash: '#/home', messages: [missing] })
  assert.deepEqual(runScript(invite, 'r village-invite', 'https://inviter.example'), { hash: '#/home', messages: [] })
  assert.deepEqual(runScript(invite, 'r village-invite', server, '/plugins/check'), { hash: '#/home', messages: [] })
})

for (const kind of ['village', 'recipe'] as const) {
  test(kind + ' waits for the advertised route and stops at its deadline or on cancellation', () => {
    const script = kind === 'village' ? villageInviteScript({ id: 1, server, url: invite })
      : recipeRouteScript('r/abc', server, 1)!
    for (const outcome of ['late', 'absent', 'missing', 'origin', 'unload', 'cancel']) {
      let now = 0
      let tick: (() => void) | undefined
      let pagehide: (() => void) | undefined
      const sent: Record<string, unknown>[] = []
      const location = { origin: server, pathname: '/', hash: '' }
      const dataset: { routes?: string } = {}
      const context = {
        Date: { now: () => now },
        setTimeout: (run: () => void) => { tick = run },
        clearTimeout: () => { tick = undefined },
        document: { documentElement: { dataset } },
        location,
        window: {
          addEventListener: (_event: string, run: () => void) => { pagehide = run },
          removeEventListener: () => { pagehide = undefined },
          webkit: { messageHandlers: { kinwall: { postMessage: (m: Record<string, unknown>) => sent.push(m) } } },
        },
      }
      runInNewContext(script, context)
      assert.equal(location.hash, '')
      assert.deepEqual(sent, [])
      if (outcome === 'origin') location.origin = 'https://replacement.example'
      if (outcome === 'unload') pagehide?.()
      if (outcome === 'cancel') runInNewContext(cancelRouteWaitScript(kind), context)
      if (outcome === 'missing') dataset.routes = kind === 'village' ? 'r' : 'village-invite'
      else if (outcome !== 'absent') dataset.routes = 'r village-invite'
      now = 250
      tick?.()
      if (outcome === 'absent') {
        assert.deepEqual(sent, [])
        now = 5000
        tick?.()
      }
      assert.equal(tick, undefined, outcome)
      assert.equal(pagehide, undefined, outcome)
      assert.equal(location.hash, outcome === 'late'
        ? kind === 'village' ? '#/settings?tab=family&section=village&invite=' + encodeURIComponent(invite) : '#/r/abc'
        : '', outcome)
      if (outcome === 'missing' || outcome === 'absent' || (outcome === 'late' && kind === 'village')) {
        assert.equal(sent.length, 1, outcome)
        assert.equal(sent[0]?.id, 1)
        assert.equal(sent[0]?.type, kind === 'village' ? 'villageInviteResult' : 'routeMissing')
      } else assert.deepEqual(sent, [], outcome)
    }
  })
}

function harness() {
  const browser: string[] = []
  const pending: (Parameters<typeof villageInviteScript>[0] | null)[] = []
  let timeout: (() => void) | undefined
  const handoff = createVillageInviteHandoff(
    value => pending.push(value), url => browser.push(url),
    run => { timeout = run; return () => { timeout = undefined } },
  )
  return { handoff, browser, pending, expire: () => timeout?.() }
}

test('cold launch and warm URL events use the same invite path, with one launch delivery', async () => {
  for (const earlyEvent of [false, true]) {
    const link = deepLink(invite)
    const seen: string[] = []
    const inbox = createLinkInbox(async () => link)
    const open = (url: string) => {
      const action = schemeLink(url, server)
      if (action && 'villageInvite' in action) seen.push(action.villageInvite)
    }
    if (earlyEvent) inbox.receive(link)
    assert.deepEqual(seen, [])
    const stop = inbox.listen(open, open)
    await new Promise<void>((resolve) => setImmediate(resolve))
    assert.deepEqual(seen, [invite])
    inbox.receive(link)
    assert.deepEqual(seen, [invite, invite])
    stop()
    inbox.listen(open, open)
    assert.deepEqual(seen, [invite, invite])
  }
})

test('cold and warm handoffs each consume the invite once and ignore stale replies', () => {
  const { handoff, browser, pending, expire } = harness()
  handoff.open(invite, server)
  handoff.open(invite, server)
  assert.deepEqual(pending, [{ id: 1, server, url: invite }])
  handoff.result(1, true)
  handoff.open(invite, server)
  handoff.result(1, false)
  assert.deepEqual(pending.slice(1), [null, { id: 2, server, url: invite }])
  handoff.result(2, true)
  expire()
  assert.equal(pending.at(-1), null)
  assert.deepEqual(browser, [])
})

test('signed-out, demo or switching shells, and old or unavailable pages fall back whole', () => {
  for (const fallback of ['signed out', 'demo', 'switch in progress', 'switch after receipt', 'older', 'unavailable']) {
    const { handoff, browser, pending, expire } = harness()
    handoff.open(invite, ['signed out', 'demo', 'switch in progress'].includes(fallback) ? null : server)
    if (fallback === 'switch after receipt') handoff.serverChanged('https://replacement.example')
    if (fallback === 'older') handoff.result(1, false)
    if (fallback === 'unavailable') expire()
    assert.ok(pending.every(value => value === null) || pending.at(-1) === null)
    handoff.result(1, false)
    expire()
    assert.deepEqual(browser, [invite], fallback)
  }
})

test('private hashes never reach the restart route or error details', () => {
  const own = server + '/' + fragment + '&name=QWxleCAmIFNhbQ'
  const foreign = server + '/#/settings?tab=family&section=village&invite=' + encodeURIComponent(invite)
  for (const route of [own, foreign]) {
    assert.equal(safeLastRoute(route), null)
    assert.equal(safeLoadDetail('Failed to load ' + route, server), '')
    assert.equal(safeLoadDetail('Unknown failure', route), '')
    assert.equal(safeLoadDetail('Failed: ' + encodeURIComponent(route), server), '')
  }
  assert.equal(safeLastRoute(server + '/#/settings?tab=family&section=village'), server + '/#/settings?tab=family&section=village')
  assert.equal(safeLoadDetail('Offline', server), 'Offline')
})
