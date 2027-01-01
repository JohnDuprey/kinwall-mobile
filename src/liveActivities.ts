import { type EventActivity } from './eventActivities'
import { ActivityPushRetries } from './activityPushRetries'
import * as SecureStore from 'expo-secure-store'
import { Platform } from 'react-native'
import KinwallNative, { type ActivityToken } from '../modules/kinwall-native'
import { api, ApiError, type Connection } from './api'
import { type LeaveByEvent, type LeaveByPerson, leaveByAlarms } from './leaveBy'
import { registerGatewayPush, revokeGatewayToken } from './pushGateway'
import type { PushStatus } from './pushGatewayRegistration'
import { activityPushPreferences, activityUpdateConnection, activityStartPreferences, activityPushReady, activityPushWanted, endsOnServer, registerActivityPush, retireActivityPush } from './activityPushPreferences'
import { putPush } from './pushEncryption'
import { freshTokens, loadTokens } from './oauth'
import { onGrantRevoked, widgetConnection } from './sharedKey'

// The Live Activities on iPhone (modules/kinwall-native/ios/LiveActivities.swift draws nothing
// itself; targets/widgets/LiveActivities.swift does): the web app says what to show
// (web/src/native.ts tellAppActivity in the kinwall repo) and WebShell hands it over here. On
// Android the same messages show ongoing notifications (modules/kinwall-native/android Countdowns.kt).

const KINDS = ['cooking', 'shopping', 'leaveBy', 'medication', 'event']
type Colors = { bg: string; fg: string; accent: string } | null

