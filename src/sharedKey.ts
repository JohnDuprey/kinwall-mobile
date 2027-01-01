import * as SecureStore from 'expo-secure-store'
import { Platform } from 'react-native'
import KinwallNative from '../modules/kinwall-native'
import { leftoverAfterSignOut, personalWatchConnection } from './watchConnection'
import { type Connection, createDeviceKey, revokeOwnKey, widgetKeyFits, watchKeyFits } from './api'
import { type Box, type Removal, type Send, answered, removeNowOrLater, retryRemovals } from './removeLater'

// The widgets' and the Watch's own everyday-access keys (docs/WIDGETS-AND-WATCH.md): minted once
// per server with whatever key the app is signed in with, revoked on sign-out. Never the app's
// rotating sign-in itself.
//
// iOS: kept by the native module exactly where KinwallKit's KeychainConnectionStore looks
// (service, account "household", the shared group for the widgets' key), so the widgets, Watch
// and Siri read it. Android: SecureStore; the widget there renders in JavaScript.
type Store = { service: string; shared: boolean }
const WIDGETS: Store = { service: 'family.kinwall.widgets', shared: true }
const WATCH: Store = { service: 'family.kinwall.watch', shared: false }
const secure = (s: Store) => ({ keychainService: s.service, keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK })

async function load(s: Store): Promise<Connection | null> {
  const v = await (KinwallNative ? KinwallNative.keychainGet(s.service, s.shared) : SecureStore.getItemAsync('household', secure(s))).catch(() => null)
  return v ? (JSON.parse(v) as Connection) : null
}
const save = (s: Store, c: Connection | null) =>
  KinwallNative ? KinwallNative.keychainSet(s.service, s.shared, c && JSON.stringify(c))
    : c ? SecureStore.setItemAsync('household', JSON.stringify(c), secure(s)) : SecureStore.deleteItemAsync('household', secure(s))

export const widgetConnection = () => load(WIDGETS)
export const pairedConnection = () => load({ service: 'family.kinwall.share', shared: true })

/** iOS: a paired device's own sign-in, for the share extension to import a recipe with (an OAuth
 * sign-in shares its tokens instead, src/oauth.ts). Null clears it. */
export const shareKey = (c: Connection | null) =>
  KinwallNative?.keychainSet('family.kinwall.share', true, c && JSON.stringify(c)).catch(() => {})

/** Once the page is signed in, make sure the widgets (and Siri) have a key for this family:
 * a new one when the saved one is for another server or household, or was revoked. */
export async function ensureWidgetKey(baseURL: string, key: string): Promise<void> {
  const saved = await load(WIDGETS)
  if (await widgetKeyFits(saved, { baseURL, key })) return
  const device = Platform.OS === 'ios' ? (Platform.isPad ? 'iPad' : 'iPhone') : 'Android'
  const minted = await createDeviceKey(baseURL, key, `Widgets on ${device}`).catch(() => null)
  if (!minted) return
  if (saved) await revokeOwnKey(saved).catch(() => {}) // the other family's key, while it still works
  await save(WIDGETS, { baseURL, key: minted.key })
}

/** Sign-out: off the device now; revoking it on the server finishes in the background (10 s at
 * most), or later if the server can't be reached (removeLater). */
export async function revokeWidgetKey(): Promise<void> {
  const saved = await load(WIDGETS)
  if (saved) await removeLater({ kind: 'key', ...saved }) // written down before it goes
  await save(WIDGETS, null).catch(() => {})
}

