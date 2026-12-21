import Foundation
#if canImport(EgoWalletCore)
import EgoWalletCore
#endif

/// The post-quantum Messenger: ML-KEM keys, the conversation key switch, the hybrid
/// (v2) envelope and Dilithium-signed contact messages. All the crypto is Ego Desktop's
/// own code in ego-wallet-core (crates/ego-wallet-core/src/messenger.rs), reached
/// through `ego_wallet_messenger`, so both apps agree byte for byte.
/// Spec: ego-blockchain-/crates/ego-wallet-core/MESSENGER_PQ.md.
public enum MessengerPQ {
    public enum Failure: Error, Equatable {
        case library(String)
        case unavailable
    }

    /// The old key keeps opening messages for this long after a switch.
    public static let graceSeconds: Int64 = 14 * 86_400
    /// The upper side sends its ML-KEM key once a day, for up to 30 days.
    public static let keyResend: Int64 = 86_400
    public static let keyGiveUp: Int64 = 30 * 86_400
    /// Resend of `pq_key` after the dm2 flag changed, once switched.
    public static let tellResend: Int64 = 10 * 60
    /// The lower side sends its switch every 10 minutes, for up to 7 days.
    public static let rekeyResend: Int64 = 10 * 60
    public static let rekeyGiveUp: Int64 = 7 * 86_400

    /// Whether this wallet's address sorts after the peer's, as bytes: the upper side
    /// advertises its key, the lower side starts the switch.
    public static func isUpper(me: String, peer: String) -> Bool {
        Array(peer.utf8).lexicographicallyPrecedes(Array(me.utf8))
    }

    // MARK: - Library calls

    static func call(_ kind: String, seed: [UInt8] = [], _ request: [String: Any]) throws -> [String: Any] {
        #if canImport(EgoWalletCore)
        let body = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        let json: String = seed.withUnsafeBufferPointer { buffer in
            kind.withCString { k in
                body.withCString { b in
                    guard let raw = ego_wallet_messenger(k, buffer.baseAddress, buffer.count, b) else { return "" }
                    defer { ego_wallet_string_free(raw) }
                    return String(cString: raw)
                }
            }
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw Failure.library("no answer")
        }
        if let error = object["error"] as? String { throw Failure.library(error) }
        return object
        #else
        throw Failure.unavailable
        #endif
    }

    static func string(_ name: String, _ object: [String: Any]) throws -> String {
        guard let value = object[name] as? String else { throw Failure.library("missing \(name)") }
        return value
    }

    /// This wallet's ML-KEM-768 public key, hex, made from the seed.
    public static func kemPublic(seed: [UInt8]) throws -> String {
        try string("mlkem", call("kem_public", seed: Array(seed.prefix(32)), [:]))
    }

    public static func kemDigest(_ key: String) throws -> String {
        try string("digest", call("kem_digest", ["key": key]))
    }

    /// The tag of a conversation key that a `pq_rekey` names as its starting point.
    public static func base(_ keyHex: String) throws -> String {
        try string("base", call("base", ["key": keyHex]))
    }

    public static func tag(root: String, label: String) throws -> String {
        try string("tag", call("tag", ["root": root, "label": label]))
    }

    public static func isKemPublic(_ hex: String) -> Bool {
        hex.count == 2 * 1184 && Hex.decode(hex) != nil
    }

    public struct Rekey: Equatable, Sendable {
        public let base: String
        public let kemCt: String
        public let eph: String
        public let confirm: String
        public let root: String
        public let ack: String
    }

    /// The lower side's switch. The same inputs always give the same switch, so a phone
    /// and a desktop of one wallet reach the same key.
    public static func makeRekey(seed: [UInt8], me: String, peer: String, sharedKey: String, peerEd25519: String, peerMlkem: String) throws -> Rekey {
        let ed = Messenger.publicKey(ed25519: peerEd25519).map(Hex.encode) ?? peerEd25519
        let r = try call("make_rekey", seed: Array(seed.prefix(32)), [
            "me": me, "peer": peer, "shared_key": sharedKey, "peer_ed25519": ed, "peer_mlkem": peerMlkem,
        ])
        return Rekey(base: try string("base", r), kemCt: try string("kem_ct", r), eph: try string("eph", r),
                     confirm: try string("confirm", r), root: try string("root", r), ack: try string("ack", r))
    }

