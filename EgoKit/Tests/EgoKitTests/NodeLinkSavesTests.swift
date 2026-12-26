import XCTest
@testable import EgoKit

final class NodeLinkSavesTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "NodeLinkSavesTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func saves(_ address: String, net: String = "testnet") -> NodeLinkSaves {
        NodeLinkSaves(net: net, address: address, defaults: defaults)
    }

    private func oldSaves() throws {
        defaults.set(try JSONEncoder().encode([0: 3, 3: 2]), forKey: "nodelink2.local.testnet.100")
        defaults.set(Data([7]), forKey: "nodelink2.testnet.100.4")
    }

    func testEachWalletHasItsOwnProgress() {
        saves("a").setStars([0: 3, 1: 2], day: 100)
        saves("a").setBoard(Data([1]), day: 100, level: 2)
        saves("a").setReached(2)
        XCTAssertEqual(saves("a").stars(day: 100), [0: 3, 1: 2])
        XCTAssertEqual(saves("a").board(day: 100, level: 2), Data([1]))
        XCTAssertEqual(saves("a").reached(today: 101), 2)
        XCTAssertEqual(saves("b").stars(day: 100), [:])
        XCTAssertNil(saves("b").board(day: 100, level: 2))
        XCTAssertEqual(saves("b").reached(today: 101), 0)
        XCTAssertEqual(saves("a", net: "mainnet").reached(today: 101), 0)
    }

    func testTheFirstWalletAfterTheUpdateKeepsTheOldSaves() throws {
        try oldSaves()
        XCTAssertEqual(saves("a").reached(today: 101), 4)
        saves("a").setReached(4)
        XCTAssertEqual(saves("a").stars(day: 100), [0: 3, 3: 2])
        XCTAssertEqual(saves("a").board(day: 100, level: 4), Data([7]))
        XCTAssertEqual(saves("b").reached(today: 101), 0)
        XCTAssertEqual(saves("b").stars(day: 100), [:])
        XCTAssertNil(saves("b").board(day: 100, level: 4))
        saves("a").setBoard(Data([8]), day: 100, level: 4)
        XCTAssertEqual(saves("a").board(day: 100, level: 4), Data([8]))
    }

    func testEachWalletHasItsOwnBlockHopBest() {
        defaults.set(300, forKey: "blockhop.best")
        XCTAssertEqual(saves("a").hopBest(), 300)
        XCTAssertEqual(saves("b").hopBest(), 0)
        XCTAssertEqual(saves("a", net: "mainnet").hopBest(), 0)
        saves("b").setHopBest(40)
        saves("a").setHopBest(310)
        XCTAssertEqual(saves("a").hopBest(), 310)
        XCTAssertEqual(saves("b").hopBest(), 40)
    }

    func testANewWalletDoesNotTakeTheOldSavesOfOneThatPlayed() throws {
        try oldSaves()
        defaults.set(9, forKey: "nodelink2.reached.testnet.a")
        XCTAssertEqual(saves("b").reached(today: 101), 0)
        saves("b").setReached(1)
        XCTAssertEqual(saves("b").stars(day: 100), [:])
        XCTAssertEqual(saves("a").reached(today: 101), 9)
        XCTAssertEqual(saves("a").stars(day: 100), [0: 3, 3: 2])
        XCTAssertEqual(saves("b").stars(day: 100), [:])
    }
}
