import Foundation

public struct NodeSighting: Decodable, Equatable, Sendable {
    public var address: String
    public var now: Int64
    public var lastSeen: Int64?
    public var version: String?
    public var watchingSince: Int64
    public var listening: Bool
    public var lastCheckin: Int64?
    public var blocks24h: UInt64
    public var blocks7d: UInt64
    public var lastBlockHeight: UInt64?
    public var lastBlockAt: Int64?

    enum CodingKeys: String, CodingKey {
        case address, now, version, listening
        case lastSeen = "last_seen"
        case watchingSince = "watching_since"
        case lastCheckin = "last_checkin"
        case blocks24h = "blocks_24h"
        case blocks7d = "blocks_7d"
        case lastBlockHeight = "last_block_height"
        case lastBlockAt = "last_block_at"
    }

    public init(address: String, now: Int64, lastSeen: Int64? = nil, version: String? = nil, watchingSince: Int64 = 0,
                listening: Bool = false, lastCheckin: Int64? = nil, blocks24h: UInt64 = 0, blocks7d: UInt64 = 0,
                lastBlockHeight: UInt64? = nil, lastBlockAt: Int64? = nil) {
        self.address = address
        self.now = now
        self.lastSeen = lastSeen
        self.version = version
        self.watchingSince = watchingSince
        self.listening = listening
        self.lastCheckin = lastCheckin
        self.blocks24h = blocks24h
        self.blocks7d = blocks7d
        self.lastBlockHeight = lastBlockHeight
        self.lastBlockAt = lastBlockAt
    }

    public var quietFor: Int64? {
        [lastSeen, lastCheckin, lastBlockAt].compactMap { $0 }.max().map { max(0, now - $0) }
    }

    public var canTellOffline: Bool {
        listening && watchingSince > 0 && now - watchingSince >= NodeWatch.offlineAfter
    }
}

public enum NodeWatch {
    public static let onlineWithin: Int64 = 600
    public static let offlineAfter: Int64 = 1_800
    public static let sources = 5
    static let witnesses = 2

    public enum Verdict: Equatable, Sendable { case online, offline, unknown }

    public struct Summary: Equatable, Sendable {
        public let quietFor: Int64?
        public let version: String?
        public let blocks24h: UInt64
        public let blocks7d: UInt64
        public let lastBlockHeight: UInt64?
        public let lastBlockAgo: Int64?
        public let verdict: Verdict

        public var online: Bool { quietFor.map { $0 < NodeWatch.onlineWithin } ?? false }
        public var known: Bool { quietFor != nil || blocks7d > 0 }
    }

    public struct Book: Codable, Equatable, Sendable {
        public var lastOnline: Int64
        public var alerted: Bool

        public init(lastOnline: Int64 = 0, alerted: Bool = false) {
            self.lastOnline = lastOnline
            self.alerted = alerted
        }
    }

    public static func summary(_ answers: [NodeSighting]) -> Summary? {
        guard let blocks = answers.max(by: {
            ($0.lastBlockHeight ?? 0, $0.blocks7d) < ($1.lastBlockHeight ?? 0, $1.blocks7d)
        }) else { return nil }
        let quiet = answers.compactMap(\.quietFor).min()
        let verdict: Verdict
        if let quiet, quiet < offlineAfter {
            verdict = .online
        } else if answers.filter(\.canTellOffline).count >= witnesses {
            verdict = .offline
        } else {
            verdict = .unknown
        }
        return Summary(
            quietFor: quiet,
            version: answers.filter { $0.version != nil }.max { ($0.lastSeen ?? 0) < ($1.lastSeen ?? 0) }?.version,
            blocks24h: blocks.blocks24h,
            blocks7d: blocks.blocks7d,
            lastBlockHeight: blocks.lastBlockHeight,
            lastBlockAgo: blocks.lastBlockAt.map { max(0, blocks.now - $0) },
            verdict: verdict
        )
    }

    public static func note(_ book: Book, _ summary: Summary, now: Int64) -> (book: Book, alert: Bool) {
        switch summary.verdict {
        case .online:
            return (Book(lastOnline: now - (summary.quietFor ?? 0)), false)
        case .offline:
            guard book.lastOnline > 0, !book.alerted else { return (book, false) }
            return (Book(lastOnline: book.lastOnline, alerted: true), true)
        case .unknown:
            return (book, false)
        }
    }

    public static func ask(_ clients: [GatewayClient], address: String) async -> Summary? {
        var answers: [NodeSighting] = []
        await withTaskGroup(of: NodeSighting?.self) { group in
            for client in clients.prefix(sources) {
                group.addTask { try? await client.nodeStatus(of: address) }
            }
            for await answer in group {
                if let answer, answer.address == address { answers.append(answer) }
            }
        }
        return summary(answers)
    }
}

extension GatewayClient {
    public func nodeStatus(of address: String) async throws -> NodeSighting {
        try await call("node.status", ["address": address])
    }
}
