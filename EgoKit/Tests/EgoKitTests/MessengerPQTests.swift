import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import EgoKit

/// The post-quantum Messenger against the vectors Ego Desktop pins in
/// crates/ego-wallet-core/src/messenger.rs `fixed_vectors_for_other_apps`
/// (MESSENGER_PQ.md section 5), plus round trips through the library.
final class MessengerPQTests: XCTestCase {
    private func seed(_ byte: UInt8) -> [UInt8] { [UInt8](repeating: byte, count: 32) }

    private func edHex(_ byte: UInt8) throws -> String {
        Hex.encode(try EgoKey(seed: seed(byte)).publicKey)
    }

    // MARK: Section 5 vectors

    func testKemDigestOfTheSeedSevenKey() throws {
        let kem = try MessengerPQ.kemPublic(seed: seed(7))
        XCTAssertEqual(kem.count, 2 * 1184)
        XCTAssertEqual(try MessengerPQ.kemDigest(kem), "0df625a033c1483fa365e6954b2685f4")
        XCTAssertEqual(try MessengerPQ.kemPublic(seed: seed(7)), kem, "the key comes from the seed alone")
    }

    func testContactBytesMatchEgoDesktop() {
        let f = MessengerPQ.ContactFields(kind: "request", from: "egot1a", to: "egot1b", name: "Ana", ed25519: "e",
                                          kyber: "", sharedKey: "00", endpoint: "", extra: "tok")
        XCTAssertEqual(Hex.encode(Blake3.hash(MessengerPQ.contactBytes(f))),
                       "7d1c7d418da2eaa71239121ebda4dc7d6df90cda7696ca5815708448e37eeb67")
    }

    func testSwitchMessageBytesMatchEgoDesktop() {
        XCTAssertEqual(Hex.encode(Blake3.hash(MessengerPQ.pqBytes(kind: "key", from: "egot1a", to: "egot1b", fields: ["m", "1"]))),
                       "e0003d272588e20c67f4fed89f4669b4bc0b0c4d93c76731183e1ee2549a55ac")
    }

    func testMakeRekeyVector() throws {
        let old = Hex.encode(seed(9))
        let r = try MessengerPQ.makeRekey(seed: seed(1), me: "egot1aaa", peer: "egot1zzz", sharedKey: old,
                                          peerEd25519: try edHex(2), peerMlkem: try MessengerPQ.kemPublic(seed: seed(2)))
        XCTAssertEqual(r.root, "0d3e54154aa5dd2515b4f26a8f475c0ee54f159f926b5527fe76c1232ac26fca")
        XCTAssertEqual(r.confirm, "cf39362b10810819f0cbddbe159a3026")
        XCTAssertEqual(r.ack, "2a8a558494c472904eef4f9ba22f4b4f")
        XCTAssertEqual(try MessengerPQ.tag(root: r.root, label: "ack"), r.ack)
        XCTAssertEqual(try MessengerPQ.tag(root: r.root, label: "rekey"), r.confirm)
        XCTAssertEqual(r.base, try MessengerPQ.base(old))
    }

    func testBaseVector() throws {
        XCTAssertEqual(try MessengerPQ.base(Hex.encode(seed(9))), "c7e80d764c9ea9af1f749fbd9968ea0c")
    }

    // MARK: The switch end to end

    func testTheUpperSideReachesTheSameRoot() throws {
        let old = Hex.encode(seed(9))
        let r = try MessengerPQ.makeRekey(seed: seed(1), me: "egot1aaa", peer: "egot1zzz", sharedKey: old,
                                          peerEd25519: try edHex(2), peerMlkem: try MessengerPQ.kemPublic(seed: seed(2)))
        let accepted = try MessengerPQ.acceptRekey(seed: seed(2), me: "egot1zzz", from: "egot1aaa", oldKey: old,
                                                   kemCt: r.kemCt, eph: r.eph, confirm: r.confirm)
        XCTAssertEqual(accepted.root, r.root)
        XCTAssertEqual(accepted.ack, r.ack)
        XCTAssertThrowsError(try MessengerPQ.acceptRekey(seed: seed(3), me: "egot1zzz", from: "egot1aaa", oldKey: old,
                                                         kemCt: r.kemCt, eph: r.eph, confirm: r.confirm))
        XCTAssertThrowsError(try MessengerPQ.acceptRekey(seed: seed(2), me: "egot1zzz", from: "egot1aaa", oldKey: Hex.encode(seed(8)),
                                                         kemCt: r.kemCt, eph: r.eph, confirm: r.confirm))
    }

