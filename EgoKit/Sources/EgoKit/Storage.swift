import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Ego Storage as Ego Desktop sells it: a plan bought with an EGOC payment to
/// the storage pool, read back from the chain, and files encrypted on the
/// device in 256 KB blocks before they go anywhere.
public enum EgoStorage {
    /// Where plans paid in EGOC went, before plans moved to EGUSD.
    public static var poolAddress: String { EgoNetwork.system("storagefees000000000000000000000000000000") }
    /// Where plans are paid now, in EGUSD.
    public static var feeSink: String { EgoNetwork.system("feesink0000000000000000000000000000000") }
    /// An EGOC plan counts if it paid at least this share of the price at today's EGOC price.
    public static let egocPlanTolerance = 0.5
    public static let freeBytes: UInt64 = 5_000_000_000
    /// A lapsed plan keeps its space this long, as on Ego Desktop.
    public static let graceSeconds: Int64 = 30 * 86_400
    /// How long before a paid plan renews the owner hears that their EGUSD won't cover it.
    public static let renewWarningSeconds: Int64 = 10 * 86_400
    public static let blockSize = 256 * 1024
    public static let maxFileBytes = 250 * 1024 * 1024

    public enum Billing: String, CaseIterable, Codable, Sendable {
        case monthly, annual

        public var seconds: Int64 { self == .annual ? 365 * 86_400 : 30 * 86_400 }
    }

    public struct Plan: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let gb: UInt64
        public let monthlyUsd: Double
        public let annualUsd: Double
        public var highlight = false
        /// The chain counts payments for this plan only from this block on.
        public var opensAtHeight: UInt64 = 0

        public var bytes: UInt64 { gb * 1_000_000_000 }
        public func priceUsd(_ billing: Billing) -> Double { billing == .annual ? annualUsd : monthlyUsd }
        /// The price in EGUSD credits, one cent each.
        public func credits(_ billing: Billing) -> UInt64 { UInt64((priceUsd(billing) * 100).rounded()) }
        public var isFree: Bool { monthlyUsd == 0 }