// A sign-out's removals, written down before they are sent (src/removeLater.ts): the app's own
// Keychain group on iOS (KinwallNative's unshared items, this device only), which no widget,
// extension or Watch can read, and the Keystore-encrypted store on Android. Each is used only to
// remove itself.
const PENDING = 'family.kinwall.removals'
const removals: Box = {
  get: async () => (KinwallNative ? KinwallNative.keychainGet(PENDING, false) : null),
  set: async (v) => { if (KinwallNative) await KinwallNative.keychainSet(PENDING, false, v) },
}
const grantRevoked = new Set<(baseURL: string) => void>()
export const onGrantRevoked = (listener: (baseURL: string) => void) => {
  grantRevoked.add(listener)
  return () => { grantRevoked.delete(listener) }
}
const send: Send = async (r) => {
  const ctl = new AbortController()
  const timer = setTimeout(() => ctl.abort(), 10_000)
  const url = new URL(r.kind === 'key' ? 'api/device-keys/self' : 'oauth/revoke', r.baseURL).toString()
  try {
    const res = r.kind === 'key'
      ? await fetch(url, { method: 'DELETE', headers: { Accept: 'application/json', Authorization: `Bearer ${r.key}` }, signal: ctl.signal })
      : await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ token: r.refreshToken, client_id: r.clientId }).toString(), signal: ctl.signal })
    const done = await answered(r.kind, url, res)
    if (done && r.kind === 'grant') for (const listener of grantRevoked) {
      try { listener(r.baseURL) } catch { /* Registration can retry independently of cleanup. */ }
    }
    return done
  } catch { return false } finally { clearTimeout(timer) }
}
/** Writes the removal down, then sends it once `ready` settles (or tries again when the app next
 * opens). Resolves once it is written down, so the caller can then forget the credential. */
export const removeLater = (r: Removal, ready?: Promise<unknown>) => removeNowOrLater(r, removals, send, ready).then(() => {}, () => {})
/** The app opened, came back, or signed in at `signedInTo`: finish the removals a sign-out couldn't. */
export const retryRemovalsNow = (signedInTo?: string) => { retryRemovals(removals, send, Date.now(), signedInTo).catch(() => {}) }

// Only the active app supplies this credential; never persist another copy of its sign-in.
let watchSource: Connection | null = null
let watchSync: Promise<void> | null = null

/** iOS: mint the Watch's personal key with the phone sign-in, never its shared widgets key. */
export function syncWatch(signedIn?: Connection): Promise<void> {
  if (signedIn) watchSource = signedIn
  if (watchSync) return signedIn ? watchSync.then(() => watchSource === signedIn ? syncWatch() : undefined) : watchSync
  watchSync = syncPersonalWatch().finally(() => { watchSync = null })
  return watchSync
}

async function syncPersonalWatch(): Promise<void> {
  if (!KinwallNative?.watchAppInstalled()) return
  const source = watchSource
  if (!source) return // wait for the signed-in web page to provide its current credential
  const saved = await load(WATCH)
  const watch = await personalWatchConnection(source, saved, () => watchSource === source, { createDeviceKey, revokeOwnKey, watchKeyFits })
  if (!watch) return
  if (watchSource !== source) { if (watch !== saved) await revokeOwnKey(watch).catch(() => {}); return }
  if (watch !== saved) await save(WATCH, watch)
  if (watchSource !== source) return
  try { KinwallNative.updateWatch({ server: watch.baseURL, key: watch.key }) } catch {}
}

/** Sign-out: the Watch's key goes from the device now; the server side follows in the background.
 * A sync still minting sees watchSource cleared and revokes its own new key (syncPersonalWatch);
 * one already saving it is caught by the second look once it settles. */
export async function watchSignOut(): Promise<void> {
  watchSource = null
  const watch = await load(WATCH)
  if (watch) await removeLater({ kind: 'key', ...watch })
  await save(WATCH, null).catch(() => {})
  try { KinwallNative?.updateWatch({ signedOut: true }) } catch {}
  const pending = watchSync
  if (pending) pending.catch(() => {}).then(() => leftoverAfterSignOut(() => watchSource !== null, {
    load: () => load(WATCH),
    remove: (left) => removeLater({ kind: 'key', ...left }),
    clear: () => save(WATCH, null).catch(() => {}),
  }))
}
