// iPhone: the medicine reminders and chore nudge the app schedules on the device (src/reminders.ts),
// since it can't receive the server's web push. Only on a person's own device, like the server's.
// No React Native imports, so test/reminderPlans.test.ts runs it under plain node.

/** GET /api/members/{id}/medications?days=1: today's doses (with their status) and the schedules. */
export type MedicationDay = {
  today: string
  medications: { id: string; times: (string | { wake: true; latest: string })[]; days: number[]; endDate: string | null; dosesLeft: number | null }[]
  days: { date: string; doses: { medicationId: string; time: string; dueAt: string; status: string }[] }[]
}
export type DoseReminder = { medicationId: string; date: string; time: string; at: number }

const addDays = (date: string, n: number) => new Date(Date.parse(`${date}T12:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10)

/** Today's doses still to come (the server's own times), then tomorrow's from the schedules.
 * "When I start my day" doses are left out: they're due whenever the day starts, which the device
 * can't know ahead. */
export function doseReminders(h: MedicationDay, now: number): DoseReminder[] {
  const out: DoseReminder[] = []
  for (const day of h.days.filter((d) => d.date === h.today)) {
    for (const d of day.doses) {
      const at = Date.parse(d.dueAt)
      if (d.status === 'upcoming' && d.time !== 'wake' && at > now) out.push({ medicationId: d.medicationId, date: day.date, time: d.time, at })
    }
  }
  const tomorrow = addDays(h.today, 1)
  const weekday = new Date(`${tomorrow}T12:00:00Z`).getUTCDay()
  const [y, mo, dd] = tomorrow.split('-').map(Number) as [number, number, number]
  for (const m of h.medications) {
    if (!m.days.includes(weekday) || (m.endDate && tomorrow > m.endDate) || m.dosesLeft === 0) continue
    for (const t of m.times) {
      if (typeof t !== 'string') continue
      const [hh, mm] = t.split(':').map(Number) as [number, number]
      // ponytail: the device's timezone, not the household's (as for all-day events); differs only when the phone travels.
      out.push({ medicationId: m.id, date: tomorrow, time: t, at: new Date(y, mo - 1, dd, hh, mm).getTime() })
    }
  }
  return out
}

/** GET /api/chores/day. `pending`: ticked from the widgets' key and waiting for a parent's OK (not
 * `completed`, no points yet); missing from servers older than approvals. `optional`: only required
 * on school days and this day has none, so it can be ticked but is never left; missing otherwise. */
export type ChoreDay = { id: string; title: string; emoji?: string | null; memberId: string | null; completed: boolean; pending?: boolean; optional?: boolean; checklist?: { total: number; done: number } | null }
export type ChoreNudge = { title: string; body: string; choreId: string | null }

/** A daily nudge for personal chores and, only when opted in, Anyone chores.
 * Done only fits one personal chore without an open checklist. Shared chores open the app to
 * choose who did it. */
export function choreNudge(chores: ChoreDay[], person: string, includeAnyone = false): ChoreNudge | null {
  const mine = chores.filter((c) => (c.memberId === person || (includeAnyone && c.memberId === null)) && !c.completed && !c.pending && !c.optional) // waiting for an OK, or optional today, isn't left
  if (mine.length === 0) return null
  const one = mine.length === 1 && mine[0]!.memberId === person && !(mine[0]!.checklist && mine[0]!.checklist.done < mine[0]!.checklist.total) ? mine[0]!.id : null
  return { title: `${mine.length} chore${mine.length === 1 ? '' : 's'} left today`, body: mine.slice(0, 3).map((c) => c.title).join(', '), choreId: one }
}

/** The Kinwall Focus filter's "Only my reminders" hides an event reminder tagged "others":
 * someone else's event. Family events (nobody tagged) and a shared device's are never hidden. */
export const focusTag = (memberIds: string[] | undefined, person: string | null) =>
  person && memberIds?.length && !memberIds.includes(person) ? 'others' : undefined

/** "07:30" on a local YYYY-MM-DD, as a time. */
export function localAt(date: string, hhmm: string): number {
  const [y, mo, d] = date.split('-').map(Number) as [number, number, number]
  const [h, m] = hhmm.split(':').map(Number) as [number, number]
  return new Date(y, mo - 1, d, h, m).getTime()
}

/** Whether to show the system's notification prompt (src/reminders.ts requestPermission). Android
 * 13+ reports "denied" until it has asked, so "undetermined" alone never asked there; `asked`
 * (kept on this device) stops it asking again on every launch after a "Don't allow". */
export function shouldAskNotifications(p: { status: string; granted: boolean; canAskAgain: boolean }, asked: boolean): boolean {
  if (p.granted) return false
  return p.status === 'undetermined' || (p.canAskAgain && !asked)
}

/** The scheduled reminders a refresh cancels and plans again: all of Kinwall's (`rem:`), except
 * those whose read failed this time (`failed`: identifier prefixes). Those stay as they were, so a
 * read that didn't answer never silently drops a "Time for your medicine"; a read that answered
 * still takes away a dose that's taken, removed or off. A kept one must be for this phone's person
 * (`person`, undefined when that read failed too): another person's goes. One scheduled by an
 * earlier build, which didn't note the person, stays until a read answers. */
export function replacedReminders(scheduled: { id: string; person?: unknown }[], failed: string[], person?: string | null): string[] {
  const kept = (r: { id: string; person?: unknown }) => failed.some((p) => r.id.startsWith(p)) && (person === undefined || r.person === undefined || r.person === person)
  return scheduled.filter((r) => r.id.startsWith('rem:') && !kept(r)).map((r) => r.id)
}
