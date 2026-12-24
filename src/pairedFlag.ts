import type { Box } from './removeLater'

// "This device signed in by pairing with a code" (src/session.ts): a flag, not a credential, but
// kept where only the app reads it (iOS: KinwallNative's unshared Keychain items, like the Watch's
// key). Builds before this kept it in SecureStore, in the Keychain group the widgets and
// extensions share; the first read moves it, writing the new copy before the old one goes.

export async function readPaired(appOnly: Box, legacy: Box | null): Promise<boolean> {
  if (await appOnly.get() === '1') return true
  if (!legacy || await legacy.get().catch(() => null) !== '1') return false
  try { await appOnly.set('1') } catch { return true } // not moved: the old copy still says so
  await legacy.set(null).catch(() => {})
  return true
}

/** Clearing never throws: a sign-out's later steps (appearance, widgets) must still run. */
export async function writePaired(on: boolean, appOnly: Box, legacy: Box | null): Promise<void> {
  if (on) await appOnly.set('1')
  else await appOnly.set(null).catch(() => {})
  await legacy?.set(null).catch(() => {})
}

type Native = { keychainGet(service: string, shared: boolean): Promise<string | null>; keychainSet(service: string, shared: boolean, value: string | null): Promise<void> }
type Secure = { getItemAsync(key: string): Promise<string | null>; setItemAsync(key: string, value: string): Promise<void>; deleteItemAsync(key: string): Promise<void> }
const PAIRED = 'signedInWithPairing'
/** Where the flag lives: the native module's app-only item, with the old SecureStore item to
 * move from; without the module, SecureStore itself and nothing to move. */
export function pairedStores(native: Native | null, secure: Secure): { appOnly: Box; legacy: Box | null } {
  const old: Box = { get: () => secure.getItemAsync(PAIRED), set: (v) => (v ? secure.setItemAsync(PAIRED, v) : secure.deleteItemAsync(PAIRED)) }
  if (!native) return { appOnly: old, legacy: null }
  return { appOnly: { get: () => native.keychainGet('family.kinwall.paired', false), set: (v) => native.keychainSet('family.kinwall.paired', false, v) }, legacy: old }
}
