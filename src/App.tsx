import { openedPush } from './pushEncryption'
import * as Linking from 'expo-linking'
import * as Notifications from 'expo-notifications'
import * as WebBrowser from 'expo-web-browser'
import { useCallback, useEffect, useRef, useState } from 'react'
import { AppState, Platform, Pressable, ScrollView, StatusBar as SystemBar, Text, View } from 'react-native'
import * as SplashScreen from 'expo-splash-screen'
import { StatusBar } from 'expo-status-bar'
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context'
import type { Tokens } from './oauth'
import { DEMO_URL, enterDemo, leaveDemo } from './demo'
import { refreshReminders, refreshRemindersOnResume, scheduleBackgroundRefresh } from './reminders'
import { atMostEvery } from './throttle'
import { LOCAL_NETWORK_DENIED, askLocalNetwork, clearServer, loadServer, resaveServer, saveServer } from './server'
import { ServerEntry } from './ServerEntry'
import { type Session, freshTokens, loadSession, signOut } from './session'
import { retryRemovalsNow, syncWatch, widgetConnection } from './sharedKey'
import { type LinkAction, createLinkInbox, groceriesRoute, publicRecipePage, routeFor, notificationRoute, schemeLink, sharedRecipeRoute, webLink } from './links'
import { isProviderReturn, providerReturnUrl } from './providerReturn'
import { type VillageInvite, createVillageInviteHandoff, safeLastRoute } from './villageInvite'
import { createPageLinkHandoff, type PageLink } from './routeWait'
import { stayLinkTarget } from './stayLink'
import { type Features, features, lists } from './api'
import { pickGroceries } from './widgetData'
import { showSampleCooking, showSampleMedication } from './liveActivities'
import { syncSpotlight } from './spotlight'
import { endAllActivities, endStaleActivities } from './liveActivities'
import { SignIn } from './SignIn'
import { WebShell } from './WebShell'
import { hideSplash, useUi } from './theme'
import KinwallNative from '../modules/kinwall-native'

// The launch screen stays up until the saved session is known and what's under it has painted
// (hideSplash), so a signed-in launch never shows the sign-in screen or the app's own colors.
SplashScreen.preventAutoHideAsync().catch(() => {})

// Links (a widget, a shortcut, the Groceries tile) are heard from the start, before App is up: the
// process is often already running without a screen (the reminders' background refresh), and then
// Android hands the link over as soon as the screen opens, before App listens; the tile opened Home.
const links = createLinkInbox(Linking.getInitialURL)
Linking.addEventListener('url', (e) => links.receive(e.url))

/** The phone and tablet app: the household's own Kinwall web app, full screen, in a native frame
 * (docs/PLAN.md). First launch asks for the server, then signs in (OAuth in the system's auth
 * sheet, or a pairing code). */

// Coming back to the app: reminders, ended Live Activities, Spotlight and the Watch, at most once a
// minute (iOS can report the app active again every few seconds).
const resumeSync = atMostEvery(60_000, () => { refreshRemindersOnResume(); endStaleActivities(); syncSpotlight(); syncWatch().catch(() => {}) })

type SharedLink = Extract<LinkAction, { shared: string }>

