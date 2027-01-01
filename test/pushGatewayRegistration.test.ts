import { test } from 'node:test'
import assert from 'node:assert/strict'
import { registerPush } from '../src/pushGatewayRegistration.ts'

const c = { baseURL: 'https://family.example', key: 'device-key' }
const token = 'ab'.repeat(32)
test('push registration: hosted takes the direct path without contacting the gateway', async () => {
  let enrolled = false
  const result = await registerPush(c, { token }, 'alert', {
    register: async () => ({ push: true, delivery: 'direct', subscription: { id: 'phone' } }),
    enroll: async () => { enrolled = true; throw new Error('must not enroll hosted') },
    revoke: async () => {},
  })
  assert.equal(result.push, true); assert.equal(enrolled, false)
});
test('push registration: self-hosted enrolls only after the server reports unavailable', async () => {
  const bodies: any[] = []
  const result = await registerPush(c, { token }, 'alert', {
    register: async body => { bodies.push(body); return { push: !!body.gateway, delivery: body.gateway ? 'gateway' : 'unavailable', subscription: { id: 'phone' } } },
    enroll: async () => ({ credential: 'scoped-device-credential', expiresAt: Date.now() + 3600000 }),
    revoke: async () => {},
  })
  assert.equal(result.push, true)
  assert.deepEqual(bodies, [{ token }, { token, gateway: { credential: 'scoped-device-credential' } }])
});
test('push registration: failed enrollment preserves the local-reminder fallback', async () => {
  const result = await registerPush(c, { token }, 'alert', {
    register: async () => ({ push: false, delivery: 'unavailable', subscription: { id: 'phone' } }),
    enroll: async () => { throw new Error('attestation unavailable') },
    revoke: async () => {},
  })
  assert.equal(result.push, false)
});

test('push registration: older working servers skip gateway enrollment', async () => {
  const result = await registerPush(c, { token }, 'alert', {
    register: async () => ({ push: true }),
    enroll: async () => { throw new Error('must not enroll'); }, revoke: async () => { assert.fail('must not revoke') },
  })
  assert.equal(result.push, true)
})
test('push registration: cancellation and failed handoff revoke newly issued credentials', async () => {
  for (const cancelled of [true, false]) {
    let revoked = 0, calls = 0
    const result = await registerPush(c, { token }, 'alert', {
      register: async () => { if (++calls > 1) throw new Error('handoff timed out'); return { push: false, delivery: 'unavailable' } },
      enroll: async () => ({ credential: 'scoped', expiresAt: Date.now() + 3600000 }),
      revoke: async () => { revoked++ }, current: () => !cancelled,
    })
    assert.equal(revoked, 1); assert.equal(result.push, false)
    assert.equal(calls, cancelled ? 1 : 2)
  }
})
test('push registration: failed renewal preserves a working credential until its expiry', async () => {
  let revoked = 0
  const result = await registerPush(c, { token }, 'alert', {
    register: async () => ({ push: true, delivery: 'gateway', gatewayExpiresAt: Date.now() + 60000 }),
    enroll: async () => { throw new Error('offline') }, revoke: async () => { revoked++ },
  })
  assert.equal(result.push, true); assert.equal(revoked, 0)
})
test('push registration: renews a gateway credential within a week of expiring, an activity update only near its end', async () => {
  const enrolled: string[] = []
  const deps = (daysLeft: number) => ({
    register: async (body: any) => ({ push: true, delivery: 'gateway' as const, gatewayExpiresAt: Date.now() + (body.gateway ? 30 : daysLeft) * 86400000 }),
    enroll: async (input: { kind: string }) => { enrolled.push(input.kind); return { credential: 'renewed', expiresAt: Date.now() + 30 * 86400000 } },
    revoke: async () => {},
  })
  await registerPush(c, { token }, 'alert', deps(8))
  assert.deepEqual(enrolled, [], 'eight days left: no renewal yet')
  await registerPush(c, { token }, 'alert', deps(6))
  await registerPush(c, { token }, 'liveactivity-start', deps(6))
  assert.deepEqual(enrolled, ['alert', 'liveactivity-start'])
  await registerPush(c, { token }, 'liveactivity-update', deps(1 / 24))
  assert.deepEqual(enrolled, ['alert', 'liveactivity-start'], 'a twelve-hour update credential with an hour left keeps it')
})
test('push registration: an older unavailable server keeps local reminders without issuing an unusable credential', async () => {
  const result = await registerPush(c, { token }, 'alert', {
    register: async () => ({ push: false }),
    enroll: async () => { assert.fail('older servers cannot accept a gateway capability') }, revoke: async () => {},
  })
  assert.equal(result.push, false)
})

