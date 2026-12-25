import XCTest
@testable import EgoKit

final class GameChainTests: XCTestCase {
    let pool = "egot1gamepool" + String(repeating: "0", count: 32)

    func testASpareRunIsUsedOnlyWhileFreshAndNeverTwice() {
        XCTAssertTrue(GameChain.spareUsable("ab12", lastRun: "cd34", age: 3_599))
        XCTAssertFalse(GameChain.spareUsable("ab12", lastRun: "cd34", age: 3_600))
        XCTAssertTrue(GameChain.spareUsable("chain:9:5", lastRun: "chain:8:4", age: 119))
        XCTAssertFalse(GameChain.spareUsable("chain:9:5", lastRun: "chain:8:4", age: 120))
        XCTAssertFalse(GameChain.spareUsable("chain:9:5", lastRun: "chain:9:5", age: 1))
    }

    func testAChainRunHasToStartFromALaterBlock() {
        XCTAssertTrue(GameChain.follows("chain:9:5", lastRun: nil))
        XCTAssertTrue(GameChain.follows("chain:9:5", lastRun: "chain:8:4"))
        XCTAssertFalse(GameChain.follows("chain:9:5", lastRun: "chain:9:5"))
        XCTAssertFalse(GameChain.follows("chain:8:4", lastRun: "chain:9:5"), "a gateway that is behind")
        XCTAssertTrue(GameChain.follows("chain:9:5", lastRun: "ab12"))
        XCTAssertFalse(GameChain.follows("ab12", lastRun: "ab12"))
    }

    @MainActor
    func testTheNextRunWaitsForANewBlock() async throws {
        var heights: [UInt64] = [9, 9, 10]
        var pauses = 0
        let run = try await GameChain.nextRun(after: "chain:9:5", pause: { pauses += 1 }) {
            NodeLink.HopRun(run: GameChain.run(from: heights.removeFirst(), seed: 7), seed: "7", paying: true)
        }
        XCTAssertEqual(run?.run, "chain:10:7")
        XCTAssertEqual(pauses, 2)
    }

    @MainActor
    func testTheNextRunGivesUpWithoutANewBlock() async throws {
        var asked = 0
        let run = try await GameChain.nextRun(after: "chain:9:5", tries: 4, pause: {}) {
            asked += 1
            return NodeLink.HopRun(run: "chain:9:5", seed: "5", paying: true)
        }
        XCTAssertNil(run)
        XCTAssertEqual(asked, 4)
    }