    /// The upper side's answer to a switch: the new root and the ack to send back.
    public static func acceptRekey(seed: [UInt8], me: String, from: String, oldKey: String, kemCt: String, eph: String, confirm: String) throws -> (root: String, ack: String) {
        let r = try call("accept_rekey", seed: Array(seed.prefix(32)), [
            "me": me, "from": from, "old_key": oldKey, "kem_ct": kemCt, "eph": eph, "confirm": confirm,
        ])
        return (try string("root", r), try string("ack", r))
    }

    public struct Envelope: Equatable, Sendable {
        public let ephPub: String
        public let nonce: String
        public let ct: String
    }

    /// Seals for a contact: v2 (X25519 + ML-KEM) when `mlkem` is given, else v1.
    public static func seal(_ plaintext: String, toEd25519: [UInt8], mlkem: String?) throws -> Envelope {
        var request: [String: Any] = ["to_ed25519": Hex.encode(toEd25519), "plaintext": plaintext]
        if let mlkem, !mlkem.isEmpty { request["to_mlkem"] = mlkem }
        let r = try call("seal", request)
        return Envelope(ephPub: try string("eph_pub", r), nonce: try string("nonce", r), ct: try string("ct", r))
    }

    /// Opens a v1 or v2 envelope addressed to this wallet.
    public static func open(seed: [UInt8], ephPub: String, nonce: String, ct: String) throws -> String {
        try string("plaintext", call("open", seed: Array(seed.prefix(32)), ["eph_pub": ephPub, "nonce": nonce, "ct": ct]))
    }

    public struct Signature: Equatable, Sendable {
        public let ed: String
        public let dilPk: String
        public let dilSig: String

        public init(ed: String, dilPk: String, dilSig: String) {
            self.ed = ed
            self.dilPk = dilPk
            self.dilSig = dilSig
        }
    }

    public static func pqSign(seed: [UInt8], kind: String, from: String, to: String, fields: [String]) throws -> Signature {
        let r = try call("pq_sign", seed: Array(seed.prefix(32)), ["kind": kind, "from": from, "to": to, "fields": fields])
        return Signature(ed: try string("ed_sig", r), dilPk: try string("dil_pk", r), dilSig: try string("dil_sig", r))
    }

    public static func pqVerify(ed25519: String, kind: String, from: String, to: String, fields: [String], signature: Signature, pin: String? = nil) -> Bool {
        guard let ed = Messenger.publicKey(ed25519: ed25519) else { return false }
        var request: [String: Any] = ["ed25519": Hex.encode(ed), "kind": kind, "from": from, "to": to, "fields": fields,
                                      "ed_sig": signature.ed, "dil_pk": signature.dilPk, "dil_sig": signature.dilSig]
        if let pin { request["pin"] = pin }
        return (try? call("pq_verify", request))?["ok"] as? Bool == true
    }

    // MARK: - Signed contact requests and answers

    /// The fields a contact request or answer is signed over, exactly as they travel.
    public struct ContactFields: Equatable, Sendable {
        public let kind: String
        public let from: String
        public let to: String
        public let name: String
        public let ed25519: String
        public let kyber: String
        public let sharedKey: String
        public let endpoint: String
        public let extra: String

        public init(kind: String, from: String, to: String, name: String, ed25519: String, kyber: String, sharedKey: String, endpoint: String, extra: String) {
            self.kind = kind
            self.from = from
            self.to = to
            self.name = name
            self.ed25519 = ed25519
            self.kyber = kyber
            self.sharedKey = sharedKey
            self.endpoint = endpoint
            self.extra = extra
        }

