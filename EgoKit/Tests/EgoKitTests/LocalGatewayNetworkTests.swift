#if canImport(Network)
import XCTest
@testable import EgoKit

final class LocalGatewayNetworkTests: XCTestCase {
    func testATestnetWalletSkipsAMainnetGatewayOnTheWiFi() {
        XCTAssertTrue(LocalGatewayBrowser.sameNetwork("egot1yzskw067qn4f8zwyh4vzxljxtv79mph8nyd3tc5p", on: .testnet))
        XCTAssertFalse(LocalGatewayBrowser.sameNetwork("ego1yqpvhuwdttnyq7mp0uxkum7g7vw7msxvfct8eksv", on: .testnet))
    }

    func testAMainnetWalletSkipsATestnetGateway() {
        XCTAssertTrue(LocalGatewayBrowser.sameNetwork("ego1yqpvhuwdttnyq7mp0uxkum7g7vw7msxvfct8eksv", on: .mainnet))
        XCTAssertFalse(LocalGatewayBrowser.sameNetwork("egot1yzskw067qn4f8zwyh4vzxljxtv79mph8nyd3tc5p", on: .mainnet))
    }

    func testAGatewayThatDoesntNameItsNodeIsKept() {
        XCTAssertTrue(LocalGatewayBrowser.sameNetwork("", on: .testnet))
        XCTAssertTrue(LocalGatewayBrowser.sameNetwork("", on: .mainnet))
    }
}
#endif
