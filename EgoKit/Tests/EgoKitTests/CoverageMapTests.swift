import XCTest
@testable import EgoKit

final class CoverageMapTests: XCTestCase {
    private let secret = (0..<32).map { UInt8($0) }
    private let home = CoverageMap.Cell(lat: 4266, lon: 2116)

    func testAPlaceBecomesAOneKilometreSquare() {
        XCTAssertEqual(CoverageMap.Cell(latitude: 42.6629, longitude: 21.1655), home)
        XCTAssertEqual(CoverageMap.Cell(latitude: -33.861, longitude: -70.005), CoverageMap.Cell(lat: -3387, lon: -7001))
        XCTAssertEqual(CoverageMap.Cell(latitude: 90, longitude: 180), CoverageMap.Cell(lat: 8999, lon: 17999))
        XCTAssertNil(CoverageMap.Cell(latitude: 91, longitude: 0))
        XCTAssertNil(CoverageMap.Cell(latitude: .nan, longitude: 0))
    }

    func testTagsMatchAndroidAndCannotLinkTwoPlacesOrDays() {
        let tag = CoverageMap.tag(secret: secret, day: 20_000, cell: home)
        XCTAssertEqual(tag, "72fa930e8259a6408a88ae75dd9728f8")
        XCTAssertNotEqual(tag, CoverageMap.tag(secret: secret, day: 20_001, cell: home))
        XCTAssertNotEqual(tag, CoverageMap.tag(secret: secret, day: 20_000, cell: .init(lat: 4266, lon: 2117)))
    }

    func testASquareIsReportedOnceADayUnlessTheNetworkGetsBetter() {
        XCTAssertTrue(CoverageMap.due([:], day: 5, cell: home, net: "4g"))
        let sent = CoverageMap.noted([:], day: 5, cell: home, net: "4g")
        XCTAssertFalse(CoverageMap.due(sent, day: 5, cell: home, net: "4g"))
        XCTAssertTrue(CoverageMap.due(sent, day: 5, cell: home, net: "5g"))
        XCTAssertTrue(CoverageMap.due(sent, day: 6, cell: home, net: "4g"))
        XCTAssertFalse(CoverageMap.due(sent, day: 6, cell: home, net: "wifi"))
        XCTAssertEqual(CoverageMap.noted(sent, day: 6, cell: home, net: "4g").count, 1)
    }

    func testAReportCarriesNothingAboutTheWalletAndAreasDecode() throws {
        let r = CoverageMap.Report(cell: home.list, day: 20_000, net: "4g", os: "ios", tag: String(repeating: "0", count: 32))
        let text = String(decoding: try JSONEncoder().encode(r), as: UTF8.self)
        XCTAssertTrue(text.contains("[4266,2116]"))
        XCTAssertFalse(text.contains("address"))
        let json = #"{"cells":[{"cell":[4266,2116],"lat":42.665,"lon":21.165,"net":"5g","dbm":null,"phones":2,"android":true,"ios":false,"day":20000}],"today":20000}"#
        let area = try XCTUnwrap(JSONDecoder().decode(CoverageMap.Areas.self, from: Data(json.utf8)).cells.first)
        XCTAssertEqual(area.phones, 2)
        XCTAssertEqual(CoverageMap.quality(area.dbm), .unknown)
        XCTAssertEqual(CoverageMap.quality(-85), .strong)
    }
}
