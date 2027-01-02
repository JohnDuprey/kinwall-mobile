import CryptoKit
import Foundation

enum PushError: Error { case invalid, storage }

private extension Data {
    var encoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

func binary(_ value: String) throws -> Data {
    let text = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    guard let result = Data(base64Encoded: text + String(repeating: "=", count: (4 - text.count % 4) % 4)),
          result.encoded == value else { throw PushError.invalid }
    return result
}

struct PushBox: Codable, Hashable {
    let v: Int
    let k, c: String
}

struct PushMessage: Decodable {
    let v, at, exp: Int
    let id, type, server: String
    let title, body, url, tag: String?
    struct APS: Decodable {
        struct State: Decodable {
            let title: String
            let count: Int
            let done: Bool
        }
        let state: State
        enum CodingKeys: String, CodingKey { case state = "content-state" }
    }
    let aps: APS?
    var urgent: Bool { tag?.hasPrefix("med:") == true }
}

struct PushKey: Codable {
    let k: String
    let secret, auth: Data
    let created: Int
    private var receiver: P256.KeyAgreement.PrivateKey { get throws { try .init(rawRepresentation: secret) } }

    static func make() -> Self {
        func random(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }
        return Self(k: random(8).encoded, secret: P256.KeyAgreement.PrivateKey().rawRepresentation,
                    auth: random(16), created: Int(Date().timeIntervalSince1970))
    }

    func registration() throws -> [String: Any] {
        ["v": 1, "k": k, "auth": auth.encoded, "p256dh": try receiver.publicKey.x963Representation.encoded]
    }

    // RFC 8291 §3.4. The receiver point always comes first, including in the local sender.
    private func material(_ peer: P256.KeyAgreement.PublicKey, salt: Data, sender: P256.KeyAgreement.PrivateKey? = nil) throws -> (SymmetricKey, AES.GCM.Nonce) {
        let local = try receiver
        let shared = try (sender ?? local).sharedSecretFromKeyAgreement(with: sender == nil ? peer : local.publicKey)
        let info = Data("WebPush: info\0".utf8) + local.publicKey.x963Representation + peer.x963Representation
        let ikm = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: auth, sharedInfo: info, outputByteCount: 32)
        func derive(_ label: String, _ n: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data("Content-Encoding: \(label)\0".utf8), outputByteCount: n)
        }
        return (derive("aes128gcm", 16), try AES.GCM.Nonce(data: derive("nonce", 12).withUnsafeBytes { Data($0) }))
    }

    func open(_ record: String) throws -> Data {
        guard record.utf8.count <= 4096 else { throw PushError.invalid }
        let bytes = try binary(record)
        guard bytes.count >= 103, bytes[20] == 65, bytes[21] == 4,
              bytes[16..<20].reduce(UInt64(0), { ($0 << 8) | UInt64($1) }) >= UInt64(bytes.count - 86) else { throw PushError.invalid }
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: bytes[21..<86])
        let (key, nonce) = try material(peer, salt: bytes.prefix(16))
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: bytes.dropFirst(86).dropLast(16), tag: bytes.suffix(16))
        var plain = try AES.GCM.open(box, using: key)
        while plain.last == 0 { plain.removeLast() }
        guard plain.popLast() == 2 else { throw PushError.invalid }
        return plain
    }

    /// `redraw`: a Live Activity draws its stored card again for hours, long past `exp`. That limits
    /// delivery, not display; alerts and delivery checks leave it false.
    func message(_ box: PushBox, now: Int = Int(Date().timeIntervalSince1970), redraw: Bool = false) throws -> PushMessage {
        guard box.v == 1, box.k == k else { throw PushError.invalid }
        let data = try open(box.c)
        let m = try JSONDecoder().decode(PushMessage.self, from: data)
        guard [512,1024,2048,2688].contains(data.count), m.v == 1, !m.id.isEmpty, (redraw || m.exp > now), m.exp > m.at,
              m.type == "routine-sync" || (m.type == "liveactivity" && m.aps != nil && data.count <= 2048) ||
              (m.type == "alert" && m.title != nil && m.body != nil && m.url != nil) else { throw PushError.invalid }
        return m
    }

    func challenge(live: Bool = false) throws -> PushBox {
        let now = Int(Date().timeIntervalSince1970)
        var sample: [String: Any] = ["v": 1, "id": UUID().uuidString, "at": now, "exp": now + 3600,
                                     "type": "alert", "server": "", "title": "Test", "body": "Test", "url": "/", "tag": "med:test"]
        if live {
            for field in ["title", "body", "url", "tag"] { sample.removeValue(forKey: field) }
            sample["type"] = "liveactivity"
            sample["aps"] = ["event": "update", "content-state": ["title": "Test", "count": 0, "done": false]] as [String: Any]
        }
        return try seal(JSONSerialization.data(withJSONObject: sample))
    }

    func seal(_ payload: Data) throws -> PushBox {
        guard let padded = [512, 1024, 2048].first(where: { $0 >= payload.count }) else { throw PushError.invalid }
        var data = payload
        data.append(Data(repeating: 32, count: padded - data.count))
        data.append(2)
        let sender = P256.KeyAgreement.PrivateKey()
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let (key, nonce) = try material(sender.publicKey, salt: salt, sender: sender)
        let sealed = try AES.GCM.seal(data, using: key, nonce: nonce)
        var record = salt + Data([0,0,16,0,65])
        record.append(sender.publicKey.x963Representation)
        record.append(sealed.ciphertext)
        record.append(sealed.tag)
        return PushBox(v: 1, k: k, c: record.encoded)
    }
}


struct PushRing: Codable {
    var current: PushKey
    var previous: PushKey?
    private static let day = 86400

    mutating func rotate(now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        let age = now - current.created
        if age >= 90 * Self.day {
            previous = current
            current = .make()
            return true
        }
        if age >= 7 * Self.day && previous != nil {
            previous = nil
            return true
        }
        return false
    }

    func key(_ id: String, now: Int = Int(Date().timeIntervalSince1970)) throws -> PushKey {
        if id == current.k { return current }
        if let old = previous, old.k == id, now < current.created + 7 * Self.day { return old }
        throw PushError.invalid
    }
}
