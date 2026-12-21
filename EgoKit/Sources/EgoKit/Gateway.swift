import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public struct Gateway: Codable, Equatable, Hashable {
    public let endpoint: URL
    public let certSha256: String?
    public let node: String

    public init(endpoint: URL, certSha256: String?, node: String) {
        self.endpoint = endpoint
        self.certSha256 = certSha256
        self.node = node
    }

    enum CodingKeys: String, CodingKey {
        case endpoint, node
        case certSha256 = "cert_sha256"
    }
}

public enum GatewayError: Error, Equatable, LocalizedError {
    case unreachable(String)
    case http(Int)
    case rpc(Int, String)
    case badResponse
    /// A gateway asked for more than any real fee: refused before anything is signed.
    case feeTooHigh(UInt64)
    case wrongChain(Int)

    public var errorDescription: String? {
        switch self {
        case .wrongChain(let id):
            return "This gateway runs \(id == 0 ? "the mainnet" : "the testnet"), but the app is set to \(EgoNetwork.current.name). Nothing was sent."
        case .feeTooHigh(let fee):
            return "The gateway asked for a network fee of \(Double(fee) / 1_000_000) EGOC, far above normal, so nothing was sent."
        case .unreachable(let why): return "Couldn't reach the Ego network: \(why)"
        case .http(let code): return "The gateway answered with HTTP \(code)."
        case .rpc(_, let message): return message
        case .badResponse: return "The gateway sent an answer the app doesn't understand."
        }
    }
}

public struct Balance: Decodable, Equatable, Sendable {
    public let uegoc: UInt64
    public let height: UInt64?

    public init(uegoc: UInt64, height: UInt64? = nil) {
        self.uegoc = uegoc
        self.height = height
    }
}

public enum SecondOpinion {
    public static func disagree(_ a: Balance?, _ b: Balance?) -> Bool {
        guard let a, let b, let ha = a.height, let hb = b.height, ha == hb else { return false }
        return a.uegoc != b.uegoc
    }

    public static func confirmations(of hash: String, in answers: [HistoryItem?]) -> (count: Int, height: UInt64?) {
        let inBlock = answers.compactMap { $0 }.filter { $0.hash == hash && $0.blockHeight != nil }
        return (inBlock.count, inBlock.compactMap { $0.blockHeight }.min())
    }
}

public struct NonceInfo: Decodable, Equatable {
    /// The chain's own fee ceiling (5 EGOC). Real fees run 0.001 to 0.01 EGOC, so a gateway
    /// asking more is wrong or hostile, such as a fake gateway on the same Wi-Fi.
    public static let maxFeeUegoc: UInt64 = 5_000_000

    public let lastConfirmed: UInt64
    public let next: UInt64
    public let feeUegoc: UInt64
    /// The signing format the node wants. Nodes from before version 3 don't send it.
    public let txVersion: Int
    public var chainId: Int?

    enum CodingKeys: String, CodingKey {
        case next
        case lastConfirmed = "last_confirmed"
        case feeUegoc = "fee_uegoc"
        case txVersion = "tx_version"
        case chainId = "chain_id"
    }

    public init(lastConfirmed: UInt64, next: UInt64, feeUegoc: UInt64, txVersion: Int = 2) {
        self.lastConfirmed = lastConfirmed
        self.next = next
        self.feeUegoc = feeUegoc
        self.txVersion = txVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastConfirmed = try c.decode(UInt64.self, forKey: .lastConfirmed)
        next = try c.decode(UInt64.self, forKey: .next)
        feeUegoc = try c.decode(UInt64.self, forKey: .feeUegoc)
        txVersion = try c.decodeIfPresent(Int.self, forKey: .txVersion) ?? 2
        chainId = try c.decodeIfPresent(Int.self, forKey: .chainId)
    }
}

public struct SubmitResult: Decodable, Equatable {
    public let txHash: String

    enum CodingKeys: String, CodingKey { case txHash = "tx_hash" }
}

public struct HistoryItem: Codable, Equatable, Identifiable, Sendable {
    public let hash: String
    public let from: String
    public let to: String
    public let amount: UInt64
    public let timestamp: Int64
    public let memo: String?
    public let txType: String?
    public let blockHeight: UInt64?
    public let feeUegoc: UInt64?

    public var id: String { hash }

    public init(hash: String, from: String, to: String, amount: UInt64, timestamp: Int64, memo: String?,
                txType: String?, blockHeight: UInt64?, feeUegoc: UInt64?) {
        self.hash = hash
        self.from = from
        self.to = to
        self.amount = amount
        self.timestamp = timestamp
        self.memo = memo
        self.txType = txType
        self.blockHeight = blockHeight
        self.feeUegoc = feeUegoc
    }

    enum CodingKeys: String, CodingKey {
        case hash, from, to, amount, timestamp, memo
        case txType = "tx_type"
        case blockHeight = "block_height"
        case feeUegoc = "fee_uegoc"
    }
}

