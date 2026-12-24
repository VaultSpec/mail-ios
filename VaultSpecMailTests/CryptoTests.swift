import CryptoKit
import Foundation
import Testing
@testable import VaultSpecMail

/// The Swift crypto against vectors made by the web app's own code (vaultspec-mail web/scripts/vectors.ts, the file
/// Mail for Android checks too) and the official X-Wing vectors: a message sealed on the web opens here.
@MainActor
struct CryptoTests {
    private func load(_ name: String) throws -> JSON {
        let url = try #require(Bundle(for: Marker.self).url(forResource: name, withExtension: "json"))
        return try JSON.parse(Data(contentsOf: url))
    }

    private func hex(_ j: JSON?) throws -> Data {
        let text = try str(j)
        return try #require(Data(hex: text))
    }
    private func str(_ j: JSON?) throws -> String { try #require(j?.string) }

    @Test func xwingOfficialVectors() throws {
        for v in try #require(try load("xwing-vectors")["vectors"]?.array) {
            let key = try XWingMLKEM768X25519.PrivateKey(seedRepresentation: try hex(v["seed"]), publicKey: nil)
            #expect(key.publicKey.rawRepresentation.hex == (try str(v["pk"])))
            let ss = try key.decapsulate(try hex(v["ct"]))
            #expect(ss.withUnsafeBytes { Data($0) }.hex == (try str(v["ss"])))
        }
    }

    @Test func aadStringsMatchTheWeb() throws {
        let vsm = try load("vsm-vectors")
        let aad = try #require(vsm["aad"])
        let id = try str(vsm["messageId"]), key = try str(vsm["keyId"]), user = try str(vsm["userId"])
        #expect(VSM.AAD.messageKey(id, key) == (try str(aad["messageKey"])))
        #expect(VSM.AAD.body(id) == (try str(aad["body"])))
        #expect(VSM.AAD.summary(id) == (try str(aad["summary"])))
        #expect(VSM.AAD.state(id) == (try str(aad["state"])))
        #expect(VSM.AAD.addressPrivateKeys("asha@vaultspecmail.com") == (try str(aad["addressPrivateKeys"])))
        #expect(VSM.AAD.settings(user) == (try str(aad["settings"])))
    }

    @Test func addressKeyProofMessage() throws {
        let a = try #require(try load("vsm-vectors")["addressKey"])
        let pk = try #require(a["publicKeys"])
        let keys = VSP.PublicKeys(xwing: try hex(pk["xwing"]), ed25519: try hex(pk["ed25519"]), mldsa65: try hex(pk["mldsa65"]))
        #expect(VSM.addressKeyMessage(try str(a["address"]), keys).hex == (try str(a["message"])))
    }

    /// The private keys the web sealed under the Mail key open here, match their published keys, and the proof checks.
    @Test func opensAddressKeysSealedOnTheWeb() throws {
        let a = try #require(try load("vsm-vectors")["addressKeys"])
        let address = try str(a["address"])
        let sealed: VSP.Envelope = try #require(a["privateKeys"]).decode()
        let opened = try VSP.open(try hex(a["mailKey"]), sealed, aad: VSM.AAD.addressPrivateKeys(address))
        let priv = try JSONDecoder().decode(VSP.PrivateKeys.self, from: opened)
        let published: VSP.PublicKeys = try #require(a["publicKeys"]).decode()
        #expect(try priv.publicKeys() == published)
        let signature: VSP.Signature = try #require(a["signature"]).decode()
        #expect(VSP.verify(published, VSM.addressKeyMessage(address, published), signature))
        #expect(!VSP.verify(published, VSM.addressKeyMessage("someone@vaultspec.me", published), signature))
    }

