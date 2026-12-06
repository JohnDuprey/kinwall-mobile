import Foundation

/// What someone types for their server, as a URL (the same rules as the app's normalizeServer in
/// src/server.ts): "ourfamily" → https://ourfamily.kinwall.family/, "kinwall.local:8080" →
/// http://kinwall.local:8080/, a typed scheme stays. Nil for anything that isn't a web address.
public enum ServerAddress {
    public static func normalize(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains(".") && !s.contains(":") && !s.contains("/") && s != "localhost" { s += ".kinwall.family" }
        if s.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) == nil {
            // A home server by IP, localhost or a .local name rarely has https; everything else does.
            let host = String(s.split(separator: "/", omittingEmptySubsequences: false)[0].split(separator: ":", omittingEmptySubsequences: false)[0])
            let local = host == "localhost" || host.hasSuffix(".local") || (!host.isEmpty && host.allSatisfy { $0.isNumber || $0 == "." })
            s = (local ? "http://" : "https://") + s
        }
        guard var parts = URLComponents(string: s), let host = parts.host, !host.isEmpty else { return nil }
        parts.query = nil; parts.fragment = nil
        if !parts.path.hasSuffix("/") { parts.path += "/" }
        return parts.url
    }
}
