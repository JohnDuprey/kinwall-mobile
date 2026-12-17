import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { RoutineFlow, type RoutineNative, type RoutineStatus } from '../src/routineFlow.ts'

const state = () => ({ enabled: true, appMode: 'selected', locked: true, checkedAt: new Date().toISOString(), validUntil: new Date(Date.now() + 3600000).toISOString() })
const packet = (n: number) => ({ data: btoa(`opaque-selection-${n}`), selectedApps: n, selectedCategories: 0, allowedApps: 1 })

test('cold background refresh recovers only the paired child and uses the ordinary authenticated flow', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.status({ authorized: true, memberId: 'maya', server: baseURL })
  f.saved.set('maya', { ...packet(2), revision: 1 })
  await f.flow.backgroundRefresh(async () => ({ baseURL, key: 'maya' }), baseURL)
  assert.equal(f.imported[0].id, 'maya')
  assert.equal(f.applied[0].locked, true)
  assert.equal(f.reports.at(-1).appliedRevision, 1)
  assert.deepEqual(f.authorizations, [], 'background work must never show Apple authorization')
})

test('background hints cannot select another server or replace the active sign-in', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.status({ authorized: true, memberId: 'maya', server: baseURL, hasAppChoices: true })
  await f.flow.backgroundRefresh(async () => ({ baseURL, key: 'maya' }), 'https://other.invalid')
  assert.deepEqual(f.applied, [])
  f.flow.setConnection({ baseURL, key: 'parent' })
  await f.flow.backgroundRefresh(async () => { assert.fail('must use the active connection') }, baseURL)
  assert.deepEqual(f.applied, [])
  f.flow.setConnection(null, true)
  await f.flow.backgroundRefresh(async () => { assert.fail('demo must never recover a real credential') })
  assert.deepEqual(f.applied, [])
})

test('sign-in changes while loading a background credential discard that old credential', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  let finish!: (value: { baseURL: string; key: string }) => void
  const pending = f.flow.backgroundRefresh(() => new Promise(resolve => { finish = resolve }))
  f.flow.setConnection({ baseURL, key: 'parent' })
  finish({ baseURL, key: 'maya' })
  await pending
  assert.deepEqual(f.applied, [])
  assert.deepEqual(f.reports, [])
})

test('explicit sign-out cancels background credential recovery even before a connection exists', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.status({ authorized: true, memberId: 'maya', server: baseURL, hasAppChoices: true })
  let finish!: (value: { baseURL: string; key: string }) => void
  const pending = f.flow.backgroundRefresh(() => new Promise(resolve => { finish = resolve }))
  f.flow.setConnection(null)
  finish({ baseURL, key: 'maya' })
  await pending
  assert.deepEqual(f.applied, [])
  assert.deepEqual(f.reports, [])
})
function fixture() {
  const saved = new Map<string, any>(), reports: any[] = [], applied: any[] = [], imported: any[] = [], authorizations: string[] = []
  let status: RoutineStatus = { simulator: false, authorized: false, selected: 0, locked: false, memberId: '', appliedRevision: 0 }
  let pick = packet(2)
  let policy: Record<string, unknown> = {}
  let enrolled = true
  const native: RoutineNative = {
    status: async () => ({ ...status }),
    authorize: async (id, server) => { authorizations.push(id); status = { ...status, authorized: true, memberId: id, server }; return { ...status } },
    choose: async () => pick,
    importSelection: async (id, server, data, revision) => { imported.push({ id, server, data, revision }); status = { ...status, memberId: id, server, appliedRevision: revision, hasAppChoices: true }; return { ...status } },
    apply: async json => { applied.push(JSON.parse(json)); status = { ...status, locked: JSON.parse(json).locked }; return { ...status } },
  }
  const flow = new RoutineFlow({ native, identity: async c => c.key === 'parent' ? { scope: 'admin', owner: null } : { scope: 'display', owner: c.key },
    request: async (_c, method, path, body?: any) => {
      const id = path.split('/')[2]
      if (path.endsWith('/apps')) {
        if (method === 'GET') return saved.get(id) ?? { revision: 0, data: null }
        const row = { ...body, revision: (saved.get(id)?.revision ?? 0) + 1 }; saved.set(id, row); return row
      }
      if (path.endsWith('/device') && method === 'GET') return { enrolled }
      if (path.endsWith('/device')) { reports.push({ id, ...body }); return { ok: true } }
      return { ...state(), enrolled, enrollmentRevision: 1, ...policy }
    },
  })
  return { flow, native, saved, reports, applied, imported, authorizations, enrollment: (value: boolean) => { enrolled = value }, policy: (next: Record<string, unknown>) => { policy = next }, pick: (n: number) => { pick = packet(n) }, status: (next: Partial<RoutineStatus>) => { status = { ...status, ...next } } }
}

