import type { Box } from './removeLater'

// "This device signed in by pairing with a code" (src/session.ts): a flag, not a credential, but
// kept where only the app reads it (iOS: KinwallNative's unshared Keychain items, like the Watch's
// key). Builds before this kept it in SecureStore, in the Keychain group the widgets and
// extensions share; the first read moves it, writing the new copy before the old one goes.

export async function readPaired(appOnly: Box, legacy: Box): Promise<boolean> {
  if (await appOnly.get() === '1') return true
  if (await legacy.get().catch(() => null) !== '1') return false
  try { await appOnly.set('1') } catch { return true } // not moved: the old copy still says so
  await legacy.set(null).catch(() => {})
  return true
}

export async function writePaired(on: boolean, appOnly: Box, legacy: Box): Promise<void> {
  await appOnly.set(on ? '1' : null)
  await legacy.set(null).catch(() => {})
}
