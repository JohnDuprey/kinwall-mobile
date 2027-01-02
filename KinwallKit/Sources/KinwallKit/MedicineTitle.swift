/// A medicine card's title from the server or the web app, split so its "+1 more" (that person's
/// other due doses) can be shown apart from a headline that truncates: "Time for Maya's medicine · +1 more".
/// The words after the number are translated, so only " · +<number>" is matched.
public struct MedicineTitle: Equatable, Sendable {
    public let headline: String
    public let more: String?

    public init(_ title: String) {
        if let cut = title.range(of: " · +", options: .backwards), title[cut.upperBound...].first?.isNumber == true {
            headline = String(title[..<cut.lowerBound])
            more = "+" + String(title[cut.upperBound...])
        } else {
            headline = title
            more = nil
        }
    }
}
