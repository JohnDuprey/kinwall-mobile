import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createLoadRecovery, outdatedWebView } from '../src/loadRecovery.ts'

function setup(platform = 'ios') {
  let foreground = true
  const timers = new Map<number, () => void>()
  let next = 0
  let restarts = 0
  const errors: string[] = []
  const recovery = createLoadRecovery({
    platform,
    active: () => foreground,
    restart: () => { restarts++ },
    fail: (error) => errors.push(error.description),
    schedule: (run) => { timers.set(++next, run); return next },
    cancel: (id) => { timers.delete(id) },
  })
  return { recovery, errors, timers, restarts: () => restarts, background: () => { foreground = false }, foreground: () => { foreground = true; recovery.resume() }, run: () => { const callbacks = [...timers.values()]; timers.clear(); callbacks.forEach(run => run()) } }
}

const interrupted = { domain: 'NSURLErrorDomain', code: -1005, description: 'The network connection was lost.' }

test('a brief startup connection failure retries twice before showing the error', () => {
  const s = setup()
  s.recovery.failed(interrupted)
  assert.deepEqual(s.errors, [])
  s.run()
  assert.equal(s.restarts(), 1)
  s.recovery.failed(interrupted)
  s.run()
  assert.equal(s.restarts(), 2)
  s.recovery.failed(interrupted)
  assert.deepEqual(s.errors, [interrupted.description])
  assert.equal(s.timers.size, 0)
})

test('a successful load gives the next connection interruption its own retry budget', () => {
  const s = setup()
  s.recovery.failed(interrupted); s.run()
  s.recovery.loaded()
  s.recovery.failed(interrupted); s.run()
  s.recovery.failed(interrupted); s.run()
  assert.equal(s.restarts(), 3)
  assert.deepEqual(s.errors, [])
})

test('load events around an error do not reset retries before the page renders', () => {
  const s = setup()
  // iOS calls onLoadEnd after onError; Android also emits onLoad before it.
  // Wait for the rendered page to confirm success before calling loaded().
  s.recovery.failed(interrupted)
  s.recovery.resume()
  assert.equal(s.restarts(), 1)
  s.recovery.failed(interrupted); s.run()
  s.recovery.failed(interrupted)
  assert.equal(s.errors.length, 1)
})

test('background failures wait until the app comes forward', () => {
  const s = setup()
  s.background()
  s.recovery.failed(interrupted); s.run()
  assert.equal(s.restarts(), 0)
  s.foreground()
  assert.equal(s.restarts(), 1)
  s.run()
  assert.equal(s.restarts(), 1)
})

test('success, manual retry and disposal cancel pending retries', () => {
  for (const action of ['loaded', 'retry', 'dispose'] as const) {
    const s = setup()
    s.recovery.failed(interrupted)
    s.recovery[action]()
    s.run()
    assert.equal(s.restarts(), action === 'retry' ? 1 : 0)
    assert.equal(s.timers.size, 0)
  }
})

test('certificate errors and other non-network failures stay visible without retrying', () => {
  for (const [platform, error] of [
    ['ios', { domain: 'NSURLErrorDomain', code: -1202, description: 'Untrusted certificate' }],
    ['ios', { domain: 'WebKitErrorDomain', code: -1005, description: 'Other failure' }],
    ['android', { code: -11, description: 'SSL handshake failed' }],
  ] as const) {
    const s = setup(platform)
    s.recovery.failed(error)
    s.run()
    assert.deepEqual(s.errors, [error.description])
    assert.equal(s.restarts(), 0)
  }
})

test('Android connection errors also retry, and manual retry starts a fresh budget', () => {
  const s = setup('android')
  const error = { code: -2, description: 'net::ERR_NAME_NOT_RESOLVED' }
  s.recovery.failed(error); s.run()
  s.recovery.failed(error); s.run()
  s.recovery.failed(error)
  s.recovery.retry()
  s.recovery.failed(error); s.run()
  assert.equal(s.restarts(), 4)
})

test('page probes ignore old replies and timers after a page replacement', async () => {
  const { createPageProbe } = await import('../src/loadRecovery.ts')
  const timers: (() => void)[] = []
  const sent: number[] = []
  let restarts = 0
  let active = true
  const probe = createPageProbe({ active: () => active, restart: () => { restarts++ }, send: (id) => sent.push(id), schedule: (run) => { timers.push(run); return timers.length }, cancel: () => {} })
  probe.start()
  probe.cancel()
  probe.start()
  assert.equal(probe.answer(sent[0]), false)
  timers[0]!()
  assert.equal(restarts, 0)
  assert.equal(probe.answer(sent[1]), true)
  timers[1]!()
  assert.equal(restarts, 0)
  probe.start()
  active = false
  timers[2]!()
  assert.equal(restarts, 0)
  active = true
  probe.start()
  timers[3]!()
  assert.equal(restarts, 1)
})

