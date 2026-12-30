// node --test test/ (npm test). iPhone: local medicine reminders, the chore nudge and the Focus tag.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { choreNudge, doseReminders, focusTag, localAt, replacedReminders, shouldAskNotifications, type MedicationDay } from '../src/reminderPlans.ts'

const NOW = Date.parse('2026-09-30T15:00:00Z') // a Wednesday
const day: MedicationDay = {
  today: '2026-09-30',
  medications: [
    { id: 'a', times: [{ wake: true, latest: '10:00' }, '08:00', '20:00'], days: [0, 1, 2, 3, 4, 5, 6], endDate: null, dosesLeft: null },
    { id: 'b', times: ['09:00'], days: [3], endDate: null, dosesLeft: null }, // Wednesdays only
    { id: 'c', times: ['07:00'], days: [0, 1, 2, 3, 4, 5, 6], endDate: '2026-09-30', dosesLeft: null }, // ends today
  ],
  days: [{ date: '2026-09-30', doses: [
    { medicationId: 'a', time: 'wake', dueAt: '2026-09-30T20:00:00Z', status: 'upcoming' },
    { medicationId: 'a', time: '08:00', dueAt: '2026-09-30T12:00:00Z', status: 'taken' },
    { medicationId: 'a', time: '20:00', dueAt: '2026-10-01T00:00:00Z', status: 'upcoming' },
  ] }],
}

test("doseReminders: today's upcoming doses at the server's time, then tomorrow's from the schedule", () => {
  const r = doseReminders(day, NOW)
  assert.deepEqual(r.map((d) => `${d.medicationId} ${d.date} ${d.time}`), ['a 2026-09-30 20:00', 'a 2026-10-01 08:00', 'a 2026-10-01 20:00'])
  assert.equal(r[0]!.at, Date.parse('2026-10-01T00:00:00Z'))
  assert.equal(r[1]!.at, localAt('2026-10-01', '08:00'))
})

test('doseReminders: a finished course and a counted one with none left get nothing', () => {
  const r = doseReminders({ ...day, days: [], medications: [{ ...day.medications[1]!, days: [4], dosesLeft: 0 }] }, NOW)
  assert.deepEqual(r, [])
})

test("choreNudge: a chore waiting for a parent's OK isn't left", () => {
  assert.equal(choreNudge([{ id: 'a', title: 'Dishes', memberId: 'maya', completed: false, pending: true }], 'maya'), null)
})

test('choreNudge: Anyone chores require opt-in, keep personal chores, and open the app to choose who did it', () => {
  const shared = { id: 'trash', title: 'Take out trash', memberId: null, completed: false }
  const own = { id: 'bed', title: 'Make bed', memberId: 'maya', completed: false }
  assert.equal(choreNudge([shared], 'maya'), null)
  assert.deepEqual(choreNudge([shared], 'maya', true), { title: '1 chore left today', body: 'Take out trash', choreId: null })
  assert.equal(choreNudge([own, shared], 'maya')?.body, 'Make bed')
  assert.equal(choreNudge([own, shared], 'maya', true)?.body, 'Make bed, Take out trash')
  assert.equal(choreNudge([{ ...shared, completed: true }, { ...shared, pending: true }], 'maya', true), null)
  assert.equal(choreNudge([{ ...own, memberId: 'leo' }], 'maya', true), null)
})

test("choreNudge: the person's chores left; Done only for a single one without an open checklist", () => {
  const c = (id: string, memberId: string | null, extra = {}) => ({ id, title: id, memberId, completed: false, ...extra })
  assert.equal(choreNudge([c('dishes', 'maya'), c('trash', null)], 'sam'), null)
  assert.deepEqual(choreNudge([c('dishes', 'sam'), c('bed', 'sam', { completed: true })], 'sam'), { title: '1 chore left today', body: 'dishes', choreId: 'dishes' })
  assert.equal(choreNudge([c('room', 'sam', { checklist: { total: 3, done: 1 } })], 'sam')?.choreId, null)
  assert.deepEqual(choreNudge([c('a', 'sam'), c('b', 'sam'), c('c', 'sam'), c('d', 'sam')], 'sam'), { title: '4 chores left today', body: 'a, b, c', choreId: null })
})

test('choreNudge: an optional chore (no school today) is never left; a required one is, and so is one from a server without the flag', () => {
  const bed = { id: 'bed', title: 'Make bed', memberId: 'sam', completed: false }
  const reading = { id: 'reading', title: 'Reading', memberId: 'sam', completed: false }
  assert.equal(choreNudge([{ ...reading, optional: true }], 'sam'), null)
  assert.deepEqual(choreNudge([bed, { ...reading, optional: true }], 'sam'), { title: '1 chore left today', body: 'Make bed', choreId: 'bed' })
  assert.deepEqual(choreNudge([bed, { ...reading, optional: false }], 'sam')?.title, '2 chores left today')
  assert.deepEqual(choreNudge([bed, reading], 'sam')?.title, '2 chores left today') // field missing: as before
  assert.equal(choreNudge([{ ...reading, memberId: null, optional: true }], 'sam', true), null) // an Anyone chore too
  // Each day's nudge reads that day's list: required Friday, optional Saturday.
  assert.equal(choreNudge([reading], 'sam')?.choreId, 'reading')
  assert.equal(choreNudge([{ ...reading, optional: true }], 'sam'), null)
})

