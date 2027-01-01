import { test } from 'node:test'
import assert from 'node:assert/strict'
import { NativePushSession, pushRegistrationActive } from '../src/nativePushSession.ts'

test('native push: expired gateway credentials restore local reminders; direct push does not expire', () => {
  const r = { baseURL: 'https://family.example', id: 'phone', push: true }
  assert.equal(pushRegistrationActive({ ...r, expiresAt: 200 }, r.baseURL, 100), true)
  assert.equal(pushRegistrationActive({ ...r, expiresAt: 200 }, r.baseURL, 201), false)
  assert.equal(pushRegistrationActive(r, r.baseURL, 201), true)
});

test('native push: signing out during registration removes the late token before another family signs in', async () => {
  const events: string[] = []
  let finish!: (r: { push: boolean; subscription: { id: string } }) => void
  const session = new NativePushSession({
    register: async c => { events.push(`put:${c.baseURL}`); return new Promise(r => { finish = r }) },
    remove: async (c, id) => { events.push(`delete:${c.baseURL}:${id}`) },
    changed: r => { events.push(`save:${r?.id ?? 'off'}`) },
  })
  session.setDevice({ baseURL: 'https://old.example', key: 'old' })
  const saving = session.register('aa')
  await new Promise(r => setImmediate(r))
  const clearing = session.clear()
  finish({ push: true, subscription: { id: 'late' } })
  await Promise.all([saving, clearing])
  assert.deepEqual(events, ['put:https://old.example', 'delete:https://old.example:late', 'save:off'])
})

test('native push: registration failure keeps a working registration; permission revocation clears it', async () => {
  let fail = false
  const removed: string[] = []
  const session = new NativePushSession({ register: async () => { if (fail) throw new Error('offline'); return { push: true, subscription: { id: 'phone' } } },
    remove: async (_, id) => { removed.push(id) }, changed: () => {} })
  session.setDevice({ baseURL: 'https://family.example', key: 'one' })
  await session.register('aa'); assert.equal(session.registration?.push, true)
  fail = true
  await assert.rejects(session.register('bb'))
  assert.equal(session.registration?.id, 'phone')
  await session.clear()
  assert.equal(session.registration, null)
  assert.deepEqual(removed, ['phone'])
})

test('Android reconnect and token rotation retain the device subscription without sending preference defaults', async () => {
  const calls: unknown[] = [], removed: string[] = []
  const session = new NativePushSession({
    register: async (c, token) => { calls.push({ c, token }); return { push: true, subscription: { id: 'android-phone' } } },
    remove: async (_, id) => { removed.push(id) }, changed: () => {},
  })
  session.setDevice({ baseURL: 'https://family.example', key: 'oauth-one' })
  await session.register('fake:fcm-one')
  session.setDevice({ baseURL: 'https://family.example', key: 'oauth-refreshed' })
  await session.register('fake:fcm-rotated')
  assert.equal(session.registration?.id, 'android-phone')
  assert.deepEqual(calls, [
    { c: { baseURL: 'https://family.example', key: 'oauth-one' }, token: 'fake:fcm-one' },
    { c: { baseURL: 'https://family.example', key: 'oauth-refreshed' }, token: 'fake:fcm-rotated' },
  ])
  await session.clear()
  assert.deepEqual(removed, ['android-phone'])
  assert.equal(session.registration, null)
})

// The app re-registers on every resume and page load; on 2026-11-08 one phone sent 35 identical
// registrations in two minutes. An unchanged one inside REREGISTER_MS is skipped.
test('native push: an unchanged registration is not sent again until it is due', async () => {
  let now = 0
  const sent: string[] = []
  const session = new NativePushSession({
    register: async (c, token) => { sent.push(`${c.key}:${token}`); return { push: true, subscription: { id: 'phone' }, gatewayExpiresAt: now + 7 * 86400_000 } },
    remove: async () => {}, changed: () => {}, now: () => now,
  })
  session.setDevice({ baseURL: 'https://family.example', key: 'one' })
  await session.register('aa')
  await session.register('aa'); await session.register('aa')
  assert.deepEqual(sent, ['one:aa'])
  await session.register('bb') // rotated token
  session.setDevice({ baseURL: 'https://family.example', key: 'two' })
  await session.register('bb') // refreshed key
  now += 12 * 3600_000
  await session.register('bb') // due again
  assert.deepEqual(sent, ['one:aa', 'one:bb', 'two:bb', 'two:bb'])
  now += 6.5 * 86400_000 // gateway credential expires within a day
  await session.register('bb')
  assert.equal(sent.length, 5)
  await session.clear()
  session.setDevice({ baseURL: 'https://family.example', key: 'two' })
  await session.register('bb') // turned off and on again
  assert.equal(sent.length, 6)
})