test('loadProblem: offline and unreachable read as plain words and reconnect by themselves', async () => {
  const { loadProblem } = await import('../src/loadRecovery.ts')
  const offline = loadProblem('android', { code: -2, description: 'net::ERR_INTERNET_DISCONNECTED' }, 'kinwall.example.com')
  assert.equal(offline.title, "You're offline")
  assert.equal(offline.reconnect, true)
  assert.doesNotMatch(offline.message, /net::|ERR_/)
  assert.equal(loadProblem('ios', { domain: 'NSURLErrorDomain', code: -1009, description: 'The Internet connection appears to be offline.' }, 'h').title, "You're offline")
  const down = loadProblem('ios', { domain: 'NSURLErrorDomain', code: -1004, description: 'Could not connect to the server.' }, 'kinwall.example.com')
  assert.equal(down.title, "Can't reach Kinwall")
  assert.match(down.message, /kinwall\.example\.com/)
  assert.equal(down.reconnect, true)
  const refused = loadProblem('android', { code: -6, description: 'net::ERR_CONNECTION_REFUSED' }, 'h')
  assert.equal(refused.title, "Can't reach Kinwall")
  assert.equal(refused.reconnect, true)
  assert.doesNotMatch(refused.message, /net::/)
})

test('loadProblem: a certificate problem says so and waits for the person', async () => {
  const { loadProblem } = await import('../src/loadRecovery.ts')
  for (const [platform, error] of [
    ['ios', { domain: 'NSURLErrorDomain', code: -1202, description: 'Untrusted certificate' }],
    ['android', { code: -11, description: 'SSL handshake failed' }],
  ] as const) {
    const p = loadProblem(platform, error, 'kinwall.example.com')
    assert.match(p.message, /certificate/)
    assert.equal(p.reconnect, false)
  }
  const other = loadProblem('ios', { domain: 'WebKitErrorDomain', code: 102, description: 'Frame load interrupted' }, 'h')
  assert.equal(other.reconnect, false)
  assert.equal(other.detail, 'Frame load interrupted') // kept for support, shown small
})

test('reconnect: checks the server with growing gaps, only while the app is open, and stops once it answers', async () => {
  const { createReconnect } = await import('../src/loadRecovery.ts')
  const delays: number[] = []
  const timers: (() => void)[] = []
  let answers = false, active = true, back = 0, checks = 0
  const r = createReconnect({
    active: () => active,
    check: async () => { checks++; return answers },
    back: () => { back++ },
    schedule: (run, delay) => { delays.push(delay); timers.push(run); return timers.length },
    cancel: () => {},
  })
  r.start()
  const tick = async () => { await timers.at(-1)!(); await new Promise(res => setImmediate(res)) }
  await tick(); await tick(); await tick()
  assert.equal(checks, 3)
  assert.deepEqual(delays.slice(0, 4), [3000, 5000, 10000, 20000])
  active = false
  await tick()
  assert.equal(checks, 3) // in the background it waits
  active = true
  answers = true
  r.resume()
  await new Promise(res => setImmediate(res))
  assert.equal(back, 1)
  const after = timers.length
  await new Promise(res => setImmediate(res))
  assert.equal(timers.length, after) // done: nothing more scheduled
  r.stop()
})

test('page probes that never get an answer give up after three restarts', async () => {
  const { createPageProbe } = await import('../src/loadRecovery.ts')
  const timers: (() => void)[] = []
  let restarts = 0, failed = 0
  const probe = createPageProbe({ active: () => true, restart: () => { restarts++ }, fail: () => { failed++ }, send: () => {}, schedule: (run) => { timers.push(run); return timers.length }, cancel: () => {} })
  for (let i = 0; i < 4; i++) { probe.start(); timers.at(-1)!() }
  assert.equal(restarts, 3)
  assert.equal(failed, 1)
})

test('outdatedWebView: Android 7 WebViews get the update screen, current ones and iOS do not', () => {
  const old = outdatedWebView('Mozilla/5.0 (Linux; Android 7.0; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/51.0.2704.90 Mobile Safari/537.36')
  assert.equal(old?.title, 'Update Android System WebView')
  assert.match(old!.message, /version 51/)
  assert.equal(old?.update, 'market://details?id=com.google.android.webview')
  assert.equal(outdatedWebView('Mozilla/5.0 (Linux; Android 16; wv) AppleWebKit/537.36 Chrome/138.0.7204.63 Mobile Safari/537.36'), null)
  assert.equal(outdatedWebView('Mozilla/5.0 (Linux; Android 9; wv) Chrome/66.0.3359.158 Mobile Safari/537.36'), null)
  assert.equal(outdatedWebView('Mozilla/5.0 (iPhone; CPU iPhone OS 26_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148'), null)
})
