import Foundation

/// Never send a paired key across a redirect or to a different origin.
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct KinwallAPI {
    let server: String
    var key: String?
    static func origin(_ text: String) throws -> String {
        guard let url = URL(string: text), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { throw HelperError.message("Enter your Kinwall server's HTTPS address, without a path.") }
        return url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    func request(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Data {
        let origin = try Self.origin(server)
        guard let url = URL(string: origin + "/api/" + path) else { throw HelperError.message("Invalid Kinwall address.") }
        var request = URLRequest(url: url); request.httpMethod = method; request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode), data.count < 1_000_000 else {
            throw HelperError.message("Kinwall could not complete the request. Check the server and pairing, then try again.")
        }
        return data
    }
    func object(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: await request(method, path, body: body)) as? [String: Any] else { throw HelperError.message("Could not read the Kinwall response.") }
        return object
    }
}
