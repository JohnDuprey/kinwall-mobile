import { type EventActivity } from './eventActivities'
import { ActivityPushRetries } from './activityPushRetries'
import * as SecureStore from 'expo-secure-store'
import { Platform } from 'react-native'
import KinwallNative, { type ActivityToken } from '../modules/kinwall-native'
import { api, ApiError, type Connection } from './api'
import { type LeaveByEvent, type LeaveByPerson, leaveByAlarms } from './leaveBy'
import { registerGatewayPush, revokeGatewayToken } from './pushGateway'
import type { PushStatus } from './pushGatewayRegistration'
import { activityPushPreferences, activityPushReady, activityPushWanted, endsOnServer, registerActivityPush, retireActivityPush } from './activityPushPreferences'
import { onGrantRevoked, widgetConnection } from './sharedKey'

// The Live Activities on iPhone (modules/kinwall-native/ios/LiveActivities.swift draws nothing
// itself; targets/widgets/LiveActivities.swift does): the web app says what to show
// (web/src/native.ts tellAppActivity in the kinwall repo) and WebShell hands it over here. On
// Android the same messages show ongoing notifications (modules/kinwall-native/android Countdowns.kt).

const KINDS = ['cooking', 'shopping', 'leaveBy', 'medication', 'event']
type Colors = { bg: string; fg: string; accent: string } | null

export function showActivity(kind: unknown, payload: unknown, colors: Colors) {
  if (!KinwallNative || typeof kind !== 'string' || !KINDS.includes(kind) || !payload || typeof payload !== 'object') return
  KinwallNative.activitySet(kind, JSON.stringify(payload), colors).catch(() => {}) // a payload the app can't read shows nothing
}
export function endActivity(kind: unknown) {
  if (typeof kind === 'string' && KINDS.includes(kind)) KinwallNative?.activityEnd(kind).catch(() => {})
}
/** Sign-out: nothing of this household stays on the Lock Screen (on Android, no leave-by alarm either). */
export const endAllActivities = () => { KinwallNative?.activityEnd(null).catch(() => {}); KinwallNative?.eventSchedule?.('[]').catch(()=>{}); SecureStore.deleteItemAsync(OWNER).catch(() => {}) }
/** Ones whose time passed while the app was closed. */
export const endStaleActivities = () => { KinwallNative?.activityEndStale().catch(() => {}) }

/** For the page (window.kinwallNative.liveActivities): allowed in iPhone Settings, or on Android
 * notifications and the "Timers and countdowns" channel on. */
export function activitiesEnabled(): boolean | null {
  try { return KinwallNative ? KinwallNative.activitiesEnabled() : null } catch { return null }
}

