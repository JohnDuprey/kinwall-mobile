import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readPaired, writePaired } from '../src/pairedFlag.ts'
import type { Box } from '../src/removeLater.ts'

const box = (v: string | null = null, failSet = false) => {
  const b = { v, get: async () => b.v, set: async (n: string | null) => { if (failSet) throw new Error('keychain'); b.v = n } }
  return b satisfies Box
}

test('upgrading a phone paired with a code keeps it paired, and the flag leaves the shared group', async () => {
  const appOnly = box(), shared = box('1') // as main left it: SecureStore, the shared Keychain group
  assert.equal(await readPaired(appOnly, shared), true)
  assert.equal(appOnly.v, '1')
  assert.equal(shared.v, null, 'no copy left where the widgets and extensions can read it')
  assert.equal(await readPaired(appOnly, shared), true, 'and the next launch too')
})

test('a move that fails to write keeps the old flag, so the pairing is never lost', async () => {
  const appOnly = box(null, true), shared = box('1')
  assert.equal(await readPaired(appOnly, shared), true)
  assert.equal(shared.v, '1')
})

test('a full sign-in or sign-out clears it in both places', async () => {
  const appOnly = box('1'), shared = box('1')
  await writePaired(false, appOnly, shared)
  assert.deepEqual([appOnly.v, shared.v], [null, null])
  assert.equal(await readPaired(appOnly, shared), false)
  await writePaired(true, appOnly, shared)
  assert.deepEqual([appOnly.v, shared.v], ['1', null])
})
