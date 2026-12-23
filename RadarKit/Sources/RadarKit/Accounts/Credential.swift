import Foundation

public extension Platform {
    /// The fewest cookies that still make a working sign-in when pasted. Nil where only the official page works.
    var pasteNeeds: [String]? {
        switch self {
        case .bilibili: ["SESSDATA"]
        case .twitch: ["auth-token"]
        case .douyu: ["acf_uid", "acf_auth"]
        case .huya: ["yyuid", "udb_biztoken"]
        case .douyin: ["sessionid"]
        case .kick: ["session_token"]
        case .acfun: ["acPasstoken", "auth_key"]
        default: nil // Their pages read the web page's own storage.
        }
    }
}

/// Finds sign-ins in text or a file that the person copied from another app of theirs.
public enum Credential {
    /// `hint` is the platform the person chose; it lets a bare token be understood.
    public static func read(_ text: String, hint: Platform? = nil) -> [Account] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count < 4 << 20 else { return [] }
        var groups = [[String: String]]()
        if let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) { walk(json, &groups, depth: 0) } else { groups.append(contentsOf: plain(text)) }
        var found = [Platform: [String: String]]()
        for platform in Platform.allCases where hint == nil || hint == platform {
            guard let needs = platform.pasteNeeds else { continue }
            // The fullest group wins, so a copy that also holds the optional cookies is preferred.
            found[platform] = groups.filter { group in needs.allSatisfy { group[$0] != nil } }.max { $0.count < $1.count }
        }
        if found.isEmpty, let hint, let needs = hint.pasteNeeds, needs.count == 1, let token = bare(text, hint) { found[hint] = [needs[0]: token] }
        return Platform.allCases.compactMap { platform in
            found[platform].map { cookies in
                var cookies = cookies
                // A raw comma would end the cookie, so a decoded value is encoded again.
                if let value = cookies["SESSDATA"], value.contains(",") { cookies["SESSDATA"] = value.replacingOccurrences(of: ",", with: "%2C").replacingOccurrences(of: "*", with: "%2A") }
                return Account(platform, cookies: cookies)
            }
        }
    }

    private static func walk(_ value: Any, _ groups: inout [[String: String]], depth: Int) {
        guard depth < 12 else { return }
        if let text = value as? String {
            // Exports often keep a whole cookie line, or another JSON document, inside a string.
            if let first = text.first, first == "{" || first == "[", let data = text.data(using: .utf8), let inner = try? JSONSerialization.jsonObject(with: data) { return walk(inner, &groups, depth: depth + 1) }
            if text.contains("=") { groups.append(contentsOf: plain(text)) }
        } else if let list = value as? [Any] {
            var jar = [String: String]()
            for case let item as [String: Any] in list {
                guard let name = (item["name"] ?? item["Name"] ?? item["key"]) as? String, let value = (item["value"] ?? item["Value"]) as? String else { continue }
                if safe(name, value) { jar[name] = value }
            }
            if !jar.isEmpty { groups.append(jar) }
            for item in list { walk(item, &groups, depth: depth + 1) }
        } else if let object = value as? [String: Any] {
            var jar = [String: String]()
            for (name, value) in object {
                if let value = value as? String { if safe(name, value) { jar[name] = value } } else if let value = value as? NSNumber { jar[name] = value.stringValue }
            }
            if !jar.isEmpty { groups.append(jar) }
            for item in object.values { walk(item, &groups, depth: depth + 1) }
        }
    }

    private static func plain(_ text: String) -> [[String: String]] {
        var table = [String: String](), all = [String: String](), groups = [[String: String]]()
        for line in text.split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            if columns.count == 7 { // cookies.txt
                let name = String(columns[5]), value = String(columns[6])
                if safe(name, value) { table[name] = value }
                continue
            }
            var line = line.trimmingCharacters(in: .whitespaces)
            if let range = line.range(of: "cookie:", options: .caseInsensitive) { line = String(line[range.upperBound...]) }
            var jar = [String: String]()
            for part in line.split(separator: ";") {
                guard let equals = part.firstIndex(of: "=") else { continue }
                let name = part[..<equals].trimmingCharacters(in: .whitespaces), value = part[part.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                if safe(name, value) { jar[name] = value }
            }
            if !jar.isEmpty { groups.append(jar); all.merge(jar) { a, _ in a } }
        }
        if !table.isEmpty { groups.append(table) }
        if groups.count > 1 { groups.append(all) } // One cookie on each line.
        return groups
    }

    private static func bare(_ text: String, _ platform: Platform) -> String? {
        var token = text
        for prefix in ["oauth:", "OAuth ", "Bearer "] where token.hasPrefix(prefix) { token.removeFirst(prefix.count) }
        guard token.count >= 20, token.count < 600, !token.contains("="), token.allSatisfy({ $0.isASCII && !$0.isWhitespace }), safe("token", token) else { return nil }
        return token
    }

    /// Anything that could add a header or another cookie is left out.
    private static func safe(_ name: String, _ value: String) -> Bool {
        !name.isEmpty && !value.isEmpty && name.utf8.count < 100 && value.utf8.count < 6000
            && name.utf8.allSatisfy { $0 > 32 && $0 < 127 && $0 != 59 && $0 != 61 } && value.utf8.allSatisfy { $0 >= 32 && $0 < 127 && $0 != 59 }
    }
}