        public func repriced(_ price: Price) -> Plan {
            Plan(id: id, name: name, gb: gb, monthlyUsd: price.monthly, annualUsd: price.annual,
                 highlight: highlight, opensAtHeight: opensAtHeight)
        }
    }

    public struct Price: Equatable, Sendable {
        public let monthly: Double
        public let annual: Double

        public init(monthly: Double, annual: Double) {
            self.monthly = monthly
            self.annual = annual
        }
    }

    public struct Listing: Equatable, Sendable {
        public let names: Set<String>
        public let prices: [String: Price]

        public init(names: Set<String>, prices: [String: Price]) {
            self.names = names
            self.prices = prices
        }
    }

    public static let priceCutFromHeight: UInt64 = 176_000

    static let priceCuts: [String: Price] = [
        "Basic": Price(monthly: 0.59, annual: 5.90),
        "Pro": Price(monthly: 1.49, annual: 14.90),
        "Max": Price(monthly: 3.99, annual: 39.90),
    ]

    public static func priced(_ plan: Plan, at height: UInt64) -> Plan {
        guard height >= priceCutFromHeight, let cut = priceCuts[plan.name] else { return plan }
        return plan.repriced(cut)
    }

    static func knownPrices(of plan: Plan) -> [Price] {
        [Price(monthly: plan.monthlyUsd, annual: plan.annualUsd)] + (priceCuts[plan.name].map { [$0] } ?? [])
    }

    public static func current(_ plan: Plan, in open: [Plan]) -> Plan {
        open.first { $0.name == plan.name } ?? plan
    }

    /// The same plans and prices as Ego Desktop's Storage page.
    public static let plans: [Plan] = [
        Plan(id: "free", name: "Free", gb: 5, monthlyUsd: 0, annualUsd: 0),
        Plan(id: "basic", name: "Basic", gb: 50, monthlyUsd: 0.79, annualUsd: 7.90),
        Plan(id: "pro", name: "Pro", gb: 200, monthlyUsd: 1.99, annualUsd: 19.90, highlight: true),
        Plan(id: "max", name: "Max", gb: 1024, monthlyUsd: 4.99, annualUsd: 49.90),
        Plan(id: "ultra", name: "Ultra", gb: 2048, monthlyUsd: 7.99, annualUsd: 79.90, opensAtHeight: bigPlansFromHeight),
        Plan(id: "mega", name: "Mega", gb: 10240, monthlyUsd: 39.99, annualUsd: 399.90, opensAtHeight: bigPlansFromHeight),
    ]

    /// Ultra and Mega count from this block, as Ego Desktop's BIG_PLANS_FROM_HEIGHT.
    public static let bigPlansFromHeight: UInt64 = 109_635

    /// The plans on sale, given the names a gateway's storage.plans lists; a gateway
    /// that can't say leaves only the plans open from the start.
    public static func openPlans(listed names: Set<String>?, prices: [String: Price] = [:]) -> [Plan] {
        plans.filter { $0.opensAtHeight == 0 || names?.contains($0.name) == true }.map { plan in
            guard let price = prices[plan.name], knownPrices(of: plan).contains(price) else { return plan }
            return plan.repriced(price)
        }
    }

    public static func listing(_ rows: [(name: String, billing: String?, priceUsd: Double?)]) -> Listing {
        var monthly: [String: Double] = [:]
        var annual: [String: Double] = [:]
        for row in rows {
            guard let usd = row.priceUsd else { continue }
            if row.billing == Billing.monthly.rawValue { monthly[row.name] = usd }
            if row.billing == Billing.annual.rawValue { annual[row.name] = usd }
        }
        var prices: [String: Price] = [:]
        for (name, m) in monthly {
            if let a = annual[name] { prices[name] = Price(monthly: m, annual: a) }
        }
        return Listing(names: Set(rows.map(\.name)), prices: prices)
    }

    public static func openPlans(_ listing: Listing?) -> [Plan] {
        openPlans(listed: listing?.names, prices: listing?.prices ?? [:])
    }

    public struct Subscription: Equatable, Sendable {
        public let plan: Plan
        public let billing: Billing
        public let paidAt: Int64
        public let confirmed: Bool
        public let hash: String

        public var expiresAt: Int64 { paidAt + billing.seconds }
        public func active(now: Int64) -> Bool { now < expiresAt }
        public func inGrace(now: Int64) -> Bool { !active(now: now) && now < expiresAt + EgoStorage.graceSeconds }

        /// A paid plan in its last days, when a renewal it can't afford should be flagged.
        public func renewsSoon(now: Int64) -> Bool {
            confirmed && !plan.isFree && active(now: now) && now >= expiresAt - EgoStorage.renewWarningSeconds
        }

        /// The EGUSD credits missing to renew, if `credits` won't cover it.
        public func renewalShortfall(credits: UInt64, open: [Plan] = []) -> UInt64? {
            let cost = EgoStorage.current(plan, in: open).credits(billing)
            return credits < cost ? cost - credits : nil
        }
    }

    /// The memo of an EGUSD plan payment, as Ego Desktop's subscribe_storage_plan writes it.
    public static func planMemo(for plan: Plan, billing: Billing) -> String {
        "credits_pay:\(plan.credits(billing)):plan:\(plan.name):\(billing.rawValue)"
    }

    /// The memo plans paid in EGOC carried.
    public static func memo(for plan: Plan, billing: Billing) -> String {
        "Ego Storage \(plan.name) – \(billing.rawValue) (\(String(format: "$%.2f", plan.priceUsd(billing))))"
    }

    private static func paid(_ name: Substring, _ billing: Substring, height: UInt64) -> (Plan, Billing)? {
        guard let plan = plans.first(where: { !$0.isFree && $0.name == name && height >= $0.opensAtHeight }),
              let billing = Billing(rawValue: String(billing)) else { return nil }
        return (priced(plan, at: height), billing)
    }

    /// The plan a payment buys, checked as Ego Desktop's quota check does.
    static func plan(of item: HistoryItem, egocPriceMicroUsd: UInt64?) -> (Plan, Billing)? {
        let memo = item.memo ?? ""
        // A payment still waiting for a block is judged when it lands; until then it buys no space.
        let height = item.blockHeight ?? .max
        if item.txType == "credits_pay", item.to == feeSink {
            let parts = memo.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 5, parts[0] == "credits_pay", parts[2] == "plan", let credits = UInt64(parts[1]),
                  let (plan, billing) = paid(parts[3], parts[4], height: height), credits >= plan.credits(billing) else { return nil }
            return (plan, billing)
        }
        if (item.txType ?? "transfer") == "transfer", item.to == poolAddress, memo.hasPrefix("Ego Storage ") {
            let rest = memo.dropFirst("Ego Storage ".count)
            guard let space = rest.firstIndex(of: " "), let price = egocPriceMicroUsd, price > 0 else { return nil }
            let name = rest[..<space]
            let billing = rest[space...].drop { $0 == " " || $0 == "–" || $0 == "-" }.prefix { $0 != " " }
            guard let (plan, b) = paid(name, billing, height: height) else { return nil }
            let paidUsd = Double(item.amount) / 1e6 * Double(price) / 1e6
            return paidUsd >= plan.priceUsd(b) * egocPlanTolerance ? (plan, b) : nil
        }
        return nil
    }

    /// The newest valid plan payment from `address`.
    public static func subscription(in history: [HistoryItem], of address: String, egocPriceMicroUsd: UInt64?) -> Subscription? {
        let plans = history.filter { $0.from == address }.compactMap { item in
            plan(of: item, egocPriceMicroUsd: egocPriceMicroUsd).map { (item, $0) }
        }
        guard let (latest, (plan, billing)) = plans.max(by: { $0.0.timestamp < $1.0.timestamp }) else { return nil }
        return Subscription(plan: plan, billing: billing, paidAt: latest.timestamp,
                            confirmed: latest.blockHeight != nil, hash: latest.hash)
    }

    /// Space the wallet may fill: a paid plan while it runs and through its grace period, else Free.
    public static func quotaBytes(_ subscription: Subscription?, now: Int64) -> UInt64 {
        guard let s = subscription, s.confirmed, now < s.expiresAt + graceSeconds else { return freeBytes }
        return max(s.plan.bytes, freeBytes)
    }
}

