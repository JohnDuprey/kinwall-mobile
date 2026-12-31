import { test } from 'node:test'
import assert from 'node:assert/strict'
import { ApiError } from '../src/api.ts'
import { putPush, openedPush } from '../src/pushEncryption.ts'

test('strict old server retry preserves credential and preferences, even on withdrawal', async () => {
  const legacy = { token: 't', gateway: { credential: 'credential' }, preferences: { medications: true } }
  for (const encryption of [null, { v: 1, k: 'key', p256dh: 'point', auth: 'secret' }]) {
    const calls: unknown[] = []
    const body = { ...legacy, encryption }
    await putPush(body, async value => {
      calls.push(value)
      if (calls.length === 1) throw new ApiError(400, 'old')
    })
    assert.deepEqual(calls, [body, legacy])
    await assert.rejects(putPush(body, async () => { throw new ApiError(403, 'denied') }))
  }
})

test('taps and silent refresh accept only their own sealed kind', () => {
  const open = () => ({ type: 'alert', url: '/#/calendar', server: '' })
  assert.equal(openedPush({}, 'alert', open)?.url, '/#/calendar')
  assert.equal(openedPush({}, 'routine-sync', open), undefined)
  assert.equal(openedPush({}, 'alert', () => { throw new Error() }), undefined)
})