test('all-app mode enforces without a saved picker selection and follows the server unlock decision', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.status({ authorized: true, memberId: 'maya', server: baseURL })
  f.flow.setConnection({ baseURL, key: 'maya' })
  f.policy({ appMode: 'all' })
  assert.equal((await f.flow.sync('maya')).awaitingSelection, false)
  assert.equal(f.applied[0].appMode, 'all')
  assert.equal(f.applied[0].locked, true)
  assert.equal(f.reports.at(-1).locked, true)
  f.policy({ appMode: 'all', locked: false })
  await f.flow.sync('maya')
  assert.equal(f.applied[1].locked, false)
  assert.deepEqual(f.imported, [], 'blocking all apps needs no fabricated Apple tokens')
})

test('turning routine mode off clears restrictions even without saved app choices', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.status({ authorized: true, memberId: 'maya', server: baseURL, locked: true })
  f.flow.setConnection({ baseURL, key: 'maya' })
  f.policy({ enabled: false })
  assert.equal((await f.flow.sync('maya')).awaitingSelection, false)
  assert.equal(f.applied[0].enabled, false)
  assert.equal(f.applied[0].locked, false)
})

test('parent selection does not request child authorization or restrict the parent phone; choices stay per child', async () => {
  const f = fixture(); f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'parent' })
  const maya = await f.flow.choose('maya'); f.pick(4); await f.flow.choose('leo')
  assert.equal(f.saved.get('maya').selectedApps, 2)
  assert.equal(f.saved.get('leo').selectedApps, 4)
  assert.equal((maya as any).data, undefined, 'Apple tokens never reach the web bridge')
  assert.deepEqual(f.authorizations, [])
  assert.deepEqual(f.applied, [])
  assert.deepEqual(f.imported, [])
  await f.flow.sync('maya')
  assert.deepEqual(f.applied, [])
})

test('a paired child authorizes, receives only its own selection, applies the server decision and acknowledges it', async () => {
  const f = fixture(); const baseURL = 'https://our-family.kinwall.family'
  f.flow.setConnection({ baseURL, key: 'parent' }); await f.flow.choose('maya'); f.pick(4); await f.flow.choose('leo')
  f.flow.setConnection({ baseURL, key: 'maya' }); await f.flow.authorize('maya')
  assert.deepEqual(f.authorizations, ['maya'])
  assert.equal(f.imported[0].data, packet(2).data)
  assert.equal(f.imported[0].id, 'maya')
  assert.equal(f.applied[0].locked, true)
  assert.equal(f.reports.at(-1).appliedRevision, 1)
  await assert.rejects(f.flow.choose('leo'), /grown-up/)
  await assert.rejects(f.flow.authorize('leo'), /own/)
  await assert.rejects(f.flow.sync('leo'), /own/)
})

test('unauthorized child and a newly authorized child without saved app choices do not claim enforcement', async () => {
  const f = fixture(); f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'maya' })
  await f.flow.sync('maya')
  assert.equal(f.reports.at(-1).authorized, false)
  assert.equal(f.applied.length, 0)
  const status = await f.flow.authorize('maya')
  assert.equal(status.awaitingSelection, true)
  assert.equal(f.applied.length, 0)
})

test('a parent changing sign-in while the picker is open cannot save into either family', async () => {
  const f = fixture(); f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'parent' })
  let finish!: (value: ReturnType<typeof packet>) => void
  let opened!: () => void
  const ready = new Promise<void>(r => { opened = r })
  f.native.choose = async () => { opened(); return new Promise(r => { finish = r }) }
  const pending = f.flow.choose('maya'); await ready
  f.flow.setConnection({ baseURL: 'https://other.kinwall.family', key: 'parent' }); finish(packet(9))
  await assert.rejects(pending, /Sign-in changed/)
  assert.equal(f.saved.size, 0)
})

test('child binding prevents another family or child from applying saved tokens', async () => {
  const f = fixture(); f.status({ authorized: true, memberId: 'leo', server: 'https://our-family.kinwall.family' })
  f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'maya' })
  await assert.rejects(f.flow.sync('maya'), /different child/)
  f.status({ memberId: 'maya', server: 'https://other.kinwall.family' })
  await assert.rejects(f.flow.sync('maya'), /different family/)
  assert.equal(f.applied.length, 0)
})

