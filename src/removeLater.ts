// Removals a sign-out couldn't finish because the server didn't answer: the widgets' and Watch's
// keys (DELETE /api/device-keys/self) and the OAuth grant (POST /oauth/revoke). Each credential is
// kept only in secure storage (src/sharedKey.ts: the Keychain on iOS, the Keystore on Android),
// used for nothing but its own removal, and dropped once the server has answered (whatever it
// says: a key already gone answers 401) or after 30 days.

export type Removal =
  | { kind: 'key'; baseURL: string; key: string; at?: number }
  | { kind: 'grant'; baseURL: string; clientId: string; refreshToken: string; at?: number }
/** Where the waiting ones are kept. */
export type Box = { get(): Promise<string | null>; set(v: string | null): Promise<void> }
/** Sends one removal: true when the server answered, false when it couldn't be reached. */
export type Send = (r: Removal) => Promise<boolean>

const KEEP_FOR = 30 * 86_400_000
let queue: Promise<unknown> = Promise.resolve()
/** One change to the box at a time (a sign-out removes several at once). */
const serial = <T>(f: () => Promise<T>): Promise<T> => { const p = queue.then(f, f); queue = p.catch(() => {}); return p }
const load = async (box: Box): Promise<Removal[]> => { try { return JSON.parse((await box.get()) ?? '[]') } catch { return [] } }
const store = (box: Box, all: Removal[]) => box.set(all.length ? JSON.stringify(all) : null)

/** Removes it now, or keeps it to try again (retryRemovals) when the server can't be reached. */
export async function removeNowOrLater(r: Removal, box: Box, send: Send, now = Date.now()): Promise<void> {
  if (await send(r).catch(() => false)) return
  await serial(async () => store(box, [...(await load(box)), { ...r, at: now }]))
}

/** Tries the waiting ones again (the app opening, or coming back): keeps only those still unanswered. */
export function retryRemovals(box: Box, send: Send, now = Date.now()): Promise<void> {
  return serial(async () => {
    const left: Removal[] = []
    for (const r of await load(box)) {
      if (now - (r.at ?? now) > KEEP_FOR) continue
      if (!(await send(r).catch(() => false))) left.push(r)
    }
    await store(box, left)
  })
}