public extension Transactions {
    /// Pays for a storage plan in EGUSD, as Ego Desktop does. The fee sink isn't
    /// an ordinary address, so it's named here rather than checked.
    static func storagePlan(
        key: EgoKey, plan: EgoStorage.Plan, billing: EgoStorage.Billing,
        nonce: UInt64, fee: UInt64, timestamp: Int64 = Int64(Date().timeIntervalSince1970), version: Int = 2
    ) throws -> SignedTransaction {
        guard !plan.isFree else { throw TransactionError.zeroAmount }
        return try sign(key: key, to: EgoStorage.feeSink, amount: 0, nonce: nonce, fee: fee,
                        memo: EgoStorage.planMemo(for: plan, billing: billing), txType: "credits_pay", timestamp: timestamp, version: version)
    }
}

// MARK: - Encrypted files

public enum StorageError: Error, Equatable, LocalizedError {
    case tooLarge
    case empty
    case missingBlock(String)
    case corrupt
    case badShareLink

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "Files can be up to 250 MB."
        case .empty: return "That file is empty."
        case .missingBlock: return "Part of this file isn't available yet. Try again shortly."
        case .corrupt: return "This file couldn't be decrypted. It may have been changed."
        case .badShareLink: return "That isn't an Ego share link."
        }
    }
}

/// One encrypted 256 KB piece of a file. Named after its encrypted bytes, so a
/// host can check it and learns nothing about the contents.
public struct StorageBlock: Equatable, Sendable {
    public let cid: String
    public let nonce: [UInt8]
    public let size: Int
    public let sealed: Data

