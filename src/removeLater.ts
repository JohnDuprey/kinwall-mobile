// Removals a sign-out couldn't finish because the server didn't answer: the widgets' and Watch's
// keys (DELETE /api/device-keys/self) and the OAuth grant (POST /oauth/revoke). Each credential is
// kept only in secure storage (src/sharedKey.ts: the Keychain on iOS, the Keystore on Android),
// used for nothing but its own removal, and dropped once the server itself has answered (a key
// already gone answers 401) or after 30 days. Each is written down before it is sent.

export type Removal =
  | { kind: 'key'; baseURL: string; key: string; at?: number }
  | { kind: 'grant'; baseURL: string; clientId: string; refreshToken: string; at?: number }
/** Where the waiting ones are kept. */
export type Box = { get(): Promise<string | null>; set(v: string | null): Promise<void> }
/** Sends one removal: true when the server answered for good, false to try again later. */
export type Send = (r: Removal) => Promise<boolean>

const KEEP_FOR = 30 * 86_400_000
let queue: Promise<unknown> = Promise.resolve()
/** One change to the box at a time (a sign-out removes several at once). */
const serial = <T>(f: () => Promise<T>): Promise<T> => { const p = queue.then(f, f); queue = p.catch(() => {}); return p }
const load = async (box: Box): Promise<Removal[]> => { try { return JSON.parse((await box.get()) ?? '[]') } catch { return [] } }
const store = (box: Box, all: Removal[]) => box.set(all.length ? JSON.stringify(all) : null)

/** Same credential: the box keeps each removal once, and drops only the one that was answered. */
const same = (a: Removal, b: Removal) => a.kind === b.kind && a.baseURL === b.baseURL &&
  (a.kind === 'key' ? a.key === (b as typeof a).key : a.refreshToken === (b as typeof a).refreshToken)
const drop = (box: Box, gone: Removal[]) =>
  serial(async () => store(box, (await load(box)).filter((r) => !gone.some((g) => same(g, r)))))

/** Writes it down first, then sends it once `ready` settles, and drops it once the server has
 * answered: an app killed before the answer finishes it next time it opens (retryRemovals).
 * Resolves once it is written down; `sent` once it was sent. */
export async function removeNowOrLater(r: Removal, box: Box, send: Send, ready: Promise<unknown> = Promise.resolve(), now = Date.now()): Promise<{ sent: Promise<void> }> {
  // Secure storage failing (a Keychain or Keystore error) must not stop the removal: send it once anyway.
  await serial(async () => { const all = await load(box); if (!all.some((k) => same(k, r))) await store(box, [...all, { ...r, at: now }]) }).catch(() => {})
  return { sent: ready.then(() => send(r)).catch(() => false).then((answered) => answered ? drop(box, [r]).catch(() => {}) : undefined) }
}

/** Tries the waiting ones again (the app opening, or coming back). The box isn't held while
 * sending, so a sign-out meanwhile still writes its own down; only the answered (or 30 days old)
 * ones are dropped. */
export async function retryRemovals(box: Box, send: Send, now = Date.now(), signedInTo?: string): Promise<void> {
  const gone: Removal[] = []
  for (const r of await serial(() => load(box))) {
    if (now - (r.at ?? now) > KEEP_FOR) gone.push(r)
    else if (mayRetry(r.baseURL, signedInTo) && (await send(r).catch(() => false))) gone.push(r)
  }
  if (gone.length) await drop(box, gone)
}

/** Where a waiting removal may be sent again. Over https the certificate shows it is the same
 * server. A plain http address (a home server on the local network) may by then be someone else's
 * device on another network, and a health check proves nothing, so only once this app has signed
 * in there again: the person trusts that address with a sign-in anyway. */
export function mayRetry(baseURL: string, signedInTo?: string): boolean {
  try {
    const at = new URL(baseURL)
    return at.protocol === 'https:' || (!!signedInTo && new URL(signedInTo).origin === at.origin)
  } catch { return false }
}

/** Kinwall's own answer, not a captive portal's page, a proxy's error or a rate limit: revoking a
 * grant answers 200 with no body (RFC 7009, whether or not it matched); removing a key answers 200
 * {"ok":true}, or 400/401 with an error when the key is no longer one (already removed). fetch
 * follows redirects, so a response from another URL is a redirect: not an answer. */
export async function answered(kind: Removal['kind'], sentTo: string, res: { status: number; url?: string; text(): Promise<string> }): Promise<boolean> {
  if (res.url && res.url !== sentTo) return false
  const text = await res.text().catch(() => null)
  if (text === null) return false
  if (kind === 'grant') return res.status === 200 && text === ''
  let body: { ok?: unknown; error?: unknown } | null = null
  try { body = JSON.parse(text) } catch {}
  return (res.status === 200 && body?.ok === true) || ((res.status === 400 || res.status === 401) && typeof body?.error === 'string')
}