public struct StorageCapacity: Decodable, Equatable {
    public let providers: Int
    public let freeBytes: UInt64
    public let updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case providers
        case freeBytes = "free_bytes"
        case updatedAt = "updated_at"
    }
}

struct RPCRequest<P: Encodable>: Encodable {
    let jsonrpc = "2.0"
    let id: Int
    let method: String
    let params: P
}

struct RPCErrorBody: Decodable {
    let code: Int
    let message: String
}

struct RPCEnvelope<R: Decodable>: Decodable {
    let result: R?
    let error: RPCErrorBody?
}

struct Empty: Codable {}

public final class GatewayClient: @unchecked Sendable {
    public let gateway: Gateway
    private let session: URLSession
    private let timeout: TimeInterval
    private var nextId = 1
    private let lock = NSLock()

    public init(gateway: Gateway, timeout: TimeInterval = 20) {
        self.gateway = gateway
        self.timeout = timeout
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        self.session = URLSession(configuration: config)
    }

    private func requestId() -> Int {
        lock.lock()
        defer { lock.unlock() }
        nextId += 1
        return nextId
    }

    /// Calls `method`; `path` picks another endpoint on the same gateway, such as "storage" for whole blocks.
    public func call<P: Encodable, R: Decodable>(_ method: String, _ params: P, as: R.Type = R.self, at path: String? = nil) async throws -> R {
        let url = path.map { gateway.endpoint.deletingLastPathComponent().appendingPathComponent($0) } ?? gateway.endpoint
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(RPCRequest(id: requestId(), method: method, params: params))
        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse else { throw GatewayError.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw GatewayError.http(http.statusCode) }
        guard let envelope = try? JSONDecoder().decode(RPCEnvelope<R>.self, from: data) else { throw GatewayError.badResponse }
        if let error = envelope.error { throw GatewayError.rpc(error.code, error.message) }
        if let result = envelope.result { return result }
        if let nothing = try? JSONDecoder().decode(R.self, from: Data("null".utf8)) { return nothing }
        throw GatewayError.badResponse
    }

    func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GatewayError.badResponse
        }
        return data
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        #if canImport(Network)
        if let pin = gateway.certSha256 {
            return try await PinnedHTTP.send(request, pin: pin, timeout: timeout)
        }
        #endif
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: GatewayError.unreachable(error.localizedDescription))
                } else if let data, let response {
                    continuation.resume(returning: (data, response))
                } else {
                    continuation.resume(throwing: GatewayError.badResponse)
                }
            }
            task.resume()
        }
    }

    public func balance(of address: String) async throws -> Balance {
        try await call("wallet.getBalance", ["address": address])
    }

    public func nonce(of address: String) async throws -> NonceInfo {
        let info: NonceInfo = try await call("wallet.getNonce", ["address": address])
        guard info.feeUegoc <= NonceInfo.maxFeeUegoc else { throw GatewayError.feeTooHigh(info.feeUegoc) }
        if let id = info.chainId, id != Int(EgoNetwork.chainId) { throw GatewayError.wrongChain(id) }
        return info
    }

    /// The newest transactions of `address`. With `kind` ("sent", "received" or "rewards"),
    /// only those; a gateway too old to filter ignores it and sends everything.
    public func history(of address: String, limit: Int = 50, kind: String? = nil) async throws -> [HistoryItem] {
        struct Params: Encodable { let address: String; let limit: Int; let kind: String? }
        let items: [HistoryItem]? = try await call("wallet.getTransactionHistory", Params(address: address, limit: limit, kind: kind))
        return items ?? []
    }

    public func submit(_ tx: SignedTransaction) async throws -> SubmitResult {
        try await call("tx.submit", ["tx": tx])
    }

    public func transaction(hash: String) async throws -> HistoryItem? {
        try await call("wallet.getTransaction", ["hash": hash])
    }

    public func isConfirmed(hash: String) async throws -> Bool {
        struct Found: Decodable { let hash: String; let status: String? }
        let found: Found? = try await call("wallet.getTransaction", ["hash": hash])
        return found?.hash == hash
    }

    /// The storage plans this gateway sells now and their prices (Ultra and Mega only from their block).
    public func storagePlanList() async throws -> EgoStorage.Listing {
        struct Listed: Decodable {
            let name: String
            let billing: String?
            let priceUsd: Double?
            enum CodingKeys: String, CodingKey { case name, billing, priceUsd = "price_usd" }
        }
        struct Plans: Decodable { let plans: [Listed] }
        let answer: Plans = try await call("storage.plans", Empty())
        return EgoStorage.listing(answer.plans.map { ($0.name, $0.billing, $0.priceUsd) })
    }

    public func storageCapacity() async throws -> StorageCapacity {
        try await call("storage.capacity", Empty())
    }
}

public enum CertificatePin {
    public static func sha256(of der: [UInt8]) -> String {
        Hex.encode(Array(SHA256.hash(data: Data(der))))
    }
}
