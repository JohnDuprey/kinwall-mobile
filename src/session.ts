import * as SecureStore from 'expo-secure-store'
import { type Tokens, clearTokens, loadTokens, refresh, saveTokens } from './oauth'
import { needsRefresh, refreshed } from './tokenRefresh'
import { clearReminders } from './reminders'
import { clearSpotlight } from './spotlight'
import { removeLater, revokeWidgetKey, shareKey, watchSignOut } from './sharedKey'
import { clearAppearance } from './theme'
import { reloadWidgets } from './widgets'
import { clearNativePush } from './nativePush'
import { clearActivityPush, endAllActivities } from './liveActivities'
import { readPaired, writePaired } from './pairedFlag'
import KinwallNative from '../modules/kinwall-native'

// How this device is signed in to the household: OAuth tokens (kept fresh here), or a paired
// key the web app holds itself. Null means "show the sign-in screen".
export type Session = { mode: 'oauth'; tokens: Tokens } | { mode: 'paired' } | { mode: 'demo' } | null

const PAIRED = 'signedInWithPairing'
const paired = { get: () => (KinwallNative ? KinwallNative.keychainGet('family.kinwall.paired', false) : SecureStore.getItemAsync(PAIRED)), set: (v: string | null) => (KinwallNative ? KinwallNative.keychainSet('family.kinwall.paired', false, v) : v ? SecureStore.setItemAsync(PAIRED, v) : SecureStore.deleteItemAsync(PAIRED)) }
const legacyPaired = { get: () => SecureStore.getItemAsync(PAIRED), set: () => SecureStore.deleteItemAsync(PAIRED) }

export async function loadSession(server: string): Promise<Session> {
  const tokens = await loadTokens()
  if (tokens?.baseURL === server) return { mode: 'oauth', tokens }
  if (await readPaired(paired, legacyPaired)) return { mode: 'paired' }
  return null
}

export async function signedIn(tokens: Tokens): Promise<Session> {
  await saveTokens(tokens)
  await writePaired(false, paired, legacyPaired)
  return { mode: 'oauth', tokens }
}

export async function choosePairing(): Promise<Session> {
  await writePaired(true, paired, legacyPaired)
  return { mode: 'paired' }
}

export { needsRefresh }

let refreshing: Promise<Tokens | null> | null = null
/** Tokens good for at least five minutes, refreshing if needed (`force`: now, e.g. the server
 * rejected keys that look fine). Null when the grant is gone (revoked, or the refresh token
 * expired): the caller signs out. One refresh at a time here (refresh tokens rotate); the share
 * sheet and Siri refresh apart from it (src/tokenRefresh.ts). */
export function freshTokens(t: Tokens, force = false): Promise<Tokens | null> {
  if (!force && !needsRefresh(t)) return Promise.resolve(t)
  refreshing ??= refreshed(t, force, { load: loadTokens, refresh, save: saveTokens }).finally(() => { refreshing = null })
  return refreshing
}

let signingOut: Promise<void> | null = null
/** Back to the sign-in screen, ending the OAuth grant on the server. Everything on this device goes
 * before this resolves; telling the server follows (each request 10 s at most), so an unreachable
 * server no longer holds the screen for minutes, and what it didn't hear is sent again when the
 * app next opens (src/removeLater.ts). A second call while one is under
 * way joins it. Also a sign-in found gone (WebShell's refresh, App's launch): same cleanup. */
export function signOut(session: Session): Promise<void> {
  signingOut ??= signOutHere(session).finally(() => { signingOut = null })
  return signingOut
}

async function signOutHere(session: Session): Promise<void> {
  // Both stop locally at once and unregister in the background, while this sign-in still
  // authorizes it (paired keys remain valid: their background starts are removed explicitly).
  const unregistered = Promise.all([clearActivityPush(), clearNativePush()].map((p) => p.catch(() => {})))
  endAllActivities() // nothing of this household left on the Lock Screen
  // The grant is written down before its tokens go, and ends last: the unregistering may still be
  // using its access token (10 s at most). Later if the server can't be reached.
  if (session?.mode === 'oauth') {
    const { baseURL, clientId, refreshToken } = session.tokens
    await removeLater({ kind: 'grant', baseURL, clientId, refreshToken }, Promise.race([unregistered, new Promise((r) => setTimeout(r, 10_000))]))
  }
  await clearTokens()
  await shareKey(null)
  await revokeWidgetKey()
  await clearReminders()
  await clearSpotlight()
  await watchSignOut()
  await writePaired(false, paired, legacyPaired)
  await clearAppearance() // the next family starts from the app's own colors
  reloadWidgets()
}
