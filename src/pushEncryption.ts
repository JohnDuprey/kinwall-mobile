import { ApiError } from './api.ts'

export type PushEncryption = { v: 1; k: string; p256dh: string; auth: string }
type Hint = { type: string; server: string; url?: string }

/** The registration endpoints also use 403 for permissions unrelated to token ownership. */
export const foreignPushToken = (error: unknown) =>
  error instanceof ApiError && error.status === 403 && error.message === 'Different device'

/** An omitted confirmation is a legacy registration. An explicit disagreement can be retried. */
export function pushKeyConfirmation(encryption: PushEncryption | null, keyId: string | null | undefined) {
  if (keyId === undefined) return 'unconfirmed'
  if (keyId !== (encryption?.k ?? null)) return 'mismatch'
  return keyId === null ? 'unconfirmed' : 'confirmed'
}

// Retry only the signed-in server request. Gateway enrollment must never receive this block.
export async function putPush<T>(body: object, send: (body: object) => Promise<T>): Promise<T> {
  try { return await send(body) }
  catch (error) {
    if (!(error instanceof ApiError && error.status === 400 && 'encryption' in body)) throw error
    const { encryption: _, ...legacy } = body
    return send(legacy)
  }
}

export function openedPush(box: unknown, kind: 'alert' | 'routine-sync', open?: (json: string) => Hint | null) {
  if (!box || !open) return
  try {
    const hint = open(JSON.stringify(box))
    if (hint?.type === kind) return hint
  } catch { /* Keychain unavailable or invalid envelope */ }
}
