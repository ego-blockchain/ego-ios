import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import EgoKit

final class NodeLinkTests: XCTestCase {
    let level = NodeLink.Level(
        id: 1, w: 5, h: 5, hub: 12,
        tiles: [2, 6, 13, 1, 8, 3, 9, 13, 5, 11, 1, 14, 11, 6, 4, 12, 7, 12, 9, 6, 12, 1, 1, 1, 3],
        par: 37
    )
    let moves = [0, 2, 2, 2, 3, 3, 3, 4, 4, 4, 7, 7, 8, 9, 9, 9, 10, 13, 14, 14, 15, 15, 15, 16, 16, 16, 18, 19, 20, 20, 21, 21, 21, 23, 24, 24, 24]

    func testTheServersSolutionConnectsEveryComputerHereToo() {
        XCTAssertFalse(NodeLink.solved(level.tiles, w: 5, h: 5, hub: 12))
        XCTAssertEqual(NodeLink.distances(level.tiles, w: 5, h: 5, hub: 12).filter { $0 >= 0 }.count, 11)
        XCTAssertEqual(moves.count, level.par)
        XCTAssertTrue(NodeLink.replay(level, moves: moves))
        XCTAssertFalse(NodeLink.replay(level, moves: Array(moves.dropLast())))
        XCTAssertFalse(NodeLink.replay(level, moves: moves + [25]))
        XCTAssertTrue(NodeLink.replay(level, moves: moves + [0, 0, 0, 0]))
    }

    func testTilesTurnClockwise() {
        XCTAssertEqual(NodeLink.rotate(1), 2)
        XCTAssertEqual(NodeLink.rotate(8), 1)
        XCTAssertEqual(NodeLink.rotate(5), 10)
        XCTAssertEqual(NodeLink.turned(3, 4), 3)
        XCTAssertEqual(NodeLink.turned(3, 5), 6)
        XCTAssertEqual(NodeLink.turned(3, -1), 9)
    }

    func testStarsAndPointsMatchTheServer() {
        XCTAssertEqual(NodeLink.stars(taps: 15, par: 10), 3)
        XCTAssertEqual(NodeLink.stars(taps: 16, par: 10), 2)
        XCTAssertEqual(NodeLink.stars(taps: 20, par: 10), 2)
        XCTAssertEqual(NodeLink.stars(taps: 21, par: 10), 1)
        XCTAssertEqual(NodeLink.stars(taps: 6, par: 2), 3)
        XCTAssertEqual(NodeLink.stars(taps: 7, par: 2), 2)
        XCTAssertEqual(NodeLink.stars(taps: 11, par: 2), 1)
        XCTAssertEqual(NodeLink.starLimits(par: 99).three, 149)
        XCTAssertEqual(NodeLink.starLimits(par: 99).two, 198)
        XCTAssertEqual(NodeLink.points(level, stars: 3, bonusPct: 0), 375)
        XCTAssertEqual(NodeLink.points(level, stars: 2, bonusPct: 30), 390)
        XCTAssertEqual(NodeLink.points(level, stars: 1, bonusPct: 50), 375)
    }

    func testTheDayAnswerDecodes() throws {
        let json = #"{"net":"testnet","open":true,"opens_at":0,"day":20000,"ends_at":1728086400,"game_wallet":"egot1x","pot_uegoc":1000000000,"cap_uegoc":50000000,"min_balance_uegoc":100000000,"players":3,"total_points":900,"levels":[{"id":1,"w":5,"h":5,"hub":12,"tiles":[2,6,13,1,8,3,9,13,5,11,1,14,11,6,4,12,7,12,9,6,12,1,1,1,3],"par":37}],"me":{"address":"egot1a","points":375,"streak":2,"bonus_pct":20,"est_uegoc":416666666,"levels":{"1":{"points":375,"stars":3,"taps":37}},"history":[{"day":19999,"points":500,"uegoc":12000000,"status":"paid","hash":"0xab"},{"day":19998,"points":80,"uegoc":0,"status":"low_balance","hash":null}]}}"#
        let day = try JSONDecoder().decode(NodeLink.Day.self, from: Data(json.utf8))
        XCTAssertEqual(day.levels.first, level)
        XCTAssertEqual(day.me?.levels["1"]?.stars, 3)
        XCTAssertEqual(day.me?.bonusPct, 20)
        XCTAssertEqual(day.me?.history.last?.status, "low_balance")
        XCTAssertNil(day.me?.history.last?.hash)
        XCTAssertEqual(day.potUegoc, 1_000_000_000)
        XCTAssertFalse(day.instant)
        XCTAssertEqual(day.me?.earned, 416_666_666)
    }