let heldMedicine: {json: string; colors: Colors} | null = null
export function showActivity(kind: unknown, payload: unknown, colors: Colors) {
  if (!KinwallNative || typeof kind !== 'string' || !KINDS.includes(kind) || !payload || typeof payload !== 'object') return
  const json = JSON.stringify(payload)
  if (kind === 'medication' && Platform.OS === 'ios') {
    heldMedicine = {json, colors}
    if (medicineOwned) return
  }
  KinwallNative.activitySet(kind, json, colors).catch(() => {})
}
export function endActivity(kind: unknown) {
  if (kind === 'medication' && Platform.OS === 'ios') {
    heldMedicine = null
    if (medicineOwned) return
  }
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
// Paired sign-ins need their own key. OAuth already has a protected, refreshable sign-in.
type ActivityIdentity = { baseURL: string; key: string } | { baseURL: string; clientId: string }
type Enrollment = { identity: ActivityIdentity; medicineOwned: boolean }
const ENROLLMENT = 'activityPushEnrollment'
const STORE = { keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY }
const capable = Platform.OS === 'ios' && KinwallNative?.pushEnabled?.() === true && !!KinwallNative.activityMedicineOwnership
function loadEnrollment(): Enrollment | null {
  if (!capable) return null
  try { return JSON.parse(SecureStore.getItem(ENROLLMENT) ?? 'null') as Enrollment | null }
  catch { return null }
}
let enrollment = loadEnrollment()
let medicineOwned = enrollment?.medicineOwned === true
let legacyMedicine: string[] = []
let singleMedicineServer = false
const restoreOwnership = medicineOwned
  ? KinwallNative?.activityMedicineOwnership?.(true).then(ids => { if (medicineOwned) legacyMedicine = ids }).catch(() => {})
  : undefined
function saveEnrollment(identity: ActivityIdentity | null, owned: boolean) {
  if (!capable) return
  const next = identity ? {identity, medicineOwned: owned} : null
  SecureStore.setItem(ENROLLMENT, JSON.stringify(next), STORE)
  enrollment = next
}
async function setMedicineOwnership(owned: boolean) {
  if (medicineOwned === owned) return
  if (enrollment) saveEnrollment(enrollment.identity, owned)
  medicineOwned = owned
  const retired = await KinwallNative?.activityMedicineOwnership?.(owned)
  if (medicineOwned === owned) legacyMedicine = retired ?? []
  if (!medicineOwned && heldMedicine) {
    const {json, colors} = heldMedicine
    await KinwallNative?.activitySet('medication', json, colors).catch(() => {})
  }
}
async function signedInConnection(identity: ActivityIdentity, current: () => boolean, refresh = true): Promise<Connection | null> {
  if ('key' in identity) return identity
  const tokens = await loadTokens()
  if (!current() || tokens?.baseURL !== identity.baseURL || tokens.clientId !== identity.clientId) return null
  const fresh = refresh ? await freshTokens(tokens) : tokens
  return fresh?.baseURL === identity.baseURL && fresh.clientId === identity.clientId ? {baseURL: fresh.baseURL, key: fresh.accessToken} : null
}
let device: Connection | null = null
let pageIdentity: ActivityIdentity | null = null
let generation = 0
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
let pushQueue: Promise<unknown> = Promise.resolve(restoreOwnership)
const medicineToken = (t: ActivityToken) => t.kind === 'update' && t.activity?.startsWith('medication:')
const expired = (t: ActivityToken) => !!t.endsAt && Date.parse(t.endsAt) <= Date.now()
// On resume, travel preferences can arrive before the page's medicine choices.
const wantsStart = () => medicineOwned ? medicineWanted !== null || !allowed : activityPushWanted(preferences)
function put(t: ActivityToken) {
  const version = revision, signIn = generation, c = device, identity = enrollment?.identity ?? pageIdentity
  const activity = t.activity ?? ''
  const current = () => generation === signIn && (t.kind === 'start'
    ? !!c && start === t && version === revision && wantsStart()
    : updates.get(activity) === t && !expired(t))
  return activityPushRetries.register(`${t.kind}:${activity}`, valid => {
    pushQueue = pushQueue.catch(() => {}).then(async () => {
      if (!valid()) return
      const enrolled = identity ? () => signedInConnection(identity, valid) : null
      const connection = t.kind === 'start'
        ? enrolled && enrollment ? await enrolled() : c
        : await activityUpdateConnection(t, c, enrolled, widgetConnection)
      if (!valid()) return
      if (!connection) throw new Error('Activity sign-in unavailable')
      const encryption = await KinwallNative?.pushEncryption?.(true).catch(() => null) ?? null
      if (!valid()) return
      const keyAnnouncement = encryption ? {encryption} : {}
      if (t.kind === 'start' && encryption && preferences.medications && identity && !enrollment) {
        try { saveEnrollment(identity, false) } catch { /* keep single-card mode if background sign-in cannot be stored */ }
      }
      const canStack = t.kind === 'start' && !!enrollment && !!encryption && capable && preferences.medications && !singleMedicineServer
      const prefs = t.kind === 'start' ? activityStartPreferences(preferences, !!encryption, canStack) : preferences
      if (canStack) await setMedicineOwnership(true)
      if (!valid()) return
      if (t.kind === 'start' && legacyMedicine.length) {
        // Unlink cards the app closed before switching modes. Disable the old medicine
        // start first so the server advances its notification generation for the new cards.
        const off = {...preferences, medications:false, medicationNames:false, kidDoses:false}
        await registerActivityPush({kind:'start', token:t.token}, off, body => {
          if (!valid()) throw new Error('Activity registration superseded')
          return putPush({...body, ...keyAnnouncement}, payload => activityRequest(connection, 'PUT', payload))
        }, oldActivityServer)
        for (const activity of legacyMedicine) {
          if (!valid()) return
          await activityRequest(connection, 'DELETE', {activity})
        }
        legacyMedicine = []
        if (!valid()) return
      }
      const {result, medicationPerPerson} = await registerActivityPush({kind:t.kind, token:t.token, ...(t.activity ? {activity:t.activity} : {}), ...(t.endsAt ? {endsAt:t.endsAt} : {})}, prefs, body => {
        if (!valid()) throw new Error('Activity registration superseded')
        // The native instance ID is only for reconciliation on this phone.
        return registerGatewayPush<PushStatus>(connection, 'api/live-activities/tokens', { ...body, ...keyAnnouncement }, t.kind === 'start' ? 'liveactivity-start' : 'liveactivity-update', valid, prefs.medications && t.kind === 'start')
      }, oldActivityServer)
      if (!valid()) return
      if (t.kind === 'start' && !medicationPerPerson) {
        if (canStack) singleMedicineServer = true
        if (!activityPushWanted(preferences)) await removeStart(connection, t.token)
        if (valid()) await setMedicineOwnership(false)
      }
      if (!activityPushReady(result, encryption)) throw new Error('Activity push is not ready')
      if (t.kind === 'update') updates.delete(activity)
    })
    return pushQueue.then(() => {})
  }, current)
}
function flush() {
  if (device && start && wantsStart()) void put(start)
  for (const [activity, token] of updates) {
    if (expired(token)) updates.delete(activity)
    else if (device || (medicineToken(token) && enrollment) || endsOnServer(token)) void put(token)
  }
}
onGrantRevoked(server => { if (device?.baseURL === server || enrollment?.identity.baseURL === server) flush() })
export function setActivityDevice(c: Connection | null, clientId?: string) {
  const identity = c && (clientId ? {baseURL:c.baseURL, clientId} : c)
  const previous = enrollment?.identity ?? pageIdentity
  const changed = previous ? JSON.stringify(previous) !== JSON.stringify(identity) : !!device && device.baseURL !== c?.baseURL
  if (!c || changed) {
    const oldDevice = device, token = start?.token
    generation++
    activityPushRetries.clear()
    updates.clear(); eventsWanted = false; followedPlans=[]; leaveByWanted = false; medicineWanted = null
    preferences = activityPushPreferences(false,null); revision++
    heldMedicine = null; legacyMedicine = []; singleMedicineServer = false
    const oldOwnership = medicineOwned
    medicineOwned = false
    if (oldOwnership) void KinwallNative?.activityMedicineOwnership?.(false).catch(() => {})
    try { saveEnrollment(null, false) } catch { enrollment = null; void SecureStore.deleteItemAsync(ENROLLMENT).catch(() => {}) }
    if (changed && c) endAllActivities()
    pushQueue = pushQueue.catch(() => {}).then(async () => {
      if (capable) await SecureStore.deleteItemAsync(ENROLLMENT).catch(() => {})
      const old = oldDevice ?? (previous && await signedInConnection(previous, () => true, false))
      if (old) await removeStart(old, token)
    })
  }
  device = c
  pageIdentity = identity
  flush()
}
const oldActivityServer = (error: unknown) => error instanceof ApiError && error.status === 400
async function activityRequest<T>(c: Connection, method: 'PUT'|'DELETE', body: object) {
  const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), 10_000)
  try { return await api<T>(c.baseURL, c.key, method, 'api/live-activities/tokens', body, ctl.signal) }
  finally { clearTimeout(timer) }
}
function removeStart(previous: Connection, token?: string) {
  return retireActivityPush(Promise.resolve(),
    () => activityRequest(previous, 'DELETE', {}),
    () => token ? revokeGatewayToken(previous.baseURL, token, 'liveactivity-start') : Promise.resolve())
}
/** Sign-out stops new registration at once and queues cleanup behind the last write. */
export async function clearActivityPush() { setActivityDevice(null); await pushQueue }
function syncActivityPreferences() {
  const next = activityPushPreferences(leaveByWanted,medicineWanted,allowed,eventsWanted)
  if (JSON.stringify(next) === JSON.stringify(preferences)) return
  const wasWanted = activityPushWanted(preferences)
  preferences = next; revision++
  if (wasWanted && !activityPushWanted(next) && !medicineOwned && device) {
    const c = device, token = start?.token
    pushQueue = pushQueue.catch(() => {}).then(() => removeStart(c, token))
  }
  flush()
}
export function setLeaveByPush(on: boolean) { leaveByWanted = on; syncActivityPreferences() }
export function setMedicineActivityPush(value: unknown) {
  const waiting = medicineOwned && medicineWanted === null
  medicineWanted = value
  syncActivityPreferences()
  if (waiting && !preferences.medications) flush()
}
export function setActivityPushAllowed(on: boolean) {
  const changed = allowed !== on
  allowed = on
  syncActivityPreferences()
  if (changed && medicineOwned && !on) flush()
}
export function retryBlockedActivityPush() { if (allowed) { void activityPushRetries.retryBlocked(); flush() } }
const activityToken = (t: ActivityToken) => {
  if (t.kind === 'start') {
    if (start?.token !== t.token) { start = t; if (device && wantsStart()) void put(t) }
    return
  }
  const activity = t.activity
  if (!activity) return
  if (t.discarded) {
    if (updates.get(activity)?.instance === t.instance) {
      updates.delete(activity)
      activityPushRetries.cancel('update:' + activity)
    }
    return
  }
  if (expired(t)) return
  updates.set(activity, t)
  // The server retains eight rows including the start token.
  if (updates.size > 7) {
    const old = [...updates.keys()].find(key => key !== activity && !key.startsWith('medication:')) ?? updates.keys().next().value
    if (old) { updates.delete(old); activityPushRetries.cancel('update:' + old) }
  }
  if (device || (medicineToken(t) && enrollment) || endsOnServer(t)) void put(t)
}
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