        /// The signed fields of a received `contact_request` or `contact_response`, addressed to `to`.
        public init?(_ inner: Messenger.Inner, to: String) {
            guard let from = inner.fromAddr, let ed = inner.fromEd25519 else { return nil }
            switch inner.type {
            case "contact_request":
                guard let shared = inner.fromSharedKey else { return nil }
                self.init(kind: "request", from: from, to: to, name: inner.fromName ?? "", ed25519: ed, kyber: inner.fromKyber ?? "",
                          sharedKey: shared, endpoint: inner.fromEndpoint ?? "", extra: inner.bundleToken ?? "")
            case "contact_response":
                self.init(kind: "response", from: from, to: to, name: inner.fromName ?? "", ed25519: ed, kyber: inner.fromKyber ?? "",
                          sharedKey: inner.sharedKey ?? "", endpoint: inner.fromEndpoint ?? "",
                          extra: inner.approved == true ? "approved" : "declined")
            default:
                return nil
            }
        }

        var request: [String: Any] {
            ["kind": kind, "from": from, "to": to, "name": name, "ed25519": ed25519, "kyber": kyber,
             "shared_key": sharedKey, "endpoint": endpoint, "extra": extra]
        }
    }

    /// The `sig` object that goes into an outgoing contact request or answer.
    public static func contactSig(seed: [UInt8], _ fields: ContactFields) throws -> [String: Any] {
        let r = try call("contact_sign", seed: Array(seed.prefix(32)), fields.request)
        return ["to": fields.to, "ed": try string("ed", r), "dil_pk": try string("dil_pk", r), "dil_sig": try string("dil_sig", r)]
    }

    public static func contactVerify(_ fields: ContactFields, signature: Signature, pin: String? = nil) -> Bool {
        // `ed25519` is both a signed field and the key that checks the signature, so it
        // stays exactly as sent; Ego Desktop and this app both send it as hex.
        var request = fields.request
        request["ed"] = signature.ed
        request["dil_pk"] = signature.dilPk
        request["dil_sig"] = signature.dilSig
        if let pin { request["pin"] = pin }
        return (try? call("contact_verify", request))?["ok"] as? Bool == true
    }

    public enum ContactCheck: Equatable, Sendable {
        case signed
        /// From an app that doesn't sign yet: kept, but marked unverified.
        case unsigned
        case bad(String)
    }

    /// The checks Ego Desktop makes on a contact request or answer before it takes it.
    /// `pin` is the hex blake3 of the sender's Dilithium key pinned on chain, when known.
    public static func check(_ inner: Messenger.Inner, me: String, pin: String? = nil) -> ContactCheck {
        guard let sig = inner.sig, !(sig.ed.isEmpty && sig.dilSig.isEmpty) else { return .unsigned }
        guard sig.to == me else { return .bad("it is addressed to another wallet") }
        guard let fields = ContactFields(inner, to: sig.to), let ed = Messenger.publicKey(ed25519: fields.ed25519) else {
            return .bad("its key is unreadable")
        }
        guard contactVerify(fields, signature: Signature(ed: sig.ed, dilPk: sig.dilPk, dilSig: sig.dilSig), pin: pin) else {
            return .bad("its signature does not verify")
        }
        if EgoAddress.from(publicKey: ed) == fields.from { return .signed }
        if let dil = Hex.decode(sig.dilPk), !dil.isEmpty {
            if EgoAddress.from(publicKey: dil) == fields.from { return .signed }
            if EgoAddress.of(key: ed + Blake3.hash(dil), on: .mainnet) == fields.from { return .signed }
        }
        return .bad("the signing key does not own the address it claims")
    }

    /// The bytes `contact_sign` signs (messenger.rs `contact_bytes`). The library does the
    /// signing; this copy is here so tests can pin the layout against Ego Desktop's vectors.
    public static func contactBytes(_ f: ContactFields) -> [UInt8] {
        let digest = Hex.encode(Blake3.deriveKey(context: "ego contact key digest v1",
                                                 material: Array(f.sharedKey.trimmingCharacters(in: .whitespacesAndNewlines).utf8)))
        return framed("ego/contact/v1", [f.kind, f.from, f.to, f.name, f.ed25519, f.kyber, digest, f.endpoint, f.extra])
    }

