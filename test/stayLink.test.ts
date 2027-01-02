import assert from 'node:assert/strict'
import { test } from 'node:test'
import { runInNewContext } from 'node:vm'
import { appClaims, createLinkInbox, schemeLink, webLink, routeFor } from '../src/links.ts'
import { createPageLinkHandoff } from '../src/routeWait.ts'
import { stayLinkScript, stayLinkTarget } from '../src/stayLink.ts'

import { safeLastRoute, safeLoadDetail } from '../src/villageInvite.ts'

const server = 'https://ours.kinwall.family'
const demo = 'https://demo.example'
const path = '/stay-link#/stay-link?code=4cd301c1-1453-4a40-99a4-94c1f83acf59'
const url = 'https://theirs.kinwall.family' + path + '&group=89b40dbb-ccb6-4e9a-bba0-25ecdfa93db7'
const wrapped = (url: string) => 'kinwall://open?link=' + encodeURIComponent(url)

test('public and wrapped stay links keep the sending address through sign-in', () => {
  assert.deepEqual(webLink(url, null), { stayLink: url })
  assert.deepEqual(schemeLink(wrapped(url), server), { stayLink: url })
  assert.deepEqual(schemeLink(wrapped('http://localhost:8080' + path), null), { stayLink: 'http://localhost:8080' + path })
  assert.equal(appClaims(url), true)
  assert.equal(appClaims('https://theirs.kinwall.family/stay-linker'), false)
  assert.equal(stayLinkTarget(url, null, false), null)
  assert.deepEqual(stayLinkTarget(url, server, false), { server })
  assert.equal(stayLinkTarget(url, demo, true), 'browser')
  assert.deepEqual(stayLinkTarget(demo + path, demo, true), { server: demo })
})

test('stay link recognition validates the path, fragment, arguments and host', () => {
  for (const bad of [
    url.replace('stay-link#', 'other#'), url.replace('stay-link#', 'stay-link?x=1#'),
    url.replace('code=', 'other='), url + '&code=1', url + '&extra=1', url + '&group=',
    url.replace('89b40dbb', 'xxb40dbb'), url.replace('https://', 'https://x@'),
    url.replace('https://', 'https://evil.example\\'), url.replace('/stay-link#', '/./stay-link#'),
  ]) {
    assert.ok(!('stayLink' in (webLink(bad, server) ?? {})), bad)
    assert.ok(!('stayLink' in (schemeLink(wrapped(bad), server) ?? {})), bad)
  }
  assert.ok(!('stayLink' in (schemeLink(wrapped(url) + '&extra=1', server) ?? {})))
})

test('stay handoff uses the receiving shell or returns the original link on an older server', () => {
  for (const routes of ['r village-invite stay-link', 'r village-invite', 'stay-link-preview']) {
    const browser: string[] = []
    const handoff = createPageLinkHandoff(() => {}, page => browser.push(page), () => () => {})
    handoff.open(url, server)
    const location = { origin: server, pathname: '/', hash: '#/home' }
    runInNewContext(stayLinkScript({ id: 1, server, url }), {
      clearTimeout,
      location,
      document: { documentElement: { dataset: { routes } } },
      window: { addEventListener() {}, removeEventListener() {}, webkit: { messageHandlers: {
        kinwall: { postMessage: ({ id, applied }: { id: number; applied: boolean }) => handoff.result(id, applied) },
      } } },
    })
    const supported = routes.endsWith(' stay-link')
    assert.equal(location.hash, supported ? '#/open-stay?link=' + encodeURIComponent(url) : '#/home')
    assert.deepEqual(browser, supported ? [] : [url])
  }
})

test('a queued Trips link opens only the Trips page on this Kinwall', () => {
  const shared = (link: string) => routeFor('family.kinwall.app:/open?to=shared&link=' + encodeURIComponent(link))
  assert.equal(shared(server + '/#/trips'), 'trips')
  assert.equal(shared(server + '/#/trips?trip=something'), null)
})

test('cold launch hands a stay link off once and the shell omits it from reload details', async () => {
  for (const link of [url, wrapped(url)]) {
    const seen: string[] = []
    const inbox = createLinkInbox(async () => link)
    inbox.receive(link)
    const receive = (url: string) => seen.push(url)
    inbox.listen(receive, receive)
    await new Promise(resolve => setImmediate(resolve))
    assert.deepEqual(seen, [link])
  }
  const receiving = server + '/#/open-stay?link=' + encodeURIComponent(url)
  assert.equal(safeLastRoute(url), null)
  assert.equal(safeLastRoute(receiving), null)
  assert.equal(safeLoadDetail(encodeURIComponent(receiving), server), '')
})
