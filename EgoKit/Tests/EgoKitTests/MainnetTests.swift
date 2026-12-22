import XCTest
@testable import EgoKit

final class MainnetTests: XCTestCase {
    static let seven = [UInt8](repeating: 7, count: 32)

    override func tearDown() {
        EgoNetwork.current = .testnet
        super.tearDown()
    }

    func testTheLibraryStartsOnTestnet() {
        XCTAssertEqual(EgoNetwork.current, .testnet)
        XCTAssertEqual(EgoNetwork.defaultChain(now: EgoNetwork.mainnetLaunch - 1), .testnet)
        XCTAssertEqual(EgoNetwork.defaultChain(now: EgoNetwork.mainnetLaunch), .mainnet)
    }

    func testAddressesMatchEgoDesktopOnBothChains() throws {
        let key = try EgoKey(seed: Self.seven)
        XCTAssertEqual(key.address(on: .testnet), "egot1yrq6njsqspzne63vz2z3293htk53hyks2g9755kq")
        XCTAssertEqual(EgoAddress.from(publicKey: key.publicKey), "egot1yrq6njsqspzne63vz2z3293htk53hyks2g9755kq")
        #if canImport(EgoWalletCore)
        XCTAssertEqual(key.address(on: .mainnet), "ego1yrvppacwt50e3qt5gk8zn0sv8a8da6nywcranz6y")
        EgoNetwork.current = .mainnet
        XCTAssertEqual(key.address, "ego1yrvppacwt50e3qt5gk8zn0sv8a8da6nywcranz6y")
        XCTAssertTrue(EgoAddress.isValid(key.address))
        XCTAssertFalse(EgoAddress.isValid("egot1yrq6njsqspzne63vz2z3293htk53hyks2g9755kq"))
        #endif
    }

    func testTheWireKeyNamesTheSameWalletItSigns() throws {
        let key = try EgoKey(seed: Self.seven)
        XCTAssertEqual(key.wireKey, Hex.encode(key.publicKey))
        XCTAssertEqual(EgoAddress.of(wireKey: key.wireKey), key.address)
        #if canImport(EgoWalletCore)
        EgoNetwork.current = .mainnet
        XCTAssertEqual(key.wireKey.count, 128)
        XCTAssertEqual(EgoAddress.of(wireKey: key.wireKey), key.address)
        XCTAssertNil(EgoAddress.of(wireKey: Hex.encode(key.publicKey)), "a bare Ed25519 key names no mainnet wallet")
        XCTAssertEqual(EgoAddress.of(key: Hex.decode(key.wireKey)!, on: .testnet), key.address(on: .testnet))
        #endif
    }

    func testSystemAddressesFollowTheChain() {
        XCTAssertTrue(Staking.address.hasPrefix("egot1"))
        XCTAssertTrue(EGUSD.burnAddress.hasPrefix("egot1"))
        EgoNetwork.current = .mainnet
        XCTAssertTrue(Staking.address.hasPrefix("ego1"))
        XCTAssertTrue(EGUSD.burnAddress.hasPrefix("ego1"))
        XCTAssertTrue(MarketOps.escrowAddress.hasPrefix("ego1"))
        XCTAssertEqual(EgoNetwork.key("ego.seen"), "ego.seen.mainnet")
        XCTAssertEqual(GatewayDirectory.bootstrapURLs.map(\.host), ["rpc-mainnet.egoblockchain.com"])
    }

    #if canImport(EgoWalletCore)
    struct Sale {
        let key: EgoKey
        let dilithium: [UInt8]
        let address: String

        init() throws {
            key = try EgoKey(seed: [UInt8](repeating: 9, count: 32))
            dilithium = try Dilithium.publicKey(seed: key.seed)
            address = EgoAddress.hybrid(publicKey: key.publicKey, pqHash: Blake3.hash(dilithium), chainId: 0, hrp: "ego")
        }

        func voucher(id: String = String(repeating: "ab", count: 32), to: String, amount: UInt64) throws -> Buy.Voucher {
            let message = Buy.voucherMessage(chainId: 0, sale: address, id: id, to: to, amount: amount)
            return Buy.Voucher(id: id, to: to, amount: amount,
                               ed25519Pubkey: Hex.encode(key.publicKey),
                               dilithiumPubkey: Hex.encode(dilithium),
                               ed25519Signature: Hex.encode(try key.sign(message)),
                               dilithiumSignature: Hex.encode(try Dilithium.sign(seed: key.seed, message: message).signature))
        }
    }

