import CryptoKit
import Foundation

public enum CoverageMap {
    public static let domain = "ego/coverage/v1"
    public static let reach = 8

    public struct Cell: Hashable, Sendable {
        public let lat: Int
        public let lon: Int

        public init(lat: Int, lon: Int) {
            self.lat = lat
            self.lon = lon
        }

        public init?(latitude: Double, longitude: Double) {
            guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
            lat = min(max(Int((latitude * 100).rounded(.down)), -9_000), 8_999)
            lon = min(max(Int((longitude * 100).rounded(.down)), -18_000), 17_999)
        }

        public var list: [Int] { [lat, lon] }
    }

    public struct Report: Codable, Equatable, Sendable {
        public let cell: [Int]
        public let day: Int64
        public let net: String
        public let dbm: Int?
        public let os: String
        public let tag: String

        public init(cell: [Int], day: Int64, net: String, dbm: Int? = nil, os: String, tag: String) {
            self.cell = cell
            self.day = day
            self.net = net
            self.dbm = dbm
            self.os = os
            self.tag = tag
        }
    }

    public struct Area: Decodable, Equatable, Sendable {
        public let cell: [Int]
        public let net: String
        public let dbm: Int?
        public let phones: Int
        public let day: Int64
    }

    public struct Receipt: Decodable, Equatable, Sendable {
        public let new: Int
        public let refused: Int
    }

    struct Areas: Decodable { let cells: [Area] }

    public enum Quality: CaseIterable, Sendable { case strong, good, weak, poor, unknown }

    public static func day(of now: Date) -> Int64 {
        Int64((now.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    public static func tag(secret: [UInt8], day: Int64, cell: Cell) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(domain)\n\(day)\n\(cell.lat)\n\(cell.lon)".utf8), using: SymmetricKey(data: secret))
        return Hex.encode(Array(mac).prefix(16))
    }

    public static func rank(_ net: String) -> Int {
        switch net {
        case "5g": 4
        case "4g": 3
        case "3g": 2
        case "2g": 1
        default: 0
        }
    }

    public static func quality(_ dbm: Int?) -> Quality {
        guard let dbm else { return .unknown }
        if dbm >= -90 { return .strong }
        if dbm >= -105 { return .good }
        return dbm >= -115 ? .weak : .poor
    }

    public static func mark(day: Int64, cell: Cell) -> String { "\(day)/\(cell.lat)/\(cell.lon)" }

    public static func due(_ sent: [String: Int], day: Int64, cell: Cell, net: String) -> Bool {
        rank(net) > (sent[mark(day: day, cell: cell)] ?? 0)
    }

    public static func noted(_ sent: [String: Int], day: Int64, cell: Cell, net: String) -> [String: Int] {
        var kept = sent.filter { $0.key.hasPrefix("\(day)/") }
        kept[mark(day: day, cell: cell)] = rank(net)
        return kept
    }
}

extension GatewayClient {
    public func reportCoverage(_ report: CoverageMap.Report) async throws -> CoverageMap.Receipt {
        try await call("coverage.report", ["reports": [report]])
    }

    public func coverage(around center: CoverageMap.Cell, reach: Int = CoverageMap.reach) async throws -> [CoverageMap.Area] {
        let found: CoverageMap.Areas = try await call("coverage.cells", [
            "south": center.lat - reach, "north": center.lat + reach, "west": center.lon - reach, "east": center.lon + reach,
        ])
        return found.cells
    }
}
