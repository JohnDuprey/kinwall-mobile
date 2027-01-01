package family.kinwall.nativemodule

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewFeature
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import expo.modules.kotlin.functions.Queues
import org.json.JSONObject

/** Android's KinwallNative (modules/kinwall-native/index.ts): the keys (Keychain.kt), the
 * countdowns (Countdowns.kt) and the notification channels (Channels.kt). Widgets render from
 * JavaScript on Android (reloadWidgets asks Android to redraw them) and there's no Watch; push is
 * FCM through expo-notifications (plus PushGateway.kt's proof), so "activityToken" never fires. */
class KinwallNativeModule : Module() {
  private val context get() = requireNotNull(appContext.reactContext)
  private val printing = PagePrinting()

  private fun padForKeyboard() {
    val activity = appContext.currentActivity ?: return
    activity.runOnUiThread {
      ViewCompat.setOnApplyWindowInsetsListener(activity.findViewById<View>(android.R.id.content)) { view, insets ->
        val keyboard = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
        val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars()).bottom
        view.setPadding(0, 0, 0, maxOf(0, keyboard - bars))
        insets
      }
    }
  }

  override fun definition() = ModuleDefinition {
    Name("KinwallNative")
    AsyncFunction("pushEncryption") { live: Boolean -> if (live) null else PushStore.announcement(context) }
    AsyncFunction("clearPushEncryption") { PushStore.clear(context) }
    Function("printSupported") { PagePrinting.supported(context) }
    AsyncFunction("printCurrentPage") { viewTag: Int, title: String ->
      val activity = checkNotNull(appContext.currentActivity) { "The app is not open." }
      val host = checkNotNull(appContext.findView<View>(viewTag)) { "The recipe is not ready to print." }
      printing.printPage(activity, host, title)
    }.runOnQueue(Queues.MAIN)
    Events("watchStateChanged", "activityToken")

    // Passkeys in the page (src/WebShell.tsx, only on addresses src/links.ts webPasskeys allows):
    // WebView's own WebAuthn for the app (AndroidX WebKit 1.12+), which asks Credential Manager, and
    // works only for sites whose assetlinks.json names this app. False when this WebView can't.
    AsyncFunction("webPasskeys") { viewTag: Int ->
      val web = appContext.findView<View>(viewTag)?.let(::webViewIn) ?: return@AsyncFunction false
      if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_AUTHENTICATION)) return@AsyncFunction false
      WebSettingsCompat.setWebAuthenticationSupport(web.settings, WebSettingsCompat.WEB_AUTHENTICATION_SUPPORT_FOR_APP)
      true
    }.runOnQueue(Queues.MAIN)

    // Edge to edge (Android 15 and later) the window no longer shrinks for the keyboard
    // (adjustResize), so a field at the bottom of the page (shopping mode's Add an item) would sit
    // under it. The content makes room itself: the keyboard's height less the navigation bar the
    // screens already keep clear of. The insets pass on untouched. Set again whenever the app comes
    // forward: a process started in the background (the reminders' refresh) has no activity when
    // the module is made, and then the keyboard covered the page for the rest of that process.
    OnCreate {
      Channels.ensure(context)
      padForKeyboard()
    }
    OnActivityEntersForeground { padForKeyboard() }

    // The widgets' ticks (src/widgets.tsx): a click when pressed, a double click when it didn't save.
    Function("haptic") { kind: String -> if (kind == "error") Haptics.error(context) else Haptics.tap(context) }

    // Android 17, once the app targets it (API 37): the home network needs ACCESS_LOCAL_NETWORK
    // (src/server.ts askLocalNetwork asks for it). True when it hasn't been granted yet.
    Function("localNetworkNeedsAsking") {
      Build.VERSION.SDK_INT >= 37 && context.applicationInfo.targetSdkVersion >= 37 &&
        context.checkSelfPermission("android.permission.ACCESS_LOCAL_NETWORK") != PackageManager.PERMISSION_GRANTED
    }

    // A contact shared to the app: MainActivity (plugins/withKinwallNative.js) leaves its vCard here.
    Function("takeSharedContacts") { SharedContacts.take(context) }

    AsyncFunction("keychainGet") { service: String, _: Boolean -> Keychain.get(context, service) }
    AsyncFunction("keychainSet") { service: String, _: Boolean, value: String? ->
      if (!Keychain.set(context, service, value)) throw IllegalStateException("Couldn't save $service")
    }
    // The self-hosted push gateway's enrollment (src/androidPushGateway.ts); the shell's, never the page's.
    Function("androidGatewaySupported") { PushGateway.supported(context) }
    AsyncFunction("androidGatewayPublicKey") { PushGateway.publicKey() }
    AsyncFunction("androidGatewayProof") { clientData: String -> PushGateway.proof(context, clientData) }
    Function("reloadWidgets") { Widgets.reload(context) }
    Function("watchAppInstalled") { false }
    Function("updateWatch") { _: Map<String, Any?> -> }

    AsyncFunction("activitySet") { kind: String, payload: String, colors: Map<String, String>? ->
      Countdowns.set(context, kind, payload, colors?.let { JSONObject(it as Map<*, *>).toString() })
    }
    AsyncFunction("activityEnd") { kind: String? -> Countdowns.end(context, kind) }
    AsyncFunction("activityEndStale") { Countdowns.endStale(context) }
    Function("activitiesEnabled") { Countdowns.enabled(context) }
    // Before src/reminders.ts schedules on them; and a channel's page in Android Settings (the web
    // app's "Let medicine through Do Not Disturb", through src/WebShell.tsx).
    AsyncFunction("ensureChannels") { Channels.ensure(context) }
    Function("openNotificationSettings") { channel: String? -> Channels.openSettings(context, channel) }
    // Android 13 and later: offer a Quick Settings tile ("groceries", "night"); Android's answer.
    AsyncFunction("addTile") { name: String, promise: expo.modules.kotlin.Promise -> Tiles.request(context, name) { promise.resolve(it) } }
    AsyncFunction("eventSchedule") { plans: String -> Countdowns.scheduleEvents(context, plans) }
    AsyncFunction("leaveBySchedule") { alarms: String -> Countdowns.schedule(context, alarms) }
    // The contact sheet's Video call (src/links.ts meetCall): a Google Meet video call to the number,
    // with Meet's call intent (the one Google's Contacts and Phone apps start). Without Meet, its
    // Play Store page (the web one when there's no Play Store).
    Function("videoCall") { number: String ->
      val activity = appContext.currentActivity ?: return@Function
      val meet = "com.google.android.apps.tachyon"
      val tries = listOf(
        Intent("$meet.action.CALL", Uri.fromParts("tel", number, null)).setPackage(meet),
        Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$meet")),
        Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$meet")),
      )
      activity.runOnUiThread {
        for (intent in tries) try { activity.startActivity(intent); break } catch (_: ActivityNotFoundException) {}
      }
    }
    // A web page the app won't open (src/App.tsx openBrowser) in the phone's browser, named: a plain
    // VIEW intent would come straight back once Android has verified the app's kinwall.family links.
    // The default browser (what opens an address no app claims), else the first other one; false
    // when there's none, so the caller opens a Custom Tab instead.
    Function("openInBrowser") { url: String ->
      val uri = Uri.parse(url)
      if (uri.scheme != "https" && uri.scheme != "http") return@Function false
      val pm = context.packageManager
      val probe = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com/")).addCategory(Intent.CATEGORY_BROWSABLE)
      val browsers = pm.queryIntentActivities(probe, 0).map { it.activityInfo.packageName }.filter { it != context.packageName }
      val default = pm.resolveActivity(probe, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName
      val browser = default?.takeIf { it in browsers } ?: browsers.firstOrNull() ?: return@Function false
      val intent = Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE).setPackage(browser).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      try { context.startActivity(intent); true } catch (_: ActivityNotFoundException) { false }
    }
    // Edge to edge, the navigation bar is see-through: its buttons follow the page's colors, not
    // the system's light or dark mode (expo-status-bar only does the status bar).
    Function("navigationBar") { dark: Boolean ->
      val activity = appContext.currentActivity ?: return@Function
      activity.runOnUiThread { WindowInsetsControllerCompat(activity.window, activity.window.decorView).isAppearanceLightNavigationBars = !dark }
    }
  }

  private fun webViewIn(v: View): WebView? = v as? WebView ?: (v as? ViewGroup)?.let { g -> (0 until g.childCount).firstNotNullOfOrNull { webViewIn(g.getChildAt(it)) } }
}