test('Android gateway requires explicit server capability, while a supported near-expiry row renews', async () => {
  for (const gatewayAvailable of [undefined, false, true]) {
    let enrollments = 0
    const result = await registerPush(c, { token: 'Fake:FCM' }, 'android-alert', {
      register: async body => ({ push: !!body.gateway, delivery: body.gateway ? 'gateway' : 'unavailable', gatewayAvailable }),
      enroll: async input => { assert.equal(input.kind, 'android-alert'); enrollments++; return { credential: 'fake-android-capability', expiresAt: Date.now() + 3600000 } },
      revoke: async () => {}, canEnroll: status => status.gatewayAvailable === true,
    })
    assert.equal(enrollments, gatewayAvailable === true ? 1 : 0)
    assert.equal(result.push, gatewayAvailable === true)
  }
  let renewed = false
  await registerPush(c, { token: 'Fake:FCM' }, 'android-alert', {
    register: async () => ({ push: true, delivery: 'gateway', gatewayAvailable: true, gatewayExpiresAt: Date.now() + 60000 }),
    enroll: async () => { renewed = true; throw new Error('offline') }, revoke: async () => {}, canEnroll: status => status.gatewayAvailable === true,
  })
  assert.equal(renewed, true)
})

test('push registration: enrolls with the server\'s canonical address, not the one the app connects through', async () => {
  const lan = { baseURL: 'http://192.168.1.20:8080', key: 'device-key' }
  const inputs: any[] = []
  const result = await registerPush(lan, { token }, 'android-alert', {
    register: async body => ({ push: !!body.gateway, delivery: body.gateway ? 'gateway' : 'unavailable', gatewayAvailable: true, gatewayServer: 'https://kinwall.example', gatewayExpiresAt: Date.now() + 3600000 }),
    enroll: async input => { inputs.push(input); return { credential: 'scoped-device-credential', expiresAt: Date.now() + 3600000 } },
    revoke: async () => assert.fail('must not revoke'), canEnroll: s => s.gatewayAvailable === true,
  })
  assert.equal(result.push, true); assert.equal(result.problem, undefined)
  assert.deepEqual(inputs, [{ server: 'https://kinwall.example', token, kind: 'android-alert', app: lan.baseURL }])
});
test('push registration: says why push stayed off', async () => {
  const unavailable = { push: false, delivery: 'unavailable' as const, gatewayServer: 'https://kinwall.example' }
  const run = (deps: Partial<Parameters<typeof registerPush>[3]>, first: object = { ...unavailable, gatewayAvailable: true }) => registerPush(c, { token }, 'android-alert', {
    register: async body => body.gateway ? { ...unavailable, push: false } : first as never,
    enroll: async () => ({ credential: 'scoped-device-credential', expiresAt: Date.now() + 3600000 }),
    revoke: async () => {}, canEnroll: s => s.gatewayAvailable === true, ...deps,
  })
  // The server has no public address, so there's nothing to enroll with.
  assert.equal((await run({}, { ...unavailable, gatewayAvailable: false, gatewayServer: null })).problem, 'address')
  // Google Play couldn't verify the phone (or the gateway was out of reach).
  assert.equal((await run({ enroll: async () => { throw new Error('integrity failed') } })).problem, 'device')
  // The phone was verified, but the server didn't take the credential.
  assert.equal((await run({})).problem, 'server')
  assert.equal((await run({ register: async body => { if (body.gateway) throw new Error('400'); return { ...unavailable, gatewayAvailable: true } } })).problem, 'server')
});

test('a foreign token rejection during gateway handoff is preserved after cleanup', async () => {
  const { ApiError } = await import('../src/api.ts')
  const rejected = new ApiError(403, 'Different device')
  let revoked = false
  await assert.rejects(registerPush(c, { token }, 'alert', {
    register: async body => {
      if (body.gateway) throw rejected
      return { push: false, delivery: 'unavailable' }
    },
    enroll: async () => ({ credential: 'fake', expiresAt: Date.now() + 86400000 }),
    revoke: async () => { revoked = true },
  }), error => error === rejected)
  assert.equal(revoked, true)
})