test('a concurrent sync request for another child is checked after the active request', async () => {
  const f = fixture(); f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'maya' })
  let ready!: () => void, finish!: () => void
  const started = new Promise<void>(resolve => { ready = resolve })
  const original = f.native.status
  f.native.status = async () => { ready(); await new Promise<void>(resolve => { finish = resolve }); f.native.status = original; return original() }
  const first = f.flow.sync('maya'); await started
  const other = f.flow.sync('leo')
  const rejected = assert.rejects(other, /own routine/)
  finish(); await first; await rejected
})

test('cancelling the guardian picker preserves saved choices', async () => {
  const f = fixture(); f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'parent' })
  await f.flow.choose('maya')
  const before = structuredClone(f.saved.get('maya'))
  f.native.choose = async () => ({ cancelled: true })
  assert.equal((await f.flow.choose('maya')).cancelled, true)
  assert.deepEqual(f.saved.get('maya'), before)
})

test('a parent unenrollment command clears only the authenticated child device before importing or enforcing', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.status({ authorized: true, memberId: 'maya', server: baseURL, locked: true })
  f.enrollment(false)
  const removed: string[] = []
  f.native.unenroll = async (id, server) => { removed.push(id); return { simulator: false, authorized: false, selected: 0, locked: false, memberId: id, server } }
  f.flow.setConnection({ baseURL, key: 'maya' })
  const status = await f.flow.sync('maya')
  assert.deepEqual(removed, ['maya'])
  assert.equal(status.enrolled, false)
  assert.equal(status.authorized, false)
  assert.equal(status.locked, false)
  assert.deepEqual(f.applied, [])
  assert.deepEqual(f.imported, [])
  assert.equal(f.reports.at(-1).authorized, false)
  assert.equal(f.reports.at(-1).enrollmentRevision, 1)
  await assert.rejects(f.flow.authorize('maya'), /grown-up.*enroll/i)
  assert.deepEqual(f.authorizations, [])
  f.flow.setConnection({ baseURL, key: 'parent' })
  await f.flow.sync('maya')
  assert.deepEqual(removed, ['maya'], 'a parent phone is never unenrolled by the child flow')
})

test('older servers retain their report contract without enrollment metadata', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.policy({ enrolled: undefined, enrollmentRevision: undefined, appMode: 'all' })
  f.status({ authorized: true, memberId: 'maya', server: baseURL })
  f.flow.setConnection({ baseURL, key: 'maya' })
  await f.flow.sync('maya')
  assert.equal(f.applied.length, 1)
  assert.equal('enrollmentRevision' in f.reports.at(-1), false)
})
test('malformed enrollment metadata cannot remove management or apply a policy', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.policy({ enrolled: false, enrollmentRevision: 'invalid' })
  f.status({ authorized: true, memberId: 'maya', server: baseURL, locked: true })
  let removed = false
  f.native.unenroll = async () => { removed = true; throw new Error('must not be called') }
  f.flow.setConnection({ baseURL, key: 'maya' })
  await assert.rejects(f.flow.sync('maya'), /enrollment could not be read/)
  assert.equal(removed, false)
  assert.deepEqual(f.applied, [])
  assert.deepEqual(f.reports, [])
})

test('re-enrollment waits for fresh app choices after Apple invalidates the old selection', async () => {
  const f = fixture(), baseURL = 'https://our-family.kinwall.family'
  f.policy({ appChoicesAfterRevision: 1 })
  f.status({ authorized: true, memberId: 'maya', server: baseURL })
  f.saved.set('maya', { ...packet(1), revision: 1 })
  f.flow.setConnection({ baseURL, key: 'maya' })
  assert.equal((await f.flow.sync('maya')).awaitingSelection, true)
  assert.deepEqual(f.imported, [])
  assert.deepEqual(f.applied, [])
  f.saved.set('maya', { ...packet(2), revision: 2 })
  assert.equal((await f.flow.sync('maya')).awaitingSelection, false)
  assert.equal(f.imported[0].revision, 2)
  assert.equal(f.applied.length, 1)
})

