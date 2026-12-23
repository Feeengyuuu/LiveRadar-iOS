import Foundation
import Observation
import RadarKit
import Security
import WebKit

/// Sign-ins, kept in this device's Keychain and nowhere else.
@Observable final class AccountStore {
    static let shared = AccountStore()
    private(set) var accounts: [Platform: Account] = [:]
    private(set) var expired: Set<Platform> = []

    init() {
        for platform in Platform.allCases {
            guard let data = Vault.read(platform.rawValue), let account = try? JSONDecoder().decode(Account.self, from: data) else { continue }
            accounts[platform] = account
            Accounts.use(account, for: platform)
        }
    }

    /// Returns whether the platform accepted it.
    func add(_ account: Account) async throws {
        try keep(try await AccountService.identify(account))
    }

    private func keep(_ known: Account) throws {
        accounts[known.platform] = known
        expired.remove(known.platform)
        Accounts.use(known, for: known.platform)
        guard Vault.write(try JSONEncoder().encode(known), known.platform.rawValue) else { throw LiveError.refused("钥匙串没有保存成功，重启 App 后需要重新登录") }
    }

    func signOut(_ platform: Platform) async {
        accounts[platform] = nil
        expired.remove(platform)
        Accounts.use(nil, for: platform)
        Vault.delete(platform.rawValue)
        let store = Self.webData(platform)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// Finds sign-ins that have run out. A failed request proves nothing, so it changes nothing.
    func check() async {
        for account in accounts.values {
            // The person may sign out, or in again, while an answer is on its way. That always wins.
            func same() -> Bool { accounts[account.platform]?.cookies == account.cookies }
            guard same() else { continue }
            do {
                let known = try await AccountService.identify(account)
                if same() { try keep(known) }
            } catch LiveError.refused(let why) where why.contains("失效") {
                guard same() else { continue }
                expired.insert(account.platform)
                // From here on this platform is used as a visitor.
                Accounts.use(nil, for: account.platform)
            } catch {}
        }
    }

    /// The cookies of a platform's own sites.
    static func cookies(_ platform: Platform, in store: WKWebsiteDataStore) async -> [String: String] {
        let mine = await store.httpCookieStore.allCookies().filter { cookie in
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return platform.signIn.sites.contains { domain == $0 || domain.hasSuffix("." + $0) } && !cookie.value.isEmpty
        }
        return Dictionary(mine.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    /// Takes over a sign-in that was finished on YouTube's page without the app noticing. Signing out empties that storage.
    func adopt() async {
        guard accounts[.youtube] == nil else { return }
        let store = Self.webData(.youtube)
        #if DEBUG
        // `-seed YES` puts a made-up sign-in there first.
        if UserDefaults.standard.bool(forKey: "seed") {
            for name in ["SAPISID", "LOGIN_INFO"] { if let cookie = HTTPCookie(properties: [.name: name, .value: "made-up", .domain: ".youtube.com", .path: "/", .secure: true]) { await store.httpCookieStore.setCookie(cookie) } }
        }
        #endif
        let found = await Self.cookies(.youtube, in: store)
        if Platform.youtube.signIn.proof.allSatisfy({ found[$0] != nil }) { try? await add(Account(.youtube, cookies: found)) }
    }

    /// Each platform has its own web storage, apart from the others.
    static func webData(_ platform: Platform) -> WKWebsiteDataStore {
        let number = (Platform.allCases.firstIndex(of: platform) ?? 0) + 1
        return WKWebsiteDataStore(forIdentifier: UUID(uuidString: String(format: "4C525244-0000-4000-8000-%012d", number))!)
    }
}

enum Vault {
    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "LiveRadar.accounts", kSecAttrAccount: name]
    }
    static func read(_ name: String) -> Data? {
        var found: CFTypeRef?
        let ask = query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { a, _ in a }
        return SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }
    @discardableResult static func write(_ data: Data, _ name: String) -> Bool {
        delete(name)
        // Never leaves this device, not even in a backup.
        let item = query(name).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { a, _ in a }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    static func delete(_ name: String) { SecItemDelete(query(name) as CFDictionary) }
}
