import Foundation

public enum ContractCallError: Error, Equatable, LocalizedError {
    case badContract
    case badFunction
    case badArguments(String)

    static let hexRule = "Hex arguments must be pairs of 0-9 and a-f, at most 16 KB."
    static let kindRule = "Arguments must be text, a number, a list of numbers, or { hex: \"…\" }."

    public var errorDescription: String? {
        switch self {
        case .badContract: return "That is not a contract address."
        case .badFunction: return "Function names use only letters, digits and _, at most 64."
        case .badArguments(let why): return why
        }
    }
}

public struct ContractArgs: Equatable, Sendable {
    public let hex: String
    public let shown: String
    public let text: String?

    public init(hex: String, shown: String, text: String? = nil) {
        self.hex = hex
        self.shown = shown
        self.text = text
    }

    public static let empty = ContractArgs(hex: "", shown: "")
}

public struct ContractArgsView: Equatable, Sendable {
    public let fingerprints: [String]
    public let rest: String
}

public struct ContractQueryResult: Decodable, Equatable, Sendable {
    public let success: Bool
    public let returnHex: String
    public let error: String?
    public let ruUsed: UInt64?

    public init(success: Bool, returnHex: String, error: String?, ruUsed: UInt64?) {
        self.success = success
        self.returnHex = returnHex
        self.error = error
        self.ruUsed = ruUsed
    }

    public var value: UInt64 { ContractCalls.value(ofReturnHex: returnHex) }
}

public enum ContractCalls {
    public static let txType = "call"
    public static let fee: UInt64 = 600_000
    public static let maxArgBytes = 16 * 1024
    public static let maxNumbers = 64
    public static let shownTextScalars = 300
    public static let shownHexChars = 64
    public static let appFile = "/ego-app.json"
    public static let maxActivity = 1_000

    static func isLowerHexDigit(_ b: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(b)
    }

    static func isWordByte(_ b: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(b)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(b) || b == UInt8(ascii: "_")
    }

    public static func isContractAddress(_ a: String) -> Bool {
        (a.utf8.count == 40 && a.utf8.allSatisfy(isLowerHexDigit)) || (a.hasPrefix(EgoNetwork.current.prefix) && a.utf8.count <= 100)
    }

    public static func isFunctionName(_ f: String) -> Bool {
        !f.isEmpty && f.utf8.count <= 64 && f.utf8.allSatisfy(isWordByte)
    }

    public static func isArgsHex(_ h: String) -> Bool {
        h.utf8.count % 2 == 0 && h.utf8.count <= 2 * maxArgBytes && h.utf8.allSatisfy(isLowerHexDigit)
    }

    public static func memo(entrypoint: String, argsHex: String) -> String {
        "call:\(entrypoint):" + String(Blake3.hex(argsHex).prefix(16))
    }

    public static func text(_ s: String) throws -> ContractArgs {
        guard s.utf8.count <= maxArgBytes else { throw ContractCallError.badArguments("Text arguments can be at most 16 KB.") }
        var head = String.UnicodeScalarView()
        head.append(contentsOf: s.unicodeScalars.prefix(shownTextScalars))
        let shown = String(head)
        let more = shown.utf8.count < s.utf8.count ? "…" : ""
        return ContractArgs(hex: Hex.encode(Array(s.utf8)), shown: "\"\(shown)\(more)\"", text: s)
    }

    public static func numbers(_ values: [String]) throws -> ContractArgs {
        guard values.count <= maxNumbers else { throw ContractCallError.badArguments("At most 64 number arguments.") }
        var hex = ""
        var shown: [String] = []
        for raw in values {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.hasPrefix("-"), let n = UInt64(t) else {
                throw ContractCallError.badArguments("Numbers must be whole and between 0 and 18446744073709551615.")
            }
            hex += Hex.encode(n.littleEndianBytes)
            shown.append(String(n))
        }
        return ContractArgs(hex: hex, shown: shown.joined(separator: ", "))
    }

    public static func hex(_ raw: String) throws -> ContractArgs {
        var h = Substring(raw)
        while h.hasPrefix("0x") { h = h.dropFirst(2) }
        let lower = h.lowercased()
        guard isArgsHex(lower) else { throw ContractCallError.badArguments(ContractCallError.hexRule) }
        let more = lower.count > shownHexChars ? "…" : ""
        return ContractArgs(hex: lower, shown: "hex \(lower.prefix(shownHexChars))\(more)")
    }

    public static func decode(kind: String?, value: Any?) throws -> ContractArgs {
        switch kind ?? "none" {
        case "none":
            return .empty
        case "text":
            return try text(value as? String ?? "")
        case "u64":
            guard let list = value as? [Any] else { throw ContractCallError.badArguments("Number arguments must be a list.") }
            return try numbers(list.map { ($0 as? String) ?? "\($0)" })
        case "hex":
            return try hex(value as? String ?? "")
        default:
            throw ContractCallError.badArguments(ContractCallError.kindRule)
        }
    }

    public static func view(of text: String) -> ContractArgsView {
        var prints: [String] = []
        var rest: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let body = word.dropFirst("sha256:".count)
            if word.hasPrefix("sha256:"), body.utf8.count == 64, body.utf8.allSatisfy(isLowerHexDigit) {
                prints.append(word)
            } else {
                rest.append(word)
            }
        }
        return ContractArgsView(fingerprints: prints, rest: rest.joined(separator: " "))
    }

    public static func value(ofReturnHex hex: String) -> UInt64 {
        let bytes = Hex.decode(hex) ?? []
        var out: UInt64 = 0
        for (i, b) in bytes.prefix(8).enumerated() { out |= UInt64(b) << (8 * UInt64(i)) }
        return out
    }

    public static func appContract(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["contract"] as? String else { return nil }
        let c = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return isContractAddress(c) ? c : nil
    }
}

public struct SiteRateLimit: Sendable {
    public let limit: Int
    public let window: TimeInterval
    private var hits: [String: [Date]] = [:]

    public init(limit: Int, window: TimeInterval) {
        self.limit = limit
        self.window = window
    }

    public mutating func allow(_ site: String, now: Date = Date()) -> Bool {
        let recent = (hits[site] ?? []).filter { now.timeIntervalSince($0) < window }
        guard recent.count < limit else {
            hits[site] = recent
            return false
        }
        hits[site] = recent + [now]
        return true
    }
}

public enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return NSNumber(value: b)
        case .int(let i): return NSNumber(value: i)
        case .double(let d): return NSNumber(value: d)
        case .string(let s): return s
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }
}

extension GatewayClient {
    public func contractQuery(contract: String, entrypoint: String, caller: String, argsHex: String) async throws -> ContractQueryResult {
        struct Params: Encodable { let contractAddr: String; let entrypoint: String; let caller: String; let argsHex: String }
        return try await call("contract.query", Params(contractAddr: contract, entrypoint: entrypoint, caller: caller, argsHex: argsHex))
    }

    public func contractActivity(contract: String, limit: Int) async throws -> JSONValue {
        struct Params: Encodable { let contractAddr: String; let limit: Int }
        let capped = max(1, min(ContractCalls.maxActivity, limit))
        return try await call("contract.getActivity", Params(contractAddr: contract, limit: capped))
    }

    public func contractState(contract: String, prefix: String, key: String) async throws -> String? {
        struct Params: Encodable { let contractAddr: String; let prefix: String; let key: String }
        struct Answer: Decodable { let value: String? }
        let answer: Answer = try await call("contract.getState", Params(contractAddr: contract, prefix: prefix, key: key))
        return answer.value
    }
}
