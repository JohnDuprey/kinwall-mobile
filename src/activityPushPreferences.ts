// No native imports: choices are independently testable, and medicine starts don't depend on travel.
import { pushKeyConfirmation, type PushEncryption } from './pushEncryption.ts'
import type { PushStatus } from './pushGatewayRegistration'

export function activityPushReady(result: PushStatus, encryption: PushEncryption | null) {
 return result.push && pushKeyConfirmation(encryption, result.encryptionKeyId) !== 'mismatch'
}

export type ActivityPushPreferences = { events?:boolean; leaveBy: boolean; medications: boolean; medicationNames: boolean; kidDoses: boolean }
export function activityPushPreferences(leaveBy: boolean, medicine: unknown, allowed = true, events = false): ActivityPushPreferences {
 const m = medicine && typeof medicine === 'object' ? medicine as Record<string,unknown> : {}
 const on = allowed && m.on === true
 return {...(events ? {events:allowed} : {}),leaveBy:allowed && leaveBy,medications:on,medicationNames:on && m.names===true,kidDoses:on && m.kids===true}
}
export const activityPushWanted = (p: ActivityPushPreferences) => p.events || p.leaveBy || p.medications

/** Finish any pending registration before removing it. A failed server request must still
 * retire the gateway capability; credentials may be discarded only after this finishes. */
export async function retireActivityPush(pending: Promise<unknown>, unregister: () => Promise<unknown>, revokeGateway: () => Promise<unknown>): Promise<void> {
 await pending.catch(() => {})
 await unregister().catch(() => {})
 await revokeGateway().catch(() => {})
}

/** Older self-hosted servers reject the new strict-schema field. Preserve their travel activities;
 * they cannot start medicine activities remotely until upgraded. Other failures remain failures. */
export async function registerActivityPush<T>(token: { kind: 'start'|'update'; token: string; activity?: string; endsAt?: string }, preferences: ActivityPushPreferences, register: (body: { token: string; [key: string]: unknown }) => Promise<T>, oldServer: (error: unknown) => boolean): Promise<T> {
 if (token.kind !== 'start') return register(token)
 try { return await register({...token,preferences}) }
 catch (error) { if (!oldServer(error)) throw error; if(!('events' in preferences))return register(token); const {events: _events,...previous} = preferences; try{return await register({...token,preferences:previous})}catch(older){if(!oldServer(older))throw older;return register(token)} }
}

/** A travel card (leave-by, start prep, the school bus) the server ends by itself at `endsAt`
 * (kinwall notify.ts runLiveActivities). Its update token may be registered with any of this
 * device's keys, so one iOS started while the app was closed still ends on time before the page signs
 * in. Event and medicine cards pair with their device's start token, so they wait for the page. */
export const endsOnServer = (t: { kind: 'start'|'update'; activity?: string; endsAt?: string }) =>
 t.kind === 'update' && !!t.endsAt && !!t.activity && !/^(event|medication):/.test(t.activity)
