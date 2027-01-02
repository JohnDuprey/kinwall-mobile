import { routeWaitScript, type PageLink } from './routeWait.ts'

const uuid = '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}'
const publicStay = new RegExp('^https?://(?:[A-Za-z0-9.-]+|\\[[0-9a-fA-F:]+\\])(?::[0-9]{1,5})?/stay-link#/stay-link\\?code=' + uuid + '(?:&group=' + uuid + ')?$')

/** Same public fragment as the web app. Keep its original address for the receiving server or browser. */
export function stayLinkAddress(raw: string): string | null {
  if (!publicStay.test(raw) || /\s/.test(raw)) return null
  try { new URL(raw); return raw } catch { return null }
}

export function stayLinkTarget(url: string, server: string | null, demo: boolean): { server: string } | 'browser' | null {
  if (!server) return null
  return demo && new URL(url).origin !== new URL(server).origin ? 'browser' : { server }
}

export function stayLinkScript(link: PageLink): string {
  const hash = '#/open-stay?link=' + encodeURIComponent(link.url)
  return routeWaitScript('stay', new URL(link.server).origin, 'stay-link', `
    if (supported) location.hash = ${JSON.stringify(hash)};
    window.webkit.messageHandlers.kinwall.postMessage({ type: 'stayLinkResult', id: ${JSON.stringify(link.id)}, applied: supported });
  `)
}