    public static func cid(for sealed: Data) -> String { "egoblk1" + Hex.encode(Blake2s.hash(sealed)) }
}

/// The list of blocks that make up a file, in Ego Desktop's manifest format.
/// The file's name is left out: it stays in the owner's encrypted library.
public struct StorageManifest: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let blockCid: String
        public let nonceHex: String
        public let size: Int
        public var commR: String = ""

        enum CodingKeys: String, CodingKey {
            case blockCid = "block_cid"
            case nonceHex = "nonce_hex"
            case size
            case commR = "comm_r"
        }
    }

    public var fileName: String = ""
    public let totalSize: Int
    public let blocks: [Entry]

    enum CodingKeys: String, CodingKey {
        case fileName = "file_name"
        case totalSize = "total_size"
        case blocks
    }

    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)) ?? Data()
    }

    public var cid: String { "egomfd1" + Hex.encode(Blake2s.hash(data)) }
}

public struct EncryptedFile: Sendable {
    public let manifest: StorageManifest
    public let key: [UInt8]
    public let blocks: [StorageBlock]
    public var cid: String { manifest.cid }
}

public enum FileCrypto {
    public static func encrypt(_ plaintext: Data) throws -> EncryptedFile {
        guard !plaintext.isEmpty else { throw StorageError.empty }
        guard plaintext.count <= EgoStorage.maxFileBytes else { throw StorageError.tooLarge }
        let key = SymmetricKey(size: .bits256)
        var blocks: [StorageBlock] = []
        var offset = plaintext.startIndex
        while offset < plaintext.endIndex {
            let end = plaintext.index(offset, offsetBy: EgoStorage.blockSize, limitedBy: plaintext.endIndex) ?? plaintext.endIndex
            let chunk = plaintext[offset..<end]
            let nonce = AES.GCM.Nonce()
            let box = try AES.GCM.seal(chunk, using: key, nonce: nonce)
            var sealed = Data(box.ciphertext)
            sealed.append(box.tag)
            blocks.append(StorageBlock(cid: StorageBlock.cid(for: sealed), nonce: Array(nonce), size: chunk.count, sealed: sealed))
            offset = end
        }
        let manifest = StorageManifest(
            totalSize: plaintext.count,
            blocks: blocks.map { .init(blockCid: $0.cid, nonceHex: Hex.encode($0.nonce), size: $0.size) }
        )
        return EncryptedFile(manifest: manifest, key: key.withUnsafeBytes { Array($0) }, blocks: blocks)
    }

    /// Reassembles a file from its blocks, checking every one.
    public static func decrypt(_ manifest: StorageManifest, key: [UInt8], block: (String) throws -> Data?) throws -> Data {
        let symmetric = SymmetricKey(data: key)
        var out = Data()
        out.reserveCapacity(manifest.totalSize)
        for entry in manifest.blocks {
            guard let fetched = try block(entry.blockCid) else { throw StorageError.missingBlock(entry.blockCid) }
            let sealed = Data(fetched)
            guard StorageBlock.cid(for: sealed) == entry.blockCid, sealed.count >= 16,
                  let nonceBytes = Hex.decode(entry.nonceHex), let nonce = try? AES.GCM.Nonce(data: nonceBytes)
            else { throw StorageError.corrupt }
            let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: sealed.prefix(sealed.count - 16), tag: sealed.suffix(16))
            guard let box, let plain = try? AES.GCM.open(box, using: symmetric), plain.count == entry.size else {
                throw StorageError.corrupt
            }
            out.append(plain)
        }
        guard out.count == manifest.totalSize else { throw StorageError.corrupt }
        return out
    }
}

/// An `egoshare1` link, the format Ego Desktop's "Copy link" makes: anyone who has it can open the file.
public struct EgoShareLink: Equatable, Sendable {
    public let cid: String
    public let key: [UInt8]
    public let name: String
    public let from: String

    public init(cid: String, key: [UInt8], name: String, from: String) {
        self.cid = cid
        self.key = key
        self.name = name
        self.from = from
    }