export default function App() {
  const [server, setServer] = useState<string | null | undefined>() // undefined: still loading
  const [session, setSession] = useState<Session>(null)
  const [lanBlocked, setLanBlocked] = useState(false) // Android 17: a home-network server without Nearby devices
  const [route, setRoute] = useState<string | null>(null) // a tab to show, from a widget link or a reminder
  const [invite, setInvite] = useState<VillageInvite | null>(null)
  const [villageHandoff] = useState(() => createVillageInviteHandoff(setInvite, openBrowser))
  const [awaitingStay, setAwaitingStay] = useState<string | null>(null)
  const [pairedStayServer, setPairedStayServer] = useState<string | null>(null)
  const [stay, setStay] = useState<PageLink | null>(null)
  const [stayHandoff] = useState(() => createPageLinkHandoff(setStay, openBrowser))
  const changingServer = useRef(false)
  const handledProvider = useRef<string | null>(null)
  // The server a kinwall:// link may open a page on: the one signed in to (not the demo's).
  const signedIn = useRef<string | null>(null)
  signedIn.current = server && session && session.mode !== 'demo' && !changingServer.current ? server : null
  const inviteServer = useRef<string | null>(null)
  inviteServer.current = lanBlocked ? null : signedIn.current
  useEffect(() => { villageHandoff.serverChanged(inviteServer.current) }, [server, session, lanBlocked, villageHandoff])
  // Pairing creates the native session before the web page has a device key.
  const stayServer = session && !lanBlocked && (session.mode !== 'paired' || pairedStayServer === server) ? server ?? null : null
  useEffect(() => {
    stayHandoff.serverChanged(stayServer)
    if (!awaitingStay) return
    const target = stayLinkTarget(awaitingStay, stayServer, session?.mode === 'demo')
    if (!target) return
    setAwaitingStay(null)
    if (target === 'browser') openBrowser(awaitingStay)
    else stayHandoff.open(awaitingStay, target.server)
  }, [awaitingStay, stayServer, session?.mode, stayHandoff])
  const openStay = useCallback((url: string) => {
    if (Platform.OS === 'ios') WebBrowser.dismissBrowser().catch(() => {})
    setAwaitingStay(url)
  }, [])
  const ui = useUi()
  const tapped = Notifications.useLastNotificationResponse()

  // The demo is never saved, so a fresh launch clears anything it left for the widgets and reminders.
  // The saved server and sign-in come from the Keychain. The address is saved "after first unlock"
  // (src/server.ts), but one saved by an older build stays "when unlocked" until it's saved again,
  // which resaveServer does once the read works; until then iOS refuses it while the phone is
  // locked: iOS can start the app in the background then (its reminder refresh), and the first read
  // failing left a blank screen until the app was closed. So a failed read tries again when it's opened.
  useEffect(() => {
    if (__DEV__ && process.env.EXPO_PUBLIC_ROUTINE_PREVIEW === '1') {
      setSession({ mode: 'demo' }); setServer(DEMO_URL); setRoute('routine'); hideSplash(); return
    }
    leaveDemo()
    let done = false
    const load = () => { if (!done) loadServer().then(async (s) => { if (s) setLanBlocked((await askLocalNetwork(s)) !== 'granted'); const ses = s ? await launchSession(s) : null; done = true; setSession(ses); setServer(s); resaveServer().catch(() => {}) }).catch(() => {}) }
    load()
    const sub = AppState.addEventListener('change', (s) => { if (s === 'active') load() })
    return () => sub.remove()
  }, [])
  // The native screens (address, sign-in) are ready as soon as they're shown; the web view hides
  // the launch screen itself once the page has painted (src/WebShell.tsx).
  useEffect(() => { if (server === null || (server && (!session || lanBlocked))) hideSplash() }, [server, session, lanBlocked])

  // Widget links: family.kinwall.app:/open?to=chores (or home, lists), plus &done=<chore id>
  // to tap that chore in the web app (it asks "Who did it?" or opens the checklist); and what the
  // share sheet added (to=shared&link=…), to check it.
  // Every link, not useURL's latest: tapping the same widget twice is the same URL, which useURL
  // doesn't pass on again, so the second tap left the app wherever it was.
  useEffect(() => {
    const open = (u: string | null, receivedOn = inviteServer.current) => {
      if (!u) return
      // Provider callbacks also use these listeners. Keeping useURL would retain every invite
      // in the hook after it was handed to the web view.
      if (isProviderReturn(u)) {
        if (handledProvider.current === u) return
        handledProvider.current = u
        if (Platform.OS === 'ios') WebBrowser.dismissBrowser().catch(() => {})
        const callback = signedIn.current ? providerReturnUrl(u, signedIn.current) : null
        if (callback) setRoute(callback)
        return
      }
      // kinwall:// and https links (src/links.ts schemeLink, webLink): a page here, another family's
      // recipe to look up, or the page in the browser.
      const s = schemeLink(u, signedIn.current) ?? webLink(u, signedIn.current)
      if (s && 'villageInvite' in s) {
        if (Linking.getLinkingURL() === u) Linking.clearInitialURL()
        const target = receivedOn === inviteServer.current ? receivedOn : null
        if (target && Platform.OS === 'ios') WebBrowser.dismissBrowser().catch(() => {})
        villageHandoff.open(s.villageInvite, target)
        return
      }
      if (s && 'stayLink' in s) {
        if (Linking.getLinkingURL() === u) Linking.clearInitialURL()
        openStay(s.stayLink)
        return
      }
      if (__DEV__ && u.includes('debug=medication')) showSampleMedication(); if (__DEV__ && u.includes('debug=cooking')) showSampleCooking()
      if (s && 'shared' in s) { openShared(s as SharedLink, signedIn.current); return }
      if (s && 'browser' in s) { openBrowser(s.browser); return }
      if (s && Platform.OS === 'ios') WebBrowser.dismissBrowser().catch(() => {}) // a link tapped in the in-app browser
      const r = s ? s.route : routeFor(u, server)
      if (r) resolve(r).then(setRoute)
    }
    // Another family's recipe: shown with Save (the web app's import sheet) when anyone may see it,
    // else its page in the browser. Signed out or a new server by the time it's known: the browser.
    const openShared = async (s: SharedLink, on: string | null) => {
      const open = await publicRecipe(s.shared)
      if (!open || signedIn.current !== on) { openBrowser(s.browser); return }
      if (Platform.OS === 'ios') WebBrowser.dismissBrowser().catch(() => {})
      setRoute(sharedRecipeRoute(s.shared))
    }
    if (server === undefined) return
    const receivedOn = inviteServer.current
    return links.listen(open, (u) => open(u, receivedOn))
  }, [server, villageHandoff, openStay])
  // Siri and the Controls (native/ios/OpenIntents.swift) leave their link with the native module:
  // take it at launch, when told, and on every return to the app.
  useEffect(() => {
    const take = () => { const l = KinwallNative?.takeLink?.(); const r = l ? routeFor(l) : null; if (r) resolve(r).then(setRoute) }
    take()
    const sub = KinwallNative?.addListener('link', take)
    const active = AppState.addEventListener('change', (s) => { if (s === 'active') take() })
    return () => { sub?.remove(); active.remove() }
  }, [])
  // A tapped reminder, or its Open, opens its event; its other buttons (Snooze, Taken, Done) run
  // natively without opening the page (native/ios/NotificationActions.swift). Each tap once, once
  // the server is known: it stays the last response, and was applied again after Change server.
  const tappedSeen = useRef<typeof tapped>(null)
  useEffect(() => {
    if (!tapped || server === undefined || tappedSeen.current === tapped) return
    tappedSeen.current = tapped
    if (tapped.actionIdentifier !== Notifications.DEFAULT_ACTION_IDENTIFIER && tapped.actionIdentifier !== 'open') return
    const r = tapped?.notification.request.content.data?.route
    if (typeof r === 'string') setRoute(r)
    else {
      const { trigger, content } = tapped.notification.request
      // Before first unlock the extension may not have had its key. APNs still
      // supplies the original sealed envelope in Expo's trigger payload.
      const sealed = trigger && 'payload' in trigger ? trigger.payload?.sealed : undefined
      const hint = content.data?.url ? content.data : openedPush(sealed, 'alert', KinwallNative?.openPush)
      const link = hint?.url
      const source = hint?.server
      const next = typeof link === 'string' && server ? notificationRoute(link, server, typeof source === 'string' ? source : undefined) : null
      if (next) setRoute(next)
    }
  }, [tapped, server])

  // Reminders are rescheduled each time the app opens or goes to the background (an event just
  // added in the app gets its reminder then; the page doesn't say when its events change, and the
  // background task may not run for hours); Spotlight follows the family's recipes, lists and
  // contacts (src/spotlight.ts).
  useEffect(() => {
    refreshReminders().catch(() => {}); endStaleActivities(); syncSpotlight(); retryRemovalsNow()
    const sub = AppState.addEventListener('change', (s) => { if (s === 'background') { scheduleBackgroundRefresh(); refreshReminders().catch(() => {}) } if (s === 'active') { resumeSync(); retryRemovalsNow() } })
    const watch = KinwallNative?.addListener('watchStateChanged', () => { syncWatch().catch(() => {}) }) // e.g. the Watch app was just installed
    return () => { sub.remove(); watch?.remove() }
  }, [])

  // Leaving the demo is the same as changing server: back to the first screen (the demo was never
  // saved), with its sample widgets and reminders cleared (src/demo.ts).
  const changeServer = useCallback(async () => {
    changingServer.current = true
    signedIn.current = null
    inviteServer.current = null
    villageHandoff.serverChanged(null)
    stayHandoff.serverChanged(null)
    setPairedStayServer(null)
    try {
      endAllActivities()
      if (session?.mode === 'demo') await leaveDemo()
      else { await signOut(session); await clearServer() }
      setSession(null)
      setServer(null)
    } finally { changingServer.current = false }
  }, [session, villageHandoff, stayHandoff])
  const signedOut = useCallback(async () => {
    changingServer.current = true
    signedIn.current = null
    inviteServer.current = null
    villageHandoff.serverChanged(null)
    stayHandoff.serverChanged(null)
    setPairedStayServer(null)
    try {
      if (session?.mode === 'demo') { await leaveDemo(); setServer(null) }
      else await signOut(session)
      setSession(null)
    } finally { changingServer.current = false }
  }, [session, villageHandoff, stayHandoff])
  const tryDemo = useCallback(() => { setSession({ mode: 'demo' }); setServer(DEMO_URL); enterDemo() }, [])
  const onTokens = useCallback((tokens: Tokens) => setSession({ mode: 'oauth', tokens }), [])
  const routeApplied = useCallback(() => setRoute(null), [])

  return (
    <SafeAreaProvider>
      {server === undefined ? null
        : !server ? <SafeAreaView style={ui.root}><ScreenBar dark={ui.dark} /><ServerEntry onConnect={async (u) => { await leaveDemo(); await saveServer(u); setServer(u) }} onDemo={tryDemo} /></SafeAreaView>
        : !session ? <SafeAreaView style={ui.root}><ScreenBar dark={ui.dark} /><SignIn server={server} onSession={setSession} onChangeServer={changeServer} /></SafeAreaView>
        : lanBlocked ? <SafeAreaView style={ui.root}><ScreenBar dark={ui.dark} /><LocalNetworkNeeded server={server} onAllowed={() => setLanBlocked(false)} onChangeServer={changeServer} /></SafeAreaView>
        : <WebShell url={server} session={session} route={route} invite={invite} villageHandoff={villageHandoff} stay={stay} stayHandoff={stayHandoff} onStayLink={openStay} onPairedStayReady={setPairedStayServer} onRouteApplied={routeApplied} onTokens={onTokens} onSignedOut={signedOut} onChangeServer={changeServer} />}
    </SafeAreaProvider>
  )
}

