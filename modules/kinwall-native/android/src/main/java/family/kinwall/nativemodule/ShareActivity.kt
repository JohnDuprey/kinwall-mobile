package family.kinwall.nativemodule

import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Color
import android.net.Uri
import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.graphics.BitmapFactory
import android.graphics.Typeface
import android.os.Bundle
import android.text.InputType
import android.text.format.DateFormat
import android.util.TypedValue
import android.view.MotionEvent
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.AdapterView
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.appcompat.widget.SwitchCompat
import androidx.core.content.IntentCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.FormBody
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume

/** "Kinwall" in Android's share sheet: sends what's shared to the family's Kinwall (POST api/share,
 * Share.kt) in a small sheet over the app it came from, like the iOS share extension
 * (targets/share). A link goes as it is (Kinwall reads the page). A Maps place (Google Maps shares
 * "Name\nAddress\nhttps://maps.app.goo.gl/…") asks "Restaurant or place?" first: a restaurant for the
 * binder, or a place for Contacts. A photo or some text is read on the
 * device (ShareReader.kt): an ISBN barcode goes as a book straight away; otherwise the sheet
 * guesses (from Gemini Nano where the phone has it, else from the dates, places and phone numbers
 * in it) and goes on as that kind, with "Not a menu?" to pick another, or asks "What is this?".
 * A recipe, restaurant or book shows what Kinwall would save (previewCard, POST api/share with
 * preview) with Add to Kinwall, like the iOS sheet's SharePreview. An event shows what Kinwall read, to fix and add to a calendar here (Add to calendar), save to Outings, or open in
 * the app (Open in Kinwall), like the iOS sheet's EventReview. A book to pick opens in the app;
 * anything saved shows Kinwall's line with Open, and the sheet closes itself after about 3 s unless
 * it's touched. Several photos (SEND_MULTIPLE, a menu over pages) are read one at a time and go as
 * one text, guessed a menu when nothing else can tell ("Looks like a menu: 3 pages"). A contact shared as text goes on to MainActivity's contact review
 * (plugins/withKinwallNative.js), as before. */
class ShareActivity : AppCompatActivity() {
  private val scope = MainScope()
  private lateinit var spinner: ProgressBar
  private lateinit var label: TextView
  private lateinit var add: Button
  private lateinit var notThat: Button
  private lateinit var choices: LinearLayout
  private lateinit var placeChoices: LinearLayout
  private lateinit var done: Button
  private lateinit var openSaved: Button
  private var savedResult: Share.Result? = null
  private var touched = false
  // The event's fields (eventForm): the household's day and HH:MM times, as Kinwall reads them.
  private lateinit var eventForm: LinearLayout
  private lateinit var title: EditText
  private lateinit var place: EditText
  private lateinit var notes: EditText
  private lateinit var dayButton: Button
  private lateinit var allDay: SwitchCompat
  private lateinit var startButton: Button
  private lateinit var endButton: Button
  private lateinit var calendarLabel: TextView
  private lateinit var calendarPicker: Spinner
  private lateinit var formError: TextView
  private lateinit var addToCalendar: Button
  private lateinit var openInKinwall: Button
  private lateinit var saveToOutings: Button
  private var day = ""
  private var start = "09:00"
  private var end = "10:00"
  private var calendars = listOf<Share.FamilyCalendar>()
  // The card for a recipe, restaurant or book (previewCard): photo or cover, name, lines, already there.
  private lateinit var card: LinearLayout
  private lateinit var cardImage: ImageView
  private lateinit var cardTitle: TextView
  private lateinit var cardLines: TextView
  private lateinit var cardAlready: TextView
  private lateinit var recipeTypeLabel: TextView
  private lateinit var recipeTypePicker: Spinner
  private var selectedRecipe: Share.RecipeChoice? = null
  private lateinit var cardError: TextView
  // A schedule's events to check (checkSchedule), each with its switch, then the calendar.
  private lateinit var scheduleBox: LinearLayout
  private lateinit var scheduleList: LinearLayout
  private lateinit var scheduleCalendar: Spinner

