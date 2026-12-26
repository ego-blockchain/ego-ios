import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public enum GameChain {
    public static let txType = "game_claim"
    public static let nodeLink = "nodelink"
    public static let hop = "hop"
    static let memoDomain = "ego/game-claim/v1:"

    public static func poolAddress(_ net: EgoChain = EgoNetwork.current) -> String {
        net.prefix + "gamepool" + String(repeating: "0", count: 32)
    }

    public static func memo(body: String) -> String {
        "game:" + String(Blake3.hex(memoDomain + body).prefix(32))
    }

    public static func withPass(_ body: String, pass: String) -> String {
        body.dropLast() + ",\"pass\":\"\(pass)\"}"
    }

    public static func withStart(_ view: View) -> View {
        var v = view
        guard let offer = v.dayInfo.start else { return v }
        v.dayInfo.me?.start = NodeLink.Start(capUegoc: offer.capUegoc, leftUegoc: v.dayInfo.minBalanceUegoc)
        v.dayInfo.me?.capUegoc = offer.capUegoc
        v.dayInfo.me?.held = false
        return v
    }

    public static func nodeLinkBody(day: Int, level: Int, moves: [Int]) -> String {
        let bytes = Data(moves.map { UInt8(clamping: $0) })
        return "{\"game\":\"\(nodeLink)\",\"day\":\(day),\"level\":\(level),\"moves\":\"\(bytes.base64EncodedString())\"}"
    }

    public static func hopBody(day: Int, from: UInt64, packed: String) -> String {
        "{\"game\":\"\(hop)\",\"day\":\(day),\"from\":\(from),\"packed\":\"\(packed)\"}"
    }

    public static func claim(
        key: EgoKey,
        body: String,
        nonce: UInt64,
        fee: UInt64,
        version: Int = 3,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970)
    ) throws -> SignedTransaction {
        var tx = try Transactions.sign(key: key, to: poolAddress(), amount: 0, nonce: nonce, fee: fee,
                                       memo: memo(body: body), txType: txType, timestamp: timestamp, version: max(3, version))
        tx.callArgs = body
        return tx
    }

    public static func hopSeed(net: EgoChain, address: String, blockHash: String) -> UInt64 {
        let d = Array(SHA256.hash(data: Data("ego/blockhop/v1/\(net.rawValue)/\(address)/\(blockHash)".utf8)))
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(d[i]) << (8 * UInt64(i)) }
        return v
    }

    public static func run(from height: UInt64, seed: UInt64) -> String { "chain:\(height):\(seed)" }

    public static func spareUsable(_ spare: String, lastRun: String?, age: TimeInterval) -> Bool {
        follows(spare, lastRun: lastRun) && age >= 0 && age < (height(ofRun: spare) != nil ? 120 : 3_600)
    }

    /// Whether a run can be counted after `lastRun`. The chain counts one climb per wallet from
    /// each block, so a chain run has to start from a later block than the one before it.
    public static func follows(_ run: String, lastRun: String?) -> Bool {
        guard let lastRun else { return true }
        if let from = height(ofRun: run), let last = height(ofRun: lastRun) { return from > last }
        return run != lastRun
    }

    /// Asks for a run until it gets one that can be counted after `lastRun`, calling `pause`
    /// between asks. Nil when no new block came in `tries` asks. An idle network makes a block
    /// about every 10 seconds.
    @MainActor
    public static func nextRun(
        after lastRun: String?,
        tries: Int = 15,
        pause: @MainActor () async throws -> Void,
        fetch: @MainActor () async throws -> NodeLink.HopRun
    ) async throws -> NodeLink.HopRun? {
        for i in 0..<tries {
            if i > 0 { try await pause() }
            let run = try await fetch()
            if follows(run.run, lastRun: lastRun) { return run }
        }
        return nil
    }

    public static func height(ofRun run: String) -> UInt64? {
        let parts = run.split(separator: ":")
        guard parts.count == 3, parts[0] == "chain" else { return nil }
        return UInt64(parts[1])
    }

    public static func seed(ofRun run: String) -> UInt64? {
        let parts = run.split(separator: ":")
        guard parts.count == 3, parts[0] == "chain" else { return nil }
        return UInt64(parts[2])
    }

    public static func hopRun(from block: SeedBlock, net: EgoChain, address: String) -> NodeLink.HopRun {
        let seed = hopSeed(net: net, address: address, blockHash: block.hash)
        return NodeLink.HopRun(run: run(from: block.height, seed: seed), seed: String(seed), paying: true)
    }

    public struct SeedBlock: Codable, Equatable, Sendable {
        public let height: UInt64
        public let hash: String
        public let ts: Int64
    }

    public struct View: Decodable, Sendable {
        public let on: Bool
        public let day: Int
        public let pool: String
        public let poolUegoc: UInt64
        public let minPayoutUegoc: UInt64
        public let seed: SeedBlock?
        public var dayInfo: NodeLink.Day
        public let topInfo: NodeLink.Top
        public let hopTopInfo: NodeLink.HopTop

        enum CodingKeys: String, CodingKey {
            case on, day, pool, seed
            case poolUegoc = "pool_uegoc"
            case minPayoutUegoc = "min_payout_uegoc"
            case dayInfo = "day_info"
            case topInfo = "top_info"
            case hopTopInfo = "hop_top_info"
        }
    }

    public struct Outcome: Equatable, Sendable {
        public let improved: Bool
        public let payout: UInt64
        public let coins: String?
        public let me: NodeLink.Me
    }

    public static func project(view: View, level: Int?, points: Int, stars: Int, taps: Int, balance: UInt64?) -> Outcome {
        let day = view.dayInfo
        let me = day.me ?? NodeLink.Me(address: "", rank: nil, points: 0, streak: 0, bonusPct: 0, estUegoc: 0, earnedUegoc: 0,
                                       capLeftUegoc: day.capUegoc, levels: [:], history: [])
        var levels = me.levels
        var total = me.points
        var improved = true
        if let level {
            let prior = levels[String(level)]
            improved = prior.map { points > $0.points } ?? true
            if improved {
                total += points - (prior?.points ?? 0)
                levels[String(level)] = NodeLink.Score(points: points, stars: stars, taps: taps)
            }
        } else {
            total += points
        }
        let owed = me.earned
        let perEgoc = UInt64(max(1, day.pointsPerEgoc ?? 100))
        let target = min(day.dailyCap, UInt64(max(0, total)) * 1_000_000 / perEgoc)
        let left = min(day.leftUegoc ?? (day.noPot ? view.poolUegoc : day.potUegoc), view.poolUegoc)
        let held = me.held ?? true
        let more = target > owed ? target - owed : 0
        let due = held ? min(more + (me.waitingUegoc ?? 0), left) : min(more, left, me.start?.leftUegoc ?? .max)
        let rich = balance.map { $0 >= day.minBalanceUegoc } ?? true
        let pays = due >= view.minPayoutUegoc && (held ? rich : me.start != nil)
        let waits = !pays && !held && me.start == nil && rich
        let coins: String? = pays ? nil
            : waits ? "holding"
            : owed >= day.dailyCap ? "cap_reached"
            : left < view.minPayoutUegoc ? (!day.noPot ? "pot_empty" : view.poolUegoc < view.minPayoutUegoc ? "pool_empty" : "day_limit")
            : !rich ? "low_balance"
            : nil
        let earned = owed + (pays || waits ? more : 0)
        var next = NodeLink.Me(address: me.address, rank: me.rank, points: total, streak: me.streak, bonusPct: me.bonusPct,
                               estUegoc: earned, earnedUegoc: earned, capLeftUegoc: day.dailyCap > earned ? day.dailyCap - earned : 0,
                               levels: levels, history: me.history)
        next.capUegoc = me.capUegoc
        next.start = me.start
        next.started = me.started
        next.holdUntil = me.holdUntil
        next.held = me.held
        next.waitingUegoc = me.waitingUegoc
        next.reached = me.reached
        if pays && held { next.waitingUegoc = 0 }
        if pays && !held, let start = me.start { next.start = NodeLink.Start(capUegoc: start.capUegoc, leftUegoc: start.leftUegoc - due) }
        return Outcome(improved: improved, payout: pays ? due : 0, coins: coins, me: next)
    }

    public static func solve(view: View, level: NodeLink.Level, moves: [Int], balance: UInt64?, status: String = "sent") -> NodeLink.Solve {
        let stars = NodeLink.stars(taps: moves.count, par: level.par)
        let points = NodeLink.points(level, stars: stars, bonusPct: view.dayInfo.me?.bonusPct ?? 0)
        let o = project(view: view, level: level.id, points: points, stars: stars, taps: moves.count, balance: balance)
        return NodeLink.Solve(solved: true, taps: moves.count, stars: stars, points: points, improved: o.improved, me: o.me,
                              payout: o.payout > 0 ? NodeLink.Granted(uegoc: o.payout, status: status) : nil, coins: o.coins)
    }

    public static func hopResult(view: View, metres: Int, balance: UInt64?) -> NodeLink.HopResult {
        let o = project(view: view, level: nil, points: metres, stars: 0, taps: 0, balance: balance)
        return NodeLink.HopResult(metres: metres, points: metres, paying: true,
                                  payout: o.payout > 0 ? NodeLink.Granted(uegoc: o.payout, status: "sent") : nil,
                                  coins: o.coins, rank: view.hopTopInfo.me, me: o.me)
    }
}

extension GatewayClient {
    public func gameView(of address: String) async throws -> GameChain.View {
        try await call("game.view", ["address": address])
    }
}