/** Android 17 (an app that targets it) with the Nearby devices permission refused: a home-network
 * server can't be reached, and the page would stay blank. Try again asks again, or opens the app's
 * settings once Android won't ask; coming back with it allowed goes on by itself. */
function LocalNetworkNeeded({ server, onAllowed, onChangeServer }: { server: string; onAllowed: () => void; onChangeServer: () => void }) {
  const ui = useUi()
  useEffect(() => {
    const sub = AppState.addEventListener('change', (s) => { if (s === 'active' && !KinwallNative?.localNetworkNeedsAsking?.()) onAllowed() })
    return () => sub.remove()
  }, [onAllowed])
  const retry = async () => {
    const answer = await askLocalNetwork(server)
    if (answer === 'granted') onAllowed(); else if (answer === 'blocked') Linking.openSettings().catch(() => {})
  }
  return (
    <ScrollView contentContainerStyle={ui.scroll}><View style={ui.screen}>
      <Text style={ui.title} accessibilityRole="header">Allow Nearby devices</Text>
      <Text style={ui.muted}>{LOCAL_NETWORK_DENIED(new URL(server).host)}</Text>
      <Pressable style={ui.button} onPress={retry} accessibilityRole="button"><Text style={ui.buttonText}>Try again</Text></Pressable>
      <Pressable onPress={onChangeServer} accessibilityRole="button"><Text style={ui.link}>Sign out and change server</Text></Pressable>
    </View></ScrollView>
  )
}