    public var text: String {
        "egoshare1:\(cid):\(Hex.encode(key)):\(Data(name.utf8).base64EncodedString()):\(from)"
    }

    public init(parsing text: String) throws {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0] == "egoshare1", parts[1].hasPrefix("egomfd1"),
              let key = Hex.decode(String(parts[2])), key.count >= 32,
              let nameData = Data(base64Encoded: String(parts[3])),
              let name = String(data: nameData, encoding: .utf8)
        else { throw StorageError.badShareLink }
        self.init(cid: String(parts[1]), key: Array(key.prefix(32)), name: name, from: String(parts[4]))
    }
}

// MARK: - The owner's file library

public struct LibraryFile: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case photo, video, document

        public static func of(name: String) -> Kind {
            switch (name as NSString).pathExtension.lowercased() {
            case "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp", "dng", "raw": return .photo
            case "mov", "mp4", "m4v", "avi", "mkv", "webm", "3gp", "hevc": return .video
            default: return .document
            }
        }
    }

    public enum State: String, Codable, Sendable {
        /// Encrypted and kept on this iPhone until a gateway takes it.
        case waiting
        /// On the Ego network.
        case stored
    }

    public let cid: String
    public var name: String
    public let size: Int
    public let kind: Kind
    public let addedAt: Int64
    public let keyHex: String
    public let manifest: StorageManifest
    public var state: State
    /// A small JPEG preview for photos and videos, kept inside the sealed library.
    public var thumbnail: Data?

    public var id: String { cid }
    public var key: [UInt8] { Hex.decode(keyHex) ?? [] }

    public init(file: EncryptedFile, name: String, addedAt: Int64 = Int64(Date().timeIntervalSince1970)) {
        cid = file.cid
        self.name = name
        size = file.manifest.totalSize
        kind = Kind.of(name: name)
        self.addedAt = addedAt
        keyHex = Hex.encode(file.key)
        manifest = file.manifest
        state = .waiting
    }
}

/// The wallet's files: names, sizes and keys, sealed with a key derived from
/// the wallet seed so only this wallet can read it, on any device.
public struct FileLibrary {
    public private(set) var files: [LibraryFile]
    private let url: URL
    private let key: SymmetricKey

    public static func indexKey(seed: [UInt8]) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: seed),
                               info: Data("ego/storage-library/v1".utf8), outputByteCount: 32)
    }

    public init(url: URL, seed: [UInt8]) {
        self.url = url
        key = FileLibrary.indexKey(seed: seed)
        if let data = try? Data(contentsOf: url),
           let box = try? AES.GCM.SealedBox(combined: data),
           let plain = try? AES.GCM.open(box, using: key),
           let files = try? JSONDecoder().decode([LibraryFile].self, from: plain) {
            self.files = files
        } else {
            files = []
        }
    }

    public var usedBytes: UInt64 { files.reduce(0) { $0 + UInt64($1.size) } }

    public mutating func add(_ file: LibraryFile) throws {
        files.removeAll { $0.cid == file.cid }
        files.insert(file, at: 0)
        try save()
    }

    public mutating func update(_ file: LibraryFile) throws {
        guard let i = files.firstIndex(where: { $0.cid == file.cid }) else { return }
        files[i] = file
        try save()
    }

    public mutating func remove(_ cid: String) throws {
        files.removeAll { $0.cid == cid }
        try save()
    }

    private func save() throws {
        let plain = try JSONEncoder().encode(files)
        guard let sealed = try AES.GCM.seal(plain, using: key).combined else { throw StorageError.corrupt }
        #if os(iOS)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try sealed.write(to: url, options: .atomic)
        #endif
    }
}

// MARK: - Gateway calls

/// Signed storage requests: each names its owner, the file or block it's about, and the time.
public enum StorageRequest {
    public static let blockDomain = "ego/storage-block/v1"
    public static let manifestDomain = "ego/storage-manifest/v1"
    public static let deleteDomain = "ego/storage-delete/v1"