// With Apple push (a paid team, docs/PLAN.md) the app gets tokens for the server, which then starts
// leave-by and medicine activities while the app is closed and ends them on time. They're registered with the
// key the page is signed in with (the server keeps them per device), never in the demo, and the
// push-to-start token only while this device wants travel or medicine activities and has permission.
let device: Connection | null = null
let eventsWanted = false
let followedPlans:EventActivity[]=[]
let leaveByWanted = false
let medicineWanted: unknown = null
let allowed = true
let preferences = activityPushPreferences(false, null)
let revision = 0
let start: ActivityToken | null = null
const updates = new Map<string, ActivityToken>()
const activityPushRetries = new ActivityPushRetries()
let pushQueue: Promise<unknown> = Promise.resolve()
const put = (t: ActivityToken, c = device) => {
  const version = revision, prefs = { ...preferences }
  // The widgets' key (flush) speaks for this device only until the page signs in.
  const current = () => (device === c || (!device && endsOnServer(t))) && (t.kind === 'start'
    ? version === revision && activityPushWanted(preferences)
    : !t.endsAt || Date.parse(t.endsAt) > Date.now())
  return activityPushRetries.register(`${t.kind}:${t.activity ?? ''}`, valid => {
    pushQueue = pushQueue.catch(() => {}).then(async () => {
      if (!c || !valid()) return
      const encryption = await KinwallNative?.pushEncryption?.(true).catch(() => null) ?? null
      if (!valid()) return
      const result = await registerActivityPush(t, prefs, body => registerGatewayPush<PushStatus>(c, 'api/live-activities/tokens', { ...body, encryption }, t.kind === 'start' ? 'liveactivity-start' : 'liveactivity-update', valid), error => error instanceof ApiError && error.status === 400)
      if (!activityPushReady(result, encryption)) throw new Error('Activity push is not ready')
      if (t.kind === 'update' && updates.get(t.activity ?? '') === t) updates.delete(t.activity ?? '')
    })
    return pushQueue.then(() => {})
  }, current)
}
const flush = () => {
  if (!device) { // woken by iOS for a card the server started: the page isn't signed in yet
    const early = [...updates.values()].filter(t => endsOnServer(t) && Date.parse(t.endsAt!) > Date.now())
    if (early.length) widgetConnection().then(w => { if (w && !device) for (const t of early) void put(t, w) }, () => {})
    return
  }
  if (start && activityPushWanted(preferences)) put(start)
  for (const [activity, token] of updates) {
    if (token.endsAt && Date.parse(token.endsAt) <= Date.now()) updates.delete(activity)
    else void put(token)
  }
}
onGrantRevoked(server => { if (device?.baseURL === server) flush() })
export function setActivityDevice(c: Connection | null) {
  if (!c || (device && device.baseURL !== c.baseURL)) {
    if (device) retireDevice(device)
    updates.clear(); eventsWanted = false; followedPlans=[]; leaveByWanted = false; medicineWanted = null
    preferences = activityPushPreferences(false,null); revision++
  }
  device = c; flush()
}
function retireDevice(previous: Connection) {
  activityPushRetries.clear()
  updates.clear()
  const token = start?.token
  pushQueue = retireActivityPush(pushQueue,
    async () => { // 10 s: a later sign-in's registrations queue behind this
      const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), 10_000)
      try { return await api(previous.baseURL,previous.key,'DELETE','api/live-activities/tokens',{},ctl.signal) } finally { clearTimeout(timer) }
    },
    () => token ? revokeGatewayToken(previous.baseURL,token,'liveactivity-start') : Promise.resolve())
}
/** Sign-out: stops at once; the promise is the queued server cleanup, which needs the old sign-in
 * to still authorize it (src/session.ts revokes the OAuth grant only after it). */
export async function clearActivityPush() { setActivityDevice(null); await pushQueue }
function syncActivityPreferences() {
  const next = activityPushPreferences(leaveByWanted,medicineWanted,allowed,eventsWanted)
  if (JSON.stringify(next) === JSON.stringify(preferences)) return
  const wasWanted = activityPushWanted(preferences)
  preferences = next; revision++
  if (wasWanted && !activityPushWanted(next) && device) {
    // Revoke after in-flight registration, before any later re-enable is queued.
    retireDevice(device)
  }
  flush()
}
export function setLeaveByPush(on: boolean) { leaveByWanted = on; syncActivityPreferences() }
export function setMedicineActivityPush(value: unknown) { medicineWanted = value; syncActivityPreferences() }
export function setActivityPushAllowed(on: boolean) { allowed = on; syncActivityPreferences() }
export function retryBlockedActivityPush() { if (allowed) void activityPushRetries.retryBlocked() }
const activityToken = (t: ActivityToken) => { if (t.kind === 'start') start = t; else updates.set(t.activity ?? '', t); flush() }
KinwallNative?.addListener('activityToken', activityToken)
for (const token of KinwallNative?.activityPushTokens?.() ?? []) activityToken(token)

/** Debug builds only: a sample medicine Live Activity (family.kinwall.app:/open?debug=medication),
 * in the shape the web app sends. The demo family's Sam, never real data. */