function demoFixture(answer: 'approve' | 'decline' | 'fail', start: Partial<RoutineStatus> = {}) {
  const f = fixture(), calls: string[] = [], applied: any[] = []
  let approved = false, demoLocked = false
  f.status(start)
  // pause(name): the next call of that native method waits until released, to end the demo mid-flight.
  const paused = new Map<string, { reached: () => void; release: Promise<void> }>()
  const gate = async (name: string) => { const p = paused.get(name); if (p) { paused.delete(name); p.reached(); await p.release } }
  const pause = (name: string) => {
    let reached!: () => void, release!: () => void
    const at = new Promise<void>(r => { reached = r }), done = new Promise<void>(r => { release = r })
    paused.set(name, { reached, release: done })
    return { at, release }
  }
  const demo = () => ({ simulator: false, demo: true, authorized: approved, selected: 0, locked: demoLocked, memberId: '' })
  const status = f.native.status
  Object.assign(f.native, {
    status: async () => { await gate('status'); return status() },
    demoStatus: async () => { await gate('demoStatus'); return demo() },
    demoAuthorize: async () => { calls.push('authorize'); await gate('demoAuthorize'); if (answer === 'fail') throw new Error('Apple said no'); approved = answer === 'approve'; return demo() },
    demoChoose: async (_mode: string, _websites: boolean, preview: boolean) => { calls.push(preview ? 'sample sheet' : 'apple picker'); await gate('demoChoose'); return packet(3) },
    demoApply: async (json: string) => { calls.push('apply'); applied.push(JSON.parse(json)); demoLocked = JSON.parse(json).locked; return demo() },
    demoClear: async () => { calls.push('clear'); approved = false; demoLocked = false },
  })
  f.flow.setConnection(null, true)
  return { ...f, calls, demoApplied: applied, pause }
}
/** The kinwall repo's demo routine for Maya (web/src/mock-routine.ts, run in node): with bonus Free time,
 * after a grown-up taps End now, and with every chore done. Times move to now so the decision is fresh. */
const mockStates = JSON.parse(readFileSync(new URL('./demoRoutine.fixture.json', import.meta.url), 'utf8')) as Record<'bonus' | 'ended' | 'done', Record<string, unknown>>
function fresh(state: Record<string, unknown>) {
  const shift = Date.now() - Date.parse(state.checkedAt as string)
  return JSON.parse(JSON.stringify(state), (_k, v) => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}T[\d:.]+Z$/.test(v) ? new Date(Date.parse(v) + shift).toISOString() : v)
}

test('the demo on a real device asks Apple for individual approval, then applies the sample decision only with the demo store', async () => {
  const f = demoFixture('approve')
  const before = await f.flow.sync('m3', state())
  assert.deepEqual([before.demo, before.authorized, before.preview], [true, false, false], 'the walkthrough starts at Approve')
  assert.deepEqual(f.demoApplied, [], 'nothing is enforced before Apple approves')
  const authorized = await f.flow.authorize('m3', state())
  assert.deepEqual(f.calls.filter(call => call !== 'apply'), ['authorize'])
  assert.equal(authorized.authorized, true)
  assert.equal(authorized.demo, true)
  assert.equal(authorized.preview, false)
  assert.equal(f.demoApplied[0].locked, true, 'Maya has chores left')
  const chosen = await f.flow.choose('m3', state())
  assert.deepEqual(f.calls.filter(call => call !== 'apply'), ['authorize', 'apple picker'])
  assert.equal(chosen.selectionSaved, true)
  assert.equal((chosen as any).data, undefined, 'Apple tokens never reach the web bridge')
  assert.equal((await f.flow.sync('m3', { ...state(), locked: false })).locked, false, 'chores done unlocks')
  await f.flow.sync('m4', state())
  assert.equal(f.demoApplied.length, 3, 'only the child this device plays is enforced')
  assert.deepEqual([f.applied, f.imported, f.authorizations, f.reports], [[], [], [], []], 'nothing of a real family is used')
})

test('choosing apps first in the demo asks Apple, and other sample children get the sample sheet', async () => {
  const f = demoFixture('approve')
  await f.flow.choose('m3', state())
  await f.flow.choose('m4', state())
  assert.deepEqual(f.calls.filter(call => call !== 'apply'), ['authorize', 'apple picker', 'sample sheet'])
})

for (const answer of ['decline', 'fail'] as const) test(`the demo falls back to the sample sheet when Apple approval is ${answer === 'decline' ? 'declined' : 'unavailable'}`, async () => {
  const f = demoFixture(answer)
  const status = await f.flow.authorize('m3', state())
  assert.equal(status.error, undefined)
  assert.equal(status.preview, true)
  assert.equal(status.hasAppChoices, false)
  const chosen = await f.flow.choose('m3', state())
  assert.equal(chosen.selectionSaved, true)
  assert.equal(chosen.hasAppChoices, true, 'the walkthrough moves on to the child')
  assert.deepEqual(f.calls, ['authorize', 'sample sheet'], 'no second prompt, and no error')
  await f.flow.sync('m3', state())
  assert.deepEqual(f.demoApplied, [], 'nothing is blocked in the sample preview')
})

