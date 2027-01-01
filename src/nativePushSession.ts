import { foreignPushToken, pushKeyConfirmation, type PushEncryption } from './pushEncryption.ts'
import type { PushProblem, PushStatus } from './pushGatewayRegistration'
type Connection = { baseURL: string; key: string }

export type PushRegistration = { baseURL: string; id: string; push: boolean; encryptionKeyId?: string; expiresAt?: number; problem?: PushProblem }
export const pushRegistrationActive = (r: PushRegistration | null, server: string, now = Date.now()) =>
  r?.baseURL === server && r.push && (r.expiresAt === undefined || r.expiresAt > now)
type Dependencies = {
  encryption?(): Promise<PushEncryption | null>
  register(c: Connection, token: string, encryption: PushEncryption | null): Promise<PushStatus & { subscription: { id: string } }>
  remove(c: Connection, id: string): Promise<void>
  changed(r: PushRegistration | null): void
  now?(): number
}
// The app asks to register on every resume and page load. The same token for the same sign-in is
// sent again only this often, or when a gateway credential is within RENEW_MS of expiring.
const REREGISTER_MS = 12 * 3600_000
const RENEW_MS = 86400_000
const BLOCKED_RETRY_MS = 60_000

/** Serialize registration and cleanup so a response arriving after sign-out cannot register the
 * old family again. Token refreshes use the same server subscription and preserve preferences. */
export class NativePushSession {
  private device: Connection | null = null
  private epoch = 0
  private queue: Promise<unknown> = Promise.resolve()
  registration: PushRegistration | null = null
  private sent: { device: Connection; token: string; at: number; requestedKeyId?: string } | null = null // in memory: a cold start sends once
  private blocked: { device: Connection; token: string; at: number } | null = null
  private deps: Dependencies
  constructor(deps: Dependencies) { this.deps = deps }
  setDevice(c: Connection) { this.epoch++; this.device = c }
  private run(task: () => Promise<void>) {
    const next = this.queue.catch(() => {}).then(task)
    this.queue = next
    return next
  }
  register(token: string, afterRevocation = false) {
    const c = this.device, epoch = this.epoch
    return this.run(async () => {
      if (!c || epoch !== this.epoch) return
      const blocked = this.blocked
      const sameBlocked = blocked?.device === c && blocked.token === token
      if (afterRevocation && !sameBlocked) return
      const now = this.deps.now?.() ?? Date.now()
      if (!afterRevocation && sameBlocked && now - blocked.at < BLOCKED_RETRY_MS) return
      if (!sameBlocked) this.blocked = null
      const encryption = await this.deps.encryption?.() ?? null
      if (epoch !== this.epoch) return
      const r = this.registration, last = this.sent
      if (r && last && last.device === c && last.token === token && last.requestedKeyId === encryption?.k && now - last.at < REREGISTER_MS
        && (r.expiresAt === undefined || r.expiresAt - now > RENEW_MS)) return
      let result
      try { result = await this.deps.register(c, token, encryption) }
      catch (error) {
        if (!foreignPushToken(error)) throw error
        if (epoch === this.epoch) {
          this.blocked = { device: c, token, at: this.deps.now?.() ?? Date.now() }
          this.sent = null
          this.registration = r?.baseURL === c.baseURL ? { baseURL: r.baseURL, id: r.id, push: false, problem: 'server' } : null
          this.deps.changed(this.registration)
        }
        return
      }
      if (epoch !== this.epoch) { await this.deps.remove(c, result.subscription.id); return }
      this.blocked = null
      const confirmation = pushKeyConfirmation(encryption, result.encryptionKeyId)
      this.registration = { baseURL: c.baseURL, id: result.subscription.id, push: result.push,
        ...(result.push && encryption && confirmation === 'confirmed' ? { encryptionKeyId: encryption.k } : {}),
        ...(result.gatewayExpiresAt !== undefined ? { expiresAt: result.gatewayExpiresAt } : {}),
        ...(!result.push && result.problem ? { problem: result.problem } : {}) }
      this.sent = confirmation === 'mismatch' ? null : { device: c, token, at: now, requestedKeyId: encryption?.k }
      this.deps.changed(this.registration)
    })
  }
  /** The old grant may finish revoking while the new sign-in's first request is still in flight. */
  retryBlocked(baseURL: string) {
    return this.queue.catch(() => {}).then(() => {
      const blocked = this.blocked
      if (blocked?.device === this.device && blocked.device.baseURL === baseURL) return this.register(blocked.token, true)
    })
  }
  clear() {
    const c = this.device
    this.epoch++; this.device = null
    return this.run(async () => {
      const r = this.registration
      this.registration = null
      this.blocked = null
      this.deps.changed(null)
      if (c && r && c.baseURL === r.baseURL) await this.deps.remove(c, r.id)
    })
  }
}
