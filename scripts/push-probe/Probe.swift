#if PUSH_PROBE && DEBUG
import ActivityKit
import CryptoKit
import Foundation
import Security
#if PROBE_HOST
internal import KinwallNative
import UIKit
#endif

enum PushProbe {
    static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.family.kinwall.push")?.appendingPathComponent("challenge")
    }
    static var query: [String: Any] {
        let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String ?? ""
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "family.kinwall.probe",
                kSecAttrAccount as String: "probe", kSecAttrAccessGroup as String: prefix + "family.kinwall.shared"]
    }
    static func result(_ value: String) -> String {
        guard let data = Data(base64Encoded: value), let box = try? AES.GCM.SealedBox(combined: data) else { return value }
        func check(_ bytes: Data?) -> String {
            guard let bytes, bytes.count == 32, let clear = try? AES.GCM.open(box, using: SymmetricKey(data: bytes)) else { return "failed" }
            return String(decoding: clear, as: UTF8.self)
        }
        var item: CFTypeRef?
        var q = query
        q[kSecReturnData as String] = true
        SecItemCopyMatching(q as CFDictionary, &item)
        return "Keychain: \(check(item as? Data)) · File: \(check(file.flatMap { try? Data(contentsOf: $0) }))"
    }

    #if PROBE_HOST
    @MainActor static func start() {
        guard UIApplication.shared.applicationState == .active else { return }
        typealias A = KinwallActivityAttributes
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecValueData as String] = bytes
        let keychainReady = SecItemAdd(q as CFDictionary, nil) == errSecSuccess
        if var url = file {
            try? bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try? url.setResourceValues(flags)
        }
        func content(_ text: String) -> ActivityContent<A.ContentState> {
            ActivityContent(state: A.ContentState(title: text), staleDate: nil)
        }
        let fileReady = file.flatMap { try? Data(contentsOf: $0) } == bytes
        let status = keychainReady && fileReady ? "Lock now" : "Check provisioning: Keychain \(keychainReady), file \(fileReady)"
        guard let activity = try? Activity<A>.request(attributes: A(kind: "probe", name: "Probe"), content: content(status), pushType: nil) else { return }
        guard keychainReady && fileReady else { return }
        let task = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
        Task {
            defer { UIApplication.shared.endBackgroundTask(task) }
            try? await Task.sleep(nanoseconds: 18_000_000_000)
            let message = UIApplication.shared.isProtectedDataAvailable ? "unlocked" : "locked"
            if let data = try? AES.GCM.seal(Data(message.utf8), using: key).combined {
                await activity.update(content(data.base64EncodedString()))
            }
        }
    }
    #endif
}
#endif
