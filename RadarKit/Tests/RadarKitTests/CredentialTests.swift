import Foundation
import Testing
@testable import RadarKit

/// Every value here is made up.
struct CredentialTests {
    @Test func cookieLine() {
        let got = Credential.read("Cookie: buvid3=x; SESSDATA=ab,12,cd*1; bili_jct=j; DedeUserID=7")
        #expect(got.map(\.platform) == [.bilibili])
        #expect(got.first?.cookies["SESSDATA"] == "ab%2C12%2Ccd%2A1" && got.first?.cookies["bili_jct"] == "j")
    }

    @Test func exportWithSeveralPlatforms() {
        let text = #"{"version":3,"accounts":{"bilibili":{"cookie":"SESSDATA=a%2C1; bili_jct=b; DedeUserID=1"},"twitch":[{"name":"auth-token","value":"tok","domain":".twitch.tv"}],"douyu":"{\"acf_uid\":5,\"acf_auth\":\"q\"}"},"rooms":[{"id":"6"}]}"#
        let got = Credential.read(text)
        #expect(Set(got.map(\.platform)) == [.bilibili, .twitch, .douyu])
        #expect(got.first { $0.platform == .douyu }?.cookies["acf_uid"] == "5")
        #expect(Credential.read(text, hint: .twitch).map(\.platform) == [.twitch])
    }

    @Test func cookiesFileAndLines() {
        #expect(Credential.read("# Netscape\n.kick.com\tTRUE\t/\tTRUE\t0\tsession_token\t1%7Cabc").first?.cookies["session_token"] == "1%7Cabc")
        #expect(Credential.read("yyuid=1\nudb_biztoken=2").map(\.platform) == [.huya])
    }

    @Test func bareTokenNeedsAPlatform() {
        let token = "abcdefghijklmnopqrstuvwxyz0123"
        #expect(Credential.read(token).isEmpty)
        #expect(Credential.read("oauth:" + token, hint: .twitch).first?.cookies == ["auth-token": token])
        #expect(Credential.read(token, hint: .douyu).isEmpty)
    }

    @Test func refusesWhatCouldAddHeaders() {
        #expect(Credential.read("[{\"name\":\"auth-token\",\"value\":\"a\\r\\nX: y\"}]").isEmpty)
        #expect(Credential.read("今天天气不错").isEmpty && Credential.read("").isEmpty)
    }
}
