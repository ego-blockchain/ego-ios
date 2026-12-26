import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

extension NodeLink {
    public static let levelRules = "nodelink/v2"

    static let sizes: [(w: Int, h: Int)] = [(4, 4), (5, 5), (5, 5), (5, 6), (6, 6), (6, 7), (6, 8), (7, 8), (7, 8), (7, 9)]
    static let moreSizes: [(w: Int, h: Int)] = [(6, 8), (7, 8), (6, 7), (7, 9), (7, 8), (6, 8), (7, 9)]

    public static func size(at i: Int) -> (w: Int, h: Int) {
        i < sizes.count ? sizes[i] : moreSizes[(i - sizes.count) % moreSizes.count]
    }

    struct LevelRand {
        let label: String
        var counter = 0
        var block: [UInt8] = []
        var at = 0

        mutating func below(_ n: Int) -> Int {
            if at + 4 > block.count {
                block = Array(SHA256.hash(data: Data("\(label)/\(counter)".utf8)))
                counter += 1
                at = 0
            }
            let v = UInt32(block[at]) | UInt32(block[at + 1]) << 8 | UInt32(block[at + 2]) << 16 | UInt32(block[at + 3]) << 24
            at += 4
            return Int(v % UInt32(n))
        }
    }

    static func tapsBetween(_ from: Int, _ to: Int) -> Int {
        var m = from
        for k in 0..<4 {
            if m == to { return k }
            m = rotate(m)
        }
        return 0
    }

    public static func level(net: String, day: Int, index i: Int) -> Level {
        let (w, h) = size(at: i)
        var rand = LevelRand(label: "ego/nodelink/v2/\(net)/\(day)/\(i)")
        let n = w * h
        let hub = (h / 2) * w + w / 2
        var answer = Array(repeating: 0, count: n)
        var inTree = Array(repeating: false, count: n)
        inTree[hub] = true
        var frontier: [(c: Int, d: Int)] = []
        for d in 0..<4 {
            if let t = neighbor(hub, d, w, h), !inTree[t] { frontier.append((hub, d)) }
        }
        for _ in 1..<n {
            frontier = frontier.filter { f in
                guard let t = neighbor(f.c, f.d, w, h) else { return false }
                return !inTree[t]
            }
            let low = frontier.filter { degree(answer[$0.c]) < 3 }
            let pool = low.isEmpty ? frontier : low
            let pick = pool[rand.below(pool.count)]
            guard let t = neighbor(pick.c, pick.d, w, h) else { continue }
            answer[pick.c] |= dirs[pick.d].bit
            answer[t] |= dirs[pick.d].back
            inTree[t] = true
            for d in 0..<4 {
                if let u = neighbor(t, d, w, h), !inTree[u] { frontier.append((t, d)) }
            }
        }
        var tiles = answer
        repeat {
            tiles = []
            for m in answer {
                var x = m
                for _ in 0..<rand.below(4) { x = rotate(x) }
                tiles.append(x)
            }
        } while solved(tiles, w: w, h: h, hub: hub)
        var par = 0
        for k in tiles.indices { par += tapsBetween(tiles[k], answer[k]) }
        return Level(id: i, w: w, h: h, hub: hub, tiles: tiles, par: par)
    }

    public static func levels(net: String, day: Int, count: Int) -> [Level] {
        (0..<max(0, min(count, maxLevels))).map { level(net: net, day: day, index: $0) }
    }

    public static let maxLevels = 5000
    static let levelsAhead = 5

    public static func reached(_ me: Me?, stored: Int) -> Int {
        let today = me.map { $0.levels.keys.compactMap { Int($0) } } ?? []
        let paid = me.map { $0.history.filter { !$0.isHop }.compactMap(\.level) } ?? []
        let next = ((today + paid).max() ?? -1) + 1
        return max(0, min(max(stored, next, me?.reached ?? 0), maxLevels - 1))
    }
}

extension NodeLink.Day {
    public static func starting(net: EgoChain, now: Int64) -> NodeLink.Day? {
        let day = now / 86_400
        let fields: [String: Any] = [
            "net": net.rawValue, "open": true, "day": day, "ends_at": (day + 1) * 86_400,
            "pot_uegoc": 0, "cap_uegoc": 50_000_000, "min_balance_uegoc": 100_000_000,
            "players": 0, "total_points": 0, "points_per_egoc": 100,
            "level_rules": NodeLink.levelRules, "level_count": NodeLink.levelsAhead,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        return try? JSONDecoder().decode(NodeLink.Day.self, from: data)
    }

    public func reaching(_ level: Int, from last: NodeLink.Day? = nil) -> NodeLink.Day {
        let need = min(level + NodeLink.levelsAhead, NodeLink.maxLevels)
        guard levelRules == NodeLink.levelRules, levels.count < need else { return self }
        var next = self
        if let last, last.net == net, last.day == day, last.levelRules == levelRules, last.levels.count > levels.count { next.levels = last.levels }
        if next.levels.count < need {
            next.levels += (next.levels.count..<need).map { NodeLink.level(net: net, day: day, index: $0) }
        }
        return next
    }
}
