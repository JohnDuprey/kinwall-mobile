import { test } from 'node:test'
import assert from 'node:assert/strict'
import { humanMembers } from '../src/memberEligibility.ts'

test('pet subjects never become human widget or shortcut actors; older servers default to people', () => {
  const members = [{ id: 'alex' }, { id: 'maya', kind: 'person' }, { id: 'mochi', kind: 'pet' }]
  assert.deepEqual(humanMembers(members).map(m => m.id), ['alex', 'maya'])
})