export function showSampleMedication() {
  if (!__DEV__) return
  const now = Date.now()
  showActivity('medication', { medicationId: 'med1', date: new Date(now).toISOString().slice(0, 10), time: '12:00', memberName: 'Sam', label: "Sam's medicine", headline: "Time for Sam's medicine", dueAt: new Date(now - 5 * 60_000).toISOString(), windowEndsAt: new Date(now + 2 * 3600_000).toISOString(), stage: 'due' }, null)
}

/** Debug builds only: a sample cooking timer (family.kinwall.app:/open?debug=cooking), a long
 * recipe name and a 90-second timer that rings, in the shape the web app sends. */
export function showSampleCooking() {
  if (!__DEV__) return
  // A range (web/src/liveActivity.ts): a soft check at 1 minute, the end at 1.5.
  const check = Date.now() + 60_000, at = check + 30_000, recipe = 'Thai Coconut Curry with Crispy Tofu', body = `${recipe} · Step 3 · Finish Filling`
  showActivity('cooking', {
    recipe, timer: 'Rice', step: 'Step 3 · Finish Filling', endsAt: at, done: false, more: 0,
    alarms: [{ at, title: "Time's up: Rice", body }], checks: [{ at: check, title: 'Check it: Rice', body }],
    check: { at: check, before: 'Check at 1:00', after: 'Check now · up to 0:30 more' },
  }, null)
}

// Android, with no push: the leave-by and start-prep countdowns are scheduled ahead as exact alarms
// from the event list the reminders fetch (src/reminders.ts), on every sync and background refresh,
// so they show with the app closed. They're this device's person's (GET /api/me with the page's
// key: the owner an admin set; the widgets' key may not carry it, so it's kept for later).
const OWNER = 'leaveByOwner'
export async function scheduleLeaveBy(c: Connection, events: LeaveByEvent[]) {
  if (Platform.OS !== 'android' || !KinwallNative) return
  if (device) {
    const me = await api<{ owner: string | null }>(device.baseURL, device.key, 'GET', 'api/me').catch(() => null)
    if (me) await SecureStore.setItemAsync(OWNER, me.owner ?? '').catch(() => {})
  }
  const owner = await SecureStore.getItemAsync(OWNER).catch(() => null)
  const people = owner && owner !== 'shared' ? await api<LeaveByPerson[]>(c.baseURL, c.key, 'GET', 'api/members').catch(() => null) : []
  if (!people) return // offline: the alarms already set stay
  const me = people.find((p) => p.id === owner)
  await KinwallNative.leaveBySchedule(JSON.stringify(me ? leaveByAlarms(events.filter(e=>!followedPlans.some(p=>p.eventId===e.id&&Date.parse(p.startsAt)===Date.parse(e.start))), me, Date.now()) : [])).catch(() => {})
}

/** The server owns opt-ins; Android stores the schedule for alarms with the app closed. */
export async function setEventActivities(value:unknown) {
 if(!value||typeof value!=='object')return
 const s=value as {enabled?:unknown;plans?:unknown}
 if(typeof s.enabled!=='boolean'||!Array.isArray(s.plans)||s.plans.length>1000)return
 followedPlans=s.plans.filter((p):p is EventActivity=>!!p&&typeof p==='object'&&['activity','eventId','title','showAt','startsAt','endsAt','eventEndsAt'].every(k=>typeof p[k]==='string')&&['showAt','startsAt','endsAt','eventEndsAt'].every(k=>Number.isFinite(Date.parse(p[k]))))
 eventsWanted=s.enabled;syncActivityPreferences()
 if(Platform.OS==='android')await KinwallNative?.eventSchedule?.(JSON.stringify(followedPlans)).catch(()=>{})
}
export async function refreshEventActivities(c:Connection) {
 const schedule=await api<{enabled:boolean;plans:EventActivity[]}>(c.baseURL,c.key,'GET','api/event-activities').catch(error=>error instanceof ApiError && error.status===403 ? {enabled:false,plans:[]} : null)
 if(schedule)await setEventActivities(schedule)
}
