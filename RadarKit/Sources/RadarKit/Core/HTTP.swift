import CryptoKit
import Foundation

public enum UserAgent {
    public static let desktop = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"
    public static let phone = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
}

/// Anonymous requests only: nothing is stored on disk and cookies are explicit.
public enum HTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config, delegate: Redirects(), delegateQueue: nil)
    }()

    /// A sign-in never follows a redirect to another site.
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            HTTP.redirected(request, from: response.url)
        }
    }

    static func redirected(_ request: URLRequest, from old: URL?) -> URLRequest {
        guard request.url?.host() != old?.host() || request.url?.scheme != "https" else { return request }
        var request = request
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        return request
    }

    static func request(_ address: String, query: [(String, String)] = [], headers: [String: String] = [:],
                        body: Data? = nil, agent: String = UserAgent.desktop) throws -> URLRequest {
        let full = query.isEmpty ? address : address + (address.contains("?") ? "&" : "?") + form(query)
        guard let url = URL(string: full) else { throw LiveError.unreadable("地址") }
        var request = URLRequest(url: url)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
        }
        return request
    }

    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, raw) = try await session.data(for: request)
        guard let response = raw as? HTTPURLResponse else { throw LiveError.unreadable("响应") }
        guard (200..<300).contains(response.statusCode) else {
            throw response.statusCode == 404 ? LiveError.notFound : LiveError.http(response.statusCode)
        }
        return (data, response)
    }

    static func json(_ address: String, query: [(String, String)] = [], headers: [String: String] = [:],
                     body: Data? = nil, agent: String = UserAgent.desktop) async throws -> JSON {
        let data = try await send(request(address, query: query, headers: headers, body: body, agent: agent)).0
        guard let json = try? JSON(data: data) else { throw LiveError.unreadable("JSON") }
        return json
    }

    static func text(_ address: String, headers: [String: String] = [:], agent: String = UserAgent.desktop) async throws -> String {
        String(decoding: try await send(request(address, headers: headers, agent: agent)).0, as: UTF8.self)
    }

    /// Strict percent-encoding: everything except unreserved characters.
    static func form(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
    }
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func parse(query: String) -> [String: String] {
        var result = [String: String]()
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            result[String(parts[0])] = parts[1].removingPercentEncoding ?? String(parts[1])
        }
        return result
    }

    /// Reads one cookie from Set-Cookie without storing it.
    static func cookie(_ name: String, in response: HTTPURLResponse) -> String? {
        guard let url = response.url, let headers = response.allHeaderFields as? [String: String] else { return nil }
        return HTTPCookie.cookies(withResponseHeaderFields: headers, for: url).first { $0.name == name }?.value
    }
}

func md5(_ text: String) -> String { md5(Array(text.utf8)) }
func md5(_ bytes: [UInt8]) -> String { Insecure.MD5.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined() }
func sha1(_ text: String) -> String { Insecure.SHA1.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }

extension String {
    func firstMatch(_ pattern: String, group: Int = 1) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              match.numberOfRanges > group, let range = Range(match.range(at: group), in: self) else { return nil }
        return String(self[range])
    }

    /// The balanced JSON object that starts at the first "{" after `marker`.
    func jsonObject(after marker: String) -> String? {
        guard let start = range(of: marker)?.upperBound, let open = self[start...].firstIndex(of: "{") else { return nil }
        let bytes = utf8
        var index = open, depth = 0, quoted = false, escaped = false
        while index < bytes.endIndex {
            let byte = bytes[index]
            if quoted {
                if escaped { escaped = false } else if byte == 0x5C { escaped = true } else if byte == 0x22 { quoted = false }
            } else if byte == 0x22 { quoted = true } else if byte == 0x7B { depth += 1 } else if byte == 0x7D {
                depth -= 1
                if depth == 0 { return String(self[open...index]) }
            }
            index = bytes.index(after: index)
        }
        return nil
    }

    var htmlUnescaped: String {
        guard contains("&") else { return self }
        return replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#34;", with: "\"").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
    }
}
