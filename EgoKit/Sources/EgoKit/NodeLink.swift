import Foundation

public enum NodeLink {
    public struct Level: Codable, Equatable, Sendable {
        public let id: Int
        public let w: Int
        public let h: Int
        public let hub: Int
        public let tiles: [Int]
        public let par: Int

        public init(id: Int, w: Int, h: Int, hub: Int, tiles: [Int], par: Int) {
            self.id = id
            self.w = w
            self.h = h
            self.hub = hub
            self.tiles = tiles
            self.par = par
        }
    }

    public struct Score: Codable, Equatable, Sendable {
        public let points: Int
        public let stars: Int
        public let taps: Int
    }

    public struct Payout: Codable, Equatable, Sendable, Identifiable {
        public let day: Int
        public let level: Int?
        /// "nodelink" or "hop"; missing from older servers, which only had Node Link.
        public var game: String? = nil
        public let points: Int
        public let uegoc: UInt64
        public let status: String
        public let hash: String?
        public var id: String { "\(day)-\(game ?? "")-\(level ?? -1)-\(points)-\(uegoc)-\(hash ?? status)" }
        public var isHop: Bool { game == "hop" }
    }

    public struct Granted: Codable, Equatable, Sendable {
        public let uegoc: UInt64
        public let status: String
    }

    public struct Start: Codable, Equatable, Sendable {
        public let capUegoc: UInt64
        public let leftUegoc: UInt64

        enum CodingKeys: String, CodingKey {
            case capUegoc = "cap_uegoc"
            case leftUegoc = "left_uegoc"
        }
    }

    public struct StartOffer: Codable, Equatable, Sendable {
        public let on: Bool
        public let capUegoc: UInt64
        public let earlyLeft: Int

        enum CodingKeys: String, CodingKey {
            case on
            case capUegoc = "cap_uegoc"
            case earlyLeft = "early_left"
        }
    }

    public struct StartAnswer: Codable, Equatable, Sendable {
        public let start: String
        public var me: Me? = nil
        public var pass: String? = nil

        public var refusal: String? {
            switch start {
            case "ok": nil
            case "device_used": "This iPhone already started 3 wallets."
            default: "This iPhone could not be checked."
            }
        }
    }

    public struct Me: Codable, Equatable, Sendable {
        public let address: String
        public let rank: Int?
        public let points: Int
        public let streak: Int
        public let bonusPct: Int
        public let estUegoc: UInt64
        public let earnedUegoc: UInt64?
        public let capLeftUegoc: UInt64?
        public let levels: [String: Score]
        public let history: [Payout]
        public var capUegoc: UInt64? = nil
        public var start: Start? = nil
        public var started: Bool? = nil
        public var holdUntil: Int64? = nil
        public var held: Bool? = nil
        public var waitingUegoc: UInt64? = nil
        public var reached: Int? = nil

        public var earned: UInt64 { earnedUegoc ?? estUegoc }

        enum CodingKeys: String, CodingKey {
            case address, rank, points, streak, levels, history, start, started, held, reached
            case waitingUegoc = "waiting_uegoc"
            case holdUntil = "hold_until"
            case capUegoc = "cap_uegoc"
            case bonusPct = "bonus_pct"
            case estUegoc = "est_uegoc"
            case earnedUegoc = "earned_uegoc"
            case capLeftUegoc = "cap_left_uegoc"
        }
    }

    public struct Day: Codable, Equatable, Sendable {
        public let net: String
        public let open: Bool
        public let day: Int
        public let endsAt: Int64
        public let potUegoc: UInt64
        public let capUegoc: UInt64
        public let minBalanceUegoc: UInt64
        public let players: Int
        public let totalPoints: Int
        public internal(set) var levels: [Level]
        public var me: Me?
        public let mode: String?
        public let leftUegoc: UInt64?
        public let pointsPerEgoc: Int?
        public let levelRules: String?
        public let levelCount: Int?
        public let paidUegoc: UInt64?
        public let ceilingUegoc: UInt64?
        public let start: StartOffer?

        public var dailyCap: UInt64 { me?.capUegoc ?? capUegoc }

        public func isNewWallet(balance: UInt64?) -> Bool {
            guard me?.started != true else { return false }
            if let balance { return balance < minBalanceUegoc }
            return me?.history.first?.status == "low_balance"
        }

        public func canStart(balance: UInt64?) -> Bool {
            open && start?.on == true && me != nil && isNewWallet(balance: balance)
        }

        public var instant: Bool { mode == "instant" }
        public var noPot: Bool { potUegoc == 0 }

