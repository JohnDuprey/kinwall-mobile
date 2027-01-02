import Foundation

extension Share {
    public struct StayPrice: Codable, Equatable, Sendable {
        public enum Basis: String, Codable, Sendable { case night, stay, week, person }

        public let amountMinor: Int
        public let currency: String
        public let basis: Basis?
        public let fees: String
        public let observedOn: String
        public let context: String?

        public func formattedAmount(locale: Locale = .current) -> String? {
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .currency
            formatter.currencyCode = currency
            return formatter.string(from: NSDecimalNumber(mantissa: UInt64(clamping: amountMinor),
                                                            exponent: Int16(-formatter.maximumFractionDigits),
                                                            isNegative: false))
        }
    }

    public struct StayListing: Codable, Equatable, Sendable {
        public var name: String?
        public let kind: String
        public let town: String?
        public let siteName: String?
        public let imageUrl: String?
        public let sourceUrl: String
        public let resolvedUrl: String
        public let fetchedAt: String?
        public let price: StayPrice?
        public let sleeps: Int?
    }

    public struct StayTrip: Decodable, Equatable, Identifiable, Sendable {
        public struct Group: Decodable, Equatable, Sendable {
            public let id: String
            public let label: String
        }
        public struct Duplicate: Decodable, Equatable, Sendable {
            public let id: String
            public let groupId: String
        }
        public let id: String
        public let title: String
        public let revision: Int
        public let startDate: String?
        public let endDate: String?
        public let group: Group?
        public let already: Duplicate?

        public func dateLabel(locale: Locale = .current) -> String? {
            let start = Share.stayDateLabel(startDate, locale: locale)
            let end = Share.stayDateLabel(endDate, locale: locale)
            if let start, let end, start != end { return "\(start) – \(end)" }
            return start ?? end
        }
    }

    public static func stayDateLabel(_ day: String?, locale: Locale = .current) -> String? {
        guard let date = pickerDate(day) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeZone = utc
        return formatter.string(from: date)
    }

    public struct StayPreview: Decodable, Equatable, Sendable {
        public let listing: StayListing
        public let read: Bool
        public let checkIn: String?
        public let checkOut: String?
        public let suggestedTripId: String?
        public let trips: [StayTrip]
    }

    public struct StaySave: Encodable, Equatable, Sendable {
        public let tripId: String
        public let revision: Int
        public let groupId: String?
        public let listing: StayListing

        private enum CodingKeys: String, CodingKey { case tripId, revision, groupId, listing }

        public func encode(to encoder: Encoder) throws {
            var body = encoder.container(keyedBy: CodingKeys.self)
            try body.encode(tripId, forKey: .tripId)
            try body.encode(revision, forKey: .revision)
            try body.encode(groupId, forKey: .groupId)
            try body.encode(listing, forKey: .listing)
        }
    }

    public struct StaySaved: Decodable, Equatable, Sendable {
        public let tripId: String
        public let groupId: String
        public let stayId: String
        public let already: Bool
    }

    /// A review is local to the extension until the person picks Add.
    public struct StayReview: Equatable, Sendable {
        public private(set) var preview: StayPreview
        public var tripId: String?
        public var name: String

        public init(_ preview: StayPreview) {
            self.preview = preview
            tripId = Self.pick(in: preview, keeping: nil)
            name = preview.listing.name ?? ""
        }

        public var trip: StayTrip? { preview.trips.first { $0.id == tripId } }
        public var hasEditedName: Bool { name != (preview.listing.name ?? "") }

        public mutating func refresh(_ updated: StayPreview) {
            if !hasEditedName { name = updated.listing.name ?? "" }
            tripId = Self.pick(in: updated, keeping: tripId)
            preview = updated
        }

        public var saveRequest: Request? {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let trip, trip.already == nil, !name.isEmpty, name.utf16.count <= 200 else { return nil }
            var listing = preview.listing
            listing.name = name
            return Request(save: true, shareStay: true,
                           stay: StaySave(tripId: trip.id, revision: trip.revision, groupId: trip.group?.id, listing: listing))
        }

        private static func pick(in preview: StayPreview, keeping id: String?) -> String? {
            let trips = preview.trips
            if let id, trips.contains(where: { $0.id == id }) { return id }
            return trips.first { $0.id == preview.suggestedTripId }?.id ?? trips.first?.id
        }
    }

    public enum StayTripChange: Equatable, Sendable {
        case changed, deleted

        /// What to say once the trips are read again; nothing when none are left (the no-trips state says it).
        public func notice(hasTrip: Bool) -> String? {
            guard hasTrip else { return nil }
            switch self {
            case .changed: return "The trip changed. Check the trip and stay group before adding."
            case .deleted: return "That trip was deleted. Check the trip below before adding."
            }
        }
    }