    /// The bytes `pq_sign` signs (messenger.rs `pq_bytes`).
    public static func pqBytes(kind: String, from: String, to: String, fields: [String]) -> [UInt8] {
        framed("ego/messenger-pq/v1", [kind, from, to] + fields)
    }

    static func framed(_ tag: String, _ parts: [String]) -> [UInt8] {
        var out = Array(tag.utf8)
        for part in parts {
            let bytes = Array(part.utf8)
            let n = UInt32(bytes.count)
            out += [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]
            out += bytes
        }
        return out
    }

    // MARK: - The switch messages

    static func flag(_ dm2: Bool) -> String { dm2 ? "1" : "0" }

    /// `pq_key`: this wallet's ML-KEM key, signed, for one contact.
    public static func keyMessage(seed: [UInt8], me: String, to: String, mlkem: String, dm2: Bool) throws -> [String: Any] {
        let s = try pqSign(seed: seed, kind: "key", from: me, to: to, fields: [mlkem, flag(dm2)])
        return ["type": "pq_key", "from": me, "to": to, "mlkem": mlkem, "dm2": dm2, "ed_sig": s.ed, "dil_pk": s.dilPk, "dil_sig": s.dilSig]
    }

    /// `pq_rekey`: the lower side's switch, signed, and the root it leads to.
    public static func rekeyMessage(seed: [UInt8], me: String, peer: String, sharedKey: String, peerEd25519: String, peerMlkem: String,
                                    mlkem: String, dm2: Bool) throws -> (message: [String: Any], rekey: Rekey) {
        let r = try makeRekey(seed: seed, me: me, peer: peer, sharedKey: sharedKey, peerEd25519: peerEd25519, peerMlkem: peerMlkem)
        let s = try pqSign(seed: seed, kind: "rekey", from: me, to: peer, fields: [r.base, r.kemCt, r.eph, r.confirm, mlkem, flag(dm2)])
        return (["type": "pq_rekey", "from": me, "to": peer, "base": r.base, "kem_ct": r.kemCt, "eph": r.eph, "confirm": r.confirm,
                 "mlkem": mlkem, "dm2": dm2, "ed_sig": s.ed, "dil_pk": s.dilPk, "dil_sig": s.dilSig], r)
    }

    public static func ackMessage(me: String, to: String, confirm: String) -> [String: Any] {
        ["type": "pq_rekey_ack", "from": me, "to": to, "confirm": confirm]
    }

    /// Whether a received `pq_key` is signed by the contact whose Ed25519 key is `ed25519`.
    public static func verifyKey(_ inner: Messenger.Inner, ed25519: String, pin: String? = nil) -> Bool {
        guard inner.type == "pq_key", let from = inner.from, let to = inner.to, let mlkem = inner.mlkem else { return false }
        return pqVerify(ed25519: ed25519, kind: "key", from: from, to: to, fields: [mlkem, flag(inner.dm2 ?? false)],
                        signature: inner.pqSignature, pin: pin)
    }

    /// Whether a received `pq_rekey` is signed by the contact whose Ed25519 key is `ed25519`.
    public static func verifyRekey(_ inner: Messenger.Inner, ed25519: String, pin: String? = nil) -> Bool {
        guard inner.type == "pq_rekey", let from = inner.from, let to = inner.to,
              let base = inner.base, let kemCt = inner.kemCt, let eph = inner.eph, let confirm = inner.confirm else { return false }
        return pqVerify(ed25519: ed25519, kind: "rekey", from: from, to: to,
                        fields: [base, kemCt, eph, confirm, inner.mlkem ?? "", flag(inner.dm2 ?? false)],
                        signature: inner.pqSignature, pin: pin)
    }
}