/** The status bar over the native screens (address, sign-in). iOS: the system's default style,
 * which follows light and dark by itself; an explicit one could be left dark on a dark screen (the
 * web view's own, or one set before the phone switched to dark). Android: light or dark icons. */
function ScreenBar({ dark }: { dark: boolean }) {
  return Platform.OS === 'ios' ? <SystemBar barStyle="default" hidden={false} /> : <StatusBar style={dark ? 'light' : 'dark'} />
}

/** A link to a page this app won't open (another server, signed out): a browser that can't hand it
 * back to the app, since the app claims Kinwall links on kinwall.family. iPhone: Safari
 * inside the app (a universal link the app opens itself could come straight back). Android: the
 * phone's browser by name (KinwallNative.openInBrowser), as a plain link would come back once
 * Android has verified the app's links; a Custom Tab if that fails. The same address again within a
 * few seconds is dropped, so a page that fires kinwall:// by itself can't loop. */
let lastBrowser = { url: '', at: 0 }
let lastPrivateBrowserAt = -Infinity
function openBrowser(url: string) {
  const now = Date.now()
  if (safeLastRoute(url)) {
    if (lastBrowser.url === url && now - lastBrowser.at < 3000) return
    lastBrowser = { url, at: now }
  } else {
    // A page can immediately fire the app scheme again. Guard the transition without keeping its URL.
    if (now - lastPrivateBrowserAt < 3000) return
    lastPrivateBrowserAt = now
  }
  try {
    if (Platform.OS === 'android' && KinwallNative?.openInBrowser?.(url)) return
  } catch { /* Try the in-app browser. */ }
  // One in-app browser at a time: a link tapped in it replaces it.
  WebBrowser.dismissBrowser().catch(() => {}).finally(() => WebBrowser.openBrowserAsync(url).catch(() => {}))
}