        enum CodingKeys: String, CodingKey {
            case net, open, day, players, levels, me, mode, start
            case endsAt = "ends_at"
            case potUegoc = "pot_uegoc"
            case capUegoc = "cap_uegoc"
            case minBalanceUegoc = "min_balance_uegoc"
            case totalPoints = "total_points"
            case leftUegoc = "left_uegoc"
            case pointsPerEgoc = "points_per_egoc"
            case levelRules = "level_rules"
            case levelCount = "level_count"
            case paidUegoc = "paid_uegoc"
            case ceilingUegoc = "ceiling_uegoc"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            net = try c.decode(String.self, forKey: .net)
            open = try c.decode(Bool.self, forKey: .open)
            day = try c.decode(Int.self, forKey: .day)
            endsAt = try c.decode(Int64.self, forKey: .endsAt)
            potUegoc = try c.decode(UInt64.self, forKey: .potUegoc)
            capUegoc = try c.decode(UInt64.self, forKey: .capUegoc)
            minBalanceUegoc = try c.decode(UInt64.self, forKey: .minBalanceUegoc)
            players = try c.decode(Int.self, forKey: .players)
            totalPoints = try c.decode(Int.self, forKey: .totalPoints)
            me = try c.decodeIfPresent(Me.self, forKey: .me)
            mode = try c.decodeIfPresent(String.self, forKey: .mode)
            leftUegoc = try c.decodeIfPresent(UInt64.self, forKey: .leftUegoc)
            pointsPerEgoc = try c.decodeIfPresent(Int.self, forKey: .pointsPerEgoc)
            levelRules = try c.decodeIfPresent(String.self, forKey: .levelRules)
            levelCount = try c.decodeIfPresent(Int.self, forKey: .levelCount)
            paidUegoc = try c.decodeIfPresent(UInt64.self, forKey: .paidUegoc)
            ceilingUegoc = try c.decodeIfPresent(UInt64.self, forKey: .ceilingUegoc)
            start = try c.decodeIfPresent(StartOffer.self, forKey: .start)
            if let given = try c.decodeIfPresent([Level].self, forKey: .levels) {
                levels = given
            } else if levelRules == NodeLink.levelRules {
                levels = NodeLink.levels(net: net, day: day, count: levelCount ?? 10)
            } else {
                levels = []
            }
        }

        public var needsBoards: Bool { levels.isEmpty && (levelCount ?? 0) > 0 }
    }

    public struct Solve: Codable, Equatable, Sendable {
        public let solved: Bool
        public let taps: Int
        public let stars: Int
        public let points: Int
        public let improved: Bool
        public let me: Me
        public let payout: Granted?
        public let coins: String?
    }

    public struct Ranked: Codable, Equatable, Sendable, Identifiable {
        public let address: String
        public let points: Int
        public let uegoc: UInt64?
        public var id: String { address }
    }

    public static func short(_ address: String) -> String {
        address.count > 14 ? "\(address.prefix(6))...\(address.suffix(5))" : address
    }

    public struct Top: Codable, Equatable, Sendable {
        public let day: Int
        public let top: [Ranked]
    }

    public enum Failure: LocalizedError, Equatable {
        case service(String)
        case offline

        public var errorDescription: String? {
            switch self {
            case .service(let why): why
            case .offline: "No connection to the game server."
            }
        }
    }

    static let dirs: [(bit: Int, dx: Int, dy: Int, back: Int)] = [(1, 0, -1, 4), (2, 1, 0, 8), (4, 0, 1, 1), (8, -1, 0, 2)]

    public static func rotate(_ m: Int) -> Int {
        ((m << 1) | (m >> 3)) & 15
    }

    public static func turned(_ m: Int, _ turns: Int) -> Int {
        var x = m
        for _ in 0..<(((turns % 4) + 4) % 4) { x = rotate(x) }
        return x
    }

    public static func degree(_ m: Int) -> Int {
        (m & 1) + ((m >> 1) & 1) + ((m >> 2) & 1) + ((m >> 3) & 1)
    }

    static func neighbor(_ i: Int, _ d: Int, _ w: Int, _ h: Int) -> Int? {
        let x = i % w + dirs[d].dx
        let y = i / w + dirs[d].dy
        return x >= 0 && x < w && y >= 0 && y < h ? y * w + x : nil
    }

    public static func distances(_ tiles: [Int], w: Int, h: Int, hub: Int) -> [Int] {
        var dist = Array(repeating: -1, count: tiles.count)
        guard hub >= 0, hub < tiles.count else { return dist }
        dist[hub] = 0
        var queue = [hub]
        var q = 0
        while q < queue.count {
            let i = queue[q]
            q += 1
            for d in 0..<4 where tiles[i] & dirs[d].bit != 0 {
                guard let j = neighbor(i, d, w, h), dist[j] < 0, tiles[j] & dirs[d].back != 0 else { continue }
                dist[j] = dist[i] + 1
                queue.append(j)
            }
        }
        return dist
    }

