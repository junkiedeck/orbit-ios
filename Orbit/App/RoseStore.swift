import Foundation
import Security

/// Where Rose lives (the PC portal's permanent address) and this phone's device key (Keychain).
enum RoseStore {
    private static let service = "com.umpquawebworks.orbit"

    static var baseURL: String? {
        get { UserDefaults.standard.string(forKey: "baseURL") }
        set { UserDefaults.standard.set(newValue, forKey: "baseURL") }
    }

    static var key: String? {
        get { read("deviceKey") }
        set { if let v = newValue { write("deviceKey", v) } else { delete("deviceKey") } }
    }

    static var isPaired: Bool { baseURL != nil && (key?.count ?? 0) >= 32 }

    static var host: String? { baseURL.flatMap { URL(string: $0)?.host } }

    /// orbit://pair?u=<https portal url>&k=<device key> (rose:// links work too)
    @discardableResult
    static func pair(from url: URL) -> Bool {
        guard url.scheme == "rose" || url.scheme == "orbit", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        var q: [String: String] = [:]
        for i in items { if let v = i.value { q[i.name] = v } }
        guard let u = q["u"], u.hasPrefix("https://"), URL(string: u)?.host != nil,
              let k = q["k"], k.count >= 32, k.count <= 200 else { return false }
        baseURL = u.hasSuffix("/") ? String(u.dropLast()) : u
        key = k
        return true
    }

    static func reset() {
        key = nil
        baseURL = nil
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private static func write(_ account: String, _ value: String) {
        delete(account)
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock   // Siri can use it while locked-after-unlock
        SecItemAdd(q as CFDictionary, nil)
    }

    private static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