    func testAddressesAreShortenedForTheRanking() throws {
        XCTAssertEqual(NodeLink.short("egot1ypxxgvy0y5g8gynm3y2tkegzggs64rcts5dq7sl8"), "egot1y...q7sl8")
        XCTAssertEqual(NodeLink.short("egot1abc"), "egot1abc")
        let top = try JSONDecoder().decode(NodeLink.Top.self, from: Data(#"{"day":20809,"top":[{"address":"egot1ypxxgvy0y5g8gynm3y2tkegzggs64rcts5dq7sl8","points":3436,"uegoc":34360000},{"address":"egot1b","points":10}],"yesterday":[]}"#.utf8))
        XCTAssertEqual(top.top.first?.uegoc, 34_360_000)
        XCTAssertNil(top.top.last?.uegoc)
    }

    func testCoinsPaidPerLevelDecode() throws {
        let dayJson = #"{"net":"testnet","mode":"instant","open":true,"opens_at":0,"day":20000,"ends_at":1728086400,"game_wallet":"egot1x","pot_uegoc":1000000000,"left_uegoc":990400000,"cap_uegoc":50000000,"points_per_egoc":100,"min_balance_uegoc":100000000,"players":1,"total_points":960,"levels":[],"me":{"address":"egot1a","points":960,"streak":0,"bonus_pct":0,"est_uegoc":9600000,"earned_uegoc":9600000,"cap_left_uegoc":40400000,"levels":{},"history":[{"day":20000,"level":3,"points":360,"uegoc":3600000,"status":"sent","hash":"0xcd"},{"day":20000,"level":0,"points":240,"uegoc":2400000,"status":"paid","hash":"0xab"}]}}"#
        let day = try JSONDecoder().decode(NodeLink.Day.self, from: Data(dayJson.utf8))
        XCTAssertTrue(day.instant)
        XCTAssertEqual(day.leftUegoc, 990_400_000)
        XCTAssertEqual(day.pointsPerEgoc, 100)
        XCTAssertEqual(day.me?.earned, 9_600_000)
        XCTAssertEqual(day.me?.capLeftUegoc, 40_400_000)
        XCTAssertNil(day.me?.rank)
        XCTAssertEqual(day.me?.history.first?.level, 3)
        XCTAssertNotEqual(day.me?.history.first?.id, day.me?.history.last?.id)
        let solveJson = #"{"solved":true,"taps":30,"par":23,"stars":3,"points":240,"improved":true,"payout":{"uegoc":2400000,"status":"queued"},"coins":null,"me":{"address":"egot1a","points":240,"streak":0,"bonus_pct":0,"est_uegoc":2400000,"earned_uegoc":2400000,"cap_left_uegoc":47600000,"levels":{},"history":[]}}"#
        let solve = try JSONDecoder().decode(NodeLink.Solve.self, from: Data(solveJson.utf8))
        XCTAssertEqual(solve.payout, NodeLink.Granted(uegoc: 2_400_000, status: "queued"))
        XCTAssertNil(solve.coins)
        let capped = try JSONDecoder().decode(NodeLink.Solve.self, from: Data(solveJson.replacingOccurrences(of: #""payout":{"uegoc":2400000,"status":"queued"},"coins":null"#, with: #""payout":null,"coins":"cap_reached""#).utf8))
        XCTAssertNil(capped.payout)
        XCTAssertEqual(capped.coins, "cap_reached")
    }

    func testANewWalletCanStartWithoutCoins() throws {
        func day(_ me: String, on: Bool = true) throws -> NodeLink.Day {
            let json = #"{"net":"testnet","mode":"instant","open":true,"day":20000,"ends_at":1728086400,"pot_uegoc":1000000000,"cap_uegoc":50000000,"min_balance_uegoc":100000000,"players":1,"total_points":0,"levels":[],"start":{"on":\#(on),"cap_uegoc":30000000,"early_left":99},"me":{"address":"egot1a","points":240,"streak":0,"bonus_pct":0,"est_uegoc":0,"levels":{},"history":[],\#(me)}}"#
            return try JSONDecoder().decode(NodeLink.Day.self, from: Data(json.utf8))
        }
        let fresh = try day(#""cap_uegoc":50000000,"start":null,"started":false"#)
        XCTAssertTrue(fresh.canStart(balance: 0))
        XCTAssertFalse(fresh.canStart(balance: 100_000_000))
        XCTAssertFalse(fresh.canStart(balance: nil))
        XCTAssertFalse(try day(#""started":false"#, on: false).canStart(balance: 0))
        XCTAssertNil(fresh.me?.holdUntil)
        XCTAssertEqual(try day(#""hold_until":1728050000"#).me?.holdUntil, 1_728_050_000)
        let running = try day(#""cap_uegoc":30000000,"start":{"cap_uegoc":30000000,"left_uegoc":70000000},"started":true"#)
        XCTAssertFalse(running.canStart(balance: 0))
        XCTAssertEqual(running.dailyCap, 30_000_000)
        XCTAssertEqual(running.me?.start?.leftUegoc, 70_000_000)
        let used = NodeLink.StartAnswer(start: "device_used", me: try XCTUnwrap(fresh.me))
        XCTAssertEqual(used.refusal, "This iPhone already started 3 wallets.")
        XCTAssertNil(NodeLink.StartAnswer(start: "ok", me: used.me).refusal)
    }

    func testAServerErrorIsShownAsItsMessage() {
        XCTAssertThrowsError(try NodeLink.decode(Data(#"{"error":"That day is over. Today has new levels."}"#.utf8)) as NodeLink.Top) {
            XCTAssertEqual($0.localizedDescription, "That day is over. Today has new levels.")
        }
    }

    func testUnsentSolvesAreKeptOnThePhone() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nodelink-\(UUID().uuidString).json")
        let book = NodeLinkPending(url: url)
        book.add(.init(net: "testnet", day: 20000, level: 1, moves: moves))
        XCTAssertEqual(NodeLinkPending(url: url).all().first?.moves, moves)
        book.remove(.init(net: "testnet", day: 20000, level: 1, moves: moves))
        XCTAssertTrue(NodeLinkPending(url: url).all().isEmpty)
    }

    func testAWinIsKeptUntilTheServerAnswers() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("p.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let book = NodeLinkPending(url: url)
        let first = NodeLinkPending.Item(net: "testnet", day: 20000, level: 8, moves: [1, 2], address: "egot1a")
        let better = NodeLinkPending.Item(net: "testnet", day: 20000, level: 8, moves: [1], address: "egot1a")
        let other = NodeLinkPending.Item(net: "testnet", day: 20000, level: 8, moves: [1, 2], address: "egot1b")
        book.add(first)
        book.add(other)
        book.add(better)
        XCTAssertEqual(NodeLinkPending(url: url).all(), [other, better])
        book.remove(first)
        XCTAssertEqual(book.all(), [other, better])
        book.remove(better)
        XCTAssertEqual(book.all(), [other])
        XCTAssertTrue(NodeLinkPending.keeps(after: NodeLink.Failure.offline))
        XCTAssertTrue(NodeLinkPending.keeps(after: NodeLink.Failure.service("Too fast, wait a minute")))
        XCTAssertFalse(NodeLinkPending.keeps(after: NodeLink.Failure.service("That day is over. Today has new levels.")))
        let old = #"[{"net":"testnet","day":20000,"level":3,"moves":[4]}]"#
        try Data(old.utf8).write(to: url)
        XCTAssertEqual(book.all().first?.level, 3)
        XCTAssertNil(book.all().first?.address)
    }

    private func digest(_ net: String, _ day: Int, _ count: Int) -> String {
        var text = ""
        for i in 0..<count {
            let l = NodeLink.level(net: net, day: day, index: i)
            text += ([l.w, l.h, l.hub, l.par] + l.tiles).map(String.init).joined(separator: ",") + "\n"
        }
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func testLevelsBuiltHereMatchTheGameServers() {
        XCTAssertEqual(NodeLink.level(net: "testnet", day: 20810, index: 0), NodeLink.Level(id: 0, w: 4, h: 4, hub: 10, tiles: [1, 2, 9, 4, 6, 5, 7, 10, 12, 5, 7, 14, 4, 4, 5, 9], par: 26))
        XCTAssertEqual(digest("testnet", 20810, 30), "dc90839e1e4a3bb64de6eda97e3e418a6aba69837a634ac79cf95e7b577c91fe")
        XCTAssertEqual(digest("mainnet", 20820, 30), "24226bd60ff040f87405b8f56a847c5f96aa23a4b3ef6ef51c6a5d2bfdc4ce03")
    }

    func testALiteDayBuildsItsBoardsHere() throws {
        let lite = #"{"net":"testnet","mode":"instant","open":true,"opens_at":0,"day":20810,"ends_at":1798070400,"game_wallet":"egot1x","pot_uegoc":1000000000,"cap_uegoc":50000000,"min_balance_uegoc":100000000,"players":0,"total_points":0,"level_rules":"nodelink/v2","level_count":12,"me":null}"#
        let day = try JSONDecoder().decode(NodeLink.Day.self, from: Data(lite.utf8))
        XCTAssertEqual(day.levels.count, 12)
        XCTAssertEqual(day.levels[0].par, 26)
        XCTAssertEqual(day.levels[11], NodeLink.level(net: "testnet", day: 20810, index: 11))
        XCTAssertFalse(day.needsBoards)

        let far = day.reaching(40)
        XCTAssertEqual(far.levels.count, 45)
        XCTAssertEqual(Array(far.levels.prefix(12)), day.levels)
        XCTAssertEqual(far.levels[44], NodeLink.level(net: "testnet", day: 20810, index: 44))
        XCTAssertEqual(day.reaching(3), day)
        XCTAssertEqual(day.reaching(41, from: far).levels.count, 46)
        XCTAssertEqual(day.reaching(9_000).levels.count, NodeLink.maxLevels)

        let newer = lite.replacingOccurrences(of: "nodelink/v2", with: "nodelink/v3")
        let unknown = try JSONDecoder().decode(NodeLink.Day.self, from: Data(newer.utf8))
        XCTAssertTrue(unknown.levels.isEmpty)
        XCTAssertTrue(unknown.needsBoards)
    }

    func testTheNextDayGoesOnFromTheLastLevel() throws {
        let json = #"{"address":"egot1a","rank":1,"points":10,"streak":1,"bonus_pct":0,"est_uegoc":0,"levels":{"1":{"points":1,"stars":1,"taps":1},"hop":{"points":9,"stars":0,"taps":0}},"history":[{"day":1,"level":null,"game":"hop","points":9,"uegoc":1,"status":"paid","hash":null},{"day":1,"level":6,"game":"nodelink","points":9,"uegoc":1,"status":"paid","hash":null}]}"#
        var me = try JSONDecoder().decode(NodeLink.Me.self, from: Data(json.utf8))
        XCTAssertEqual(NodeLink.reached(me, stored: 0), 7)
        XCTAssertEqual(NodeLink.reached(me, stored: 12), 12)
        XCTAssertEqual(NodeLink.reached(nil, stored: 4), 4)
        me.reached = 20
        XCTAssertEqual(NodeLink.reached(me, stored: 12), 20)
        XCTAssertEqual(NodeLink.reached(nil, stored: 0), 0)
        XCTAssertEqual(NodeLink.reached(nil, stored: 9_000), NodeLink.maxLevels - 1)
    }

    func testTheBoardIsReadyBeforeAnyServerAnswers() throws {
        for net in EgoChain.allCases {
            let d = try XCTUnwrap(NodeLink.Day.starting(net: net, now: 1_798_300_000))
            XCTAssertEqual(d.day, 20_813)
            XCTAssertEqual(d.endsAt, 1_798_329_600)
            XCTAssertTrue(d.open)
            XCTAssertNil(d.me)
            let ready = d.reaching(23)
            XCTAssertEqual(ready.levels.count, 23 + NodeLink.levelsAhead)
            XCTAssertEqual(ready.levels[23], NodeLink.level(net: net.rawValue, day: 20_813, index: 23))
        }
    }

    /// The answer the testnet server gave an empty wallet: it names coins, then drops them.
    func testCoinsTheServerWillDropAreNotShown() throws {
        func hop(_ start: String) throws -> NodeLink.HopResult {
            let json = #"{"metres":50,"points":50,"paying":true,"payout":{"uegoc":2900000,"status":"queued"},"me":{"address":"egot1a","rank":2,"points":290,"streak":0,"bonus_pct":0,"est_uegoc":2900000,"earned_uegoc":2900000,"cap_uegoc":50000000,"cap_left_uegoc":47100000,"start":\#(start),"levels":{},"history":[]}}"#
            return try JSONDecoder().decode(NodeLink.HopResult.self, from: Data(json.utf8))
        }
        let r = try hop("null")
        let poor = r.checked(balance: 99_999_999, minBalance: 100_000_000)
        XCTAssertNil(poor.payout)
        XCTAssertEqual(poor.coins, "low_balance")
        XCTAssertEqual(poor.me.earned, 0)
        XCTAssertEqual(poor.me.capLeftUegoc, 50_000_000)
        XCTAssertEqual(poor.metres, 50)
        XCTAssertEqual(r.checked(balance: 100_000_000, minBalance: 100_000_000), r)
        XCTAssertEqual(r.checked(balance: nil, minBalance: 100_000_000), r)
        let started = try hop(#"{"cap_uegoc":30000000,"left_uegoc":70000000}"#)
        XCTAssertEqual(started.checked(balance: 0, minBalance: 100_000_000), started)
        let solve = NodeLink.Solve(solved: true, taps: 24, stars: 3, points: 240, improved: true, me: r.me, payout: r.payout, coins: nil)
        XCTAssertNil(solve.checked(balance: 0, minBalance: 100_000_000).payout)
        XCTAssertEqual(solve.checked(balance: 0, minBalance: 100_000_000).coins, "low_balance")
    }
}