    func testSignedSwitchMessagesVerifyAndCoverEveryField() throws {
        let lower = try EgoKey(seed: seed(1)), upper = try EgoKey(seed: seed(2))
        let (me, peer) = MessengerPQ.isUpper(me: lower.address, peer: upper.address) ? (upper, lower) : (lower, upper)
        let mlkem = try MessengerPQ.kemPublic(seed: me.seed)

        let key = try decode(try MessengerPQ.keyMessage(seed: me.seed, me: me.address, to: peer.address, mlkem: mlkem, dm2: true))
        XCTAssertEqual(key.type, "pq_key")
        XCTAssertTrue(MessengerPQ.verifyKey(key, ed25519: Hex.encode(me.publicKey)))
        XCTAssertFalse(MessengerPQ.verifyKey(key, ed25519: Hex.encode(peer.publicKey)))
        var flipped = try MessengerPQ.keyMessage(seed: me.seed, me: me.address, to: peer.address, mlkem: mlkem, dm2: true)
        flipped["dm2"] = false
        XCTAssertFalse(MessengerPQ.verifyKey(try decode(flipped), ed25519: Hex.encode(me.publicKey)))

        let (fields, r) = try MessengerPQ.rekeyMessage(seed: me.seed, me: me.address, peer: peer.address, sharedKey: Hex.encode(seed(9)),
                                                       peerEd25519: Hex.encode(peer.publicKey),
                                                       peerMlkem: try MessengerPQ.kemPublic(seed: peer.seed), mlkem: mlkem, dm2: false)
        let rekey = try decode(fields)
        XCTAssertEqual(rekey.confirm, r.confirm)
        XCTAssertTrue(MessengerPQ.verifyRekey(rekey, ed25519: Hex.encode(me.publicKey)))
        var moved = fields
        moved["base"] = "00"
        XCTAssertFalse(MessengerPQ.verifyRekey(try decode(moved), ed25519: Hex.encode(me.publicKey)))
        XCTAssertFalse(MessengerPQ.verifyRekey(key, ed25519: Hex.encode(me.publicKey)), "a pq_key is not a switch")
    }

    // MARK: Signed contacts

    private func request(from sender: EgoKey, to: String, token: String = "tok", sign: Bool = true) throws -> Messenger.Inner {
        try decode(Messenger.Outgoing.contactRequest(from: sender.address, to: to, name: "Ana", ed25519Hex: Hex.encode(sender.publicKey),
                                                     sharedKeyHex: Hex.encode(seed(4)), token: token, seed: sign ? sender.seed : nil))
    }

    func testSignedRequestsAndAnswersPassTheChecks() throws {
        let ana = try EgoKey(seed: seed(11)), bo = try EgoKey(seed: seed(12))
        XCTAssertEqual(MessengerPQ.check(try request(from: ana, to: bo.address), me: bo.address), .signed)
        XCTAssertEqual(MessengerPQ.check(try request(from: ana, to: bo.address, token: ""), me: bo.address), .signed,
                       "no token signs as an empty extra")
        let answer = try decode(Messenger.Outgoing.contactResponse(from: bo.address, to: ana.address, name: "Bo", ed25519Hex: Hex.encode(bo.publicKey),
                                                                   approved: true, sharedKeyHex: Hex.encode(seed(4)), seed: bo.seed))
        XCTAssertEqual(MessengerPQ.check(answer, me: ana.address), .signed)
        let declined = try decode(Messenger.Outgoing.contactResponse(from: bo.address, to: ana.address, name: "Bo", ed25519Hex: Hex.encode(bo.publicKey),
                                                                     approved: false, sharedKeyHex: Hex.encode(seed(4)), seed: bo.seed))
        XCTAssertEqual(MessengerPQ.check(declined, me: ana.address), .signed)
    }

    func testUnsignedRequestsAreKeptButMarked() throws {
        let ana = try EgoKey(seed: seed(11)), bo = try EgoKey(seed: seed(12))
        let old = try request(from: ana, to: bo.address, sign: false)
        XCTAssertNil(old.sig)
        XCTAssertEqual(MessengerPQ.check(old, me: bo.address), .unsigned)
    }

