// Android 17: an app that targets it (API 37) needs ACCESS_LOCAL_NETWORK (Nearby devices) to reach the
// home network, and its web view follows the app. Which servers that is. No React Native imports,
// so test/localNetwork.test.ts runs it under node.

/** A server on the home network: a private, link-local or carrier-grade NAT IP, an IPv6 link-local
 * or unique local one, or a name only a home network resolves (.local, .lan, .home, .home.arpa,
 * .internal, or one word). Loopback isn't the local network. */
// ponytail: names are a guess (nas.example.com may be on the LAN too); look up the IP if that matters.
export function isLocalAddress(url: string): boolean {
  let host: string
  try { host = new URL(url).hostname.toLowerCase().replace(/^\[|\]$/g, '') } catch { return false }
  const ip = /^(\d+)\.(\d+)\.\d+\.\d+$/.exec(host)
  if (ip) {
    const [a, b] = [Number(ip[1]), Number(ip[2])]
    return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 169 && b === 254) || (a === 100 && b >= 64 && b <= 127)
  }
  if (host.includes(':')) return /^fe[89ab]/.test(host) || /^f[cd]/.test(host)
  if (host === 'localhost') return false
  return !host.includes('.') || /\.(local|lan|home|home\.arpa|internal)$/.test(host)
}