test('key loss withdraws immediately even with an unchanged medicine subscription', async () => {
  const calls: unknown[] = []
  let lost = false
  const session = new NativePushSession({
    encryption: async () => lost ? null : { v: 1, k: 'key', p256dh: 'point', auth: 'secret' },
    register: async (_, token, encryption) => {
      calls.push(encryption?.k ?? null)
      return { push: true, subscription: { id: token }, encryptionKeyId: encryption?.k ?? null }
    },
    remove: async () => {}, changed: () => {},
  })
  session.setDevice({ baseURL: 'https://family.example', key: 'one' })
  await session.register('phone')
  await session.register('phone')
  lost = true
  await session.register('rotated-phone')
  assert.deepEqual(calls, ['key', null])
  assert.equal(session.registration?.push, true)
})

test('a revocation answer racing the first registration retries only after its rejection', async () => {
  const { ApiError } = await import('../src/api.ts')
  const c = { baseURL: 'https://family.example', key: 'new-sign-in' }
  let reject!: (error: Error) => void
  let attempts = 0
  const session = new NativePushSession({
    register: async () => {
      if (++attempts === 1) return new Promise((_, fail) => { reject = fail })
      return { push: true, subscription: { id: 'phone' } }
    },
    remove: async () => {}, changed: () => {},
  })
  session.setDevice(c)
  const registering = session.register('same-provider-token')
  await new Promise(resolve => setImmediate(resolve))
  const revoked = session.retryBlocked(c.baseURL)
  reject(new ApiError(403, 'Different device'))
  await Promise.all([registering, revoked])
  assert.equal(attempts, 2)
  assert.equal(session.registration?.push, true)
})

for (const [description, confirmation, expected, requests] of [
  ['matching', { encryptionKeyId: 'phone-key' }, 'phone-key', 1],
  ['missing', {}, undefined, 1],
  ['different', { encryptionKeyId: 'other-key' }, undefined, 2],
  ['null', { encryptionKeyId: null }, undefined, 2],
] as const) {
  test(`native push: ${description} confirmation controls encryption status without disabling push`, async () => {
    let count = 0
    let response: { encryptionKeyId?: string | null } = { encryptionKeyId: 'old-key' }
    let key = 'old-key'
    const session = new NativePushSession({
      encryption: async () => ({ v: 1, k: key, p256dh: 'point', auth: 'secret' }),
      register: async () => {
        count++
        return { push: true, subscription: { id: 'phone' }, ...response }
      },
      remove: async () => {}, changed: () => {},
    })
    session.setDevice({ baseURL: 'https://family.example', key: 'test' })
    await session.register('token')
    assert.equal(session.registration?.encryptionKeyId, 'old-key')

    key = 'phone-key'
    response = confirmation
    await session.register('token')
    await session.register('token')
    assert.equal(session.registration?.encryptionKeyId, expected)
    assert.equal(session.registration?.push, true)
    assert.equal(count, 1 + requests)
  })
}

test('a foreign token keeps local reminders enabled and retries the unchanged key after release', async () => {
  const { ApiError } = await import('../src/api.ts')
  const c = { baseURL: 'https://family.example', key: 'new-sign-in' }
  const encryption = { v: 1 as const, k: 'phone-key', p256dh: 'point', auth: 'secret' }
  const announcements: unknown[] = []
  let refused = true
  const session = new NativePushSession({
    encryption: async () => encryption,
    register: async (_, __, key) => {
      announcements.push(key)
      if (refused) throw new ApiError(403, 'Different device')
      return { push: true, subscription: { id: 'phone' }, encryptionKeyId: encryption.k }
    },
    remove: async () => {}, changed: () => {}, now: () => 100,
  })
  session.setDevice(c)
  session.registration = { baseURL: c.baseURL, id: 'phone', push: true, encryptionKeyId: encryption.k }
  await session.register('same-provider-token')
  assert.equal(pushRegistrationActive(session.registration, c.baseURL), false)
  assert.equal(session.registration?.encryptionKeyId, undefined)
  await session.register('same-provider-token')
  await session.retryBlocked('https://other.example')
  assert.deepEqual(announcements, [encryption])
  refused = false
  await session.retryBlocked(c.baseURL)
  assert.deepEqual(announcements, [encryption, encryption])
  assert.equal(pushRegistrationActive(session.registration, c.baseURL), true)
})
