type RouteWait = 'village' | 'recipe'

function slot(kind: RouteWait): string {
  return 'window[' + JSON.stringify(kind === 'village' ? '__kinwallCancelVillageRoute' : '__kinwallCancelRecipeRoute') + ']'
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