    public static func solved(_ tiles: [Int], w: Int, h: Int, hub: Int) -> Bool {
        for i in tiles.indices {
            for d in 0..<4 where tiles[i] & dirs[d].bit != 0 {
                guard let j = neighbor(i, d, w, h), tiles[j] & dirs[d].back != 0 else { return false }
            }
        }
        return distances(tiles, w: w, h: h, hub: hub).allSatisfy { $0 >= 0 }
    }

    public static func replay(_ level: Level, moves: [Int]) -> Bool {
        var tiles = level.tiles
        for i in moves {
            guard tiles.indices.contains(i) else { return false }
            tiles[i] = rotate(tiles[i])
        }
        return solved(tiles, w: level.w, h: level.h, hub: level.hub)
    }

    public static func starLimits(par: Int) -> (three: Int, two: Int) {
        (par + max(4, (par + 1) / 2), par + max(8, par))
    }

    public static func stars(taps: Int, par: Int) -> Int {
        let s = starLimits(par: par)
        if taps <= s.three { return 3 }
        if taps <= s.two { return 2 }
        return 1
    }

    public static func points(_ level: Level, stars: Int, bonusPct: Int) -> Int {
        let factor = [0, 1, 1.2, 1.5][max(0, min(3, stars))]
        return Int((10 * Double(level.tiles.count) * factor * Double(100 + bonusPct) / 100).rounded())
    }

    public static func day(net: EgoChain, address: String, session: URLSession = .shared) async throws -> Day {
        let lite: Day = try await dayAnswer(net: net, address: address, lite: true, session: session)
        if !lite.needsBoards { return lite }
        return try await dayAnswer(net: net, address: address, lite: false, session: session)
    }

    static func dayAnswer(net: EgoChain, address: String, lite: Bool, session: URLSession) async throws -> Day {
        var parts = URLComponents()
        parts.queryItems = [URLQueryItem(name: "net", value: net.rawValue), URLQueryItem(name: "address", value: address), URLQueryItem(name: "lite", value: lite ? "1" : "0")]
        return try decode(try await request("GET", "/game/day?" + (parts.percentEncodedQuery ?? ""), body: nil, session: session))
    }

    public static func solve(net: EgoChain, address: String, day: Int, level: Int, moves: [Int], session: URLSession = .shared) async throws -> Solve {
        let body: [String: Any] = ["net": net.rawValue, "address": address, "day": day, "level": level, "moves": moves]
        return try decode(try await request("POST", "/game/solve", body: body, session: session))
    }

    public static func start(net: EgoChain, address: String, token: Data, session: URLSession = .shared) async throws -> StartAnswer {
        let body: [String: Any] = ["net": net.rawValue, "address": address, "os": "ios", "token": token.base64EncodedString()]
        return try decode(try await request("POST", "/game/start", body: body, session: session))
    }

    /// A Block Hop run the server will pay for: its seed comes from the server.
    public struct HopRun: Codable, Equatable, Sendable {
        public let run: String
        public let seed: String
        /// False before coins open: the run still counts for the top list.
        public let paying: Bool?

        public var seedValue: UInt64? { UInt64(seed) }
    }

    public struct HopResult: Codable, Equatable, Sendable {
        public let metres: Int
        public let points: Int
        public let paying: Bool?
        public let payout: Granted?
        public let coins: String?
        public let rank: HopRanks?
        public let me: Me
    }

    public struct HopPlace: Codable, Equatable, Sendable {
        public let rank: Int
        public let metres: Int
    }

    /// Where a player stands on Block Hop's top lists.
    public struct HopRanks: Codable, Equatable, Sendable {
        public let today: HopPlace?
        public let ever: HopPlace?
    }

    public struct HopRanked: Codable, Equatable, Sendable, Identifiable {
        public let address: String
        public let metres: Int
        public let runs: Int?
        public var id: String { address }
    }

    /// Block Hop's top lists: the best run of each player today and ever.
    public struct HopTop: Codable, Equatable, Sendable {
        public let day: Int
        public let today: [HopRanked]
        public let ever: [HopRanked]
        public let me: HopRanks?
        public let playersToday: Int?
        public let playersEver: Int?

        enum CodingKeys: String, CodingKey {
            case day, today, ever, me
            case playersToday = "players_today"
            case playersEver = "players_ever"
        }
    }

