export type LoadError = { code: number; domain?: string; description: string }
type Options<T> = {
  platform: string
  active: () => boolean
  restart: () => void
  fail: (error: LoadError) => void
  schedule: (run: () => void, delay: number) => T
  cancel: (timer: T) => void
}

/** A waking phone may briefly have no network. Retry connection failures twice;
 * certificate and other errors still need the user's attention. */
export function createLoadRecovery<T>(options: Options<T>) {
  let attempts = 0
  let pending = false
  let timer: T | undefined
  const clear = () => {
    if (timer !== undefined) options.cancel(timer)
    timer = undefined
    pending = false
  }
  const resume = () => {
    if (!pending || !options.active()) return
    clear()
    options.restart()
  }
  const reset = () => { clear(); attempts = 0 }
  return {
    failed(error: LoadError) {
      clear()
      if (!transient(options.platform, error) || attempts >= 2) { options.fail(error); return }
      pending = true
      timer = options.schedule(() => { timer = undefined; resume() }, ++attempts === 1 ? 1000 : 3000)
    },
    cancel: clear,
    loaded: reset,
    retry() { reset(); options.restart() },
    resume,
    dispose: clear,
  }
}

/** A connection failure (offline, a server that's down or asleep, a slow network), as opposed to a
 * certificate or other error that needs the person's attention. */
function transient(platform: string, error: LoadError): boolean {
  return platform === 'ios'
    ? error.domain === 'NSURLErrorDomain' && [-1001, -1003, -1004, -1005, -1006, -1009].includes(error.code)
    : platform === 'android' && [-2, -6, -7, -8].includes(error.code)
}

export type LoadProblem = {
  /** A store page that fixes it (an outdated Android System WebView), shown instead of Try again. */
  update?: string
  title: string; message: string; detail: string; reconnect: boolean }

/** What the error screen says, in plain words. `reconnect`: a connection failure, which the app
 * retries by itself once the server answers again (createReconnect). `detail` is the system's own
 * text, shown small for support. */
export function loadProblem(platform: string, error: LoadError, host: string): LoadProblem {
  const detail = error.description
  const offline = (platform === 'ios' && error.domain === 'NSURLErrorDomain' && error.code === -1009) || /INTERNET_DISCONNECTED|ADDRESS_UNREACHABLE|NETWORK_CHANGED/.test(detail)
  if (offline) return { title: "You're offline", message: 'Kinwall opens by itself as soon as this device is back online.', detail, reconnect: true }
  if (transient(platform, error)) return { title: "Can't reach Kinwall", message: `${host} isn't answering. Kinwall keeps trying and opens as soon as it does.`, detail, reconnect: true }
  const certificate = (platform === 'ios' && error.domain === 'NSURLErrorDomain' && error.code <= -1200 && error.code >= -1206) || (platform === 'android' && error.code === -11) || /certificate|SSL/i.test(detail)
  if (certificate) return { title: "Can't open Kinwall securely", message: `${host}'s security certificate isn't trusted. Check the address, or ask whoever runs your Kinwall server.`, detail, reconnect: false }
  return { title: "Can't reach Kinwall", message: `Something went wrong opening ${host}.`, detail, reconnect: false }
}

/** On the error screen after a connection failure: ask the server (`check`, a light request outside
 * the web view) every few seconds while the app is open, and reload the page (`back`) once it
 * answers, so coming back online needs no tap. Gaps grow to 30 seconds. */
export function createReconnect<T>(options: Omit<Options<T>, 'platform' | 'fail' | 'restart'> & { check: () => Promise<boolean>; back: () => void }) {
  const delays = [3000, 5000, 10000, 20000, 30000]
  let tries = 0
  let timer: T | undefined
  let running = false
  let waiting = false // came due in the background: check on the next resume
  const clear = () => { if (timer !== undefined) options.cancel(timer); timer = undefined }
  const next = () => { clear(); if (running) timer = options.schedule(run, delays[Math.min(tries++, delays.length - 1)]!) }
  const run = async () => {
    timer = undefined
    if (!running) return
    if (!options.active()) { waiting = true; return }
    let ok = false
    try { ok = await options.check() } catch {}
    if (!running) return
    if (ok) { running = false; options.back(); return }
    next()
  }
  return {
    start() { running = true; tries = 0; waiting = false; next() },
    resume() { if (running && (waiting || timer === undefined)) { waiting = false; clear(); void run() } },
    stop() { running = false; waiting = false; clear() },
  }
}

/** Each check belongs to one page and one foreground visit. A delayed answer or
 * timeout from an older check must never restart its replacement. */
export function createPageProbe<T>(options: Omit<Options<T>, 'platform' | 'fail'> & { send: (id: number) => void; fail?: () => void }) {
  let generation = 0
  let unanswered = 0 // restarts in a row with no answer: a page whose scripts never run (an outdated WebView) would restart forever
  let waiting: number | null = null
  let timer: T | undefined
  const cancel = () => {
    if (timer !== undefined) options.cancel(timer)
    timer = undefined
    waiting = null
  }
  return {
    cancel,
    start() {
      if (!options.active()) return
      cancel()
      const id = ++generation
      waiting = id
      timer = options.schedule(() => {
        if (waiting !== id) return
        cancel()
        if (!options.active()) return
        if (unanswered++ < 3) options.restart()
        else { unanswered = 0; options.fail?.() }
      }, 8000)
      options.send(id)
    },
    answer(id: unknown) {
      if (waiting === null || id !== waiting) return false
      cancel()
      unanswered = 0
      return true
    },
  }
}

/** The oldest Android System WebView (Chrome version) Kinwall's web app runs in: its older-browser
 * build keeps syntax Safari 12 has (optional catch binding, object spread), which Chrome got in 66.
 * Android 7 phones that never updated the WebView ship Chrome 51 to 53 and draw a blank page. */
export const MIN_WEBVIEW = 66

/** The error screen for a WebView too old for the web app, or null when it's new enough. */
export function outdatedWebView(userAgent: string): LoadProblem | null {
  const v = /Chrome\/(\d+)/.exec(userAgent)
  if (!v || Number(v[1]) >= MIN_WEBVIEW) return null
  return {
    title: 'Update Android System WebView',
    message: `Kinwall needs a newer Android System WebView than this device has (version ${v[1]}). Update it from Google Play, then open Kinwall again.`,
    detail: '', reconnect: false,
    update: 'market://details?id=com.google.android.webview',
  }
}
