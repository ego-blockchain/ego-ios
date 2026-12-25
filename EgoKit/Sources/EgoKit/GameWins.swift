import Foundation

/// Node Link wins kept on the phone until they go to the chain together in one claim.
public enum GameWins {
    public static let maxPerClaim = 20
    public static let idleSeconds: Int64 = 60
    public static let resendSeconds: Int64 = 600
    static let daySeconds: Int64 = 86_400
    static let graceSeconds: Int64 = 600
    static let dayEndSeconds: Int64 = 300

    public struct Win: Codable, Equatable, Sendable {
        public let net: String
        public let address: String
        public let day: Int
        public let level: Int
        public let moves: [Int]
        public let points: Int
        public let stars: Int
        public let at: Int64
        public var sentAt: Int64
        /// The claim that carries this win also starts a new wallet.
        public var starts: Bool

        public init(net: String, address: String, day: Int, level: Int, moves: [Int], points: Int, stars: Int, at: Int64, sentAt: Int64 = 0, starts: Bool = false) {
            self.net = net
            self.address = address
            self.day = day
            self.level = level
            self.moves = moves
            self.points = points
            self.stars = stars
            self.at = at
            self.sentAt = sentAt
            self.starts = starts
        }

        func sameLevel(_ other: Win) -> Bool {
            net == other.net && address == other.address && day == other.day && level == other.level
        }
    }

    public static func add(_ win: Win, to wins: [Win]) -> [Win] {
        if wins.contains(where: { $0.sameLevel(win) && $0.points >= win.points }) { return wins }
        return wins.filter { !$0.sameLevel(win) } + [win]
    }

    /// Drops the wins the chain already counts and those of days that are over.
    public static func prune(_ wins: [Win], view: GameChain.View, now: Int64) -> [Win] {
        let today = Int(now / daySeconds)
        return wins.filter { w in
            if w.day == today { return w.day != view.day || (view.dayInfo.me?.levels[String(w.level)]?.points ?? -1) < w.points }
            return w.day == today - 1 && now % daySeconds < graceSeconds
        }
    }

    public static func unsent(_ wins: [Win], now: Int64) -> [Win] {
        wins.filter { $0.sentAt == 0 || now - $0.sentAt >= resendSeconds }
    }

    /// Whether saved wins should go out now. `clockRunning` is false while the wallet's 24 hours
    /// haven't started: they start with its first claim, so that one doesn't wait.
    public static func due(_ wins: [Win], clockRunning: Bool, now: Int64) -> Bool {
        let list = unsent(wins, now: now)
        guard let last = list.map(\.at).max() else { return false }
        return !clockRunning
            || list.count >= maxPerClaim
            || now - last >= idleSeconds
            || daySeconds - now % daySeconds <= dayEndSeconds
            || list.contains { $0.day < Int(now / daySeconds) }
    }

    public static func nextClaim(_ wins: [Win], now: Int64) -> [Win] {
        let list = unsent(wins, now: now)
        guard let day = list.map(\.day).min() else { return [] }
        return Array(list.filter { $0.day == day }.prefix(maxPerClaim))
    }

    public static func body(_ wins: [Win]) -> String {
        let list = wins.map { "{\"level\":\($0.level),\"moves\":\"\(Data($0.moves.map { UInt8(clamping: $0) }).base64EncodedString())\"}" }
        return "{\"game\":\"batch\",\"day\":\(wins.first?.day ?? 0),\"wins\":[\(list.joined(separator: ","))]}"
    }

    public static func mark(_ wins: [Win], sent: [Win], at: Int64) -> [Win] {
        wins.map { w in
            guard sent.contains(where: { $0.sameLevel(w) && $0.points == w.points }) else { return w }
            var next = w
            next.sentAt = at
            return next
        }
    }

    /// The chain's answer with this phone's saved wins already counted.
    public static func layOver(_ view: GameChain.View, wins: [Win], balance: UInt64?) -> GameChain.View {
        let mine = wins.filter { $0.day == view.day }
        var v = view
        if mine.contains(where: \.starts), v.dayInfo.me?.started != true { v = GameChain.withStart(v) }
        for w in mine {
            v.dayInfo.me = GameChain.project(view: v, level: w.level, points: w.points, stars: w.stars, taps: w.moves.count, balance: balance).me
        }
        return v
    }
}

public final class GameWinStore {
    private let url: URL
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
    }

    public var isEmpty: Bool { all().isEmpty }

    public func all() -> [GameWins.Win] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    public func of(net: String, address: String) -> [GameWins.Win] {
        all().filter { $0.net == net && $0.address == address }
    }

    @discardableResult
    public func change(_ edit: ([GameWins.Win]) -> [GameWins.Win]) -> [GameWins.Win] {
        lock.lock(); defer { lock.unlock() }
        let before = read()
        let after = edit(before)
        if after != before {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(after).write(to: url, options: .atomic)
        }
        return after
    }

    private func read() -> [GameWins.Win] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GameWins.Win].self, from: data)) ?? []
    }
}
