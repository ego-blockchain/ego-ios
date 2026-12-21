import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum Buy {
    public static let saleWallet = "ego1yqnfqyw4ym58994rc9a6r3x80xd9gdmmz5vjsqle"
    public static let txType = "sale_claim"
    static let voucherDomain = "ego/sale-voucher/v1"

    public enum Failure: Error, Equatable, LocalizedError {
        case service(String)
        case closed
        case wrongSaleWallet
        case badVoucher(String)

        public var errorDescription: String? {
            switch self {
            case .service(let why): return why
            case .closed: return "Buy opens with the Ego mainnet on January 1, 2027."
            case .wrongSaleWallet: return "The payment server's sale wallet is not the one the mainnet pays from, so buying is stopped to keep your money safe."
            case .badVoucher(let why): return "The payment server sent a receipt the mainnet would refuse: \(why)."
            }
        }
    }

    public struct Tier: Decodable, Equatable, Sendable {
        public let label: String
        public let priceUsd: Double?

        enum CodingKeys: String, CodingKey {
            case label
            case priceUsd = "price_usd"
        }
    }

    public struct Config: Decodable, Equatable, Sendable {
        public let saleWallet: String
        public let priceUsd: Double
        public let tierLabel: String
        public let launchUsd: Double
        public let availableEgoc: Double
        public let minUsd: Double
        public let maxUsd: Double
        public let open: Bool
        public let opensAt: Int64
        public let card: Bool
        public let crypto: Bool

        enum CodingKeys: String, CodingKey {
            case open, card, crypto
            case saleWallet = "sale_wallet"
            case priceUsd = "price_usd"
            case tierLabel = "tier_label"
            case launchUsd = "launch_usd"
            case availableEgoc = "available_egoc"
            case minUsd = "min_usd"
            case maxUsd = "max_usd"
            case opensAt = "opens_at"
        }
    }

    public struct Voucher: Codable, Equatable, Sendable {
        public let id: String
        public let to: String
        public let amount: UInt64
        public let ed25519Pubkey: String
        public let dilithiumPubkey: String
        public let ed25519Signature: String
        public let dilithiumSignature: String

        enum CodingKeys: String, CodingKey {
            case id, to, amount
            case ed25519Pubkey = "ed25519_pubkey"
            case dilithiumPubkey = "dilithium_pubkey"
            case ed25519Signature = "ed25519_signature"
            case dilithiumSignature = "dilithium_signature"
        }
    }

    public struct Purchase: Codable, Equatable, Identifiable, Sendable {
        public var id: String { paymentId }
        public let paymentId: String
        public let method: String
        public let address: String
        public var usd: Double
        public var egocMicro: UInt64
        public let created: Int64
        public var status: String
        public var checkoutURL: String = ""
        public var depositAddress: String = ""
        public var depositExtraId: String = ""
        public var payCoin: String = ""
        public var payAmount: Double = 0
        public var voucher: Voucher?
        public var claimTx: String = ""
        public var claimSentAt: Int64 = 0

        public var received: Bool { status == "received" }
    }

    public static func voucherMessage(chainId: UInt8, sale: String, id: String, to: String, amount: UInt64) -> [UInt8] {
        Array("\(voucherDomain)\n\(chainId)\n\(sale)\n\(id)\n\(to)\n\(amount)".utf8)
    }

    public static func problem(with v: Voucher, for purchase: Purchase, sale: String = saleWallet) -> String? {
        guard v.id.count == 64, v.id.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return "its id is not 64 lowercase hex characters" }
        guard v.to == purchase.address else { return "it pays another wallet" }
        guard v.amount > 0, v.amount <= purchase.egocMicro else { return "its amount does not match the purchase" }
        guard let ed = Hex.decode(v.ed25519Pubkey), ed.count == 32,
              let dil = Hex.decode(v.dilithiumPubkey), !dil.isEmpty,
              let sig = Hex.decode(v.ed25519Signature), sig.count == 64
        else { return "its keys or signature are unreadable" }
        let chain = EgoChain.mainnet
        guard EgoAddress.hybrid(publicKey: ed, pqHash: Blake3.hash(dil), chainId: UInt32(chain.chainId), hrp: chain.hrp) == sale else {
            return "it is not signed by the sale wallet"
        }
        let message = voucherMessage(chainId: chain.chainId, sale: sale, id: v.id, to: v.to, amount: v.amount)
        guard EgoKey.verify(signature: sig, message: message, publicKey: ed) else { return "its signature does not verify" }
        return nil
    }

    public static func claim(key: EgoKey, voucher: Voucher, nonce: UInt64, timestamp: Int64 = Int64(Date().timeIntervalSince1970)) throws -> SignedTransaction {
        guard EgoNetwork.current == .mainnet else { throw Failure.closed }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let args = String(data: try encoder.encode(voucher), encoding: .utf8) else { throw Failure.badVoucher("it cannot be written") }
        var tx = try Transactions.sign(key: key, to: saleWallet, amount: 0, nonce: nonce, fee: 0, memo: "", txType: txType, timestamp: timestamp, version: 3)
        tx.callArgs = args
        return tx
    }

    public static func config(session: URLSession = .shared) async throws -> Config {
        guard EgoNetwork.current == .mainnet else { throw Failure.closed }
        let cfg: Config = try decode(try await request("GET", "/buy/config", body: nil, session: session))
        guard cfg.saleWallet == saleWallet else { throw Failure.wrongSaleWallet }
        return cfg
    }

    public static func card(usd: Double, address: String, session: URLSession = .shared) async throws -> Purchase {
        struct Answer: Decodable {
            let paymentId: String
            let checkoutUrl: String
            let egocMicro: String
            let usd: Double?
            enum CodingKeys: String, CodingKey {
                case usd
                case paymentId = "payment_id"
                case checkoutUrl = "checkout_url"
                case egocMicro = "egoc_micro"
            }
        }
        let a: Answer = try decode(try await request("POST", "/buy/card", body: ["usd": usd, "address": address], session: session))
        guard !a.paymentId.isEmpty, !a.checkoutUrl.isEmpty else { throw Failure.service("The payment server did not open a checkout.") }
        var p = Purchase(paymentId: a.paymentId, method: "card", address: address, usd: a.usd ?? usd,
                         egocMicro: UInt64(a.egocMicro) ?? 0, created: Int64(Date().timeIntervalSince1970), status: "pending")
        p.checkoutURL = a.checkoutUrl
        return p
    }

    public static func crypto(coin: String, amount: Double, address: String, session: URLSession = .shared) async throws -> Purchase {
        struct Answer: Decodable {
            let paymentId: String
            let depositAddress: String
            let depositExtraId: String?
            let egocMicro: String
            let usd: Double?
            enum CodingKeys: String, CodingKey {
                case usd
                case paymentId = "payment_id"
                case depositAddress = "deposit_address"
                case depositExtraId = "deposit_extra_id"
                case egocMicro = "egoc_micro"
            }
        }
        let body: [String: Any] = ["coin": coin.lowercased(), "amount": amount, "address": address]
        let a: Answer = try decode(try await request("POST", "/buy/crypto", body: body, session: session))
        guard !a.paymentId.isEmpty, !a.depositAddress.isEmpty else { throw Failure.service("The payment server did not give a deposit address.") }
        var p = Purchase(paymentId: a.paymentId, method: "crypto", address: address, usd: a.usd ?? 0,
                         egocMicro: UInt64(a.egocMicro) ?? 0, created: Int64(Date().timeIntervalSince1970), status: "pending")
        p.depositAddress = a.depositAddress
        p.depositExtraId = a.depositExtraId ?? ""
        p.payCoin = coin.uppercased()
        p.payAmount = amount
        return p
    }

    public static func refresh(_ purchase: Purchase, session: URLSession = .shared) async throws -> Purchase {
        guard purchase.voucher == nil else { return purchase }
        struct Answer: Decodable { let status: String?; let voucher: Voucher? }
        let path = "/buy/status/" + (purchase.paymentId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        let a: Answer = try decode(try await request("GET", path, body: nil, session: session))
        var p = purchase
        if let status = a.status { p.status = status }
        if let v = a.voucher {
            if let why = problem(with: v, for: p) { throw Failure.badVoucher(why) }
            p.egocMicro = v.amount
            p.voucher = v
            p.status = "paid"
        }
        return p
    }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let error = object["error"] as? String {
            throw Failure.service(error)
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.service("The payment server sent an answer the app doesn't understand.") }
    }

    static func request(_ method: String, _ path: String, body: [String: Any]?, session: URLSession) async throws -> Data {
        guard let url = URL(string: Presale.service + path) else { throw Failure.service("Bad address") }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = method
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, _) = try await session.data(for: req)
        return data
    }
}

public final class BuyBook {
    private let url: URL
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
    }

    public func all() -> [Buy.Purchase] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    public func save(_ purchase: Buy.Purchase) {
        lock.lock(); defer { lock.unlock() }
        var list = read()
        if let i = list.firstIndex(where: { $0.paymentId == purchase.paymentId }) {
            list[i] = purchase
        } else {
            list.append(purchase)
        }
        list.sort { $0.created > $1.created }
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func read() -> [Buy.Purchase] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Buy.Purchase].self, from: data)) ?? []
    }
}
