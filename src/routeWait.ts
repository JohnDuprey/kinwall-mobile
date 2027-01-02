type RouteWait = 'village' | 'recipe' | 'stay'

function slot(kind: RouteWait): string {
  return 'window[' + JSON.stringify({ village: '__kinwallCancelVillageRoute', recipe: '__kinwallCancelRecipeRoute', stay: '__kinwallCancelStayRoute' }[kind]) + ']'
}

export function cancelRouteWaitScript(kind: RouteWait): string {
  const cancel = slot(kind)
  return `if (${cancel}) ${cancel}(); true;`
}

/** Missing data-routes can mean the app bundle hasn't started. An empty or older list is final.
 * A page departure, cancellation, or replacement clears the timer and the captured route. */
export function routeWaitScript(kind: RouteWait, origin: string, token: string, apply: string): string {
  const cancel = slot(kind)
  return `(function () {
    if (${cancel}) ${cancel}();
    var deadline = Date.now() + 5000;
    var timer;
    var stopped = false;
    function stop() {
      if (stopped) return;
      stopped = true;
      clearTimeout(timer);
      window.removeEventListener('pagehide', stop);
      delete ${cancel};
    }
    function check() {
      if (stopped) return;
      if (location.origin !== ${JSON.stringify(origin)} || location.pathname.indexOf('/plugins/') === 0) { stop(); return; }
      var routes = document.documentElement && document.documentElement.dataset.routes;
      if (typeof routes !== 'string' && Date.now() < deadline) { timer = setTimeout(check, 50); return; }
      stop();
      var supported = typeof routes === 'string' && routes.split(/\\s+/).indexOf(${JSON.stringify(token)}) >= 0;
      try { ${apply} } catch (e) {}
    }
    ${cancel} = stop;
    window.addEventListener('pagehide', stop);
    check();
  })(); true;`
}

export type PageLink = { id: number; server: string; url: string }

/** One in-memory handoff, tied to the signed-in server at receipt. A reply only carries its ID. */
export function createPageLinkHandoff(
  changed: (link: PageLink | null) => void,
  browser: (url: string) => void,
  wait = (run: () => void) => {
    const timer = setTimeout(run, 15_000)
    return () => clearTimeout(timer)
  },
) {
  let pending: PageLink | null = null
  let stopWaiting: (() => void) | undefined
  let nextId = 0
  const result = (id: unknown, applied: boolean) => {
    if (!pending || id !== pending.id) return
    const { url } = pending
    pending = null
    stopWaiting?.()
    stopWaiting = undefined
    changed(null)
    if (!applied) browser(url)
  }
  return {
    open(url: string, server: string | null) {
      if (!server) { browser(url); return }
      if (pending?.url === url && pending.server === server) return
      stopWaiting?.()
      const link = { id: ++nextId, server, url }
      pending = link
      stopWaiting = wait(() => result(link.id, false))
      changed(link)
    },
    serverChanged(server: string | null) {
      if (pending && pending.server !== server) result(pending.id, false)
    },
    isPending(id: number) { return pending?.id === id },
    result,
  }
}
