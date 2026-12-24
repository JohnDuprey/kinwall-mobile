import { test } from 'node:test'
import assert from 'node:assert/strict'
import { type Removal, removeNowOrLater, retryRemovals } from '../src/removeLater.ts'

const box = () => { let v: string | null = null; return { get: async () => v, set: async (s: string | null) => { v = s }, peek: () => v } }
const widgets: Removal = { kind: 'key', baseURL: 'https://ourfamily.example/', key: 'kw_widgets' }
const grant: Removal = { kind: 'grant', baseURL: 'https://ourfamily.example/', clientId: 'app', refreshToken: 'rt' }

test('a sign-out the server never heard is kept, then finished and dropped once it answers', async () => {
  const b = box()
  await removeNowOrLater(widgets, b, async () => false) // offline
  await removeNowOrLater(grant, b, async () => false)
  assert.equal(JSON.parse(b.peek()!).length, 2, 'both kept for later')
  const sent: string[] = []
  await retryRemovals(b, async (r) => { sent.push(r.kind); return r.kind === 'key' }) // the grant's server still silent
  assert.deepEqual(sent, ['key', 'grant'])
  assert.deepEqual(JSON.parse(b.peek()!).map((r: Removal) => r.kind), ['grant'])
  await retryRemovals(b, async () => true)
  assert.equal(b.peek(), null, 'nothing kept once the server has answered')
})

test('a removal that reaches the server is never kept', async () => {
  const b = box()
  await removeNowOrLater(widgets, b, async () => true)
  assert.equal(b.peek(), null)
})

test('one that never gets through is dropped after 30 days', async () => {
  const b = box()
  const day = 86_400_000
  await removeNowOrLater(widgets, b, async () => false, 0)
  await retryRemovals(b, async () => false, 29 * day)
  assert.notEqual(b.peek(), null)
  let tried = false
  await retryRemovals(b, async () => { tried = true; return false }, 31 * day)
  assert.equal(tried, false)
  assert.equal(b.peek(), null)
})
