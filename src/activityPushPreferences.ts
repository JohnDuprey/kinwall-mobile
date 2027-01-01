// No native imports: choices are independently testable, and medicine starts don't depend on travel.
import { pushKeyConfirmation, type PushEncryption } from './pushEncryption.ts'
import type { PushStatus } from './pushGatewayRegistration'

export function activityPushReady(result: PushStatus, encryption: PushEncryption | null) {
 return result.push && pushKeyConfirmation(encryption, result.encryptionKeyId) !== 'mismatch'
}

export type ActivityPushPreferences = { events?:boolean; medicationPerPerson?:true; leaveBy: boolean; medications: boolean; medicationNames: boolean; kidDoses: boolean }
export function activityPushPreferences(leaveBy: boolean, medicine: unknown, allowed = true, events = false, medicationPerPerson = false): ActivityPushPreferences {
 const m = medicine && typeof medicine === 'object' ? medicine as Record<string,unknown> : {}
 const on = allowed && m.on === true
 return {...(on && medicationPerPerson ? {medicationPerPerson:true as const} : {}),...(events ? {events:allowed} : {}),leaveBy:allowed && leaveBy,medications:on,medicationNames:on && m.names===true,kidDoses:on && m.kids===true}
}
/** A failed key announcement must leave medicine in the foreground, even if the
 * server still holds this device's old key. Other start preferences are independent. */
export function activityStartPreferences(p: ActivityPushPreferences, hasKey: boolean, canStack: boolean): ActivityPushPreferences {
 const {medicationPerPerson: _, ...base} = p
 if (!hasKey) return {...base, medications:false, medicationNames:false, kidDoses:false}
 return canStack && p.medications ? {...base, medicationPerPerson:true} : base
}

export const activityPushWanted = (p: ActivityPushPreferences) => p.events || p.leaveBy || p.medications

/** Finish any pending registration before removing it. A failed server request must still
 * retire the gateway capability; credentials may be discarded only after this finishes. */
export async function retireActivityPush(pending: Promise<unknown>, unregister: () => Promise<unknown>, revokeGateway: () => Promise<unknown>): Promise<void> {
 await pending.catch(() => {})
 await unregister().catch(() => {})
 await revokeGateway().catch(() => {})
}

/** A strict old schema can reject per-person medicine or the earlier events preference. */
export async function registerActivityPush<T>(token: { kind: 'start'|'update'; token: string; activity?: string; endsAt?: string }, preferences: ActivityPushPreferences, register: (body: { token: string; [key: string]: unknown }) => Promise<T>, oldServer: (error: unknown) => boolean) {
 if (token.kind !== 'start') return { result: await register(token), medicationPerPerson: false }
 const {medicationPerPerson, events, ...legacy} = preferences
 const attempts = [preferences]
 if (medicationPerPerson) attempts.push(events === undefined ? legacy : {...legacy, events})
 if (events !== undefined) attempts.push(legacy)
 for (const prefs of attempts) {
  try { return { result: await register({...token, preferences:prefs}), medicationPerPerson: prefs.medicationPerPerson === true } }
  catch (error) { if (!oldServer(error)) throw error }
 }
 return { result: await register(token), medicationPerPerson: false }
}

/** A travel card (leave-by, start prep, the school bus) the server ends by itself at `endsAt`
 * (kinwall notify.ts runLiveActivities). Its update token may be registered with any of this
 * device's keys, so one iOS started while the app was closed still ends on time before the page signs
 * in. Event and medicine cards pair with their device's start token. */
export const endsOnServer = (t: { kind: 'start'|'update'; activity?: string; endsAt?: string }) =>
 t.kind === 'update' && !!t.endsAt && !!t.activity && !/^(event|medication):/.test(t.activity)

/** Medicine and event tokens must never be registered under the widgets' device. */
export function activityUpdateConnection<T>(
 token: { kind:'start'|'update'; activity?:string; endsAt?:string },
 page: T | null,
 medicine: (() => Promise<T | null>) | null,
 widgets: () => Promise<T | null>,
): Promise<T | null> {
 if (token.kind === 'update' && token.activity?.startsWith('medication:') && medicine) return medicine()
 return page || !endsOnServer(token) ? Promise.resolve(page) : widgets()
}
