import XCTest
@testable import EgoKit

final class NodeStatusTests: XCTestCase {
    private let now: Int64 = 1_800_000_000

    private func seen(_ ago: Int64?, running: Int64 = 86_400, listening: Bool = true) -> NodeSighting {
        NodeSighting(address: "a", now: now, lastSeen: ago.map { now - $0 }, watchingSince: now - running, listening: listening)
    }

    func testAGatewayAnswerDecodes() throws {
        let json = """
        {"address":"a","now":1800000000,"this_node":false,"last_seen":1799999970,"version":"0.3.723","watching_since":1799990000,"listening":true,
         "last_checkin":null,"blocks_24h":3,"blocks_7d":20,"last_block_height":500,"last_block_at":1799999000}
        """
        let s = try JSONDecoder().decode(NodeSighting.self, from: Data(json.utf8))
        XCTAssertEqual(s.quietFor, 30)
        XCTAssertEqual(s.blocks7d, 20)
        XCTAssertNil(s.lastCheckin)
        XCTAssertTrue(s.canTellOffline)
    }

    func testOneGatewayThatHeardItIsEnoughForOnline() throws {
        let s = try XCTUnwrap(NodeWatch.summary([seen(7_200), seen(nil), seen(20)]))
        XCTAssertEqual(s.verdict, .online)
        XCTAssertTrue(s.online)
        XCTAssertEqual(s.quietFor, 20)
    }

    func testOfflineNeedsTwoGatewaysThatWereListening() {
        XCTAssertEqual(NodeWatch.summary([seen(7_200)])?.verdict, .unknown)
        XCTAssertEqual(NodeWatch.summary([seen(7_200), seen(nil, running: 60)])?.verdict, .unknown)
        XCTAssertEqual(NodeWatch.summary([seen(7_200), seen(7_200, listening: false)])?.verdict, .unknown)
        XCTAssertEqual(NodeWatch.summary([seen(7_200), seen(nil)])?.verdict, .offline)
        XCTAssertNil(NodeWatch.summary([]))
    }

    func testAFreshBlockCountsAsASignOfLife() throws {
        var made = seen(nil)
        made.blocks24h = 1
        made.blocks7d = 1
        made.lastBlockHeight = 9
        made.lastBlockAt = now - 40
        let s = try XCTUnwrap(NodeWatch.summary([made, seen(nil)]))
        XCTAssertEqual(s.verdict, .online)
        XCTAssertEqual(s.lastBlockHeight, 9)
        XCTAssertEqual(s.lastBlockAgo, 40)
    }

    func testEachOutageAlertsOnceAndOnlyAfterItWasOnline() throws {
        let on = try XCTUnwrap(NodeWatch.summary([seen(30)]))
        let off = try XCTUnwrap(NodeWatch.summary([seen(7_200), seen(7_200)]))
        XCTAssertFalse(NodeWatch.note(.init(), off, now: now).alert)
        let online = NodeWatch.note(.init(), on, now: now)
        XCTAssertFalse(online.alert)
        XCTAssertEqual(online.book.lastOnline, now - 30)
        let first = NodeWatch.note(online.book, off, now: now + 7_200)
        XCTAssertTrue(first.alert)
        XCTAssertFalse(NodeWatch.note(first.book, off, now: now + 9_000).alert)
        let again = NodeWatch.note(first.book, on, now: now + 10_000)
        XCTAssertTrue(NodeWatch.note(again.book, off, now: now + 20_000).alert)
    }
}