    @Test func opensAMessageSealedOnTheWeb() throws {
        let vsm = try load("vsm-vectors")
        let id = try str(vsm["messageId"])
        let wrapped: VSM.WrappedMessageKey = try #require(vsm["wrapped"]).decode()
        let messageKey = try VSM.unwrapMessageKey(xwingSeed: try hex(vsm["xwingSeed"]), wrapped, messageId: id)
        #expect(messageKey == (try hex(vsm["messageKey"])))

        let s = try #require(vsm["summary"])
        let summary = try VSM.decryptSummary(messageKey, try #require(s["envelope"]).decode(), messageId: id)
        #expect(summary == (try #require(s["plaintext"]).decode(VSM.Summary.self)))
        #expect(summary.subject == "Dinner on Saturday? 🍲")

        let b = try #require(vsm["body"])
        let blobText = try str(b["blob"])
        let blob = try #require(Data(base64URL: blobText))
        #expect(try VSM.decryptBody(messageKey, blob, messageId: id) == (try hex(b["plaintext"])))

        let st = try #require(vsm["state"])
        let state = try VSM.decryptState(messageKey, try #require(st["envelope"]).decode(), messageId: id)
        #expect(state == VSM.State(read: true, starred: false, folder: "inbox", section: "work"))

        let set = try #require(vsm["settings"])
        let settings = try VSM.decryptSettings(try hex(set["key"]), try #require(set["envelope"]).decode(), userId: try str(vsm["userId"]))
        #expect(settings == (try #require(set["plaintext"]).decode(VSM.Settings.self)))
        #expect(settings.sections == Sorter.defaultSections)
    }

    @Test func wrongKeysAndOtherMessagesDontOpen() throws {
        let vsm = try load("vsm-vectors")
        let id = try str(vsm["messageId"])
        let wrapped: VSM.WrappedMessageKey = try #require(vsm["wrapped"]).decode()
        #expect(throws: VSP.Failure.self) { try VSM.unwrapMessageKey(xwingSeed: .random(32), wrapped, messageId: id) }
        #expect(throws: VSP.Failure.self) { try VSM.unwrapMessageKey(xwingSeed: try hex(vsm["xwingSeed"]), wrapped, messageId: "another-id") }
        let blobText = try str(vsm["body"]?["blob"])
        let blob = try #require(Data(base64URL: blobText))
        #expect(throws: VSP.Failure.self) { try VSM.decryptBody(try hex(vsm["messageKey"]), blob, messageId: "another-id") }
    }

    @Test func roundTripsWhatThisAppSeals() throws {
        let keys = VSP.PrivateKeys.generate()
        let messageKey = Data.random(32)
        let wrapped = try VSM.wrapMessageKey(xwingPublic: try keys.publicKeys().xwing, messageKey: messageKey, messageId: "m-1", keyId: "k-1")
        #expect(try VSM.unwrapMessageKey(xwingSeed: keys.xwing, wrapped, messageId: "m-1") == messageKey)
        let raw = Data("Subject: hi\r\n\r\nhello".utf8)
        #expect(try VSM.decryptBody(messageKey, try VSM.encryptBody(messageKey, raw, messageId: "m-1"), messageId: "m-1") == raw)
        let summary = VSM.Summary(from: VSM.Person(name: "A", address: "a@vaultspec.me"), subject: "hi", preview: "hello")
        #expect(try VSM.decryptSummary(messageKey, try VSM.encryptSummary(messageKey, summary, messageId: "m-1"), messageId: "m-1") == summary)
        let state = VSM.State(read: false, starred: true, folder: "archive", section: nil)
        let sealed = try VSM.encryptState(messageKey, state, messageId: "m-1")
        #expect(try VSM.decryptState(messageKey, sealed, messageId: "m-1") == state)
        // The web reads section as null, not missing
        let json = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        #expect(json.contains("\"section\":null"))
    }

    @Test func jsonKeepsRowsAsTheyCame() throws {
        let text = #"{"id":"a","cursor":12,"deleted":false,"state":null,"wrappedKeys":[{"v":1}],"size":4.5}"#
        let j = try JSON.parse(Data(text.utf8))
        #expect(j["cursor"]?.int == 12)
        #expect(j["deleted"]?.bool == false)
        #expect(j["state"]?.isNull == true)
        #expect(try JSON.parse(j.data) == j)
        #expect(String(decoding: j["cursor"]!.data, as: UTF8.self) == "12")
    }
}
