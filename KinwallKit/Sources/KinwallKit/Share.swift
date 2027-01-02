import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

/// "Add to Kinwall" from the share sheet (targets/share) and the App Intent (native/ios
/// SiriIntents.swift): what to send to the family's POST /api/share (kinwall's
/// docs/using/share-to-kinwall.md) and what its answer means. The pure parts are tested in
/// ShareTests.swift; reading a photo's text is native/ios/ShareReader.swift.
public enum Share {
    /// What a photo or some text is. A link goes without one: the server reads the page (a recipe, a
    /// restaurant, or an event's or a place's page as an outing). A Maps place is a restaurant, a place
    /// (a contact of kind place) or a place to visit (an outing), picked in "Restaurant or place?".
    /// outing: an event's "Save to Outings", or a Maps place to visit. schedule and receipt are the
    /// sheet's own (docs/share-ai-contract.md) and never sent: a schedule goes as events, a receipt
    /// opens Upkeep.
    public enum Kind: String, Codable, CaseIterable, Sendable { case recipe, restaurant, book, event, place, outing, schedule, receipt }

    public enum RecipeKind: String, Codable, CaseIterable, Sendable { case meal, side, dessert, basic }

    /// One of the family's own recipe types (GET /api/recipe-types), listed after the built-in ones.
    public struct RecipeType: Decodable, Equatable, Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    /// The recipe card's Type: a built-in type or one of the family's own (by its id).
    public enum RecipeChoice: Hashable, Sendable { case kind(RecipeKind), custom(String) }

    public struct Request: Encodable, Equatable, Sendable {
        public var kind: Kind?
        public var url: String?
        public var text: String?
        public var name: String?
        /// A Maps place's phone, address and own website (Apple Maps' card, Google Maps' text): fill a
        /// restaurant's or a place's empty ones.
        public var phone: String?, address: String?, website: String?
        /// An event as the person checked it in the sheet; sent instead of text.
        public var event: EventDraft?
        /// Adds the event to `calendarId` now, instead of answering with a link to check it.
        public var save: Bool?
        public var calendarId: String?
        /// A recipe, restaurant or book: answer with what would be saved (Result.preview) and save
        /// nothing. The share sheet asks for one; Shortcuts and the App Intent save straight away.
        public var preview: Bool?
        /// With the save after a link's preview: its token, so Kinwall doesn't read the page again.
        public var token: String?
        /// The type chosen on a recipe's preview card; absent for previews and other shares.
        public private(set) var recipeKind: RecipeKind?
        /// One of the family's own types chosen there instead; sent only then, so an older Kinwall
        /// without it never sees it.
        public private(set) var customTypeId: String?
        /// Only the iPhone and iPad share review opts in to stay previews and saves.
        public var shareStay: Bool?
        public var stay: StaySave?
        public init(kind: Kind? = nil, url: String? = nil, text: String? = nil, name: String? = nil, event: EventDraft? = nil, save: Bool? = nil, calendarId: String? = nil, preview: Bool? = nil, token: String? = nil, shareStay: Bool? = nil, stay: StaySave? = nil) {
            self.kind = kind; self.url = url; self.text = text; self.name = name; self.event = event; self.save = save; self.calendarId = calendarId
            self.preview = preview; self.token = token; self.shareStay = shareStay; self.stay = stay
        }

        private enum CodingKeys: String, CodingKey {
            case kind, url, text, name, phone, address, website, event, save, calendarId, preview, token, recipeKind, customTypeId, shareStay, stay
        }
        public func encode(to encoder: Encoder) throws {
            var body = encoder.container(keyedBy: CodingKeys.self)
            try body.encodeIfPresent(kind, forKey: .kind)
            try body.encodeIfPresent(url, forKey: .url)
            try body.encodeIfPresent(text, forKey: .text)
            try body.encodeIfPresent(name, forKey: .name)
            try body.encodeIfPresent(phone, forKey: .phone)
            try body.encodeIfPresent(address, forKey: .address)
            try body.encodeIfPresent(website, forKey: .website)
            try body.encodeIfPresent(event, forKey: .event)
            try body.encodeIfPresent(save, forKey: .save)
            try body.encodeIfPresent(calendarId, forKey: .calendarId)
            try body.encodeIfPresent(preview, forKey: .preview)
            try body.encodeIfPresent(token, forKey: .token)
            try body.encodeIfPresent(shareStay, forKey: .shareStay)
            try body.encodeIfPresent(stay, forKey: .stay)
            if preview != true && (kind == nil || kind == .recipe) {
                try body.encodeIfPresent(recipeKind, forKey: .recipeKind)
                try body.encodeIfPresent(customTypeId, forKey: .customTypeId)
            }
        }

        /// A Maps place of `kind` (restaurant or place) with what its card says.
        public init(kind: Kind, place url: URL, card: PlaceCard) {
            self.init(kind: kind, url: url.absoluteString, name: card.name)
            phone = card.phone; address = card.address; website = card.website
        }

        /// Save to Outings from the event sheet: the event as checked, with the words it was read from, so
        /// Kinwall also reads its cost, ticket dates and ages (the Cost:, Ends:, Tickets: and Ages: lines).
        public static func outing(_ event: EventDraft, text: String?) -> Request {
            Request(kind: .outing, text: text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, event: event)
        }

        /// The save after `preview`'s card: the same share without preview, with its token.
        public func saving(_ preview: Result, recipeKind: RecipeKind? = nil) -> Request {
            saving(preview, choice: recipeKind.map(RecipeChoice.kind))
        }

        /// The save after a recipe's card with the Type chosen there; nil keeps what Kinwall has.
        public func saving(_ preview: Result, choice: RecipeChoice?) -> Request {
            var r = self
            r.preview = nil
            r.shareStay = nil
            r.token = preview.preview?.token
            let typed = preview.kind == .recipe && preview.preview?.recipe?.kind != nil
            r.recipeKind = nil
            r.customTypeId = nil
            switch typed ? choice : nil {
            case .kind(let kind): r.recipeKind = kind
            case .custom(let id): r.customTypeId = id
            case nil: break
            }
            return r
        }
    }

