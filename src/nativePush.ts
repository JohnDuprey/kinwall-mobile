import Constants from 'expo-constants'
import { nativePushTransport, registerNativeToken, acceptsNativeToken } from './nativePushTransport'
import * as Notifications from 'expo-notifications'
import * as SecureStore from 'expo-secure-store'
import { Platform } from 'react-native'
import KinwallNative from '../modules/kinwall-native'
import { api, ApiError, type Connection } from './api'
import { NativePushSession, pushRegistrationActive, type PushRegistration } from './nativePushSession'
import { registerGatewayPush, revokeGatewayServer, flushGatewayRevocations } from './pushGateway'
import { registerAndroidGatewayPush, revokeAndroidGatewayServer, flushAndroidGatewayRevocations } from './androidPushGateway'
import type { PushStatus } from './pushGatewayRegistration'
import { onGrantRevoked } from './sharedKey'

const SAVED = 'nativePushRegistration', DISABLED = 'nativePushDisabledFor'
// Background reminder refreshes run while locked. Keep this registration metadata readable then
// so they do not mistakenly recreate local medicine reminders alongside working remote delivery.
const STORAGE = { keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY }
let wanted: Connection | null = null
let canRegister = false
const listeners = new Set<() => void>()
const revokeDeviceGateway = (server: string) => Platform.OS === 'android' ? revokeAndroidGatewayServer(server) : revokeGatewayServer(server)
const transport = () => nativePushTransport(Platform.OS, Constants.expoConfig?.extra?.androidNativePush === true, KinwallNative?.pushEnabled?.() === true)
export const nativePushAvailable = () => transport() !== null
export function savedNativePush(): PushRegistration | null {
  try {
    const r = JSON.parse(SecureStore.getItem(SAVED) ?? 'null')
    return r && typeof r.baseURL === 'string' && typeof r.id === 'string' && typeof r.push === 'boolean' ? r : null
  } catch { return null }
}
export const remoteMedicineReminders = (baseURL: string) => {
  const r = savedNativePush()
  return nativePushAvailable() && pushRegistrationActive(r, baseURL)
}
export const onNativePushChange = (f: () => void) => { listeners.add(f); return () => { listeners.delete(f) } }
async function request<T>(c: Connection, method: string, path: string, body?: unknown): Promise<T> {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), 10_000)
  try { return await api<T>(c.baseURL, c.key, method, path, body, controller.signal) }
  finally { clearTimeout(timer) }
}
const session = new NativePushSession({
  encryption: async () => await KinwallNative?.pushEncryption?.(false).catch(() => null) ?? null,
  register: (c, token, encryption) => {
    const kind = transport()
    if (!kind) throw new Error('Native push unavailable')
    return registerNativeToken<PushStatus & { subscription: { id: string } }>(kind, token, Platform.OS === 'ios' && Platform.isPad, {
      apple: body => registerGatewayPush(c, 'api/push/native', { ...body, encryption }, 'alert', () => wanted?.baseURL === c.baseURL && wanted.key === c.key),
      android: body => registerAndroidGatewayPush(c, { ...body, encryption }, () => wanted?.baseURL === c.baseURL && wanted.key === c.key && canRegister),
    })
  },
  remove: async (c, id) => {
    try { await request(c, 'DELETE', `api/push/subscriptions/${encodeURIComponent(id)}`) }
    catch (e) { if (!(e instanceof ApiError && e.status === 404)) throw e }
    finally { await revokeDeviceGateway(c.baseURL).catch(() => {}) }
  },
  changed: r => {
    try { if (r) SecureStore.setItem(SAVED, JSON.stringify(r), STORAGE); else SecureStore.setItem(SAVED, 'null', STORAGE) } catch {}
    for (const f of listeners) f()
  },
})
onGrantRevoked(server => {
  if (canRegister && wanted?.baseURL === server && SecureStore.getItem(DISABLED) !== server) {
    session.retryBlocked(server).catch(() => {})
  }
})

/** Called after permission and on resume. Android uses its own Play Integrity enrollment for raw FCM tokens.
 * Direct servers finish after token registration;
 * self-hosted servers can use a device-scoped credential from the official gateway. */
export async function syncNativePush(c?: Connection): Promise<void> {
  if (!nativePushAvailable()) return
  ;(Platform.OS === 'android' ? flushAndroidGatewayRevocations() : flushGatewayRevocations()).catch(() => {})
  if (c && (!wanted || wanted.baseURL !== c.baseURL || wanted.key !== c.key)) {
    if (wanted && wanted.baseURL !== c.baseURL) await clearNativePush()
    wanted = c; session.setDevice(c)
    const saved = savedNativePush()
    if (!session.registration && saved?.baseURL === c.baseURL) session.registration = saved
  }
  const current = wanted
  if (!current) return
  const permission = await Notifications.getPermissionsAsync()
  if (!permission.granted || SecureStore.getItem(DISABLED) === current.baseURL) {
    canRegister = false
    await session.clear(); session.setDevice(current)
    await revokeDeviceGateway(current.baseURL).catch(() => {})
    return
  }
  canRegister = true
  let timeout: ReturnType<typeof setTimeout> | undefined
  const token = await Promise.race([Notifications.getDevicePushTokenAsync(), new Promise<never>((_, reject) => { timeout = setTimeout(() => reject(new Error('Push token request timed out')), 10_000) })]).finally(() => clearTimeout(timeout))
  if (wanted !== current || !acceptsNativeToken(transport(), token)) return
  await session.register(token.data)
}
// Do not call getDevicePushTokenAsync from its listener (it can trigger the listener again).
Notifications.addPushTokenListener(token => {
  if (canRegister && wanted && acceptsNativeToken(transport(), token) && SecureStore.getItem(DISABLED) !== wanted.baseURL) session.register(token.data).catch(() => {})
})
export async function setNativePushEnabled(on: boolean): Promise<void> {
  if (!wanted) return
  if (on) await SecureStore.deleteItemAsync(DISABLED)
  else SecureStore.setItem(DISABLED, wanted.baseURL, STORAGE)
  await syncNativePush()
}
export async function clearNativePush(): Promise<void> {
  const previous = wanted?.baseURL
  canRegister = false
  wanted = null
  const removed = session.clear().catch(() => {}) // the server's copy, 10 s per request (request above)
  await KinwallNative?.clearPushEncryption?.().catch(() => {})
  // This device's side first, so a sign-out offline isn't left waiting on the server for it.
  await Notifications.dismissAllNotificationsAsync().catch(() => {})
  await SecureStore.deleteItemAsync(SAVED).catch(() => {})
  await SecureStore.deleteItemAsync(DISABLED).catch(() => {})
  await removed
  if (previous) await revokeDeviceGateway(previous).catch(() => {})
}
