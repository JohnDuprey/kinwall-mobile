import { test } from 'node:test'
import assert from 'node:assert/strict'
import { type Removal, answered, mayRetry, removeNowOrLater, retryRemovals } from '../src/removeLater.ts'

const box = () => { let v: string | null = null; return { get: async () => v, set: async (s: string | null) => { v = s }, peek: () => (v ? (JSON.parse(v) as Removal[]) : []) } }
const widgets: Removal = { kind: 'key', baseURL: 'https://ourfamily.example/', key: 'kw_widgets' }
const watch: Removal = { kind: 'key', baseURL: 'https://ourfamily.example/', key: 'kw_watch' }
const grant: Removal = { kind: 'grant', baseURL: 'https://ourfamily.example/', clientId: 'app', refreshToken: 'rt' }
const never = () => new Promise<boolean>(() => {}) // the app is killed while this request is out

test('a removal is written down before it is sent, so killing the app mid-request loses nothing', async () => {
  const b = box()
  let seen: Removal[] = []
  await removeNowOrLater(widgets, b, () => { seen = b.peek(); return never() })
  await new Promise((r) => setImmediate(r))
  assert.deepEqual(seen.map((r) => r.kind), ['key'], 'already kept when the request went out')
  // The next launch finds it and finishes it.
  const sent: Removal[] = []
  await retryRemovals(b, async (r) => { sent.push(r); return true })
  assert.equal(sent.length, 1)
  assert.deepEqual(b.peek(), [], 'dropped once answered')
})

test('a grant waits for `ready`, but is kept before then', async () => {
  const b = box()
  let open!: () => void
  const ready = new Promise<void>((r) => { open = r })
  let sent = false
  const { sent: done } = await removeNowOrLater(grant, b, async () => { sent = true; return true }, ready)
  assert.equal(b.peek().length, 1)
  assert.equal(sent, false, 'not before the unregistering is done')
  open(); await done
  assert.equal(sent, true)
  assert.deepEqual(b.peek(), [])
})

test('unanswered is kept to try again; answered is dropped; a retry keeps what it could not finish', async () => {
  const b = box()
  await (await removeNowOrLater(widgets, b, async () => false)).sent // offline
  await (await removeNowOrLater(grant, b, async () => false)).sent
  assert.equal(b.peek().length, 2, 'both kept for later')
  const sent: string[] = []
  await retryRemovals(b, async (r) => { sent.push(r.kind); return r.kind === 'key' }) // the grant still unanswered
  assert.deepEqual(sent, ['key', 'grant'])
  assert.deepEqual(b.peek().map((r) => r.kind), ['grant'])
  await retryRemovals(b, async () => true)
  assert.deepEqual(b.peek(), [])
})

test('a sign-out during a running retry keeps its own removal', async () => {
  const b = box()
  await (await removeNowOrLater(widgets, b, async () => false)).sent
  let answer!: (v: boolean) => void
  const retry = retryRemovals(b, () => new Promise<boolean>((r) => { answer = r }))
  await new Promise((r) => setImmediate(r))
  await removeNowOrLater(watch, b, never) // written while the retry's request is out
  answer(true); await retry
  assert.deepEqual(b.peek().map((r) => r.kind === 'key' && r.key), ['kw_watch'], 'only the answered one is dropped')
})

test('one that never gets through is dropped after 30 days', async () => {
  const b = box()
  const day = 86_400_000
  await (await removeNowOrLater(widgets, b, async () => false, undefined, 0)).sent
  await retryRemovals(b, async () => false, 29 * day)
  assert.equal(b.peek().length, 1)
  let tried = false
  await retryRemovals(b, async () => { tried = true; return false }, 31 * day)
  assert.equal(tried, false)
  assert.deepEqual(b.peek(), [])
})

test('a plain http address is retried only once signed in there again', async () => {
  assert.equal(mayRetry('https://ourfamily.example/'), true)
  assert.equal(mayRetry('http://192.168.1.20:8080/'), false, 'may be someone else\'s device by now')
  assert.equal(mayRetry('http://192.168.1.20:8080/', 'http://192.168.1.20:8080/'), true)
  assert.equal(mayRetry('http://192.168.1.20:8080/', 'http://192.168.1.21:8080/'), false)
  assert.equal(mayRetry('not a url', 'not a url'), false)
  const b = box()
  await (await removeNowOrLater({ ...widgets, baseURL: 'http://192.168.1.20:8080/' }, b, async () => false)).sent
  let tried = false
  await retryRemovals(b, async () => { tried = true; return true })
  assert.equal(tried, false)
  assert.equal(b.peek().length, 1)
  await retryRemovals(b, async () => true, Date.now(), 'http://192.168.1.20:8080/')
  assert.deepEqual(b.peek(), [])
})

test('only Kinwall\'s own answer counts: not a portal, a proxy, a rate limit or a redirect', async () => {
  const at = 'https://ourfamily.example/oauth/revoke'
  const res = (status: number, text: string, url = at) => ({ status, url, text: async () => text })
  assert.equal(await answered('grant', at, res(200, '')), true)
  assert.equal(await answered('grant', at, res(200, '<html>Sign in to the Wi-Fi</html>')), false)
  assert.equal(await answered('grant', at, res(200, '', 'https://portal.example/')), false, 'followed a redirect')
  assert.equal(await answered('grant', at, res(429, '')), false)
  assert.equal(await answered('grant', at, res(404, '')), false)
  const key = 'https://ourfamily.example/api/device-keys/self'
  assert.equal(await answered('key', key, res(200, '{"ok":true}', key)), true)
  assert.equal(await answered('key', key, res(401, '{"error":"unauthorized"}', key)), true, 'already removed')
  assert.equal(await answered('key', key, res(400, '{"error":"only an everyday-access key can revoke itself here"}', key)), true)
  assert.equal(await answered('key', key, res(401, '<html>Log in</html>', key)), false)
  assert.equal(await answered('key', key, res(200, '<html></html>', key)), false)
  assert.equal(await answered('key', key, res(429, '{"error":"slow down"}', key)), false)
  assert.equal(await answered('key', key, res(503, '{"error":"down"}', key)), false)
  assert.equal(await answered('key', key, { status: 200, text: async () => '{"ok":true}' }), true, 'no url reported')
})

test('a removal that cannot be written down (Keychain or Keystore error) is still sent once', async () => {
  const broken = { get: async () => null, set: async () => { throw new Error('Keychain status -34018') } }
  const sent: Removal[] = []
  const { sent: done } = await removeNowOrLater(widgets, broken, async (r) => { sent.push(r); return true })
  await done
  assert.equal(sent.length, 1)
})