    func testTheMemoAndTheClimbSeedMatchTheNode() {
        XCTAssertEqual(GameChain.nodeLinkBody(day: 20810, level: 0, moves: [0, 1, 2]), #"{"game":"nodelink","day":20810,"level":0,"moves":"AAEC"}"#)
        XCTAssertEqual(GameChain.memo(body: #"{"game":"nodelink","day":20810,"level":0,"moves":"AAEC"}"#), "game:5293af50afb69064cfe7d88a65a9d2a0")
        XCTAssertEqual(GameChain.hopSeed(net: .testnet, address: "egot1ivy", blockHash: String(repeating: "0", count: 62) + "32"), 532_408_564_017_047_189)
        XCTAssertEqual(GameChain.hopBody(day: 20810, from: 50, packed: "AAAC"), #"{"game":"hop","day":20810,"from":50,"packed":"AAAC"}"#)
        XCTAssertEqual(GameChain.poolAddress(.testnet), pool)
        let run = GameChain.hopRun(from: .init(height: 50, hash: String(repeating: "0", count: 62) + "32", ts: 0), net: .testnet, address: "egot1ivy")
        XCTAssertEqual(run.seedValue, 532_408_564_017_047_189)
        XCTAssertEqual(GameChain.height(ofRun: run.run), 50)
        XCTAssertEqual(GameChain.seed(ofRun: run.run), 532_408_564_017_047_189)
        XCTAssertNil(GameChain.height(ofRun: "a1b2c3"))
    }

    func testANewWalletOnTheChainStartsWithAPassAndHeldCoinsAreAwaited() throws {
        XCTAssertEqual(GameChain.withPass(GameChain.hopBody(day: 1, from: 2, packed: "A"), pass: "ab"), #"{"game":"hop","day":1,"from":2,"packed":"A","pass":"ab"}"#)
        let json = viewJSON
            .replacingOccurrences(of: #""level_count":10,"#, with: #""level_count":10,"start":{"on":true,"cap_uegoc":30000000,"early_left":100},"#)
            .replacingOccurrences(of: #""levels":{},"history":[]"#, with: #""levels":{},"history":[],"cap_uegoc":50000000,"start":null,"started":false,"held":false,"hold_until":null,"waiting_uegoc":0"#)
        let v = try JSONDecoder().decode(GameChain.View.self, from: Data(json.utf8))
        XCTAssertTrue(v.dayInfo.canStart(balance: 0))
        let first = GameChain.hopResult(view: GameChain.withStart(v), metres: 4_000, balance: 0)
        XCTAssertEqual(first.payout?.uegoc, 30_000_000)
        XCTAssertEqual(first.me.capLeftUegoc, 0)
        XCTAssertEqual(GameChain.hopResult(view: v, metres: 91, balance: 0).coins, "low_balance")
        let waiting = GameChain.hopResult(view: v, metres: 91, balance: 500_000_000)
        XCTAssertNil(waiting.payout)
        XCTAssertEqual(waiting.coins, "holding")
        XCTAssertEqual(waiting.me.earned, 910_000)
        var held = v
        held.dayInfo.me?.held = true
        held.dayInfo.me?.waitingUegoc = 2_000_000
        XCTAssertEqual(GameChain.hopResult(view: held, metres: 91, balance: 500_000_000).payout?.uegoc, 2_910_000)
    }

    private func win(_ level: Int, at: Int64, points: Int = 240, sentAt: Int64 = 0, day: Int = 20_810) -> GameWins.Win {
        GameWins.Win(net: "testnet", address: "egot1kim", day: day, level: level, moves: [0, 1, 2], points: points, stars: 3, at: at, sentAt: sentAt)
    }

    func testSavedWinsGoOutTogether() {
        let noon: Int64 = 20_810 * 86_400 + 43_200
        XCTAssertEqual(GameWins.body([win(0, at: 1), win(1, at: 2)]),
                       #"{"game":"batch","day":20810,"wins":[{"level":0,"moves":"AAEC"},{"level":1,"moves":"AAEC"}]}"#)
        XCTAssertFalse(GameWins.due([], clockRunning: true, now: noon))
        XCTAssertFalse(GameWins.due([win(0, at: noon)], clockRunning: true, now: noon + 5))
        XCTAssertTrue(GameWins.due([win(0, at: noon)], clockRunning: false, now: noon))
        XCTAssertTrue(GameWins.due([win(0, at: noon)], clockRunning: true, now: noon + 60))
        XCTAssertTrue(GameWins.due((0..<20).map { win($0, at: noon) }, clockRunning: true, now: noon + 1))
        XCTAssertTrue(GameWins.due([win(0, at: noon + 43_000)], clockRunning: true, now: noon + 43_000), "close to midnight")
        XCTAssertFalse(GameWins.due([win(0, at: noon, sentAt: noon)], clockRunning: true, now: noon + 100))
        XCTAssertTrue(GameWins.due([win(0, at: noon, sentAt: noon)], clockRunning: true, now: noon + 600))
        XCTAssertEqual(GameWins.nextClaim((0..<25).map { win($0, at: noon) }, now: noon).count, 20)
        let both = [win(0, at: noon, day: 20_809), win(1, at: noon)]
        XCTAssertEqual(GameWins.nextClaim(both, now: noon).map(\.day), [20_809], "one day in a claim")
        XCTAssertEqual(GameWins.mark(both, sent: [both[1]], at: 7).map(\.sentAt), [0, 7])
        XCTAssertEqual(GameWins.add(win(0, at: 1, points: 200), to: [win(0, at: 1)]).map(\.points), [240])
        XCTAssertEqual(GameWins.add(win(0, at: 1, points: 300), to: [win(0, at: 1)]).map(\.points), [300])
    }

    func testSavedWinsCountOnScreenUntilTheChainHasThem() throws {
        let noon: Int64 = 20_810 * 86_400 + 43_200
        let v = try JSONDecoder().decode(GameChain.View.self, from: Data(viewJSON.utf8))
        let wins = [win(0, at: noon), win(1, at: noon, points: 100)]
        let shown = GameWins.layOver(v, wins: wins, balance: 500_000_000)
        XCTAssertEqual(shown.dayInfo.me?.points, 340)
        XCTAssertEqual(shown.dayInfo.me?.earned, 3_400_000)
        XCTAssertEqual(GameWins.prune(wins, view: v, now: noon), wins)
        XCTAssertEqual(GameWins.prune(wins, view: shown, now: noon), [])
        XCTAssertEqual(GameWins.prune([win(0, at: noon, day: 20_809)], view: v, now: 20_810 * 86_400 + 60).count, 1)
        XCTAssertEqual(GameWins.prune([win(0, at: noon, day: 20_809)], view: v, now: noon), [])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        GameWinStore(url: url).change { _ in wins }
        XCTAssertEqual(GameWinStore(url: url).of(net: "testnet", address: "egot1kim"), wins)
        XCTAssertEqual(GameWinStore(url: url).of(net: "mainnet", address: "egot1kim"), [])
    }

    func testAClaimIsSignedToTheGamePoolWithItsBody() throws {
        let key = try EgoKey(seed: [UInt8](repeating: 7, count: 32))
        let body = GameChain.nodeLinkBody(day: 20810, level: 3, moves: [1, 2])
        let tx = try GameChain.claim(key: key, body: body, nonce: 5, fee: 1_000, version: 2)
        XCTAssertEqual(tx.txType, "game_claim")
        XCTAssertEqual(tx.txVersion, 3)
        XCTAssertEqual(tx.amount, 0)
        XCTAssertEqual(tx.to, GameChain.poolAddress())
        XCTAssertEqual(tx.callArgs, body)
        XCTAssertEqual(tx.memo, GameChain.memo(body: body))
        XCTAssertFalse(tx.dilithiumSignature.isEmpty)
    }

    let ecosystem = "egot1ecosystem" + String(repeating: "0", count: 31)

    var viewJSON: String {
        """
        {"on":true,"net":"testnet","day":20810,"pool":"\(ecosystem)","pool_uegoc":900000000,"min_payout_uegoc":100000,
         "seed":{"height":10,"hash":"0a","ts":1798000000},
         "day_info":{"net":"testnet","mode":"chain","open":true,"opens_at":0,"day":20810,"ends_at":1798070400,
           "game_wallet":"\(ecosystem)","pot_uegoc":0,"left_uegoc":900000000,"paid_uegoc":0,"ceiling_uegoc":100000000000,"cap_uegoc":50000000,
           "points_per_egoc":100,"min_balance_uegoc":100000000,"players":0,"total_points":0,"unlimited":true,
           "level_rules":"nodelink/v2","level_count":10,
           "me":{"address":"egot1kim","rank":null,"points":0,"streak":0,"bonus_pct":0,"est_uegoc":0,"earned_uegoc":0,
                 "cap_left_uegoc":50000000,"levels":{},"history":[]}},
         "top_info":{"day":20810,"top":[],"yesterday":[]},
         "hop_top_info":{"day":20810,"players_today":0,"players_ever":0,"today":[],"ever":[],"me":{"today":null,"ever":null}}}
        """
    }

    func testTheViewDecodesAndAWinIsWorkedOutLikeTheBlockMakers() throws {
        let v = try JSONDecoder().decode(GameChain.View.self, from: Data(viewJSON.utf8))
        XCTAssertTrue(v.on)
        XCTAssertEqual(v.seed?.height, 10)
        XCTAssertEqual(v.dayInfo.levels.count, 10)
        let level = v.dayInfo.levels[0]
        XCTAssertEqual(level.par, 26)
        let won = GameChain.solve(view: v, level: level, moves: Array(repeating: 0, count: level.par), balance: 500_000_000)
        XCTAssertEqual(won.stars, 3)
        XCTAssertEqual(won.points, 240)
        XCTAssertEqual(won.payout?.uegoc, 2_400_000)
        XCTAssertNil(won.coins)
        XCTAssertEqual(won.me.earned, 2_400_000)
        XCTAssertEqual(won.me.levels["0"]?.stars, 3)
        let poor = GameChain.solve(view: v, level: level, moves: Array(repeating: 0, count: level.par), balance: 5_000_000)
        XCTAssertNil(poor.payout)
        XCTAssertEqual(poor.coins, "low_balance")
        let climb = GameChain.hopResult(view: v, metres: 91, balance: 500_000_000)
        XCTAssertEqual(climb.payout?.uegoc, 910_000)
        XCTAssertEqual(climb.me.points, 91)
    }

    func testThereIsNoDailyPotOnlyTheEcosystemPool() throws {
        let v = try JSONDecoder().decode(GameChain.View.self, from: Data(viewJSON.utf8))
        XCTAssertTrue(v.dayInfo.noPot)
        XCTAssertEqual(v.dayInfo.paidUegoc, 0)
        XCTAssertEqual(v.pool, ecosystem)
        let level = v.dayInfo.levels[0]
        let dry = viewJSON.replacingOccurrences(of: "900000000", with: "50000")
        let empty = try JSONDecoder().decode(GameChain.View.self, from: Data(dry.utf8))
        let won = GameChain.solve(view: empty, level: level, moves: Array(repeating: 0, count: level.par), balance: 500_000_000)
        XCTAssertNil(won.payout)
        XCTAssertEqual(won.coins, "pool_empty")
    }

    func testTheDailyLimitForAllPlayersStopsCoinsUntilTomorrow() throws {
        let v = try JSONDecoder().decode(GameChain.View.self, from: Data(viewJSON.utf8))
        XCTAssertEqual(v.dayInfo.ceilingUegoc, 100_000_000_000)
        let level = v.dayInfo.levels[0]
        let near = viewJSON.replacingOccurrences(of: #""left_uegoc":900000000"#, with: #""left_uegoc":1000000"#)
        let part = GameChain.solve(view: try JSONDecoder().decode(GameChain.View.self, from: Data(near.utf8)), level: level, moves: Array(repeating: 0, count: level.par), balance: 500_000_000)
        XCTAssertEqual(part.payout?.uegoc, 1_000_000)
        let full = viewJSON.replacingOccurrences(of: #""left_uegoc":900000000"#, with: #""left_uegoc":0"#)
        let none = GameChain.solve(view: try JSONDecoder().decode(GameChain.View.self, from: Data(full.utf8)), level: level, moves: Array(repeating: 0, count: level.par), balance: 500_000_000)
        XCTAssertNil(none.payout)
        XCTAssertEqual(none.coins, "day_limit")
    }
}