    public static func hopTop(net: EgoChain, address: String, session: URLSession = .shared) async throws -> HopTop {
        var parts = URLComponents()
        parts.queryItems = [URLQueryItem(name: "net", value: net.rawValue), URLQueryItem(name: "address", value: address)]
        return try decode(try await request("GET", "/game/hop/top?" + (parts.percentEncodedQuery ?? ""), body: nil, session: session))
    }

    public static func hopStart(net: EgoChain, address: String, session: URLSession = .shared) async throws -> HopRun {
        let body: [String: Any] = ["net": net.rawValue, "address": address]
        return try decode(try await request("POST", "/game/hop/start", body: body, session: session))
    }

    /// Sends a finished run: the server replays it from the seed and the finger's targets and pays for its height.
    public static func hopFinish(net: EgoChain, address: String, run: String, inputs: HopInputs, session: URLSession = .shared) async throws -> HopResult {
        let body: [String: Any] = ["net": net.rawValue, "address": address, "run": run, "packed": inputs.packed]
        return try decode(try await request("POST", "/game/hop/finish", body: body, session: session))
    }

    public static func top(net: EgoChain, session: URLSession = .shared) async throws -> Top {
        try decode(try await request("GET", "/game/top?net=\(net.rawValue)", body: nil, session: session))
    }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let error = object["error"] as? String {
            throw Failure.service(error)
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.service("The game server sent an answer the app doesn't understand.") }
    }

    static func request(_ method: String, _ path: String, body: [String: Any]?, session: URLSession) async throws -> Data {
        guard let url = URL(string: Presale.service + path) else { throw Failure.service("Bad address") }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        do {
            let (data, _) = try await session.data(for: req)
            return data
        } catch {
            throw Failure.offline
        }
    }
}

public final class NodeLinkPending {
    public struct Item: Codable, Equatable {
        public let net: String
        public let day: Int
        public let level: Int
        public let moves: [Int]
        public let address: String?

        public init(net: String, day: Int, level: Int, moves: [Int], address: String? = nil) {
            self.net = net
            self.day = day
            self.level = level
            self.moves = moves
            self.address = address
        }

        func sameWin(_ other: Item) -> Bool {
            net == other.net && day == other.day && level == other.level && address == other.address
        }
    }

    public static func keeps(after error: Error) -> Bool {
        guard case NodeLink.Failure.service(let why) = error else { return true }
        return why.hasPrefix("Too fast") || why.hasPrefix("The game server sent")
    }

    private let url: URL
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
    }

    public func all() -> [Item] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    public func add(_ item: Item) {
        lock.lock(); defer { lock.unlock() }
        write(Array((read().filter { !$0.sameWin(item) } + [item]).suffix(200)))
    }

    public func remove(_ item: Item) {
        lock.lock(); defer { lock.unlock() }
        write(read().filter { $0 != item })
    }

    private func read() -> [Item] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    private func write(_ items: [Item]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: url, options: .atomic)
    }
}

// The game server queues a win's coins before it looks at the wallet's balance, and drops them
// when the wallet holds too little. So its answer can name coins that are never sent.
extension NodeLink.Me {
    func withoutCoins(_ uegoc: UInt64) -> NodeLink.Me {
        let now = earned > uegoc ? earned - uegoc : 0
        var me = NodeLink.Me(address: address, rank: rank, points: points, streak: streak, bonusPct: bonusPct, estUegoc: now,
                             earnedUegoc: now, capLeftUegoc: capLeftUegoc.map { $0 + uegoc }, levels: levels, history: history)
        me.capUegoc = capUegoc
        me.start = start
        me.started = started
        me.holdUntil = holdUntil
        me.held = held
        me.waitingUegoc = waitingUegoc
        me.reached = reached
        return me
    }

    /// Whether the server will drop a win's coins: too little in the wallet, and no new-wallet start.
    func getsNoCoins(balance: UInt64?, minBalance: UInt64) -> Bool {
        guard start == nil, let balance else { return false }
        return balance < minBalance
    }
}

extension NodeLink.Solve {
    public func checked(balance: UInt64?, minBalance: UInt64) -> NodeLink.Solve {
        guard let payout, me.getsNoCoins(balance: balance, minBalance: minBalance) else { return self }
        return NodeLink.Solve(solved: solved, taps: taps, stars: stars, points: points, improved: improved,
                              me: me.withoutCoins(payout.uegoc), payout: nil, coins: "low_balance")
    }
}

extension NodeLink.HopResult {
    public func checked(balance: UInt64?, minBalance: UInt64) -> NodeLink.HopResult {
        guard let payout, me.getsNoCoins(balance: balance, minBalance: minBalance) else { return self }
        return NodeLink.HopResult(metres: metres, points: points, paying: paying, payout: nil, coins: "low_balance",
                                  rank: rank, me: me.withoutCoins(payout.uegoc))
    }
}
