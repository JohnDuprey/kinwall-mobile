import KinwallKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Kinwall" in the share sheet: sends what's shared to the family's Kinwall (POST api/share, KinwallKit
/// Share.swift) right here in the sheet. A link goes as it is (Kinwall reads the page). An Apple or
/// Google Maps place (a link, or text with one) asks "Restaurant or place?" first: a restaurant for the
/// binder, a place for Contacts, or a place to visit for Outings. A photo or some text is read on the device (native/ios/ShareReader.swift): an ISBN
/// barcode goes as a book straight away; with Apple Intelligence the model's guess goes on as that
/// kind, with "Not a menu?" to pick another; otherwise, or when the model isn't sure, it asks
/// "What is this?". Several photos (a menu over pages) are read one at a time and go as one text,
/// guessed a menu when the model can't tell. A recipe, restaurant or book shows what Kinwall would
/// save (SharePreview.swift, POST api/share with preview) with Add to Kinwall; an event shows what
/// Kinwall read, to fix and add to a calendar or save to Outings here (EventReview.swift). A book to pick opens in the
/// app; anything saved shows Kinwall's line, and the sheet closes itself after about 3 s unless it's touched.
/// A shared contact (a vCard) is reviewed and imported the same way (ContactImport.swift).
/// It signs in with what the app keeps in the shared Keychain group (KinwallKit AppSignIn).
final class ShareViewController: UIViewController {
  private let label = UILabel()
  private let spinner = UIActivityIndicatorView(style: .medium)
  private lazy var done = UIButton(configuration: .filled(), primaryAction: UIAction(title: "Done") { [weak self] _ in
    self?.extensionContext?.completeRequest(returningItems: nil)
  })
  private lazy var backToStay: UIButton = UIButton(configuration: .plain(), primaryAction: UIAction(title: "Back") { [weak self] _ in
    guard let self, let review = self.review else { return }
    self.backToStay.isHidden = true
    self.done.isHidden = true
    self.label.isHidden = true
    review.view.isHidden = false
  })
  private var savedConfirmation: UUID?
  private var started = false
  private var touched = false
  private var review: UIViewController?
  private var waiting: CheckedContinuation<Share.Kind, Never>?
  private func choose(_ k: Share.Kind) { waiting?.resume(returning: k); waiting = nil }
  /// A guess Kinwall couldn't use (no restaurant name in it): "Not a menu?" picks again from these words.
  private var guessedPages: [String]?
  /// A menu photo's QR code lines ("Order online: …"), sent over a restaurant's words.
  private var links: [String] = []
  private lazy var notThat = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in
    guard let self, let pages = self.guessedPages else { return }
    Task { @MainActor in await self.pickAgain(pages) }
  })
  private lazy var choices = choiceStack([("Restaurant", .restaurant, "fork.knife"), ("Book", .book, "book"), ("Event", .event, "calendar"),
                                          ("Schedule", .schedule, "list.bullet.rectangle"), ("Receipt", .receipt, "receipt")])
  /// A receipt's Add to Upkeep (or Open Upkeep without a total): opens the app's Upkeep with it.
  private var upkeepLink: URL?
  private lazy var upkeep = UIButton(configuration: .filled(), primaryAction: UIAction { [weak self] _ in
    guard let self, let link = self.upkeepLink else { return }
    self.openInApp(link, summary: "Open Kinwall to add it in Upkeep.")
  })
  /// "Restaurant or place?" for a Maps place: the binder, Contacts, or Outings' places to visit.
  private lazy var placeChoices = choiceStack([("Restaurant", .restaurant, "fork.knife"), ("Place", .place, "mappin.and.ellipse"), ("Place to visit", .outing, "figure.walk")])
  private func choiceStack(_ items: [(String, Share.Kind, String)]) -> UIStackView {
    let buttons = items.map { title, kind, icon in
      var config = UIButton.Configuration.plain()
      config.title = title
      config.image = UIImage(systemName: icon)
      config.imagePadding = 8
      let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.choose(kind) })
      b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
      return b
    }
    let stack = UIStackView(arrangedSubviews: buttons)
    stack.axis = .vertical
    stack.spacing = 4
    return stack
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    view.tintColor = UIColor(Color.kinwallAction) // filled buttons (Done) match Add to Kinwall
    label.text = "Opening in Kinwall…" // what was shared isn't known yet
    label.font = .preferredFont(forTextStyle: .headline)
    label.textAlignment = .center
    label.numberOfLines = 0
    for b in [done, backToStay, notThat, upkeep] { b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true }
    for v in [notThat, choices, placeChoices, upkeep, backToStay, done] { v.isHidden = true }
    spinner.startAnimating()
    // Any touch keeps a saved result's sheet open (it closes itself otherwise).
    let touch = UITapGestureRecognizer(target: self, action: #selector(touchedSheet))
    touch.cancelsTouchesInView = false
    view.addGestureRecognizer(touch)
    let stack = UIStackView(arrangedSubviews: [spinner, label, upkeep, notThat, choices, placeChoices, backToStay, done])
    stack.axis = .vertical
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
    ])
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !started else { return }
    started = true
    Task { @MainActor in
      let shared = await Shared.read(extensionContext)
      // Apple Maps shares a place as its link and a location vCard (name, phone, address, website),
      // which isn't a contact; Google Maps as text with its name and address first and the link last,
      // or the link alone.
      let inText = shared.texts.lazy.compactMap(Share.mapsPlace(in:)).first
      if let place = shared.urls.first(where: Share.isMapsPlace) ?? inText?.url {
        let fromText: Share.PlaceCard? = shared.texts.lazy.map { Share.placeCard(text: $0) }.first { $0.name != nil }
        let card: Share.PlaceCard = shared.vcard.map { Share.placeCard(vCard: $0) } ?? inText?.card ?? fromText ?? Share.PlaceCard()
        return await sendPlace(place, card: card)
      }
      if let vcard = shared.vcard { return await importContacts(vcard) }
      let bare = shared.urls.first ?? shared.texts.lazy.compactMap(Share.onlyLink).first
      if let link = bare ?? shared.texts.lazy.compactMap(Share.listingLink(in:)).first {
        let text = shared.texts.first { $0.nilIfBlank != nil && Share.onlyLink($0) == nil }
        return await sendLink(.init(url: link.absoluteString, text: text, preview: true, shareStay: true))
      }
      if let text = shared.texts.first(where: { $0.nilIfBlank != nil }) {
        busy("Reading it…")
        return await sendWords([text])
      }
      if !shared.images.isEmpty {
        let photos = shared.images, one = photos.count == 1
        let read = await ShareReader.read(count: photos.count, load: { await Shared.data(photos[$0]) }) { [weak self] n in
          self?.busy(one ? "Reading the photo…" : "Reading photo \(n + 1) of \(photos.count)…")
        }
        guard let read else { return finish(one ? "Kinwall couldn't open this photo." : "Kinwall couldn't open these photos.") }
        links = read.links
        if let isbn = read.isbn { return await send(.init(kind: .book, text: isbn), reading: "Looking up the book…") }
        guard !read.pages.isEmpty else { return finish(one ? "Kinwall couldn't find any words in this photo." : "Kinwall couldn't find any words in these photos.") }
        return await sendWords(read.pages)
      }
      finish("Share a link, a photo, some text or a contact to add it to Kinwall.")
    }
  }

  /// Photos' words (each photo a page) or shared text: the model's guess goes on as that kind
  /// (its card or the event's fields say "Looks like…", with "Not a menu?"), else "What is this?".
  /// Several photos are most likely a menu, so without the model's guess the sheet guesses that. An
  /// event goes to its fields (checkEvent) with the words as read under the model's lines.
  private func sendWords(_ pages: [String]) async {
    let modelGuess = await ShareReader.guess(pages)
    let guess: (kind: Share.Kind, text: String?)? = modelGuess.map { ($0.kind, $0.text) } ?? (pages.count > 1 ? (.restaurant, nil) : nil)
    let kind: Share.Kind
    var text = guess?.text
    if let guess { kind = guess.kind } else {
      showChoices()
      kind = await wait()
    }
    for v in [notThat, choices, done] { v.isHidden = true }
    cancelling(false)
    if text == nil { busy("Reading it…"); text = await ShareReader.tidied(pages, kind: kind) }
    await go(kind, text, pages: pages, guessed: guess != nil)
  }

  /// On with words of a kind: `text` is the model's lines for it, nil without the model. A schedule
  /// under 2 events (or without the model) is an event; a receipt without the model is read from its
  /// words (docs/share-ai-contract.md).
  private func go(_ kind: Share.Kind, _ text: String?, pages: [String], guessed: Bool) async {
    let raw = Share.joinPages(pages)
    switch kind {
    case .event: await checkEvent(Share.eventText(text, raw: raw), pages: pages, guessed: guessed)
    case .schedule:
      let schedule = text.map(Share.schedule)
      guard let text, let schedule, schedule.events.count >= 2 else {
        return await checkEvent(Share.eventText(schedule?.events.first ?? text, raw: raw), pages: pages, guessed: guessed)
      }
      await checkSchedule(schedule.events, answer: text, pages: pages, guessed: guessed)
    case .receipt: showReceipt(text.map(Share.receipt) ?? Share.receiptFromWords(raw), pages: pages, guessed: guessed)
    default: await send(request(kind, text ?? raw), reading: "Reading it…", guessed: guessed ? pages : nil)
    }
  }

  /// A schedule: each event read by Kinwall (one request each, in turn), then listed to check and add
  /// (ScheduleReview).
  private func checkSchedule(_ events: [String], answer: String, pages: [String], guessed: Bool) async {
    busy("Reading the schedule…")
    async let calendars = Share.calendars()
    var drafts: [Share.EventDraft] = []
    for text in events {
      switch await Share.send(.init(kind: .event, text: text)) {
      case .failed(let message): return finish(message)
      case .done(let r): if let e = r.event { drafts.append(e) }
      }
    }
    let addable = await calendars ?? []
    guard !drafts.isEmpty, !addable.isEmpty else {
      return finish(drafts.isEmpty ? "Kinwall couldn't read the schedule's dates." : "There's no calendar to add them to.")
    }
    spinner.stopAnimating()
    spinner.isHidden = true
    label.isHidden = true
    let context = extensionContext
    review = embed(ScheduleReview(
      title: guessed ? Share.guessLine(.schedule, text: answer) + ", \(drafts.count) events" : Share.checkTitle(.schedule),
      guessed: guessed, drafts: drafts, calendars: addable,
      save: { event, calendarId in await Share.send(.init(kind: .event, event: event, save: true, calendarId: calendarId)) },
      finished: { [weak self] added, total, first in
        self?.closeReview()
        self?.saved(first, summary: added == total ? "Added \(added) \(added == 1 ? "event" : "events")" : "Added \(added) of \(total) events")
      },
      notSchedule: { [weak self] in
        self?.closeReview()
        Task { @MainActor in await self?.pickAgain(pages) }
      },
      cancel: { context?.completeRequest(returningItems: nil) }))
  }

  /// A receipt: what it says, with Add to Upkeep, which opens Kinwall's Upkeep with it filled in to
  /// pick the job and save (nothing is sent from here). No total: Open Upkeep.
  private func showReceipt(_ r: Share.Receipt, pages: [String], guessed: Bool) {
    let total = r.cents.map(Share.money)
    let header = total == nil ? "Couldn't find the total" : guessed ? "Looks like a receipt: " + [r.store, total].compactMap { $0 }.joined(separator: ", ") : Share.checkTitle(.receipt)
    let day = r.date.flatMap { Share.pickerDate($0) }.map { d -> String in var f = Date.FormatStyle(date: .abbreviated, time: .omitted); f.timeZone = Share.utc; return d.formatted(f) }
    let details = [guessed && total != nil ? nil : r.store, guessed ? nil : total, day, r.what].compactMap { $0 }
    finish(([header] + details).joined(separator: "\n"))
    upkeepLink = Share.upkeepLink(r)
    upkeep.configuration?.title = total == nil ? "Open Upkeep" : "Add to Upkeep"
    upkeep.isHidden = false
    if guessed {
      guessedPages = pages
      notThat.configuration?.title = Share.notLabel(.receipt)
      notThat.isHidden = false
    }
    cancelling(true)
  }

  /// An event: what Kinwall read, with the calendars to add it to, to fix and add here (EventReview),
  /// or open in the app. A Kinwall too old to say what it read opens the app's event sheet, as before.
  private func checkEvent(_ text: String, pages: [String], guessed: Bool) async {
    busy("Reading the event…")
    async let calendars = Share.calendars()
    async let minutes = Share.eventMinutes()
    let outcome = await Share.send(.init(kind: .event, text: text))
    guard case .done(let r) = outcome, let draft = r.event else {
      if case .failed(let message) = outcome { return finish(message) }
      if case .done(let r) = outcome { review(r) }
      return
    }
    // No calendar this phone can add to (none writable, or they couldn't be read): EventReview would
    // have no Add button, so leave it for the app to check instead.
    guard let addable = await calendars, !addable.isEmpty else { return review(r) }
    spinner.stopAnimating()
    spinner.isHidden = true
    label.isHidden = true
    let context = extensionContext
    let host = embed(EventReview(draft: draft, guessed: guessed, calendars: addable, minutes: await minutes,
      add: { [weak self] event, calendarId in
        switch await Share.send(.init(kind: .event, event: event, save: true, calendarId: calendarId)) {
        case .failed(let message): return message
        case .done(let saved): self?.closeReview(); self?.saved(saved); return nil
        }
      },
      saveToOutings: { [weak self] event in
        // The words go too: Kinwall reads the cost, ticket dates and ages from them.
        switch await Share.send(.outing(event, text: text)) {
        case .failed(let message): return message
        case .done(let saved): self?.closeReview(); self?.saved(saved); return nil
        }
      },
      notEvent: { [weak self] in
        self?.closeReview()
        Task { @MainActor in await self?.pickAgain(pages) }
      },
      cancel: { context?.completeRequest(returningItems: nil) }))
    review = host
  }

  /// "Not an event?": "What is this?", then on as if picked first.
  private func pickAgain(_ pages: [String]) async {
    for v in [notThat, upkeep] { v.isHidden = true }
    showChoices()
    let kind = await wait()
    for v in [choices, done] { v.isHidden = true }
    cancelling(false)
    busy("Reading it…")
    await go(kind, await ShareReader.tidied(pages, kind: kind), pages: pages, guessed: false)
  }

  /// A Maps place: "Restaurant or place?", then its card (a restaurant for the binder, or a contact).
  private func sendPlace(_ url: URL, card: Share.PlaceCard) async {
    showChoices("Restaurant or place?", placeChoices)
    let kind = await wait()
    for v in [placeChoices, done] { v.isHidden = true }
    cancelling(false)
    await send(.init(kind: kind, place: url, card: card), reading: "Reading the place…")
  }

  /// What to send for words of a kind: a menu with its QR code lines first.
  private func request(_ kind: Share.Kind, _ text: String?) -> Share.Request? {
    Share.request(kind: kind, text: kind == .restaurant ? text.map { Share.withLinks(links, $0) } : text)
  }

  private func closeReview() {
    review?.willMove(toParent: nil)
    review?.view.removeFromSuperview()
    review?.removeFromParent()
    review = nil
    setStayDismissalProtected(false)
    label.isHidden = false
  }

  /// The SwiftUI review is a child. The extension controller, or its enclosing
  /// presented container, owns the sheet's interactive dismissal.
  private func setStayDismissalProtected(_ protected: Bool) {
    var controller: UIViewController? = self
    while let current = controller {
      current.isModalInPresentation = protected
      if current.presentingViewController?.presentedViewController === current { break }
      controller = current.parent
    }
  }

  /// Cancel is a plain button under the choices; Done the filled one under a result.
  private func cancelling(_ on: Bool) {
    var config: UIButton.Configuration = on ? .plain() : .filled()
    config.title = on ? "Cancel" : "Done"
    done.configuration = config
  }

  private func wait() async -> Share.Kind { await withCheckedContinuation { waiting = $0 } }

  /// "What is this?" with Restaurant, Book and Event (or another question and its buttons); Cancel closes the sheet.
  private func showChoices(_ question: String = "What is this?", _ buttons: UIStackView? = nil) {
    spinner.stopAnimating()
    label.text = question
    notThat.isHidden = true
    (buttons ?? choices).isHidden = false
    cancelling(true)
    done.isHidden = false
  }

  /// What's shared: web links, text, the photos (up to `maxPhotos`, in the order shared; read later,
  /// one at a time, to stay under a share extension's memory limit), and any vCards' text.
  struct Shared {
    var urls: [URL] = [], texts: [String] = [], images: [NSItemProvider] = [], vcard: String?
    static let maxPhotos = 10

    static func data(_ p: NSItemProvider) async -> Data? {
      await withCheckedContinuation { done in _ = p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data) } }
    }

    static func read(_ context: NSExtensionContext?) async -> Shared {
      let items = context?.inputItems as? [NSExtensionItem] ?? []
      let providers = items.flatMap { $0.attachments ?? [] }
      var s = Shared(vcard: await ContactImport.sharedVCard(context))
      for p in providers {
        let url: URL?
        if p.hasItemConformingToTypeIdentifier(UTType.url.identifier), !p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let web = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, web.scheme == "https" || web.scheme == "http" {
          url = web
          s.urls.append(web)
        } else { url = nil }
        if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), !p.hasItemConformingToTypeIdentifier(UTType.vCard.identifier),
           let text = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String { s.texts.append(text) }
        else if url == nil, s.images.count < maxPhotos, p.hasItemConformingToTypeIdentifier(UTType.image.identifier) { s.images.append(p) }
      }
      if !s.urls.isEmpty || s.images.isEmpty { s.texts += items.compactMap { $0.attributedContentText?.string } }
      return s
    }
  }

  private func busy(_ text: String) {
    label.text = text
    spinner.isHidden = false
    spinner.startAnimating()
  }

  private func finish(_ text: String) {
    spinner.stopAnimating()
    spinner.isHidden = true
    label.isHidden = false // the event form hid it
    label.text = text
    done.isHidden = false
  }

  /// Asks Kinwall what it would save (preview), for SharePreview's Add to Kinwall; a Kinwall too old
  /// for previews saves it straight away. `guessed`: the words behind a guess, for "Not a menu?".
  private func send(_ request: Share.Request?, reading: String, guessed: [String]? = nil) async {
    guard var request else { return finish("Nothing to add.") }
    request.preview = true
    busy(reading)
    show(await Share.send(request), for: request, guessed: guessed)
  }

  private func show(_ outcome: Share.Outcome, for request: Share.Request, guessed: [String]? = nil) {
    switch outcome {
    case .failed(let message):
      finish(message)
      // A guess that didn't fit (a "menu" with no name): pick what it is instead.
      if let guessed, let kind = request.kind {
        guessedPages = guessed
        notThat.configuration?.title = Share.notLabel(kind)
        notThat.isHidden = false
      }
    case .done(let r) where r.preview != nil: showPreview(r, save: request.saving(r), guessed: guessed)
    case .done(let r) where r.needsReview: review(r)
    case .done(let r): saved(r)
    }
  }

  private func sendLink(_ request: Share.Request) async {
    busy("Reading the page…")
    switch await Share.sendStay(request) {
    case .preview(let stay, let link): showStay(stay, link: link, request: request)
    case .regular(let outcome): show(outcome, for: request)
    case .saved(_, let summary): finish(summary)
    case .tripChanged: finish("Couldn't read the listing. Try sharing again.")
    }
  }

  private func showStay(_ stay: Share.StayPreview, link: String, request: Share.Request) {
    spinner.stopAnimating()
    spinner.isHidden = true
    label.isHidden = true
    let context = extensionContext
    review = embed(StayReview(
      stay: stay, link: link,
      refresh: { await Share.sendStay(request, refreshing: true) },
      saved: { [weak self] summary in self?.closeReview(); self?.saved(summary) },
      other: { [weak self] kind in
        Task { @MainActor in await self?.previewAlternate(kind, from: request) }
      },
      openTrips: { [weak self] link in self?.openTrips(link) },
      protectDismissal: { [weak self] protected in self?.setStayDismissalProtected(protected) },
      cancel: { context?.completeRequest(returningItems: nil) }
    ))
  }

  private func previewAlternate(_ kind: Share.Kind, from request: Share.Request) async {
    guard let review, !review.view.isHidden else { return }
    // Keep the same hosted review so Back can restore its draft and selection.
    review.view.isHidden = true
    label.isHidden = false
    busy("Reading the page…")
    var alternate = request
    alternate.kind = kind
    let outcome = await Share.send(alternate)
    if case .failed(let message) = outcome {
      finish(message)
      backToStay.isHidden = false
    } else {
      closeReview()
      show(outcome, for: alternate)
    }
  }

  private func openTrips(_ link: String) {
    guard let appLink = Share.appLink(link) else { return }
    closeReview()
    busy("Opening Trips…")
    let webLink = URL(string: link).flatMap { $0.scheme == "https" ? $0 : nil }
    openInApp(webLink ?? appLink, fallback: appLink, summary: "Open Kinwall to see Trips.")
  }

  /// What Kinwall would save, with Add to Kinwall (SharePreview); "Not a menu?" when it was a guess.
  private func showPreview(_ r: Share.Result, save: Share.Request, guessed: [String]?) {
    spinner.stopAnimating()
    spinner.isHidden = true
    label.isHidden = true
    let context = extensionContext
    review = embed(SharePreview(kind: r.kind, preview: r.preview!, guessed: guessed != nil,
      add: { [weak self] choice in
        switch await Share.send(save.saving(r, choice: choice)) {
        case .failed(let message): return message
        case .done(let saved): self?.closeReview(); self?.saved(saved); return nil
        }
      },
      notThat: { [weak self] in
        self?.closeReview()
        if let guessed { Task { @MainActor in await self?.pickAgain(guessed) } }
      },
      cancel: { context?.completeRequest(returningItems: nil) }))
  }

  /// Saved: Kinwall's line; the sheet closes itself after about 3 s unless it's touched.
  private func saved(_ r: Share.Result, summary: String? = nil) {
    saved(summary ?? r.summary)
  }

  private func saved(_ summary: String) {
    finish(summary)
    let confirmation = UUID()
    savedConfirmation = confirmation
    touched = false
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(3))
      if !touched, savedConfirmation == confirmation { extensionContext?.completeRequest(returningItems: nil) }
    }
  }

  @objc private func touchedSheet() { touched = true }

  /// Opens a result in the app (src/links.ts routeFor, to=shared): something to check (an event, a book
  /// to pick). A share sheet usually isn't allowed to open its app; then the
  /// link waits in the shared Keychain for the app's next start (PendingLink), and the sheet says to open Kinwall.
  private func review(_ r: Share.Result) {
    guard let link = Share.appLink(r.link) else { return finish(r.summary) }
    openInApp(link, summary: "\(r.summary)\nOpen Kinwall to check it.")
  }

  /// Opens `link` in the app, or leaves it for the app's next start and says `summary`.
  private func openInApp(_ link: URL, fallback: URL? = nil, summary: String) {
    extensionContext?.open(link) { [weak self] opened in
      Task { @MainActor in
        if opened { self?.extensionContext?.completeRequest(returningItems: nil) } else {
          AppSignIn.leaveForApp(fallback ?? link)
          self?.upkeep.isHidden = true
          self?.notThat.isHidden = true
          self?.cancelling(false)
          self?.finish(summary)
        }
      }
    }
  }

  private func importContacts(_ vcard: String) async {
    label.text = "Reading contact…"
    let result = await ContactImport.preview(vcard)
    spinner.stopAnimating()
    spinner.isHidden = true
    switch result {
    case .failure(let failure):
      label.text = failure.message
      done.isHidden = false
    case .success(let rows):
      label.isHidden = true
      let context = extensionContext
      embed(ContactReview(rows: rows) { context?.completeRequest(returningItems: nil) })
    }
  }

  @discardableResult
  private func embed(_ root: some View) -> UIViewController {
    let host = UIHostingController(rootView: root)
    addChild(host)
    host.view.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(host.view)
    NSLayoutConstraint.activate([
      host.view.topAnchor.constraint(equalTo: view.topAnchor),
      host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])
    host.didMove(toParent: self)
    return host
  }

  // MARK: Signed-in requests (ContactImport.swift)

  typealias SignInNeeded = AppSignIn.SignInNeeded
  struct Failure: Decodable { let error: String? }

  /// POSTs JSON to the family's server, signed in: the reply and its status, or nil when signed out.
  static func post(_ path: String, _ body: Any, timeout: TimeInterval) async throws -> (Data, Int)? {
    try await AppSignIn.post(path, json: try JSONSerialization.data(withJSONObject: body), timeout: timeout)
  }
}
