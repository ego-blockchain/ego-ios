import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public enum EgoChain: String, CaseIterable, Codable, Sendable {
    case testnet
    case mainnet

    public var chainId: UInt8 { self == .mainnet ? 0 : 1 }
    public var hrp: String { self == .mainnet ? "ego" : "egot" }
    public var prefix: String { hrp + "1" }
    public var name: String { self == .mainnet ? "Mainnet" : "Testnet" }
}

public enum EgoNetwork {
    public static let mainnetLaunch: Int64 = 1_798_761_600
    public static let choiceKey = "ego.network"

    private static let lock = NSLock()
    private static var chosen: EgoChain = .testnet

    public static var current: EgoChain {
        get { lock.lock(); defer { lock.unlock() }; return chosen }
        set { lock.lock(); chosen = newValue; lock.unlock() }
    }

    public static var chainId: UInt8 { current.chainId }
    public static var hrp: String { current.hrp }

    public static func defaultChain(now: Int64 = Int64(Date().timeIntervalSince1970)) -> EgoChain {
        now >= mainnetLaunch ? .mainnet : .testnet
    }

    public static func saved(in defaults: UserDefaults = .standard) -> EgoChain {
        defaults.string(forKey: choiceKey).flatMap(EgoChain.init(rawValue:)) ?? defaultChain()
    }

    public static func system(_ name: String) -> String {
        current.prefix + name
    }

    public static func folder(in base: URL) -> URL {
        guard current == .mainnet else { return base }
        let dir = base.appendingPathComponent("Mainnet", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func key(_ name: String) -> String {
        current == .mainnet ? name + ".mainnet" : name
    }
}

public enum EgoAddress {
    private static let domain = Array("ego/addr/v1".utf8)
    private static let hybridDomain = Array("ego/addr/hybrid/v1".utf8)
    private static let version: UInt8 = 0b001
    private static let eoa: UInt8 = 0

    public static func from(publicKey: [UInt8]) -> String {
        address(publicKey: publicKey, chainId: UInt32(EgoChain.testnet.chainId), hrp: EgoChain.testnet.hrp)
    }

    public static func of(wireKey: String) -> String? {
        guard let bytes = Hex.decode(wireKey) else { return nil }
        return of(key: bytes, on: EgoNetwork.current)
    }

    public static func of(key bytes: [UInt8], on chain: EgoChain) -> String? {
        switch (chain, bytes.count) {
        case (.testnet, 32), (.testnet, 64):
            return address(publicKey: Array(bytes.prefix(32)), chainId: UInt32(chain.chainId), hrp: chain.hrp)
        case (.mainnet, 64):
            return hybrid(publicKey: Array(bytes.prefix(32)), pqHash: Array(bytes.suffix(32)), chainId: UInt32(chain.chainId), hrp: chain.hrp)
        default:
            return nil
        }
    }

    static func address(publicKey: [UInt8], chainId: UInt32, hrp: String) -> String {
        var input = domain
        input.append(contentsOf: chainId.littleEndianBytes)
        input.append(contentsOf: publicKey)
        return encode(Blake2s.hash(input), hrp: hrp)
    }

    public static func hybrid(publicKey: [UInt8], pqHash: [UInt8], chainId: UInt32, hrp: String) -> String {
        var input = hybridDomain
        input.append(contentsOf: chainId.littleEndianBytes)
        input.append(contentsOf: publicKey)
        input.append(contentsOf: pqHash)
        return encode(Blake2s.hash(input), hrp: hrp)
    }

    private static func encode(_ digest: [UInt8], hrp: String) -> String {
        var payload = [UInt8]()
        payload.append(version << 5 | eoa)
        payload.append(contentsOf: digest[0..<20])
        return Bech32m.encode(hrp: hrp, payload: payload)
    }

    public static func isValid(_ address: String) -> Bool {
        isValid(address, on: EgoNetwork.current)
    }

    public static func isValid(_ address: String, on chain: EgoChain) -> Bool {
        guard let decoded = Bech32m.decode(address) else { return false }
        return decoded.hrp == chain.hrp && decoded.payload.count == 21
    }
}

public enum EgoKeyError: Error, Equatable {
    case badSeed
}

public struct EgoKey {
    public let seed: [UInt8]
    private let signing: Curve25519.Signing.PrivateKey
    public let pqHash: [UInt8]?

    public init(seed: [UInt8]) throws {
        guard seed.count == 32 else { throw EgoKeyError.badSeed }
        self.seed = seed
        self.signing = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(seed))
        self.pqHash = (try? Dilithium.publicKey(seed: seed)).map { Blake3.hash($0) }
    }

    public static func generate() -> EgoKey {
        try! EgoKey(seed: SecureRandom.bytes(32))
    }

    public var publicKey: [UInt8] {
        Array(signing.publicKey.rawRepresentation)
    }

    public var address: String {
        address(on: EgoNetwork.current)
    }

    public func address(on chain: EgoChain) -> String {
        switch chain {
        case .testnet:
            return EgoAddress.address(publicKey: publicKey, chainId: UInt32(chain.chainId), hrp: chain.hrp)
        case .mainnet:
            guard let pqHash else { return "" }
            return EgoAddress.hybrid(publicKey: publicKey, pqHash: pqHash, chainId: UInt32(chain.chainId), hrp: chain.hrp)
        }
    }

    public var wireKey: String {
        if EgoNetwork.current == .mainnet, let pqHash {
            return Hex.encode(publicKey + pqHash)
        }
        return Hex.encode(publicKey)
    }

    public var phrase: [String] {
        Mnemonic.words(for: seed)
    }

    public func sign(_ message: [UInt8]) throws -> [UInt8] {
        Array(try signing.signature(for: Data(message)))
    }

    public static func verify(signature: [UInt8], message: [UInt8], publicKey: [UInt8]) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: Data(publicKey)) else { return false }
        return key.isValidSignature(Data(signature), for: Data(message))
    }
}

public enum SignedMessage {
    public static let prefix = "\u{19}Ego Signed Message:\n"

    public static func bytes(for message: [UInt8]) -> [UInt8] {
        Array("\(prefix)\(message.count)\n".utf8) + message
    }

    public static func sign(_ message: [UInt8], with key: EgoKey) throws -> [UInt8] {
        try key.sign(bytes(for: message))
    }
}