test('a chore that turns optional after its nudge was set: the refresh cancels the nudge and plans none', () => {
  const reading = { id: 'reading', title: 'Reading', memberId: 'sam', completed: false }
  assert.ok(choreNudge([reading], 'sam')) // set earlier: rem:chore:2026-12-26
  const scheduled = [{ id: 'rem:chore:2026-12-26', person: 'sam' }]
  assert.deepEqual(replacedReminders(scheduled, [], 'sam'), ['rem:chore:2026-12-26']) // the day's read answered: cancelled
  assert.equal(choreNudge([{ ...reading, optional: true }], 'sam'), null) // and not scheduled again
})

test("focusTag: only someone else's event is tagged", () => {
  assert.equal(focusTag(['maya'], 'sam'), 'others')
  assert.equal(focusTag(['maya', 'sam'], 'sam'), undefined)
  assert.equal(focusTag([], 'sam'), undefined)
  assert.equal(focusTag(['maya'], null), undefined)
})

test('shouldAskNotifications: once per install, never after a real no', () => {
  // iPhone's first time, and after a reinstall (iOS forgets the answer; the Keychain keeps the flag)
  assert.equal(shouldAskNotifications({ status: 'undetermined', granted: false, canAskAgain: true }, true), true)
  // Android 13+ says "denied" until it's been asked
  assert.equal(shouldAskNotifications({ status: 'denied', granted: false, canAskAgain: true }, false), true)
  // ...and after one "Don't allow" it could ask again, but doesn't on every launch
  assert.equal(shouldAskNotifications({ status: 'denied', granted: false, canAskAgain: true }, true), false)
  assert.equal(shouldAskNotifications({ status: 'denied', granted: false, canAskAgain: false }, false), false)
  assert.equal(shouldAskNotifications({ status: 'granted', granted: true, canAskAgain: true }, false), false)
})

test('replacedReminders: a read that failed keeps its reminders; a good read replaces them', () => {
  const ids = (xs: string[]) => xs
  const scheduled = [
    { id: 'rem:ev1:2026-12-24T15:00:00Z:30' }, { id: 'rem:med:m1:2026-12-24:08:00', person: 'alex' },
    { id: 'rem:chore:2026-12-25', person: 'alex' }, { id: 'snz:rem:med:m1:2026-12-24:08:00', person: 'alex' }, { id: 'cook:1' },
  ]
  // Every read answered: everything of Kinwall's is replaced (a dose taken, removed or medicines off goes).
  assert.deepEqual(replacedReminders(scheduled, [], 'alex'), ids(['rem:ev1:2026-12-24T15:00:00Z:30', 'rem:med:m1:2026-12-24:08:00', 'rem:chore:2026-12-25']))
  // The medicine read failed: "Time for your medicine" stays scheduled.
  assert.deepEqual(replacedReminders(scheduled, ['rem:med:'], 'alex'), ['rem:ev1:2026-12-24T15:00:00Z:30', 'rem:chore:2026-12-25'])
  // Whose phone it is couldn't be read: neither the medicine nor the chore nudge goes.
  assert.deepEqual(replacedReminders(scheduled, ['rem:med:', 'rem:chore:'], undefined), ['rem:ev1:2026-12-24T15:00:00Z:30'])
  // One day's chores failed: only that day's nudge stays.
  assert.deepEqual(replacedReminders(scheduled, ['rem:chore:2026-12-25'], 'alex'), ['rem:ev1:2026-12-24T15:00:00Z:30', 'rem:med:m1:2026-12-24:08:00'])
  // The phone is now someone else's: the last person's medicine goes even though the read failed.
  assert.deepEqual(replacedReminders(scheduled, ['rem:med:'], 'sam'), ['rem:ev1:2026-12-24T15:00:00Z:30', 'rem:med:m1:2026-12-24:08:00', 'rem:chore:2026-12-25'])
  // Scheduled by an earlier build (no person noted): kept while the read fails, replaced once it answers.
  const older = [{ id: 'rem:med:m1:2026-12-24:08:00' }]
  assert.deepEqual(replacedReminders(older, ['rem:med:'], 'alex'), [])
  assert.deepEqual(replacedReminders(older, [], 'alex'), ['rem:med:m1:2026-12-24:08:00'])
})
