import * as SecureStore from 'expo-secure-store'
import { Platform } from 'react-native'
import KinwallNative from '../modules/kinwall-native'
import { personalWatchConnection } from './watchConnection'
import { ApiError, type Connection, createDeviceKey, revokeOwnKey, widgetKeyFits, watchKeyFits } from './api'
import { revoke } from './oauth'
import { type Box, type Removal, type Send, removeNowOrLater, retryRemovals } from './removeLater'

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
  await save(WIDGETS, null).catch(() => {})
  if (saved) removeLater({ kind: 'key', ...saved })
}

// A sign-out's removals the server didn't hear (src/removeLater.ts): this app's own Keychain item
// (iOS) or Keystore-backed SecureStore (Android), never the shared Keychain group, so no widget,
// extension or Watch can read them; each is used only to remove itself.
const PENDING = { keychainService: 'family.kinwall.removals', keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK }
const removals: Box = {
  get: () => SecureStore.getItemAsync('pending', PENDING),
  set: (v) => (v ? SecureStore.setItemAsync('pending', v, PENDING) : SecureStore.deleteItemAsync('pending', PENDING)),
}
/** A 5xx means it wasn't removed: try again. Any other answer (a key already gone gets 401) is final. */
const send: Send = (r) => r.kind === 'key'
  ? revokeOwnKey(r).then(() => true, (e) => e instanceof ApiError && e.status < 500)
  : revoke(r)
/** Removes a key or ends a grant now, or keeps it to try again when the app next opens. */
export const removeLater = (r: Removal) => { removeNowOrLater(r, removals, send).catch(() => {}) }
/** The app opened or came back: finish the removals a sign-out couldn't. */
export const retryRemovalsNow = () => { retryRemovals(removals, send).catch(() => {}) }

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
  await save(WATCH, null).catch(() => {})
  try { KinwallNative?.updateWatch({ signedOut: true }) } catch {}
  if (watch) removeLater({ kind: 'key', ...watch })
  const pending = watchSync
  if (pending) pending.catch(() => {}).then(async () => {
    if (watchSource) return // signed in again meanwhile: that key is the new sign-in's
    const left = await load(WATCH)
    if (!left) return
    await save(WATCH, null).catch(() => {})
    removeLater({ kind: 'key', ...left })
  })
}