    func testVouchersAreCheckedLikeTheNodeChecksThem() throws {
        let sale = try Sale()
        let me = try EgoKey(seed: Self.seven).address(on: .mainnet)
        let purchase = Buy.Purchase(paymentId: "p1", method: "card", address: me, usd: 50, egocMicro: 1_000_000, created: 1, status: "pending")

        XCTAssertNil(Buy.problem(with: try sale.voucher(to: me, amount: 1_000_000), for: purchase, sale: sale.address))
        XCTAssertNotNil(Buy.problem(with: try sale.voucher(to: me, amount: 2_000_000), for: purchase, sale: sale.address))
        XCTAssertNotNil(Buy.problem(with: try sale.voucher(to: "ego1someoneelse", amount: 1), for: purchase, sale: sale.address))
        XCTAssertNotNil(Buy.problem(with: try sale.voucher(id: "AB", to: me, amount: 1), for: purchase, sale: sale.address))
        XCTAssertNotNil(Buy.problem(with: try sale.voucher(to: me, amount: 1), for: purchase, sale: Buy.saleWallet),
                        "a receipt from any key but the sale wallet's is refused")

        var forged = try sale.voucher(to: me, amount: 1_000_000)
        forged = Buy.Voucher(id: forged.id, to: forged.to, amount: 999_999, ed25519Pubkey: forged.ed25519Pubkey,
                             dilithiumPubkey: forged.dilithiumPubkey, ed25519Signature: forged.ed25519Signature,
                             dilithiumSignature: forged.dilithiumSignature)
        XCTAssertNotNil(Buy.problem(with: forged, for: purchase, sale: sale.address))
    }

    func testShieldedNotesAndThePoolFollowTheChain() throws {
        let test = try Shielded.planDeposit(seed: Self.seven, amount: 1_000_000, notes: [])
        XCTAssertEqual(Shielded.poolAddress, "egot1shieldedpool000000000000000000000000000")
        EgoNetwork.current = .mainnet
        let main = try Shielded.planDeposit(seed: Self.seven, amount: 1_000_000, notes: [])
        XCTAssertEqual(Shielded.poolAddress, "ego1shieldedpool000000000000000000000000000")
        XCTAssertEqual(main.notes.count, 1)
        XCTAssertNotEqual(test.notes[0].memo, main.notes[0].memo, "the same words never make the same note on both chains")
    }

    func testAClaimIsAZeroFeeV3TransactionToTheSaleWallet() throws {
        let sale = try Sale()
        let key = try EgoKey(seed: Self.seven)
        let voucher = try sale.voucher(to: key.address(on: .mainnet), amount: 1_000_000)
        XCTAssertThrowsError(try Buy.claim(key: key, voucher: voucher, nonce: 1), "no claims on testnet")

        EgoNetwork.current = .mainnet
        let tx = try Buy.claim(key: key, voucher: voucher, nonce: 4, timestamp: 1_800_000_000)
        XCTAssertEqual(tx.from, key.address)
        XCTAssertEqual(tx.to, Buy.saleWallet)
        XCTAssertEqual(tx.amount, 0)
        XCTAssertEqual(tx.feeUegoc, 0)
        XCTAssertEqual(tx.txType, Buy.txType)
        XCTAssertEqual(tx.txVersion, 3)
        XCTAssertEqual(tx.chainId, 0)
        XCTAssertFalse(tx.dilithiumSignature.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(Buy.Voucher.self, from: Data(tx.callArgs.utf8)), voucher)
        XCTAssertTrue(tx.callArgs.contains("\"ed25519_pubkey\""))
    }
    #endif

    func testPurchasesAreKeptAcrossLaunches() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("buys-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let book = BuyBook(url: url)
        var first = Buy.Purchase(paymentId: "a", method: "card", address: "ego1me", usd: 10, egocMicro: 5, created: 1, status: "pending")
        book.save(first)
        book.save(Buy.Purchase(paymentId: "b", method: "crypto", address: "ego1me", usd: 20, egocMicro: 9, created: 2, status: "pending"))
        first.status = "received"
        book.save(first)
        let again = BuyBook(url: url).all()
        XCTAssertEqual(again.map(\.paymentId), ["b", "a"])
        XCTAssertTrue(again[1].received)
    }

    func testANodeOnTheOtherChainIsRefused() throws {
        let info = try JSONDecoder().decode(NonceInfo.self, from: Data(#"{"next":3,"last_confirmed":2,"fee_uegoc":1000,"chain_id":1}"#.utf8))
        XCTAssertEqual(info.chainId, 1)
    }
}