    public enum StayOutcome: Equatable, Sendable {
        case preview(StayPreview, link: String)
        case saved(StaySaved, summary: String)
        case tripChanged(StayTripChange)
        case regular(Outcome)
    }

    /// Places-to-stay sites, as in the server's share-stay.ts `providers` (their sites and app share links).
    private static let listingHosts: [String] = [
        "abnb.me", "t.vrbo.io", "vrbo.app.link", "vrbo.onelink.me",
        "hotels.app.link", "hotelscom.app.link", "hotels.onelink.me", "hcom.onelink.me", "expe.app.link", "expe.onelink.me",
        "airbnb.com", "airbnb.ca", "airbnb.co.uk", "airbnb.com.au", "airbnb.co.nz", "airbnb.co.in", "airbnb.co.kr", "airbnb.com.br",
        "airbnb.com.mx", "airbnb.com.ar", "airbnb.cl", "airbnb.com.co", "airbnb.de", "airbnb.fr", "airbnb.es", "airbnb.it", "airbnb.nl",
        "airbnb.pt", "airbnb.ie", "airbnb.at", "airbnb.ch", "airbnb.be", "airbnb.dk", "airbnb.fi", "airbnb.no", "airbnb.se",
        "airbnb.pl", "airbnb.cz", "airbnb.hu", "airbnb.gr", "airbnb.jp", "airbnb.cn", "airbnb.com.tw", "airbnb.com.hk",
        "airbnb.com.sg", "airbnb.com.my", "airbnb.co.id", "airbnb.co.th", "airbnb.ae", "airbnb.co.za", "airbnb.com.tr",
        "vrbo.com", "vrbo.ca", "vrbo.co.uk", "vrbo.com.au", "vrbo.de", "vrbo.fr", "vrbo.es", "vrbo.it", "vrbo.nl", "vrbo.jp",
        "stayz.com.au", "abritel.fr", "fewo-direkt.de", "booking.com", "hotels.com",
        "expedia.com", "expedia.ca", "expedia.co.uk", "expedia.com.au", "expedia.co.nz", "expedia.co.in", "expedia.com.br",
        "expedia.mx", "expedia.de", "expedia.fr", "expedia.es", "expedia.it", "expedia.nl", "expedia.ie", "expedia.at", "expedia.ch",
        "expedia.be", "expedia.dk", "expedia.fi", "expedia.no", "expedia.se", "expedia.co.jp", "expedia.co.kr", "expedia.com.tw",
        "expedia.com.hk", "expedia.com.sg", "expedia.com.my", "expedia.co.th", "expedia.ae",
        "marriott.com", "marriott.co.uk", "marriott.de", "marriott.fr", "marriott.co.jp", "marriott.com.cn", "ritzcarlton.com",
        "hilton.com", "hilton.co.uk", "hilton.com.cn", "hiltonhotels.jp", "hyatt.com", "ihg.com", "ihg.com.cn", "accor.com",
        "accorhotels.com", "wyndhamhotels.com", "choicehotels.com", "choicehotels.com.au", "choicehotels.ca", "bestwestern.com",
        "bestwestern.co.uk", "bestwestern.de", "bestwestern.fr", "radissonhotels.com", "premierinn.com",
    ]

    /// A place to stay's link inside a message ("Check out this place… https://vrbo.onelink.me/… ."),
    /// which apps share as text. Other text with a link stays text.
    public static func listingLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let links = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        return links.first { url in
            guard isWeb(url), url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return false }
            return listingHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    public static func stayOutcome(status: Int, data: Data, saving: Bool = false, refreshing: Bool = false) -> StayOutcome {
        if saving, status == 409 { return .tripChanged(.changed) }
        if saving, status == 404,
           let failure = try? JSONDecoder().decode(Failure.self, from: data),
           failure.error == "Trip not found." {
            return .tripChanged(.deleted)
        }

        struct Reply: Decodable {
            let kind: String
            let review: Bool
            let summary: String
            let link: String
            let stay: StayPreview?
            let staySaved: StaySaved?
        }

        guard status == 200, let response = try? JSONDecoder().decode(Reply.self, from: data), response.kind == "stay" else {
            return .regular(outcome(status: status, data: data, failureAction: refreshing ? "Couldn't refresh the trips" : nil))
        }
        if response.review, let preview = response.stay { return .preview(preview, link: response.link) }
        if !response.review, let saved = response.staySaved { return .saved(saved, summary: response.summary) }
        return .regular(.failed(refreshing ? "Couldn't refresh the trips. Try again." : "Couldn't read the stay from Kinwall. Try again."))
    }

    #if canImport(Security)
    public static func sendStay(_ request: Request, refreshing: Bool = false) async -> StayOutcome {
        await exchange(request, reply: { stayOutcome(status: $0, data: $1, saving: request.stay != nil, refreshing: refreshing) },
                       failed: { .regular(.failed(refreshing ? "Couldn't refresh the trips. \($0)" : $0)) })
    }
    #endif
}
