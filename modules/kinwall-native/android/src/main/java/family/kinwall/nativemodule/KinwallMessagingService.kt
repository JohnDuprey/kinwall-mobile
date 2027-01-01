package family.kinwall.nativemodule

import android.app.PendingIntent
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.messaging.RemoteMessage
import expo.modules.notifications.service.ExpoFirebaseMessagingService
import java.util.UUID
import org.json.JSONObject

class KinwallMessagingService : ExpoFirebaseMessagingService() {
  override fun onMessageReceived(remoteMessage: RemoteMessage) {
    val raw = remoteMessage.data["sealed"] ?: return super.onMessageReceived(remoteMessage)
    // Own sealed messages in both foreground and background. Forwarding to Expo as well
    // would present twice and expose the payload to its debug logger.
    val message = runCatching { PushStore.open(this, JSONObject(raw)) }.getOrNull()
    val id = message?.getString("id") ?: remoteMessage.messageId ?: UUID.randomUUID().toString()
    val repeat = message != null && PushStore.repeated(this, id)
    val channel = SealedPush.channel(message)
    Channels.ensure(this)
    val text = if (repeat || message == null) "Open Kinwall to read it." else message.getString("body")
    val title = if (repeat || message == null) "New notification" else message.getString("title")
    val icon = resources.getIdentifier("notification_icon", "drawable", packageName)
    val builder = NotificationCompat.Builder(this, channel)
      .setSmallIcon(if (icon == 0) R.drawable.kinwall_countdown else icon)
      .setContentTitle(title).setContentText(text).setStyle(NotificationCompat.BigTextStyle().bigText(text))
      .setPriority(NotificationCompat.PRIORITY_HIGH).setAutoCancel(true).setOnlyAlertOnce(true)
    if (repeat) builder.setSilent(true) else builder.setDefaults(NotificationCompat.DEFAULT_ALL)
    packageManager.getLaunchIntentForPackage(packageName)?.let { intent ->
      intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
      intent.putExtra("google.message_id", id).putExtra("google.sent_time", remoteMessage.sentTime)
      if (message != null) intent.putExtra("url", message.getString("url")).putExtra("server", message.getString("server"))
      builder.setContentIntent(PendingIntent.getActivity(this, id.hashCode(), intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
    }
    NotificationManagerCompat.from(this).notify(id, 0, builder.build())
  }
}
