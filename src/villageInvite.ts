import { routeWaitScript, type PageLink } from './routeWait.ts'

// The public link from kinwall's server/src/village.ts and web/src/villageInvite.ts.
const BASE64URL = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'
const PUBLIC_INVITE_PATH = /^[^/?#@%]+\/#\/village\?code=[A-Za-z0-9]{5}(?:-[A-Za-z0-9]{5}){3}(?:&name=([A-Za-z0-9_-]{1,320}))?$/

export function villageInviteAddress(raw: string): string | null {
  if (raw.length > 500 || /[\\\s\p{Cc}]/u.test(raw)) return null
  const scheme = /^https?:\/\//i.exec(raw)
  const match = scheme && PUBLIC_INVITE_PATH.exec(raw.slice(scheme[0].length))
  if (!match) return null
  const name = match[1]
  try {
    new URL(raw)
    if (name) {
      // Same UTF-8 and display-name limits as the web page. Keep only the encoded original.
      if (name.length % 4 === 1) return null
      const bytes = new Uint8Array(Math.floor(name.length * 6 / 8))
      for (let i = 0; i < bytes.length; i++) {
        const bit = i * 8
        const index = Math.floor(bit / 6)
        const pair = (BASE64URL.indexOf(name[index]!) << 6) | BASE64URL.indexOf(name[index + 1]!)
        bytes[i] = pair >> (4 - bit % 6)
      }
      const decoded = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes)
      if (!decoded || decoded.length > 80 || decoded.trim() !== decoded
        || /[\p{Cc}\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]/u.test(decoded)) return null
    }
    return raw
  } catch { return null }
}

export type VillageInvite = PageLink
export { createPageLinkHandoff as createVillageInviteHandoff } from './routeWait.ts'

/** Match web/src/shareLink.ts and web/src/villageInvite.ts. Check the actual document before
 * changing the hash, and send no invite material back through the bridge. */
export function villageInviteScript(invite: VillageInvite): string {
  const origin = new URL(invite.server).origin
  const source = new URL(invite.url)
  const hash = source.origin === origin ? source.hash
    : '#/settings?tab=family&section=village&invite=' + encodeURIComponent(invite.url)
  return routeWaitScript('village', origin, 'village-invite', `
    if (supported) location.hash = ${JSON.stringify(hash)};
    window.webkit.messageHandlers.kinwall.postMessage({ type: 'villageInviteResult', id: ${JSON.stringify(invite.id)}, applied: supported });
  `)
}

function privateLinkRoute(text: string): boolean {
  return /#\/(?:open-stay|stay-link)\?|#\/village\?|#\/settings\?(?:[^#\s]*&)?invite=/i.test(text)
}

/** A private link fragment can appear in native navigation events even when the page never posts it. */
export function safeLastRoute(url: string): string | null {
  return privateLinkRoute(url) ? null : url
}

export function safeLoadDetail(description: string, url: string): string {
  if (privateLinkRoute(url) || privateLinkRoute(description)) return ''
  try { if (privateLinkRoute(decodeURIComponent(description))) return '' } catch {}
  return description
}