/** Whether another family's recipe link is public (src/links.ts publicRecipePage). No answer within
 * a few seconds, or offline: no, so it opens in the browser. */
async function publicRecipe(url: string): Promise<boolean> {
  const stop = new AbortController()
  const timer = setTimeout(() => stop.abort(), 6000)
  try {
    const res = await fetch(url, { headers: { Accept: 'text/html' }, credentials: 'omit', cache: 'no-store', signal: stop.signal })
    return publicRecipePage(res.status, res.status === 200 ? await res.text() : '')
  } catch { return false } finally { clearTimeout(timer) }
}

/** Android's shortcuts and tiles ask for "groceries": the family's Groceries list, found with the
 * widgets' key (src/widgetData.ts pickGroceries); Lists signed out, offline or in the demo; the
 * Home when the family turned Lists off. */
async function resolve(route: string): Promise<string> {
  if (route !== 'groceries' && route !== 'groceries/shop') return route
  // A failed or slow lookup still opens Lists: a failed settings fetch used to drop the tap
  // altogether, leaving the app on Home.
  const look = async () => {
    const c = await widgetConnection()
    const [groceries, f] = await Promise.all([c ? lists(c).then(pickGroceries).catch(() => null) : null, c ? features(c).catch(() => ({} as Features)) : ({} as Features)])
    return f.lists === false ? 'home' : groceriesRoute(route, groceries?.id)
  }
  return Promise.race([look().catch(() => 'lists'), new Promise<string>((r) => setTimeout(() => r('lists'), 5000))])
}

/** The saved session, with OAuth keys refreshed first if they've lapsed (they last an hour): the
 * page would otherwise start with a dead key, get a 401 and flash its pairing screen before the
 * app caught up. Offline keeps the old key (freshTokens); a grant that's gone means sign in. */
async function launchSession(server: string): Promise<Session> {
  const s = await loadSession(server)
  if (s?.mode !== 'oauth') return s
  // A slow network doesn't hold the launch: past a few seconds, carry on with the old key (the
  // page's 401 comes back to WebShell, which refreshes and reloads).
  const tokens = await Promise.race([freshTokens(s.tokens), new Promise<Tokens>((r) => setTimeout(() => r(s.tokens), 4000))])
  if (tokens) return { mode: 'oauth', tokens }
  // The grant is gone: the same cleanup as signing out (Live Activities, scheduled reminders, keys),
  // or reminders kept firing for up to two days with nothing to reschedule them.
  await signOut(s).catch(() => {})
  return null
}
