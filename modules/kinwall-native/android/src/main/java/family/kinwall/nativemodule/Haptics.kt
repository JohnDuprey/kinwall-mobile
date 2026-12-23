package family.kinwall.nativemodule

import android.content.Context
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/** Touch feedback for a button that works without opening the app: a widget's tick, a Live Update's
 * Got it or Taken, a reminder's Done. A click when it's pressed, a double click when it didn't save.
 * As touch feedback (Android 13+), so the phone's own touch vibration setting turns it off. Android 9
 * and older have no predefined effects: nothing. */
object Haptics {
  fun tap(c: Context) = play(c, VibrationEffect.EFFECT_CLICK)
  fun error(c: Context) = play(c, VibrationEffect.EFFECT_DOUBLE_CLICK)

  private fun play(c: Context, effect: Int) {
    if (Build.VERSION.SDK_INT < 29) return
    val vibrator = if (Build.VERSION.SDK_INT >= 31) c.getSystemService(VibratorManager::class.java)?.defaultVibrator else c.getSystemService(Vibrator::class.java)
    if (vibrator?.hasVibrator() != true) return
    try {
      if (Build.VERSION.SDK_INT >= 33) vibrator.vibrate(VibrationEffect.createPredefined(effect), VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
      else vibrator.vibrate(VibrationEffect.createPredefined(effect))
    } catch (e: SecurityException) {} // no VIBRATE: no feedback, never a crash
  }
}