test('leaving the demo clears its restrictions and choices, and a real family is untouched', async () => {
  const f = demoFixture('approve', { authorized: true, memberId: 'maya', server: 'https://our-family.kinwall.family', locked: true })
  await f.flow.choose('m3', state())
  await f.flow.leaveDemo()
  assert.equal(f.calls.at(-1), 'clear')
  assert.deepEqual([f.applied, f.imported, f.reports], [[], [], []])
  f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'maya' })
  f.saved.set('maya', { ...packet(2), revision: 1 })
  await f.flow.sync('maya')
  assert.equal(f.applied[0].locked, true, 'the family flow is the same after the demo')
  assert.equal(f.demoApplied.length, 1)
})

test('the simulator demo keeps its preview flow and the walkthrough approve step does not error', async () => {
  const f = fixture()
  f.status({ simulator: true, authorized: true })
  f.flow.setConnection(null, true)
  const status = await f.flow.authorize('m3', state())
  assert.equal(status.role, 'parent')
  assert.equal(f.applied[0].locked, true)
})

test('the demo enforces the real demo routine: bonus Free time, End now, then chores done', async () => {
  for (const withStart of [true, false]) {
    const f = demoFixture('approve'), state = (name: 'bonus' | 'ended' | 'done') => { const s = fresh(mockStates[name]); if (!withStart) delete s.start; return s }
    const bonus = state('bonus')
    await f.flow.authorize('m3', bonus)
    await f.flow.choose('m3', bonus)
    assert.equal(f.demoApplied.at(-1).locked, false, 'open during bonus Free time')
    assert.equal(f.demoApplied.at(-1).bonusUntil, bonus.bonus.until, 'and paused again when it ends')
    assert.equal((await f.flow.sync('m3', state('ended'))).locked, true, 'End now pauses the apps')
    assert.equal((await f.flow.sync('m3', state('done'))).locked, false, 'finished chores unlock them')
    assert.equal(f.demoApplied.length, 4, withStart ? 'current demo' : 'a demo built before start was sent')
  }
})

const leaveAndSwitch = async (f: ReturnType<typeof demoFixture>) => {
  await f.flow.leaveDemo()
  f.flow.setConnection({ baseURL: 'https://our-family.kinwall.family', key: 'maya' })
}
for (const stage of ['status', 'demoStatus', 'demoAuthorize', 'demoChoose'] as const) test(`leaving the demo while choosing apps waits at ${stage}: nothing opens or applies afterwards`, async () => {
  const f = demoFixture('approve', { authorized: true, memberId: 'maya', server: 'https://our-family.kinwall.family' }), hold = f.pause(stage)
  const choosing = f.flow.choose('m3', fresh(mockStates.ended))
  await hold.at
  await leaveAndSwitch(f)
  const cleared = f.calls.length
  hold.release()
  await assert.rejects(choosing, /demo ended/)
  assert.deepEqual(f.calls.slice(cleared).filter(call => call !== 'authorize'), [], 'no picker or apply after the demo was cleared')
  assert.deepEqual(f.demoApplied, [])
})
for (const stage of ['status', 'demoStatus', 'demoAuthorize'] as const) test(`leaving the demo while approving or syncing waits at ${stage}: no demo shield afterwards`, async () => {
  const f = demoFixture('approve')
  if (stage === 'demoAuthorize') {
    const hold = f.pause(stage), approving = f.flow.authorize('m3', fresh(mockStates.ended))
    await hold.at; await leaveAndSwitch(f); hold.release()
    await assert.rejects(approving, /demo ended/)
  } else {
    await f.flow.authorize('m3', fresh(mockStates.bonus))
    const before = f.demoApplied.length, hold = f.pause(stage), syncing = f.flow.sync('m3', fresh(mockStates.ended))
    await hold.at; await leaveAndSwitch(f); hold.release()
    await assert.rejects(syncing, /demo ended/)
    assert.equal(f.demoApplied.length, before)
  }
  assert.ok(!f.calls.slice(f.calls.lastIndexOf('clear')).includes('apply'), 'no demo shield after the demo was cleared')
  assert.deepEqual(f.applied, [], 'the family flow never received the sample decision')
})
