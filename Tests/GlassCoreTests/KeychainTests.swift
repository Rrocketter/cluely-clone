import Testing
import Foundation
@testable import GlassCore

struct KeychainTests {
    private func makeKeychain() -> Keychain {
        Keychain(service: "com.rrocketter.glass.tests.\(UUID())")
    }

    @Test func getMissingReturnsNil() throws {
        let kc = makeKeychain()
        #expect(try kc.get(account: "acct") == nil)
    }

    @Test func setThenGet() throws {
        let kc = makeKeychain()
        defer { try? kc.delete(account: "acct") }
        try kc.set("secret", account: "acct")
        #expect(try kc.get(account: "acct") == "secret")
    }

    @Test func setOverwrites() throws {
        let kc = makeKeychain()
        defer { try? kc.delete(account: "acct") }
        try kc.set("a", account: "acct")
        try kc.set("b", account: "acct")
        #expect(try kc.get(account: "acct") == "b")
    }

    @Test func deleteRemoves() throws {
        let kc = makeKeychain()
        defer { try? kc.delete(account: "acct") }
        try kc.set("a", account: "acct")
        try kc.delete(account: "acct")
        #expect(try kc.get(account: "acct") == nil)
    }

    @Test func deleteMissingDoesNotThrow() throws {
        let kc = makeKeychain()
        try kc.delete(account: "acct")
    }
}