  private sealed interface Choice { data object Add : Choice; data class Pick(val kind: Share.Kind) : Choice; data object Save : Choice; data object Open : Choice; data object Outing : Choice }
  private var waiting: ((Choice) -> Unit)? = null
  private suspend fun wait(): Choice = suspendCancellableCoroutine { c -> waiting = { waiting = null; c.resume(it) } }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    if (forwardContact()) return
    setFinishOnTouchOutside(false)
    setContentView(layout())
    val width = minOf(resources.displayMetrics.widthPixels - dp(32), dp(440))
    window.setLayout(width, ViewGroup.LayoutParams.WRAP_CONTENT)
    if (savedInstanceState == null) scope.launch { run() } else finish() // rotated mid-share: start over
  }

  /** Any touch keeps a saved result's sheet open (it closes itself otherwise). */
  override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
    touched = true
    return super.dispatchTouchEvent(ev)
  }

  override fun onDestroy() {
    scope.cancel()
    super.onDestroy()
  }

  /** A vCard shared as plain text: the app's contact review takes it (MainActivity's shareContacts). */
  private fun forwardContact(): Boolean {
    if (intent.getStringExtra(Intent.EXTRA_TEXT)?.contains("BEGIN:VCARD", ignoreCase = true) != true) return false
    val main = packageManager.getLaunchIntentForPackage(packageName)?.component ?: return false
    startActivity(Intent(intent).setComponent(main).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    finish()
    return true
  }

  private suspend fun run() {
    val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.takeIf { it.isNotBlank() }
    // Photos in the order shared, at most MAX_PHOTOS.
    val images = if (intent.type?.startsWith("image/") != true) emptyList()
      else if (intent.action == Intent.ACTION_SEND_MULTIPLE) IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty().take(MAX_PHOTOS)
      else listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
    val maps = text?.let(Share::mapsPlace)
    val link = text?.let(Share::linkIn)
    when {
      maps != null -> sendPlace(maps)
      link != null -> send(Share.Request(url = link), "Reading the page…")
      text != null -> { busy("Reading it…"); sendWords(listOf(text)) }
      images.isNotEmpty() -> {
        val one = images.size == 1
        val read = ShareReader.read(this, images) { n -> busy(if (one) "Reading the photo…" else "Reading photo ${n + 1} of ${images.size}…") }
          ?: return result(if (one) "Kinwall couldn't open this photo." else "Kinwall couldn't open these photos.")
        if (read.isbn != null) return send(Share.Request(kind = Share.Kind.BOOK, text = read.isbn), "Looking up the book…")
        if (read.pages.isEmpty()) return result(if (one) "Kinwall couldn't find any words in this photo." else "Kinwall couldn't find any words in these photos.")
        links = read.links
        sendWords(read.pages)
      }
      else -> result("Share a link, a photo, some text or a contact to add it to Kinwall.")
    }
  }

  /** A Maps place: "Restaurant or place?", then its card (a restaurant for the binder, a contact, or a place to visit in Outings). */
  private suspend fun sendPlace(place: Share.Place) {
    spinner.visibility = View.GONE
    label.text = "Restaurant or place?"
    done.text = "Cancel"
    show(placeChoices, done)
    val kind = (wait() as? Choice.Pick)?.kind ?: return
    send(Share.Request(kind = kind, url = place.url, name = place.name, address = place.address), "Reading the place…")
  }

  /** Photos' words (each photo a page) or shared text: a guess goes on as that kind (its card or
   * the event's fields say "Looks like…", with "Not a menu?"), else "What is this?". Several photos
   * are most likely a menu, so when nothing else can tell the sheet guesses that. An event goes to
   * its fields (checkEvent) with the words as read under the model's lines. */
  private suspend fun sendWords(pages: List<String>) {
    val raw = Share.joinPages(pages)
    val found = scope.async { ShareReader.entities(raw) }
    val model = ShareReader.guess(pages)
    val guess = model ?: (Share.guessKind(found.await(), raw) ?: Share.Kind.RESTAURANT.takeIf { pages.size > 1 })?.let { it to Share.withHeaders(it, found.await(), raw) }
    if (guess == null) {
      showChoices()
      return again(pages, (wait() as Choice.Pick).kind)
    }
    val (kind, text) = guess
    if (kind == Share.Kind.EVENT) return checkEvent(Share.eventText(text, raw), pages, true)
    if (kind == Share.Kind.SCHEDULE) return checkSchedule(text, raw, pages, true)
    if (kind == Share.Kind.RECEIPT) return checkReceipt(Share.receipt(text).takeIf { it.cents != null } ?: Share.receiptFallback(raw, ShareReader.day(raw)), pages, true)
    send(request(kind, text), "Reading it…", pages)
  }

  /** A kind picked for these words ("What is this?", "Not a menu?"): tidied for it, then on as if it were guessed right. */
  private suspend fun again(pages: List<String>, kind: Share.Kind) {
    val raw = Share.joinPages(pages)
    busy("Reading it…")
    val tidied = ShareReader.tidied(pages, kind)
    if (kind == Share.Kind.EVENT) return checkEvent(Share.eventText(tidied, raw), pages, false)
    // Without the model a schedule can't be split: it goes on as one event.
    if (kind == Share.Kind.SCHEDULE) return if (tidied != null) checkSchedule(tidied, raw, pages, false) else checkEvent(Share.eventText(null, raw), pages, false)
    if (kind == Share.Kind.RECEIPT) return checkReceipt(tidied?.let(Share::receipt)?.takeIf { it.cents != null } ?: Share.receiptFallback(raw, ShareReader.day(raw)), pages, false)
    send(request(kind, tidied ?: Share.withHeaders(kind, ShareReader.entities(raw), raw)), "Reading it…")
  }

  /** A menu photo's QR code lines ("Order online: …"), sent over a restaurant's words. */
  private var links: List<String> = emptyList()
  private fun request(kind: Share.Kind, text: String) = Share.Request(kind = kind, text = if (kind == Share.Kind.RESTAURANT) Share.withLinks(links, text) else text)

  /** An event: what Kinwall read and the calendars to add it to, to fix and add here, or open in the
   * app. A Kinwall too old to say what it read opens the app's event sheet, as before. */
  private suspend fun checkEvent(text: String, pages: List<String>, guessed: Boolean) {
    busy("Reading the event…")
    val cals = scope.async(Dispatchers.IO) { calendars(this@ShareActivity) }
    val minutes = scope.async(Dispatchers.IO) { eventMinutes(this@ShareActivity) }
    val read = withContext(Dispatchers.IO) { post(this@ShareActivity, Share.Request(kind = Share.Kind.EVENT, text = text)) }
    if (read is Share.Outcome.Failed) return result(read.message)
    val r = (read as Share.Outcome.Done).result
    val draft = r.event ?: return openInApp(r)
    calendars = cals.await().orEmpty()
    fill(draft, minutes.await())
    spinner.visibility = View.GONE
    addToCalendar.text = "Add to calendar"; addToCalendar.isEnabled = true // after a schedule's count
    label.text = if (guessed) "Looks like an event" else "Check the event"
    notThat.text = Share.notLabel(Share.Kind.EVENT)
    done.text = "Cancel"
    while (true) {
      // A form error (no title, a failed save) stays until the next tap.
      show(eventForm, *listOfNotNull(addToCalendar.takeIf { calendars.isNotEmpty() }, saveToOutings, openInKinwall, notThat.takeIf { guessed }, done).toTypedArray())
      val c = wait()
      formError.visibility = View.GONE
      when (c) {
        Choice.Save -> {
          val event = draft() ?: continue
          setBusy(true)
          val o = withContext(Dispatchers.IO) { post(this@ShareActivity, Share.Request(kind = Share.Kind.EVENT, event = event, save = true, calendarId = calendars[calendarPicker.selectedItemPosition].id)) }
          setBusy(false)
          when (o) {
            is Share.Outcome.Failed -> { formError.text = o.message; formError.visibility = View.VISIBLE; continue }
            is Share.Outcome.Done -> { label.text = ""; return saved(o.result) }
          }
        }
        Choice.Open -> {
          val event = draft() ?: continue
          setBusy(true)
          when (val o = withContext(Dispatchers.IO) { post(this@ShareActivity, Share.Request(kind = Share.Kind.EVENT, event = event)) }) {
            is Share.Outcome.Failed -> return result(o.message)
            is Share.Outcome.Done -> return openInApp(o.result)
          }
        }
        Choice.Outing -> {
          // Save to Outings: the words go too, for the cost, ticket dates and ages.
          val event = draft() ?: continue
          setBusy(true)
          val o = withContext(Dispatchers.IO) { post(this@ShareActivity, Share.Request.outing(event, text)) }
          setBusy(false)
          when (o) {
            is Share.Outcome.Failed -> { formError.text = o.message; formError.visibility = View.VISIBLE; continue }
            is Share.Outcome.Done -> { label.text = ""; return saved(o.result) }
          }
        }
        is Choice.Pick -> return again(pages, c.kind) // Not an event? showed "What is this?"
        Choice.Add -> {}
      }
    }
  }

  /** A schedule (docs/share-ai-contract.md): Kinwall reads each of its events, one at a time, and
   * they're listed to check, each switched on, with the calendar; Add saves the ones switched on. One
   * that doesn't save stays, with Kinwall's reason under it. Under two events it's just an event. */
  private suspend fun checkSchedule(answer: String, raw: String, pages: List<String>, guessed: Boolean) {
    val schedule = Share.schedule(answer)
    if (schedule.events.size < 2) return checkEvent(Share.eventText(schedule.events.firstOrNull() ?: answer, raw), pages, guessed)
    busy("Reading the schedule…")
    val cals = scope.async(Dispatchers.IO) { calendars(this@ShareActivity) }
    val drafts = mutableListOf<Share.EventDraft>()
    for (text in schedule.events) {
      when (val o = withContext(Dispatchers.IO) { post(this@ShareActivity, Share.Request(kind = Share.Kind.EVENT, text = text)) }) {
        is Share.Outcome.Failed -> return result(o.message)
        is Share.Outcome.Done -> o.result.event?.let { drafts += it }
      }
    }
    calendars = cals.await().orEmpty()
    if (drafts.isEmpty() || calendars.isEmpty()) return result(if (drafts.isEmpty()) "Kinwall couldn't read the schedule's dates." else "There's no calendar to add them to.")
    scheduleCalendar.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_item, calendars.map { it.name }).apply { setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item) }
    scheduleList.removeAllViews()
    val rows = drafts.map { d -> Triple(d, CheckBox(this).apply { isChecked = true; textSize = 16f; minHeight = dp(48); setTextColor(getColor(R.color.kinwall_share_text)); text = "${d.title.orEmpty()}\n${whenLine(d)}" }, TextView(this).apply { setTextColor(getColor(R.color.kinwall_share_error)); visibility = View.GONE }) }
    fun count() { val n = rows.count { it.second.isChecked && it.second.isEnabled }; addToCalendar.text = if (n == 1) "Add 1 to calendar" else "Add $n to calendar"; addToCalendar.isEnabled = n > 0 }
    for ((_, box, error) in rows) { scheduleList.addView(box); scheduleList.addView(error); box.setOnCheckedChangeListener { _, _ -> count() } }
    count()
    spinner.visibility = View.GONE
    label.text = if (guessed) Share.guessLine(Share.Kind.SCHEDULE, answer) + ", ${drafts.size} events" else Share.checkTitle(Share.Kind.SCHEDULE)
    notThat.text = Share.notLabel(Share.Kind.SCHEDULE)
    done.text = "Cancel"
    var first: Share.Result? = null
    var added = 0
    while (true) {
      show(scheduleBox, addToCalendar, *listOfNotNull(notThat.takeIf { guessed }, done).toTypedArray())
      when (val c = wait()) {
        Choice.Save -> {
          addToCalendar.isEnabled = false
          val calendarId = calendars[scheduleCalendar.selectedItemPosition].id
          for ((d, box, error) in rows.filter { it.second.isChecked && it.second.isEnabled }) {
            when (val o = withContext(Dispatchers.IO) { post(this@ShareActivity, Share.Request(kind = Share.Kind.EVENT, event = d, save = true, calendarId = calendarId)) }) {
              is Share.Outcome.Failed -> { error.text = o.message; error.visibility = View.VISIBLE }
              is Share.Outcome.Done -> { added++; if (first == null) first = o.result; box.isEnabled = false; error.visibility = View.GONE }
            }
          }
          count()
          if (rows.none { it.second.isChecked && it.second.isEnabled }) {
            label.text = ""
            val total = rows.count { !it.second.isEnabled }
            return saved(first!!.copy(summary = if (added == rows.size || added == total) "Added $added events" else "Added $added of ${rows.size} events"))
          }
        }
        is Choice.Pick -> return again(pages, c.kind) // Not a schedule? showed "What is this?"
        else -> {}
      }
    }
  }

  /** "Sat, May 9 · 10:00 AM", in the phone's style; the day alone when it's all day. */
  private fun whenLine(d: Share.EventDraft): String {
    val utc = TimeZone.getTimeZone("UTC")
    val at = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { timeZone = utc }.parse("${d.date ?: return ""} ${d.time ?: "00:00"}") ?: return ""
    val day = SimpleDateFormat("EEE, MMM d", Locale.getDefault()).apply { timeZone = utc }.format(at)
    return if (d.time == null) day else "$day · " + (DateFormat.getTimeFormat(this) as SimpleDateFormat).apply { timeZone = utc }.format(at)
  }

  /** A receipt (docs/share-ai-contract.md): what it says, and Add to Upkeep, which opens Kinwall's
   * Upkeep with it to pick the job and save (nothing is sent from here). No total: Open Upkeep. */
  private suspend fun checkReceipt(r: Share.Receipt, pages: List<String>, guessed: Boolean) {
    spinner.visibility = View.GONE
    val total = r.cents?.let(Share::money)
    label.text = when {
      total == null -> "Couldn't find the total"
      guessed -> "Looks like a receipt: " + listOfNotNull(r.store, total).joinToString(", ")
      else -> Share.checkTitle(Share.Kind.RECEIPT)
    }
    cardImage.visibility = View.GONE
    cardTitle.text = r.store ?: "Receipt"
    cardLines.text = listOfNotNull(total, r.date?.let { whenLine(Share.EventDraft(date = it)) }, r.what).joinToString("\n")
    for (v in listOf(cardAlready, recipeTypeLabel, recipeTypePicker, cardError)) v.visibility = View.GONE
    add.text = if (total == null) "Open Upkeep" else "Add to Upkeep"
    notThat.text = Share.notLabel(Share.Kind.RECEIPT)
    done.text = "Cancel"
    show(card, add, *listOfNotNull(notThat.takeIf { guessed }, done).toTypedArray())
    when (val c = wait()) {
      Choice.Add -> {
        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(r.link())).setPackage(packageName).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
      }
      is Choice.Pick -> again(pages, c.kind)
      else -> {}
    }
  }

  /** The fields as an event to send, or null (and a word why) without a title. */
  private fun draft(): Share.EventDraft? {
    val t = title.text.toString().trim()
    if (t.isEmpty()) { formError.text = "Add the event's title."; formError.visibility = View.VISIBLE; return null }
    return Share.EventDraft(t, day, start.takeIf { !allDay.isChecked }, end.takeIf { !allDay.isChecked }, place.text.toString().trim().takeIf { it.isNotEmpty() }, notes.text.toString().trim().takeIf { it.isNotEmpty() })
  }

  private fun fill(draft: Share.EventDraft, minutes: Int) {
    title.setText(draft.title.orEmpty())
    place.setText(draft.place.orEmpty())
    notes.setText(draft.notes.orEmpty())
    day = draft.date ?: SimpleDateFormat("yyyy-MM-dd", Locale.US).format(System.currentTimeMillis()) // none read: today, to change
    start = draft.time ?: "09:00"
    end = draft.end ?: Share.endAfter(start, minutes)
    allDay.isChecked = draft.time == null
    calendarPicker.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_item, calendars.map { it.name }).apply { setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item) }
    calendarLabel.visibility = if (calendars.isEmpty()) View.GONE else View.VISIBLE
    calendarPicker.visibility = calendarLabel.visibility
    showWhen()
  }

  /** The date and times on their buttons, in the phone's style; the times only when it isn't all day. */
  private fun showWhen() {
    val utc = TimeZone.getTimeZone("UTC")
    fun parse(s: String) = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { timeZone = utc }.parse(s)!!
    val time = (DateFormat.getTimeFormat(this) as SimpleDateFormat).apply { timeZone = utc }
    dayButton.text = SimpleDateFormat("EEE, MMM d, yyyy", Locale.getDefault()).apply { timeZone = utc }.format(parse("$day 00:00"))
    startButton.text = "Starts  " + time.format(parse("$day $start"))
    endButton.text = "Ends  " + time.format(parse("$day $end"))
    startButton.visibility = if (allDay.isChecked) View.GONE else View.VISIBLE
    endButton.visibility = startButton.visibility
  }

  private fun setBusy(on: Boolean) {
    spinner.visibility = if (on) View.VISIBLE else View.GONE
    for (v in listOf(title, place, notes, dayButton, allDay, startButton, endButton, calendarPicker, addToCalendar, saveToOutings, openInKinwall, notThat, done)) v.isEnabled = !on
  }

  /** Asks Kinwall what it would save (preview), for the card's Add to Kinwall; a Kinwall too old for
   * previews saves it straight away. `guessed`: the words behind a guess, for "Not a menu?". */
  private suspend fun send(request: Share.Request, reading: String, guessed: List<String>? = null) {
    busy(reading)
    val ask = request.copy(preview = true)
    when (val o = withContext(Dispatchers.IO) { post(this@ShareActivity, ask) }) {
      is Share.Outcome.Failed -> {
        result(o.message)
        // A guess that didn't fit (a "menu" with no name): pick what it is instead.
        val kind = request.kind
        if (guessed != null && kind != null) {
          notThat.text = Share.notLabel(kind)
          done.text = "Cancel"
          show(notThat, done)
          (wait() as? Choice.Pick)?.let { again(guessed, it.kind) }
        }
      }
      is Share.Outcome.Done -> when {
        o.result.preview != null -> previewCard(o.result, ask.saving(o.result), guessed)
        o.result.needsReview -> openInApp(o.result)
        else -> saved(o.result)
      }
    }
  }

  /** What Kinwall would save: the photo or cover, the name, its lines and what saving does to one
   * already there, with Add to Kinwall, "Not a menu?" when it was a guess, and Cancel. */
  private suspend fun previewCard(r: Share.Result, save: Share.Request, guessed: List<String>?) {
    val p = r.preview!!
    add.text = "Add to Kinwall"
    spinner.visibility = View.GONE
    label.text = if (guessed != null) Share.guessLine(r.kind, "") else Share.checkTitle(r.kind)
    cardTitle.text = p.title
    cardLines.text = p.lines.joinToString("\n")
    cardLines.visibility = if (p.lines.isEmpty()) View.GONE else View.VISIBLE
    cardAlready.text = p.already.orEmpty()
    cardAlready.visibility = if (p.already == null) View.GONE else View.VISIBLE
    selectedRecipe = null
    val hasRecipeType = r.kind == Share.Kind.RECIPE && p.recipeKind != null
    recipeTypeLabel.visibility = if (hasRecipeType) View.VISIBLE else View.GONE
    recipeTypePicker.visibility = recipeTypeLabel.visibility
    recipeTypePicker.onItemSelectedListener = null
    if (hasRecipeType) {
      // The built-in types, then the family's own (read now; just the built-in ones offline).
      val builtIn = Share.RecipeKind.entries.zip(listOf(R.string.kinwall_recipe_meal, R.string.kinwall_recipe_side, R.string.kinwall_recipe_dessert, R.string.kinwall_recipe_basic))
        .map { (kind, label) -> Share.RecipeChoice.Builtin(kind) to getString(label) }
      fun fill(family: List<Share.RecipeType>) {
        val choices = builtIn + family.map { Share.RecipeChoice.Custom(it.id) to it.name }
        val detected = p.recipeChoice.takeIf { c -> choices.any { it.first == c } } ?: Share.RecipeChoice.Builtin(p.recipeKind!!)
        val at = choices.indexOfFirst { it.first == (selectedRecipe ?: detected) }.coerceAtLeast(0)
        recipeTypePicker.onItemSelectedListener = null
        recipeTypePicker.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_item, choices.map { it.second }).apply { setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item) }
        recipeTypePicker.setSelection(at, false)
        recipeTypePicker.contentDescription = getString(R.string.kinwall_recipe_type_value, choices[at].second)
        recipeTypePicker.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
          override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) {
            selectedRecipe = choices[position].first.takeIf { it != detected }
            recipeTypePicker.contentDescription = getString(R.string.kinwall_recipe_type_value, choices[position].second)
          }
          override fun onNothingSelected(parent: AdapterView<*>?) {}
        }
      }
      fill(emptyList())
      scope.launch { withContext(Dispatchers.IO) { recipeTypes(this@ShareActivity) }.takeIf { it.isNotEmpty() }?.let { fill(it) } }
    }
    cardImage.visibility = View.GONE
    p.imageUrl?.let { url -> scope.launch { withContext(Dispatchers.IO) { image(url) }?.let { cardImage.setImageBitmap(it); cardImage.visibility = View.VISIBLE } } }
    notThat.text = Share.notLabel(r.kind)
    done.text = "Cancel"
    while (true) {
      show(card, add, *listOfNotNull(notThat.takeIf { guessed != null }, done).toTypedArray())
      when (val c = wait()) {
        Choice.Add -> {
          cardError.visibility = View.GONE
          for (v in listOf(add, notThat, done, recipeTypePicker)) v.isEnabled = false
          spinner.visibility = View.VISIBLE
          val request = save.saving(r, selectedRecipe)
          val o = withContext(Dispatchers.IO) { post(this@ShareActivity, request) }
          spinner.visibility = View.GONE
          for (v in listOf(add, notThat, done, recipeTypePicker)) v.isEnabled = true
          when (o) {
            is Share.Outcome.Failed -> { cardError.text = o.message; cardError.visibility = View.VISIBLE }
            is Share.Outcome.Done -> { label.text = ""; return saved(o.result) }
          }
        }
        is Choice.Pick -> return again(guessed ?: return, c.kind) // Not a menu? showed "What is this?"
        else -> {}
      }
    }
  }

  /** Opens a result in the app's web view (src/links.ts routeFor, to=shared) and closes the sheet. */
  private fun openInApp(r: Share.Result) {
    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(Share.appLink(r.link))).setPackage(packageName).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    finish()
  }

  /** Saved: Kinwall's line with Open and Done; the sheet closes itself after about 3 s unless it's touched. */
  private suspend fun saved(r: Share.Result) {
    result(r.summary)
    savedResult = r
    show(openSaved, done)
    touched = false
    delay(3000)
    if (!touched) finish()
  }

  // --- The sheet ----------------------------------------------------------------------------------

  private fun dp(v: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

  private fun button(text: String, filled: Boolean, onClick: () -> Unit) =
    Button(this, null, 0, if (filled) androidx.appcompat.R.style.Widget_AppCompat_Button_Colored else androidx.appcompat.R.style.Widget_AppCompat_Button_Borderless_Colored).apply {
      this.text = text
      isAllCaps = false
      textSize = 16f
      minHeight = dp(48)
      minimumHeight = dp(48)
      if (filled) {
        backgroundTintList = ColorStateList.valueOf(getColor(R.color.kinwall_share_fill))
        setTextColor(Color.WHITE)
      } else {
        setTextColor(getColor(R.color.kinwall_share_accent))
      }
      setOnClickListener { onClick() }
      layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(4) }
    }

  private fun layout(): View {
    spinner = ProgressBar(this)
    label = TextView(this).apply {
      text = "Opening in Kinwall…"
      setTextAppearance(androidx.appcompat.R.style.TextAppearance_AppCompat_Medium)
      setTextColor(getColor(R.color.kinwall_share_text))
      gravity = Gravity.CENTER
      setPadding(0, dp(12), 0, dp(12))
    }
    add = button("Add to Kinwall", true) { waiting?.invoke(Choice.Add) }
    notThat = button("", false) { showChoices() }
    fun choiceList(vararg items: Pair<String, Share.Kind>) = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      items.forEach { (title, kind) -> addView(button(title, false) { waiting?.invoke(Choice.Pick(kind)) }) }
    }
    choices = choiceList("Restaurant" to Share.Kind.RESTAURANT, "Book" to Share.Kind.BOOK, "Event" to Share.Kind.EVENT, "Schedule" to Share.Kind.SCHEDULE, "Receipt" to Share.Kind.RECEIPT)
    placeChoices = choiceList("Restaurant" to Share.Kind.RESTAURANT, "Place" to Share.Kind.PLACE, "Place to visit" to Share.Kind.OUTING)
    done = button("Cancel", false) { finish() }
    openSaved = button("Open", false) { savedResult?.let(::openInApp) }
    addToCalendar = button("Add to calendar", true) { waiting?.invoke(Choice.Save) }
    openInKinwall = button("Open in Kinwall", false) { waiting?.invoke(Choice.Open) }
    saveToOutings = button("Save to Outings", false) { waiting?.invoke(Choice.Outing) }
    eventForm = eventForm()
    card = card()
    scheduleCalendar = Spinner(this).apply { minimumHeight = dp(48) }
    scheduleList = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT) }
    scheduleBox = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
      addView(scheduleList)
      addView(TextView(this@ShareActivity).apply { text = "Calendar"; textSize = 13f; setTextColor(getColor(R.color.kinwall_share_dim)); setPadding(0, dp(10), 0, 0) })
      addView(scheduleCalendar)
    }
    show()
    return ScrollView(this).apply {
      addView(LinearLayout(this@ShareActivity).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        setPadding(dp(24), dp(24), dp(24), dp(16))
        listOf(spinner, label, eventForm, scheduleBox, card, add, addToCalendar, saveToOutings, openInKinwall, notThat, choices, placeChoices, openSaved, done).forEach(::addView)
      })
    }
  }

  /** The event's fields: Title, the date, All day, Starts and Ends, Place, Notes, then Calendar. */
  private fun eventForm(): LinearLayout {
    val text = getColor(R.color.kinwall_share_text)
    val dim = getColor(R.color.kinwall_share_dim)
    fun caption(s: String) = TextView(this).apply { this.text = s; textSize = 13f; setTextColor(dim); setPadding(0, dp(10), 0, 0) }
    fun field(hint: String, lines: Int) = EditText(this).apply {
      this.hint = hint; textSize = 16f; setTextColor(text); setHintTextColor(dim); minHeight = dp(48)
      inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or (if (lines > 1) InputType.TYPE_TEXT_FLAG_MULTI_LINE else 0)
      maxLines = lines
      backgroundTintList = ColorStateList.valueOf(getColor(R.color.kinwall_share_accent))
    }
    fun picker(onClick: () -> Unit) = button("", false, onClick).apply { gravity = Gravity.START or Gravity.CENTER_VERTICAL; setTextColor(text) }
    title = field("Title", 1)
    place = field("Place", 3)
    notes = field("What to bring, how to RSVP", 6)
    dayButton = picker {
      val (y, m, d) = day.split('-').map(String::toInt)
      DatePickerDialog(this, { _, yy, mm, dd -> day = "%04d-%02d-%02d".format(yy, mm + 1, dd); showWhen() }, y, m - 1, d).show()
    }
    fun timeDialog(of: String, set: (String) -> Unit) =
      TimePickerDialog(this, { _, h, m -> set("%02d:%02d".format(h, m)); showWhen() }, of.take(2).toInt(), of.takeLast(2).toInt(), DateFormat.is24HourFormat(this)).show()
    startButton = picker { timeDialog(start) { end = Share.movedEnd(start, it, end); start = it } }
    endButton = picker { timeDialog(end) { end = it } }
    allDay = SwitchCompat(this).apply {
      this.text = "All day"; textSize = 16f; setTextColor(text); minHeight = dp(48)
      setOnCheckedChangeListener { _, _ -> showWhen() }
    }
    calendarLabel = caption("Calendar")
    calendarPicker = Spinner(this).apply { minimumHeight = dp(48) }
    formError = TextView(this).apply { setTextColor(getColor(R.color.kinwall_share_error)); visibility = View.GONE; setPadding(0, dp(8), 0, 0) }
    return LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
      listOf(caption("Title"), title, dayButton, allDay, startButton, endButton, caption("Place"), place, caption("Notes"), notes, calendarLabel, calendarPicker, formError).forEach(::addView)
    }
  }

  /** The card's views: the photo or cover (when it loads), the name, its lines, the already-there line. */
  private fun card(): LinearLayout {
    cardImage = ImageView(this).apply {
      scaleType = ImageView.ScaleType.FIT_CENTER
      adjustViewBounds = true
      maxHeight = dp(200)
      importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
      layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(8) }
    }
    cardTitle = TextView(this).apply { textSize = 20f; setTypeface(typeface, Typeface.BOLD); setTextColor(getColor(R.color.kinwall_share_text)) }
    cardLines = TextView(this).apply { textSize = 15f; setTextColor(getColor(R.color.kinwall_share_dim)); setLineSpacing(0f, 1.2f); setPadding(0, dp(4), 0, 0) }
    cardAlready = TextView(this).apply { textSize = 15f; setTextColor(getColor(R.color.kinwall_share_text)); setPadding(0, dp(10), 0, 0) }
    recipeTypePicker = Spinner(this).apply { id = View.generateViewId(); minimumHeight = dp(48) }
    recipeTypeLabel = TextView(this).apply {
      text = getString(R.string.kinwall_recipe_type)
      textSize = 14f
      setTextColor(getColor(R.color.kinwall_share_dim))
      setPadding(0, dp(8), 0, 0)
      labelFor = recipeTypePicker.id
    }
    cardError = TextView(this).apply { setTextColor(getColor(R.color.kinwall_share_error)); visibility = View.GONE; setPadding(0, dp(8), 0, 0) }
    return LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(8) }
      listOf(cardImage, cardTitle, cardLines, cardAlready, recipeTypeLabel, recipeTypePicker, cardError).forEach(::addView)
    }
  }

  /** Shows these of the buttons and hides the rest. */
  private fun show(vararg views: View) {
    for (v in listOf(eventForm, scheduleBox, card, add, addToCalendar, saveToOutings, openInKinwall, notThat, choices, placeChoices, openSaved, done)) v.visibility = if (v in views) View.VISIBLE else View.GONE
  }

  private fun busy(text: String) {
    label.text = text
    spinner.visibility = View.VISIBLE
    show()
  }

  /** "What is this?" with Restaurant, Book, Event, Schedule and Receipt; Cancel closes the sheet. */
  private fun showChoices() {
    spinner.visibility = View.GONE
    label.text = "What is this?"
    done.text = "Cancel"
    show(choices, done)
  }

  /** One line and Done. */
  private fun result(text: String) {
    spinner.visibility = View.GONE
    label.text = text
    done.text = "Done"
    show(done)
  }

  companion object {
    private val http = OkHttpClient.Builder().callTimeout(60, TimeUnit.SECONDS).build()
    private class SignInNeeded : Exception()

    /** Sends it to the family's Kinwall with the app's own sign-in: the answer, or one line saying what went wrong. */
    fun post(context: Context, request: Share.Request): Share.Outcome = try {
      val (code, body) = call(context, "api/share", request.json())
      Share.outcome(code, body)
    } catch (e: SignInNeeded) {
      Share.Outcome.Failed(Share.SIGN_IN)
    } catch (e: Exception) {
      Share.Outcome.Failed("Can't reach Kinwall. Check your connection and try again.")
    }

    private const val MAX_PHOTOS = 10

    /** A photo or cover for the card, sized down for the sheet; null when it can't be loaded. */
    fun image(url: String): android.graphics.Bitmap? = try {
      http.newCall(Request.Builder().url(url).build()).execute().use { res ->
        if (!res.isSuccessful) return null
        val bytes = res.peekBody(MAX_IMAGE).bytes() // a bigger one is cut off and won't decode: no picture
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }.also { BitmapFactory.decodeByteArray(bytes, 0, bytes.size, it) }
        var sample = 1
        while (size.outWidth / (sample * 2) >= 800) sample *= 2
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
      }
    } catch (e: Exception) {
      null
    }
    private const val MAX_IMAGE = 8L * 1024 * 1024

    /** The calendars this phone can add an event to (Share.addable), or null when they can't be read. */
    fun calendars(context: Context): List<Share.FamilyCalendar>? = try {
      call(context, "api/calendars", null).let { (code, body) -> if (code == 200) Share.addable(body) else null }
    } catch (e: Exception) {
      null
    }

    /** The family's own recipe types (Share.recipeTypes), or none when they can't be read. */
    fun recipeTypes(context: Context): List<Share.RecipeType> = try {
      call(context, "api/recipe-types", null).let { (code, body) -> if (code == 200) Share.recipeTypes(body) else emptyList() }
    } catch (e: Exception) {
      emptyList()
    }

    /** How long a new event lasts (Share.eventMinutes): an hour when it can't be read. */
    fun eventMinutes(context: Context): Int = try {
      call(context, "api/settings", null).let { (code, body) -> if (code == 200) Share.eventMinutes(body) else 60 }
    } catch (e: Exception) {
      60
    }

    /** GETs (no body) or POSTs JSON to the family's server, signed in: the status and the reply. */
    private fun call(context: Context, path: String, json: String?): Pair<Int, String> {
      val (base, key) = credential(context) ?: throw SignInNeeded()
      val req = Request.Builder().url(base.toHttpUrl().resolve(path)!!).header("Authorization", "Bearer $key")
        .apply { if (json != null) post(json.toRequestBody("application/json".toMediaType())) }.build()
      return http.newCall(req).execute().use { it.code to it.body?.string().orEmpty() }
    }

    /** The server and a key: the app's OAuth access token (src/oauth.ts; refreshed first and saved
     * back if it's about to lapse, Share.freshTokens), else a paired device's key (src/sharedKey.ts
     * shareKey). Null when signed out. Never the widgets' everyday key. Synchronized: the calendars
     * and the event go at once, and two refreshes would race (the loser's refresh token is already
     * used, which signs the phone out); the second caller waits and reads the tokens the first saved. */
    @Synchronized private fun credential(context: Context): Pair<String, String>? {
      val saved = { Keychain.get(context, "family.kinwall.oauth")?.let { JSONObject(it) } }
      saved()?.let { tokens ->
        val t = Share.freshTokens(tokens, System.currentTimeMillis(), saved, { old ->
          val form = FormBody.Builder().add("grant_type", "refresh_token").add("refresh_token", old.getString("refreshToken")).add("client_id", old.getString("clientId")).build()
          http.newCall(Request.Builder().url(old.getString("baseURL").toHttpUrl().resolve("oauth/token")!!).post(form).build()).execute().use { res ->
            if (res.code == 400 || res.code == 401) null // the grant is gone (revoked, expired or used)
            else if (!res.isSuccessful) throw java.io.IOException("refresh ${res.code}")
            else JSONObject(res.body!!.string())
          }
        }, { Keychain.set(context, "family.kinwall.oauth", it.toString()) }) ?: throw SignInNeeded()
        return t.getString("baseURL") to t.getString("accessToken")
      }
      return Keychain.get(context, "family.kinwall.share")?.let { JSONObject(it) }?.let { it.getString("baseURL") to it.getString("key") }
    }
  }
}
