import * as SecureStore from 'expo-secure-store'
import { PermissionsAndroid, Platform, type Permission } from 'react-native'
import { resave } from './keychainResave'
import { isLocalAddress } from './localNetwork'
import KinwallNative from '../modules/kinwall-native'

// The household's Kinwall address. Readable after the first unlock: the reminders' background
// refresh (src/reminders.ts) reads it while the phone is locked, as it does the sign-in and keys.
const KEY = 'serverURL'
const STORE = { keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK }

export const loadServer = async () => (await SecureStore.getItemAsync(KEY)) ?? null
export const saveServer = (url: string) => SecureStore.setItemAsync(KEY, url, STORE)
export const clearServer = () => SecureStore.deleteItemAsync(KEY)

/** iOS: an address saved by an older build is still "when unlocked"; move it once, on a launch
 * that could read it (src/App.tsx). Android has no such setting. */
const MOVED = 'serverURLAfterFirstUnlock'
export async function resaveServer(): Promise<void> {
  if (Platform.OS !== 'ios' || SecureStore.getItem(MOVED) === '1') return
  await resave({
    get: loadServer,
    remove: clearServer,
    save: saveServer,
    restore: (url) => SecureStore.setItemAsync(KEY, url),
  })
  SecureStore.setItem(MOVED, '1', STORE)
}

/** "ourfamily" → https://ourfamily.kinwall.family, "kinwall.local:8080" → http://kinwall.local:8080,
 * "http://192.168.1.20:8080" stays as typed. Null for anything that isn't a web address. */
export function normalizeServer(raw: string): string | null {
  let s = raw.trim()
  if (!s) return null
  if (!s.includes('.') && !s.includes(':') && !s.includes('/') && s !== 'localhost') s = `${s}.kinwall.family` // hosted family name
  if (!/^https?:\/\//i.test(s)) {
    // A home server by IP, localhost or a .local name rarely has https; everything else does.
    const host = s.split('/')[0]!.split(':')[0]!
    const local = host === 'localhost' || host.endsWith('.local') || /^[\d.]+$/.test(host)
    s = (local ? 'http://' : 'https://') + s
  }
  try {
    const u = new URL(s)
    if (!u.hostname) return null
    u.search = ''; u.hash = ''
    if (!u.pathname.endsWith('/')) u.pathname += '/'
    return u.toString()
  } catch { return null }
}

/** Android 17, once the app targets it: a server on the home network (src/localNetwork.ts) needs the
 * Nearby devices permission, for the app and its web view alike; without it the page never loads.
 * Asks when it's needed: "granted" (or not needed: iOS, older Android, today's target), "denied",
 * or "blocked" when Android won't ask again and only Settings can allow it. */
export async function askLocalNetwork(url: string): Promise<'granted' | 'denied' | 'blocked'> {
  if (Platform.OS !== 'android' || !isLocalAddress(url) || !KinwallNative?.localNetworkNeedsAsking?.()) return 'granted'
  const answer = await PermissionsAndroid.request('android.permission.ACCESS_LOCAL_NETWORK' as Permission).catch(() => null)
  return answer === PermissionsAndroid.RESULTS.GRANTED ? 'granted' : answer === PermissionsAndroid.RESULTS.NEVER_ASK_AGAIN ? 'blocked' : 'denied'
}
export const LOCAL_NETWORK_DENIED = (host: string) =>
  `Kinwall needs the Nearby devices permission to reach ${host} on your home network. Allow it in Settings → Apps → Kinwall → Permissions, then try again.`