    func testForgedOrMisaddressedRequestsAreRejected() throws {
        let ana = try EgoKey(seed: seed(11)), bo = try EgoKey(seed: seed(12)), eve = try EgoKey(seed: seed(13))
        guard case .bad = MessengerPQ.check(try request(from: ana, to: eve.address), me: bo.address) else {
            return XCTFail("a request signed for another wallet must be refused")
        }
        var changed = Messenger.Outgoing.contactRequest(from: ana.address, to: bo.address, name: "Ana", ed25519Hex: Hex.encode(ana.publicKey),
                                                        sharedKeyHex: Hex.encode(seed(4)), token: "tok", seed: ana.seed)
        changed["from_name"] = "Ana B"
        guard case .bad = MessengerPQ.check(try decode(changed), me: bo.address) else {
            return XCTFail("a changed field must break the signature")
        }
        // Eve signs correctly with her own key but claims Ana's address.
        var claimed = Messenger.Outgoing.contactRequest(from: ana.address, to: bo.address, name: "Ana", ed25519Hex: Hex.encode(eve.publicKey),
                                                        sharedKeyHex: Hex.encode(seed(4)), token: "tok", seed: eve.seed)
        claimed["from_addr"] = ana.address
        guard case .bad = MessengerPQ.check(try decode(claimed), me: bo.address) else {
            return XCTFail("a key that doesn't own the address must be refused")
        }
    }

    // MARK: Envelopes

    func testV2EnvelopesOpenAndV1StillDoes() throws {
        let bo = try EgoKey(seed: seed(12))
        let mlkem = try MessengerPQ.kemPublic(seed: bo.seed)
        let body = try Messenger.Outgoing.data(MessengerPQ.ackMessage(me: "egot1a", to: bo.address, confirm: "c0"))
        let v2 = try Messenger.seal(body, to: bo.address, ed25519: bo.publicKey, mlkem: mlkem)
        XCTAssertEqual(v2.ephPub.count, 64)
        XCTAssertGreaterThan(v2.ct.count, 2 * 1088)
        let opened = try XCTUnwrap(Messenger.open(v2, seed: bo.seed))
        XCTAssertEqual(opened.type, "pq_rekey_ack")
        XCTAssertEqual(opened.confirm, "c0")
        XCTAssertNil(Messenger.open(v2, seed: seed(13)))

        let v1 = try Messenger.seal(body, to: bo.address, ed25519: bo.publicKey, mlkem: nil)
        XCTAssertEqual(Messenger.open(v1, seed: bo.seed)?.type, "pq_rekey_ack")
        XCTAssertLessThan(v1.ct.count, 2 * 1088, "no key means a v1 envelope")
    }

    // MARK: Keys after a switch

    func testThePreviousKeyOpensOnlyWithinItsDays() throws {
        let old = Hex.encode(seed(9)), root = Hex.encode(seed(10))
        let c = AccountRecord.Contact(address: "egot1b", name: "", ed25519: "", sharedKeyHex: root, prevKeyHex: old, prevUntil: 1_000, pq: true)
        XCTAssertEqual(c.keys(now: 1_000), [root, old])
        XCTAssertEqual(c.keys(now: 1_001), [root])

        let sent = try AccountRecord.chatMessage(from: "egot1b", to: "egot1a", ts: 5, type: "text", text: "hi", sharedKeyHex: old)
        let bundle = try XCTUnwrap(Messenger.Bundle(parsing: sent.bundle))
        XCTAssertEqual(Messenger.decrypt(bundle, seq: 0, me: "egot1a", keys: c.keys(now: 900))?.text, "hi")
        XCTAssertEqual(Messenger.decrypt(bundle, seq: 0, me: "egot1a", keys: c.keys(now: 900))?.key, old)
        XCTAssertNil(Messenger.decrypt(bundle, seq: 0, me: "egot1a", keys: c.keys(now: 2_000)))
    }

    func testTheAccountRecordCarriesTheSwitch() throws {
        let json = #"{"v":1,"dm2":true,"contacts":[{"address":"egot1b","name":"B","ed25519":"e","shared_key_hex":"aa","prev_key_hex":"bb","prev_until":77,"pq":true},{"address":"egot1c","name":"C","ed25519":"e","shared_key_hex":"cc"}]}"#
        let content = try JSONDecoder().decode(AccountRecord.Content.self, from: Data(json.utf8))
        XCTAssertTrue(content.dm2)
        XCTAssertEqual(content.contacts[0].prevKeyHex, "bb")
        XCTAssertEqual(content.contacts[0].prevUntil, 77)
        XCTAssertTrue(content.contacts[0].pq)
        XCTAssertFalse(content.contacts[1].pq)
        let again = try JSONSerialization.jsonObject(with: JSONEncoder().encode(content)) as? [String: Any]
        XCTAssertEqual(again?["dm2"] as? Bool, true)
        let plain = (again?["contacts"] as? [[String: Any]])?[1]
        XCTAssertNil(plain?["prev_key_hex"], "older desktops see the same contact shape as before")
        XCTAssertNil(plain?["pq"])
    }

    private func decode(_ fields: [String: Any]) throws -> Messenger.Inner {
        try JSONDecoder().decode(Messenger.Inner.self, from: Messenger.Outgoing.data(fields))
    }
}