    /// What would be saved (the server's ShareResult preview), for the sheet's card: the photo or
    /// cover, the name, short lines of facts, and a line when it's already in Kinwall.
    public struct Preview: Decodable, Equatable, Sendable {
        public let title: String
        public let imageUrl: String?
        public let lines: [String]
        public let already: String?
        public let token: String?
        public let recipe: Recipe?
        public struct Recipe: Decodable, Equatable, Sendable {
            public let kind: RecipeKind?
            /// The family's own type of the recipe already saved from this page (newer Kinwall only).
            public let customTypeId: String?
            /// What the Type picker starts on: the family's own type, else the built-in one.
            public var choice: RecipeChoice? { customTypeId.map(RecipeChoice.custom) ?? kind.map(RecipeChoice.kind) }
            public init(kind: RecipeKind?, customTypeId: String? = nil) { self.kind = kind; self.customTypeId = customTypeId }
            private enum CodingKeys: String, CodingKey { case kind, customTypeId }
            public init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                kind = (try values.decodeIfPresent(String.self, forKey: .kind)).flatMap(RecipeKind.init(rawValue:))
                customTypeId = try? values.decodeIfPresent(String.self, forKey: .customTypeId)
            }
        }
        public init(title: String, imageUrl: String? = nil, lines: [String] = [], already: String? = nil, token: String? = nil, recipe: Recipe? = nil) {
            self.title = title; self.imageUrl = imageUrl; self.lines = lines; self.already = already; self.token = token
            self.recipe = recipe
        }
    }

    /// The card's title: "Check the recipe", like the event form's "Check the event".
    public static func checkTitle(_ kind: Kind) -> String {
        switch kind { case .recipe: "Check the recipe"; case .restaurant: "Check the restaurant"; case .book: "Check the book"; case .event: "Check the event"; case .place: "Check the place"; case .outing: "Check the outing"; case .schedule: "Check the schedule"; case .receipt: "Check the receipt" }
    }

    /// An event as Kinwall read it (or as the person changed it): a YYYY-MM-DD date and HH:MM times on
    /// the household's clock; no time is all day.
    public struct EventDraft: Codable, Equatable, Sendable {
        public var title: String?, date: String?, time: String?, end: String?, place: String?
        /// Anything else worth knowing (what to bring, how to RSVP); saved as the event's notes.
        public var notes: String?
        public init(title: String? = nil, date: String? = nil, time: String? = nil, end: String? = nil, place: String? = nil, notes: String? = nil) {
            self.title = title; self.date = date; self.time = time; self.end = end; self.place = place; self.notes = notes
        }
    }

    public struct Result: Decodable, Equatable, Sendable {
        public let kind: Kind
        public let summary: String
        public let link: String
        public let review: Bool
        /// An event to check: what Kinwall read, for the sheet's fields (older servers leave it out).
        public var event: EventDraft? = nil
        /// With Request.preview: what would be saved (older servers save it and leave this out).
        public var preview: Preview? = nil
        /// Nothing saved yet (an event or a book to pick): it's checked in Kinwall.
        public var needsReview: Bool { review }
    }

    /// One of the family's calendars (GET /api/calendars).
    public struct FamilyCalendar: Decodable, Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let writable: Bool
        public let enabled: Bool
        public let canEditEvents: Bool?
        /// The family's default calendar for new events (older servers leave it out).
        public let `default`: Bool?
        public init(id: String, name: String, writable: Bool = true, enabled: Bool = true, canEditEvents: Bool? = true, default isDefault: Bool? = nil) {
            self.id = id; self.name = name; self.writable = writable; self.enabled = enabled; self.canEditEvents = canEditEvents; self.default = isDefault
        }
    }

    /// The calendars this phone can add an event to, in Kinwall's order with the family's default
    /// calendar for new events first: the one the app's event sheet picks (web Calendar.tsx).
    public static func addable(_ calendars: [FamilyCalendar]) -> [FamilyCalendar] {
        let open = calendars.filter { $0.writable && $0.enabled && $0.canEditEvents != false }
        return open.filter { $0.default == true } + open.filter { $0.default != true }
    }

    /// What to send for an event: the model's lines, a "---" line, then the words as read, so Kinwall
    /// takes the model's lines first and can fill in what it left out (a street) from the words.
    public static func eventText(_ lines: String?, raw: String) -> String {
        guard let lines = lines?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, lines != raw.trimmingCharacters(in: .whitespacesAndNewlines) else { return raw }
        return "\(lines)\n---\n\(raw)"
    }

    // The sheet's date and time pickers hold the household's wall-clock time as if it were UTC, so
    // nothing shifts with the phone's own time zone.
    public static let utc = TimeZone(identifier: "UTC")!
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc
        f.dateFormat = format
        return f
    }
    /// A draft's day and time for a picker; nil when it has no such day or time.
    public static func pickerDate(_ date: String?, _ time: String? = nil) -> Date? {
        guard let date else { return nil }
        return formatter("yyyy-MM-dd HH:mm").date(from: "\(date) \(time ?? "00:00")")
    }
    /// The pickers' values as a draft to send: no times when it's all day.
    public static func draft(title: String, place: String, notes: String = "", day: Date, start: Date, end: Date, allDay: Bool) -> EventDraft {
        let hm = formatter("HH:mm")
        return EventDraft(title: title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, date: formatter("yyyy-MM-dd").string(from: day),
                          time: allDay ? nil : hm.string(from: start), end: allDay ? nil : hm.string(from: end),
                          place: place.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                          notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
    }

    public enum Outcome: Equatable, Sendable { case done(Result), failed(String) }

    /// No sign-in of the app's own (a phone paired with a code), or one with everyday access: what
    /// it needs and how to get it, for whoever is holding it.
    public static let signInMessage = "This needs full access to Kinwall. Open Kinwall and sign in with your passkey, choosing Full access (on a phone paired with a code, sign out in Settings first), then try again."

    static func isWeb(_ url: URL) -> Bool { url.scheme == "https" || url.scheme == "http" }

    /// The first web link in some text.
    public static func firstLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url).first(where: isWeb)
    }

    /// Text that is only a link (what a browser shares), as that link; anything more is text.
    public static func onlyLink(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(where: \.isWhitespace), let url = URL(string: t), isWeb(url), url.host != nil else { return nil }
        return url
    }

    /// A link (with no kind, Kinwall reads the page; a Maps place's name helps), else text that
    /// needs its kind. Nil when there's nothing to send, or text with no kind yet ("What is this?" first).
    public static func request(kind: Kind?, url: URL? = nil, text: String? = nil, name: String? = nil) -> Request? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let kind = kind == .schedule || kind == .receipt ? nil : kind // the sheet's own, never sent
        if let link = url ?? text.flatMap(onlyLink) {
            return Request(kind: kind, url: link.absoluteString, text: nil, name: name?.nilIfEmpty)
        }
        guard let text, let kind, kind != .recipe else { return nil }
        return Request(kind: kind, url: nil, text: text, name: nil)
    }

    /// An Apple or Google Maps place's link (the server's restaurant-import.ts mapsPlace). Apple Maps
    /// shares a place as this link and a location vCard, which isn't a contact; Google Maps as text,
    /// "Name\nAddress\nhttps://maps.app.goo.gl/…", or the link alone.
    public static func isMapsPlace(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? "", path = url.path
        if host == "maps.apple.com" || host == "maps.apple" || host == "maps.app.goo.gl" { return true }
        if host == "goo.gl" { return path.hasPrefix("/maps") }
        if host.range(of: #"^maps\.google\.[a-z.]+$"#, options: .regularExpression) != nil { return true }
        return host.range(of: #"^(www\.)?google\.[a-z.]+$"#, options: .regularExpression) != nil && path.hasPrefix("/maps")
    }

    /// What a Maps place's card says: its name, phone, one-line address and own website (not a Maps link).
    public struct PlaceCard: Equatable, Sendable {
        public var name: String?, phone: String?, address: String?, website: String?
        public init(name: String? = nil, phone: String? = nil, address: String? = nil, website: String? = nil) {
            self.name = name; self.phone = phone; self.address = address; self.website = website
        }
    }

    /// A Maps place in shared text (Google Maps on iPhone): its link, and its name and address from the
    /// text's lines (placeCard(text:)). Nil when the text has no Maps link.
    public static func mapsPlace(in text: String) -> (url: URL, card: PlaceCard)? {
        guard let url = firstLink(in: text), isMapsPlace(url) else { return nil }
        return (url, placeCard(text: text))
    }

    /// Google Maps' shared text ("Name\nAddress\nlink", or less): the first line that isn't a link is
    /// the name, and the next one is the address when it looks like one (a number or a comma in it).
    public static func placeCard(text: String) -> PlaceCard {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && firstLink(in: $0) == nil }
        let address = lines.dropFirst().first.flatMap { $0.contains(where: \.isNumber) || $0.contains(",") ? $0 : nil }
        return PlaceCard(name: lines.first, address: address)
    }

    /// Apple Maps' location vCard (shared with a place's link): FN, the first TEL, the first ADR on
    /// one line ("20 Lake Rd, Springfield, MA 01101", like the server's addresses; the country is left
    /// out) and the first URL that isn't a Maps link.
    public static func placeCard(vCard: String) -> PlaceCard {
        // Folded lines (a space or tab first) belong to the line above.
        let lines = vCard.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "").split(separator: "\n")
        func values(_ key: String) -> [String] {
            lines.compactMap { line in
                guard let colon = line.firstIndex(of: ":") else { return nil }
                let name = line[..<colon].split(separator: ";").first?.split(separator: ".").last ?? ""
                return name.uppercased() == key ? String(line[line.index(after: colon)...]) : nil
            }
        }
        func unescape<S: StringProtocol>(_ v: S) -> String? {
            v.replacingOccurrences(of: "\\n", with: ", ").replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
                .trimmingCharacters(in: .whitespaces).nilIfEmpty
        }
        let address = values("ADR").first.flatMap { adr -> String? in
            let p = adr.split(separator: ";", omittingEmptySubsequences: false).map { unescape($0) }
            func at(_ i: Int) -> String? { i < p.count ? p[i] : nil }
            return [at(2), at(3), [at(4), at(5)].compactMap { $0 }.joined(separator: " ").nilIfEmpty].compactMap { $0 }.joined(separator: ", ").nilIfEmpty
        }
        let website = values("URL").compactMap { unescape($0) }.first { URL(string: $0).map { isWeb($0) && !isMapsPlace($0) } ?? false }
        return PlaceCard(name: values("FN").first.flatMap { unescape($0) }, phone: values("TEL").first.flatMap { unescape($0) }, address: address, website: website)
    }

    /// A shared vCard's FN (formatted name) line: a Maps place's name.
    public static func vCardName(_ vcard: String) -> String? { placeCard(vCard: vcard).name }

    /// The server's answer as one line: its summary, or what to do about an error without one.
    public static func outcome(status: Int, data: Data) -> Outcome {
        outcome(status: status, data: data, failureAction: nil)
    }

    struct Failure: Decodable { let error: String?; let summary: String? }

    static func outcome(status: Int, data: Data, failureAction: String?) -> Outcome {
        if status == 200, let r = try? JSONDecoder().decode(Result.self, from: data) { return .done(r) }
        let f = try? JSONDecoder().decode(Failure.self, from: data)
        if let s = f?.summary?.nilIfEmpty {
            return .failed(failureAction.map { "\($0). \(s)" } ?? s)
        }
        let detail = f?.error?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "error \(status)"
        let message = switch status {
        case 401, 403: failureAction.map { "\($0). \(signInMessage)" } ?? signInMessage
        case 404: "This Kinwall can't take shares yet. Update it, then share again."
        default: "\(failureAction ?? "Couldn't add it to Kinwall"): \(detail)\(detail.hasSuffix(".") ? "" : ".")"
        }
        return .failed(message)
    }

    /// The app's own link that opens `link` (a Kinwall address with a #/ route) in the app
    /// (src/links.ts routeFor, to=shared).
    public static func appLink(_ link: String) -> URL? {
        var c = URLComponents(string: "family.kinwall.app:/open")!
        c.queryItems = [URLQueryItem(name: "to", value: "shared"), URLQueryItem(name: "link", value: link)]
        // The app reads it with URLSearchParams, where a bare + is a space (Kinwall's links have them).
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }

    /// The lines Kinwall reads for each kind: the Shortcut's Use Model prompts (share-to-kinwall.md, meals.md).
    static func format(_ kind: Kind) -> String? {
        switch kind {
        case .restaurant: """
            Name: the restaurant's name
            Cuisine: the kind of food, like Pizza or Thai
            Phone: its phone number
            Address: its address on one line
            Website: its website, only when the text shows it
            """
        case .book: """
            ISBN: the ISBN, from the barcode's number
            Title: the book's title
            Author: its author
            """
        case .event: """
            Title: a short name for the event
            Date: its date, like Saturday, May 9, 2026
            Time: its start and end time, like 10:00 AM - 2:00 PM
            Place: the venue's name and its full street address and town on one line, like The Rivers Residence, 12 Elm Road, Springfield
            Notes: anything else worth knowing, like what to bring, costs, or how to RSVP
            Cost: what it costs, like $15 or Free
            Ends: the last day, when it runs over several days, like Sunday, May 10, 2026
            Tickets: when tickets go on sale or the last day to buy them or sign up, like On sale Friday, May 1 at 10 AM or Register by May 3
            Ages: the ages it's for, like 7-10 or 21+
            """
        case .schedule: """
            Title: the team's, class's or schedule's name, like U10 Soccer or Swim lessons
            Event: one line for each game, practice, class or date on it: date | time | what | place, like Saturday, May 9, 2026 | 10:00 AM - 11:00 AM | Game vs Hawks | Riverside Field 2
            """
        case .receipt: """
            Store: the store's or business's name
            Date: the date on the receipt as YYYY-MM-DD, like 2026-05-09
            Total: the total paid as a number, like 42.17
            For: what it was for in a few words, like Furnace filter or Oil change
            """
        case .recipe, .place, .outing: nil
        }
    }
    static let leaveOut = "Answer in exactly this format and nothing else, and leave out any line you can't find:"

    /// For Apple Intelligence (native/ios/ShareReader.swift): rewrites a photo's text into the lines
    /// Kinwall reads for a kind the person picked.
    public static func prompt(_ kind: Kind, text: String) -> String? {
        let what = switch kind {
        case .restaurant: "a photo of a restaurant menu"
        case .book: "a photo of a book's cover or back"
        case .event: "a flyer, an invitation or a screenshot"
        case .schedule: "a team, class or activity schedule"
        case .receipt: "a store receipt or a bill"
        case .recipe, .place, .outing: ""
        }
        return format(kind).map { "This is text from \(what). \(leaveOut)\n\($0)\n\n\(text)" }
    }

    /// For Apple Intelligence: says what the text is and rewrites it in the same answer (`guess`).
    public static func guessPrompt(text: String) -> String {
        """
        This is text from a photo or a share. Decide whether it is a restaurant's menu, a book (its cover or back), an event (a flyer, an invitation or a screenshot with a date), a schedule (a list of several games, practices, classes or dates), or a receipt (a store receipt or a bill with a total). On the first line write "Kind: restaurant", "Kind: book", "Kind: event", "Kind: schedule" or "Kind: receipt", or "Kind: unsure" when it's none of these or you can't tell. Then, for that kind, \(leaveOut.prefix(1).lowercased() + leaveOut.dropFirst())

        For a restaurant:
        \(format(.restaurant)!)

        For a book:
        \(format(.book)!)

        For an event:
        \(format(.event)!)

        For a schedule:
        \(format(.schedule)!)

        For a receipt:
        \(format(.receipt)!)

        \(text.prefix(6000))
        """
    }

    /// What to send for a menu: the model's name, phone, address and website lines (anything else in
    /// its answer is dropped), then "Menu:" and the words as read. The model only reads the top of a
    /// menu: rewriting a whole menu took it 25 s and more a page, dropped sections and mixed lines
    /// up, while Kinwall reads the words as read well (restaurant-import.ts, menu-text.ts).
    public static func menuText(_ answer: String?, raw: String) -> String {
        let header = (answer ?? "").replacingOccurrences(of: "**", with: "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.range(of: #"^(name|cuisine|phone|address|website)\s*:\s*\S"#, options: [.regularExpression, .caseInsensitive]) != nil }
        return header.isEmpty ? raw : (header + ["Menu:", raw]).joined(separator: "\n")
    }

    // MARK: Several photos

    /// The line between photos' words, which Kinwall skips ("--- Page 2 ---").
    public static func pageLine(_ n: Int) -> String { "--- Page \(n) ---" }

    /// Several photos' words (or one) as one text, in the order shared, a page line between them.
    public static func joinPages(_ pages: [String]) -> String {
        pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.enumerated()
            .map { $0.offset == 0 ? $0.element : "\(pageLine($0.offset + 1))\n\($0.element)" }.joined(separator: "\n")
    }

    /// How much text the on-device model takes in one go: its context is about 4,000 tokens for the
    /// prompt, the words and its answer together, and a menu's answer is about as long as its words.
    public static let pageLimit = 4000

    /// The joined words in parts of at most `limit` characters for the model: all of them when they
    /// fit, else whole pages together while they fit, and a page over the limit split between lines.
    public static func chunks(_ pages: [String], limit: Int = pageLimit) -> [String] {
        let joined = joinPages(pages)
        if joined.count <= limit { return joined.isEmpty ? [] : [joined] }
        let kept = pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var pieces: [String] = []
        for (i, p) in kept.enumerated() {
            let page = i == 0 ? p : "\(pageLine(i + 1))\n\(p)"
            if page.count <= limit { pieces.append(page); continue }
            var part = ""
            for line in page.split(separator: "\n", omittingEmptySubsequences: false) {
                var line = Substring(line)
                while line.count > limit { // one line too long on its own: cut it
                    if !part.isEmpty { pieces.append(part); part = "" }
                    pieces.append(String(line.prefix(limit))); line = line.dropFirst(limit)
                }
                if part.isEmpty { part = String(line) } else if part.count + 1 + line.count <= limit { part += "\n" + line } else { pieces.append(part); part = String(line) }
            }
            if !part.isEmpty { pieces.append(part) }
        }
        var out: [String] = []
        for piece in pieces {
            if let last = out.last, last.count + 1 + piece.count <= limit { out[out.count - 1] = last + "\n" + piece } else { out.append(piece) }
        }
        return out
    }

    /// A line's value in the model's answer ("Name: Corner Slice" → "Corner Slice").
    static func value(_ label: String, in text: String) -> String? {
        text.split(whereSeparator: \.isNewline).lazy.compactMap { line -> String? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == label else { return nil }
            return parts[1].trimmingCharacters(in: .whitespaces).nilIfEmpty
        }.first
    }

    /// The model's answer to `guessPrompt`: its kind and the lines to send, or nil when it's unsure.
    public static func guess(_ answer: String) -> (kind: Kind, text: String)? {
        var lines = answer.replacingOccurrences(of: "**", with: "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        guard let first = lines.first, first.lowercased().hasPrefix("kind:"),
              let kind = Kind(rawValue: first.dropFirst(5).trimmingCharacters(in: .whitespaces).lowercased()), kind != .recipe, kind != .place, kind != .outing else { return nil }
        let text = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : (kind, text)
    }

    /// The sheet's one line for a guess: "Looks like an event: Spring fair, Saturday, May 9", or for
    /// several photos of a menu "Looks like a menu: Corner Slice, 3 pages".
    public static func guessLine(_ kind: Kind, text: String, pages: Int = 1) -> String {
        func value(_ label: String) -> String? { Share.value(label, in: text).map { $0.count > 60 ? $0.prefix(59) + "…" : $0 } }
        let (what, detail): (String, String?) = switch kind {
        case .event: ("an event", [value("title"), value("date")].compactMap { $0 }.joined(separator: ", ").nilIfEmpty)
        case .book: ("a book", value("title"))
        case .place: ("a place", nil)
        case .outing: ("an outing", value("title"))
        case .restaurant, .recipe: ("a menu", [value("name"), pages > 1 ? "\(pages) pages" : nil].compactMap { $0 }.joined(separator: ", ").nilIfEmpty)
        case .schedule: ("a schedule", value("title"))
        case .receipt: ("a receipt", value("store"))
        }
        return "Looks like \(what)" + (detail.map { ": \($0)" } ?? "")
    }

    /// The small button under a guess: "Not an event?".
    public static func notLabel(_ kind: Kind) -> String {
        switch kind { case .event: "Not an event?"; case .book: "Not a book?"; case .place: "Not a place?"; case .outing: "Not an outing?"; case .restaurant, .recipe: "Not a menu?"; case .schedule: "Not a schedule?"; case .receipt: "Not a receipt?" }
    }

    // MARK: Schedules and receipts (docs/share-ai-contract.md)

    /// The answer's lines without the model's bold marks.
    static func answerLines(_ answer: String) -> [String] {
        answer.replacingOccurrences(of: "**", with: "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// A schedule's events, each as the lines Kinwall reads for one event, at most 20, in order. A line
    /// without a date is dropped. Under 2 events the sheet goes on with a single event.
    public static func schedule(_ answer: String) -> (title: String?, events: [String]) {
        let lines = answerLines(answer)
        let title = value("title", in: lines.joined(separator: "\n"))
        var events: [String] = []
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "event" else { continue }
            let p = parts[1].split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).nilIfEmpty }
            func part(_ i: Int) -> String? { i < p.count ? p[i] : nil }
            guard let date = part(0) else { continue }
            let name = [title, part(2)].compactMap { $0 }.joined(separator: ": ").nilIfEmpty ?? "Event"
            events.append(["Title: \(name)", "Date: \(date)", part(1).map { "Time: \($0)" }, part(3).map { "Place: \($0)" }].compactMap { $0 }.joined(separator: "\n"))
            if events.count == 20 { break }
        }
        return (title, events)
    }

    /// What a receipt says: its total in cents, its day (YYYY-MM-DD), the store and what it was for.
    public struct Receipt: Equatable, Sendable {
        public var cents: Int?, date: String?, store: String?, what: String?
        public init(cents: Int? = nil, date: String? = nil, store: String? = nil, what: String? = nil) {
            self.cents = cents; self.date = date; self.store = store; self.what = what
        }
    }

    /// The model's receipt lines.
    public static func receipt(_ answer: String) -> Receipt {
        let text = answerLines(answer).joined(separator: "\n")
        return Receipt(cents: value("total", in: text).flatMap(cents), date: value("date", in: text).flatMap(realDate),
                       store: value("store", in: text).map { String($0.prefix(100)) }, what: value("for", in: text).map { String($0.prefix(100)) })
    }

    /// "$1,234.50" → 123450; nil unless 0 < cents ≤ 100,000,000.
    static func cents(_ total: String) -> Int? {
        guard let d = Double(total.filter { !"$, ".contains($0) }), d.isFinite else { return nil }
        let c = (d * 100).rounded()
        return c > 0 && c <= 100_000_000 ? Int(c) : nil
    }

    /// A real YYYY-MM-DD day (not 2026-02-30), else nil.
    static func realDate(_ s: String) -> String? {
        guard s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let f = formatter("yyyy-MM-dd")
        f.isLenient = false
        return f.date(from: s).map(f.string(from:)) == s ? s : nil
    }

    /// A receipt picked by hand with no model, from the words as read: the last "total" line's amount
    /// (not a subtotal), the first date in it, and the first line with a letter as the store.
    public static func receiptFromWords(_ raw: String) -> Receipt {
        let lines = raw.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let total = try! NSRegularExpression(pattern: #"\btotal\b[^0-9]*\$?\s*([0-9]{1,3}(?:,[0-9]{3})*|[0-9]+)[.,]([0-9]{2})\b"#, options: .caseInsensitive)
        let cents = lines.reversed().lazy.compactMap { line -> Int? in
            let ns = line as NSString
            guard let m = total.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return Int(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: "") + ns.substring(with: m.range(at: 2)))
        }.first.flatMap { $0 > 0 && $0 <= 100_000_000 ? $0 : nil }
        var date: String?
        #if canImport(Darwin)
        if let found = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
            .firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length))?.date {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            date = f.string(from: found)
        }
        #endif
        let store = lines.first { $0.contains(where: \.isLetter) }.map { String($0.prefix(100)) }
        return Receipt(cents: cents, date: date, store: store)
    }

    /// "$42" or "$42.17".
    public static func money(_ cents: Int) -> String { cents % 100 == 0 ? "$\(cents / 100)" : String(format: "$%d.%02d", cents / 100, cents % 100) }

    /// The app's link that opens Upkeep with the receipt filled in (src/links.ts routeFor, to=upkeep).
    public static func upkeepLink(_ r: Receipt) -> URL? {
        var c = URLComponents(string: "family.kinwall.app:/open")!
        c.queryItems = [URLQueryItem(name: "to", value: "upkeep"), URLQueryItem(name: "receipt", value: "1")]
            + [("cost", r.cents.map(String.init)), ("date", r.date), ("store", r.store), ("for", r.what)].compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }

    // MARK: Reading a photo's words

    /// A line of text read off a photo and where it is: x and y from the top left, in any unit
    /// (Vision's normalized boxes, ML Kit's pixels). A QR code's payload goes in one too.
    public struct TextLine: Equatable, Sendable {
        public var text: String
        public var x: Double, y: Double, width: Double, height: Double
        /// How far the line's baseline drops per unit across (a tilted photo), in the same units.
        public var slope: Double
        public init(text: String, x: Double, y: Double, width: Double, height: Double, slope: Double = 0) {
            self.text = text; self.x = x; self.y = y; self.width = width; self.height = height; self.slope = slope
        }
        var maxX: Double { x + width }
        var maxY: Double { y + height }
        var midY: Double { y + height / 2 }
    }

    /// A photo's lines as one text, in the order the reader gave them (Vision and ML Kit read a
    /// column at a time), put back together where the reader split them:
    /// 1. a price read on its own (a reader may read a column of prices after their names) goes on
    ///    the most level line to its left in the nearest column that has no price yet, across dot
    ///    leaders, level along the photo's tilt;
    /// 2. the pieces of one row read one after the other go on one line (a name and the rest of it,
    ///    words cut by a price's column);
    /// 3. an item's name over two lines ("Jumbo Chocolate", "Chip Cookie $2.25") is one line: the
    ///    first has no price and the second does, same left edge, same size, closer under it than the
    ///    next item would be (a third of a line; items are half a line or more apart).
    /// ShareReader.kt's readingOrder is the same.
    public static func readingOrder(_ input: [TextLine]) -> String {
        let lines = input.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.height > 0 }
        let page = lines.map(\.maxX).max() ?? 0
        // Level is along the photo's tilt (the long lines' median slope): on a photo taken at an
        // angle a price at the end of a row sits most of a line lower than its name.
        let slopes = lines.filter { $0.width > $0.height * 4 }.map(\.slope).sorted()
        let tilt = slopes.isEmpty ? 0 : slopes[slopes.count / 2]
        func mid(_ l: TextLine) -> Double { l.midY - tilt * (l.x + l.width / 2) }
        var priced = Set<Int>(), texts = lines.map(\.text)
        // 1. Each price on its own goes to the most level line on its left that has none yet.
        for (j, p) in lines.enumerated() where isPrice(p.text) {
            let level = lines.indices.filter { k in
                let l = lines[k]
                return k != j && !priced.contains(k) && !isPrice(l.text) && !hasPrice(l.text) && abs(mid(l) - mid(p)) < min(l.height, p.height) * 0.6
                    && l.maxX <= p.x + p.height * 0.5 && p.x - l.maxX < page * 0.35 && l.height < p.height * 2 && p.height < l.height * 2 && l.width > l.height
            }
            // The most level of the nearest column's lines, not one across the page.
            guard let near = level.map({ p.x - lines[$0].maxX }).min() else { continue }
            guard let t = level.filter({ p.x - lines[$0].maxX <= near + page * 0.1 }).min(by: { abs(mid(lines[$0]) - mid(p)) < abs(mid(lines[$1]) - mid(p)) }) else { continue }
            texts[t] += " " + p.text
            texts[j] = ""
            priced.insert(t)
        }
        // 2 and 3, comparing each line with the one before it (its own box, not the row's).
        var rows: [(text: String, last: TextLine)] = []
        for (j, l) in lines.enumerated() where !texts[j].isEmpty {
            let text = texts[j]
            if let row = rows.last, abs(mid(l) - mid(row.last)) < min(l.height, row.last.height) * 0.6, l.x >= row.last.maxX - l.height * 0.5,
               isPrice(text) || (l.x - row.last.maxX < l.height * 2 && text.filter(\.isLetter).count >= 3) {
                rows[rows.count - 1] = (row.text + " " + text, l)
            } else if let row = rows.last, !hasPrice(row.text), hasPrice(text), nameLike(row.text), nameLike(text), abs(l.x - row.last.x) < l.height * 0.5,
                      l.y > row.last.midY, l.y - row.last.maxY < l.height * 0.35, l.height < row.last.height * 1.33, row.last.height < l.height * 1.33 {
                rows[rows.count - 1] = (row.text + " " + text, l)
            } else { rows.append((text, l)) }
        }
        return rows.map(\.text).joined(separator: "\n")
    }

    /// Only prices: "$8.30", "(4) $7.25 | (8) $13.50", "$9.35 (Single) | $12.45 (Double)", "+$5.00".
    static func isPrice(_ s: String) -> Bool {
        let letters = s.filter(\.isLetter).count
        return letters <= 14 && letters <= s.filter(\.isNumber).count * 2 && hasPrice(s)
    }
    /// A price somewhere in it ("$12.45", "12.45"), never a number run into letters ("+8t").
    static func hasPrice(_ s: String) -> Bool {
        s.range(of: #"(\$\s?\d{1,4}([.,]\d\d)?|\d[.,]\d\d)(?![\p{L}\d])"#, options: .regularExpression) != nil
    }
    /// The words of a name: capitalized, no comma.
    static func nameLike(_ s: String) -> Bool {
        s.first?.isUppercase == true && !s.contains(where: { ",:|;".contains($0) }) && s.split(separator: " ").count <= 5
    }

    /// A photo's lines with the ones a closer look found (the photo read again in parts: a reader
    /// misses small text on a whole page), each new one after the line closest above it in its
    /// column. A new line that overlaps one already there is that line, left out.
    public static func merged(_ base: [TextLine], _ more: [TextLine]) -> [TextLine] {
        var out = base
        let page = base.map(\.maxX).max() ?? 0
        func overlaps(_ a: TextLine, _ b: TextLine) -> Bool { a.x < b.maxX && b.x < a.maxX && a.y < b.maxY && b.y < a.maxY }
        for n in more where !out.contains(where: { overlaps($0, n) }) {
            let above = out.indices.filter { out[$0].midY <= n.midY + n.height * 0.5 && out[$0].x < n.maxX && n.x - page * 0.25 < out[$0].maxX }
            if let at = above.max(by: { out[$0].midY < out[$1].midY }) { out.insert(n, at: at + 1) } else { out.append(n) }
        }
        return out
    }

    /// A menu's QR codes as the lines Kinwall reads (restaurant-import.ts splitMenuHeader), going by the
    /// words beside each code: "Order online: …" when they say order, "Menu link: …" for a menu,
    /// "Website: …" for a website, "QR code: …" (shown, not saved) when they say nothing clear. Codes
    /// that aren't web links, or go to social media, reviews, payment or Wi-Fi, are left out. One line
    /// of each kind, the first found. `codes` holds each code's payload and box; `words` the photo's lines.
    public static func linkLines(codes: [TextLine], words: [TextLine]) -> [String] {
        var out: [String: String] = [:]
        for code in codes {
            guard let url = URL(string: code.text.trimmingCharacters(in: .whitespacesAndNewlines)), isWeb(url), let host = url.host?.lowercased(),
                  !skippedHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else { continue }
            let reach = max(code.width, code.height)
            let near = words.filter { w in
                max(w.x - code.maxX, code.x - w.maxX, 0) <= reach && max(w.y - code.maxY, code.y - w.maxY, 0) <= reach
            }.map { $0.text.lowercased() }.joined(separator: " ")
            let label: String?
            if near.range(of: #"\border|\bdelivery|\bpick ?up"#, options: .regularExpression) != nil { label = "Order online" }
            else if near.range(of: #"follow|review|\bpay|wi-?fi|survey|feedback|\blike us|\brate us|app store|download"#, options: .regularExpression) != nil { label = nil }
            else if near.range(of: #"\bmenu"#, options: .regularExpression) != nil { label = "Menu link" }
            else if near.range(of: #"website|\bvisit\b"#, options: .regularExpression) != nil { label = "Website" }
            else { label = "QR code" }
            guard let label, out[label] == nil else { continue }
            out[label] = "\(label): \(url.absoluteString)"
        }
        return ["Order online", "Menu link", "Website", "QR code"].compactMap { out[$0] }
    }
    static let skippedHosts = ["facebook.com", "fb.com", "instagram.com", "tiktok.com", "twitter.com", "x.com", "youtube.com", "youtu.be", "yelp.com",
                               "tripadvisor.com", "linkedin.com", "pinterest.com", "g.page", "wa.me", "venmo.com", "paypal.com", "paypal.me", "cash.app",
                               "apps.apple.com", "play.google.com"]

    /// A menu's text with its QR code lines first, where Kinwall reads its header lines.
    public static func withLinks(_ links: [String], _ text: String) -> String {
        links.isEmpty ? text : (links + [text]).joined(separator: "\n")
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

#if canImport(Security)
/// The app's own sign-in, which the share sheet and Add to Kinwall use (POST /api/share is for
/// parents' devices): the OAuth tokens the app keeps in the shared Keychain group (src/oauth.ts,
/// refreshed and saved back here when they're about to lapse) or a paired device's key
/// (src/sharedKey.ts shareKey). Never the widgets' everyday key.
public enum AppSignIn {
    public struct SignInNeeded: Error {}

    /// src/oauth.ts's Tokens as the app saves them (expiresAt in ms).
    struct Tokens: Codable {
        var baseURL: URL; var clientId: String; var accessToken: String; var refreshToken: String; var expiresAt: Double; var scope: String
        var oauth: OAuth.Tokens {
            OAuth.Tokens(baseURL: baseURL, clientId: clientId, accessToken: accessToken, refreshToken: refreshToken,
                         expiresAt: Date(timeIntervalSince1970: expiresAt / 1000), scope: scope)
        }
        init(_ t: OAuth.Tokens) {
            baseURL = t.baseURL; clientId = t.clientId; accessToken = t.accessToken; refreshToken = t.refreshToken
            expiresAt = t.expiresAt.timeIntervalSince1970 * 1000; scope = t.scope
        }
    }

    private static func query(_ service: String) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "household"]
        if let group = SharedKeychain.group { q[kSecAttrAccessGroup as String] = group }
        return q
    }
    private static func get(_ service: String) -> Data? {
        var q = query(service)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    /// Saves it, adding the item when there's none: false when the Keychain turned it down.
    private static func write(_ service: String, _ data: Data) -> Bool {
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(service) as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(service).merging(attrs) { $1 } as CFDictionary, nil) }
        return status == errSecSuccess
    }
    private static func savedTokens() -> Tokens? { get("family.kinwall.oauth").flatMap { try? JSONDecoder().decode(Tokens.self, from: $0) } }

    /// The server and a key: the access token (refreshed first if it's about to lapse; refresh tokens
    /// rotate, so the new ones are saved before use), else the paired key. Nil when signed out.
    /// Callers at the same moment (an event's calendars and the event) share one read: two refreshes
    /// would race, and the loser's refresh token is already used, which signs the phone out. The app's
    /// own refresh (src/session.ts) runs apart from this one: see TokenRefresh for how they get along.
    public static func credential() async throws -> Connection? { try await OneAtATime.shared.credential() }

    private actor OneAtATime {
        static let shared = OneAtATime()
        private var running: Task<Connection?, Error>?
        func credential() async throws -> Connection? {
            if let running { return try await running.value }
            let task = Task { try await AppSignIn.readCredential() }
            running = task
            defer { running = nil }
            return try await task.value
        }
    }

    private static func readCredential() async throws -> Connection? {
        if let saved = savedTokens() {
            let t: OAuth.Tokens
            do {
                t = try await TokenRefresh.fresh(saved.oauth, reread: { savedTokens()?.oauth },
                                                 refresh: { try await OAuthClient(baseURL: $0.baseURL).refresh($0) },
                                                 save: { (try? JSONEncoder().encode(Tokens($0))).map { write("family.kinwall.oauth", $0) } ?? false })
            } catch let e as OAuthError where !e.code.hasPrefix("http_5") { throw SignInNeeded() } // the grant is gone
            return Connection(baseURL: t.baseURL, key: t.accessToken)
        }
        if let data = get("family.kinwall.share"), let c = try? JSONDecoder().decode(Connection.self, from: data) { return c }
        return nil
    }

    /// What to check, for the app to open when it next comes to the front (modules/kinwall-native
    /// PendingLink takes it): the share sheet can't open the app itself.
    public static func leaveForApp(_ link: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["link": link.absoluteString, "at": Date.now.timeIntervalSince1970]) else { return }
        _ = write("family.kinwall.link", data)
    }

    /// POSTs JSON to the family's server, signed in: the reply and its status, or nil when signed out.
    public static func post(_ path: String, json body: Data, timeout: TimeInterval) async throws -> (Data, Int)? {
        try await request(path, json: body, timeout: timeout)
    }

    /// GETs (no body) or POSTs JSON to the family's server, signed in: the reply and its status, or nil when signed out.
    public static func request(_ path: String, query: [URLQueryItem] = [], json body: Data? = nil, timeout: TimeInterval) async throws -> (Data, Int)? {
        guard let c = try await credential() else { return nil }
        let url = c.baseURL.appending(path: path)
        var req = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query), timeoutInterval: timeout)
        req.httpMethod = body == nil ? "GET" : "POST"
        if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        req.setValue("Bearer \(c.key)", forHTTPHeaderField: "Authorization")
        req.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: req)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

extension Share {
    /// Sends it to the family's Kinwall: the answer, or one line saying what went wrong.
    public static func send(_ request: Request) async -> Outcome {
        await exchange(request, reply: outcome, failed: { .failed($0) })
    }

    static func exchange<T>(_ request: Request, reply: (Int, Data) -> T, failed: (String) -> T) async -> T {
        do {
            guard let (data, status) = try await AppSignIn.post("api/share", json: try JSONEncoder().encode(request), timeout: 60) else { return failed(signInMessage) }
            return reply(status, data)
        } catch is AppSignIn.SignInNeeded {
            return failed(signInMessage)
        } catch {
            return failed("Can't reach Kinwall. Check your connection and try again.")
        }
    }

    /// The calendars this phone can add an event to (`addable`), or nil when they can't be read.
    public static func calendars() async -> [FamilyCalendar]? {
        guard let (data, status) = try? await AppSignIn.request("api/calendars", timeout: 20), status == 200,
              let all = try? JSONDecoder().decode([FamilyCalendar].self, from: data) else { return nil }
        return addable(all)
    }

    /// The family's own recipe types, for the recipe card's Type; none when they can't be read (offline,
    /// an older Kinwall), so the card offers the built-in ones.
    public static func recipeTypes() async -> [RecipeType] {
        guard let (data, status) = try? await AppSignIn.request("api/recipe-types", timeout: 20), status == 200 else { return [] }
        return (try? JSONDecoder().decode([RecipeType].self, from: data)) ?? []
    }

    /// How long a new event lasts (GET api/settings defaultEventMinutes): an hour when it can't be read.
    public static func eventMinutes() async -> Int {
        guard let (data, status) = try? await AppSignIn.request("api/settings", timeout: 20), status == 200,
              let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return 60 }
        return settings.eventMinutes
    }
}
#endif