    public static func signingBytes(domain: String, owner: String, cid: String, ts: Int64) -> [UInt8] {
        Array("\(domain)\n\(owner)\n\(cid)\n\(ts)".utf8)
    }
}

extension GatewayClient {
    private struct Signed: Encodable {
        let owner: String
        let pubkey: String
        let sig: String
        let ts: Int64
        let cid: String
        var data: String?
        var manifest: String?
    }

    private func signed(_ domain: String, cid: String, key: EgoKey, now: Int64) throws -> Signed {
        let sig = try key.sign(StorageRequest.signingBytes(domain: domain, owner: key.address, cid: cid, ts: now))
        return Signed(owner: key.address, pubkey: key.wireKey, sig: Hex.encode(sig), ts: now, cid: cid)
    }

    /// Hands one encrypted block to the gateway. Sending a block it already has is harmless.
    public func putBlock(cid: String, sealed: Data, key: EgoKey, now: Int64 = Int64(Date().timeIntervalSince1970)) async throws {
        struct Stored: Decodable { let stored: Bool }
        var params = try signed(StorageRequest.blockDomain, cid: cid, key: key, now: now)
        params.data = sealed.base64EncodedString()
        let _: Stored = try await call("storage.putBlock", params, at: "storage")
    }

    /// Asks the gateway to keep the file whose blocks it now has. Returns the blocks it's still missing.
    public func putManifest(_ manifest: StorageManifest, key: EgoKey, now: Int64 = Int64(Date().timeIntervalSince1970)) async throws -> [String] {
        struct Answer: Decodable { let stored: Bool; let missing: [String]? }
        var params = try signed(StorageRequest.manifestDomain, cid: manifest.cid, key: key, now: now)
        params.manifest = manifest.data.base64EncodedString()
        let answer: Answer = try await call("storage.putManifest", params, at: "storage")
        return answer.stored ? [] : (answer.missing ?? [])
    }

    /// A block by its ID, or nil while the gateway is still fetching it from the network.
    public func getBlock(cid: String) async throws -> Data? {
        struct Answer: Decodable { let data: String?; let pending: Bool? }
        let answer: Answer = try await call("storage.getBlock", ["cid": cid], at: "storage")
        guard let data = answer.data else { return nil }
        guard let decoded = Data(base64Encoded: data) else { throw GatewayError.badResponse }
        return decoded
    }

    /// A shared file's list of blocks, rebuilt in the phone's format and checked against its ID,
    /// or nil while the network looks for it.
    public func getManifest(cid: String) async throws -> StorageManifest? {
        struct Block: Decodable {
            let blockCid: String, nonceHex: String, size: Int
            enum CodingKeys: String, CodingKey { case blockCid = "block_cid", nonceHex = "nonce_hex", size }
        }
        struct Answer: Decodable {
            let totalSize: Int?, blocks: [Block]?
            enum CodingKeys: String, CodingKey { case totalSize = "total_size", blocks }
        }
        let answer: Answer = try await call("storage.getManifest", ["cid": cid], at: "storage")
        guard let blocks = answer.blocks, let total = answer.totalSize else { return nil }
        let manifest = StorageManifest(totalSize: total, blocks: blocks.map { .init(blockCid: $0.blockCid, nonceHex: $0.nonceHex, size: $0.size) })
        guard manifest.cid == cid else { throw StorageError.corrupt }
        return manifest
    }

    /// The files this gateway holds for `owner` on the network. Only these can safely leave the iPhone.
    public func storedFiles(owner: String) async throws -> Set<String> {
        struct Answer: Decodable { let files: [String]? }
        let answer: Answer = try await call("storage.usage", ["owner": owner])
        return Set(answer.files ?? [])
    }

    /// Tells the gateway its owner no longer wants the file.
    public func deleteFile(cid: String, key: EgoKey, now: Int64 = Int64(Date().timeIntervalSince1970)) async throws {
        struct Answer: Decodable { let removed: Bool }
        let _: Answer = try await call("storage.delete", try signed(StorageRequest.deleteDomain, cid: cid, key: key, now: now))
    }
}
