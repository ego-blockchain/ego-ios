import XCTest
@testable import EgoKit

final class ContractCallTests: XCTestCase {
    static let notary = "bb5be9c7f0d1569d602bd759b289b2a9b83b1258"
    static let sender = "egot1yzskw067qn4f8zwyh4vzxljxtv79mph8nyd3tc5p"
    static let first = "sha256:5b2c1ec38435b11383b53f001c7addc676395e228a1ac345a5f9cccaca593e16"
    static let second = "sha256:e125f63ca6034bacf8281214c1627a7d1b6ae6e0cf94a02066f0143a738520ae"
    static let vectorArgs = "7368613235363a35623263316563333834333562313133383362353366303031633761646463363736333935653232386131616333343561356639636363616361353933653136207368613235363a65313235663633636136303334626163663832383132313463313632376137643162366165366530636639346130323036366630313433613733383532306165"

    func testTheNotarizeCallAcceptedOnChainRebuildsExactly() throws {
        let args = try ContractCalls.text("\(Self.first) \(Self.second)")
        XCTAssertEqual(args.hex, Self.vectorArgs)
        let memo = ContractCalls.memo(entrypoint: "notarize", argsHex: args.hex)
        XCTAssertEqual(memo, "call:notarize:677933e22ab7737c")
        let bytes = Transactions.signingBytesV3(from: Self.sender, to: Self.notary, amount: 0, nonce: 349, timestamp: 1_796_688_904,
                                                chainId: 1, fee: 600_000, priorityFee: 0, txType: "call", memo: memo)
        XCTAssertEqual("0x" + Hex.encode(Blake2s.hash(bytes)), "0xf194d30910e96596bf2551b938235b9cef37bde8fc1c3c5d0a55a5e3a99d3c9a")
    }

    func testNoArgumentsHashTheEmptyText() throws {
        XCTAssertEqual(ContractCalls.memo(entrypoint: "ping", argsHex: ""), "call:ping:af1349b9f5f9a1a6")
        for args in [try ContractCalls.decode(kind: nil, value: nil), try ContractCalls.decode(kind: "none", value: "ignored")] {
            XCTAssertEqual(args, .empty)
        }
    }

    func testTextIsItsUtf8BytesAndShowsQuoted() throws {
        let hello = try ContractCalls.decode(kind: "text", value: "hello")
        XCTAssertEqual(hello.hex, "68656c6c6f")
        XCTAssertEqual(hello.shown, "\"hello\"")
        XCTAssertEqual(hello.text, "hello")
        XCTAssertEqual(ContractCalls.memo(entrypoint: "say", argsHex: hello.hex), "call:say:3341faaba98acf8a")
        XCTAssertEqual(try ContractCalls.text("é").hex, "c3a9")
        let long = try ContractCalls.text(String(repeating: "a", count: 301))
        XCTAssertEqual(long.shown, "\"" + String(repeating: "a", count: 300) + "…\"")
        XCTAssertEqual(try ContractCalls.text(String(repeating: "a", count: 300)).shown, "\"" + String(repeating: "a", count: 300) + "\"")
        XCTAssertNoThrow(try ContractCalls.text(String(repeating: "a", count: 16 * 1024)))
        XCTAssertThrowsError(try ContractCalls.text(String(repeating: "a", count: 16 * 1024 + 1)))
    }

    func testNumbersAreEightBytesLittleEndianEach() throws {
        let two = try ContractCalls.decode(kind: "u64", value: ["1", "2"])
        XCTAssertEqual(two.hex, "01000000000000000200000000000000")
        XCTAssertEqual(two.shown, "1, 2")
        XCTAssertEqual(ContractCalls.memo(entrypoint: "add", argsHex: two.hex), "call:add:239b8b53a00ffb25")
        XCTAssertEqual(try ContractCalls.decode(kind: "u64", value: [42]).hex, "2a00000000000000")
        XCTAssertEqual(try ContractCalls.numbers(["18446744073709551615"]).hex, "ffffffffffffffff")
        XCTAssertEqual(try ContractCalls.numbers([" 7 "]).shown, "7")
        XCTAssertEqual(try ContractCalls.numbers([]).hex, "")
        for bad in ["-1", "-0", "1.5", "1e+21", "18446744073709551616", "", "x"] {
            XCTAssertThrowsError(try ContractCalls.numbers([bad]), bad)
        }
        XCTAssertNoThrow(try ContractCalls.numbers(Array(repeating: "1", count: 64)))
        XCTAssertThrowsError(try ContractCalls.numbers(Array(repeating: "1", count: 65)))
        XCTAssertThrowsError(try ContractCalls.decode(kind: "u64", value: "5"))
    }

    func testHexIsLowercasedWithoutItsPrefix() throws {
        let h = try ContractCalls.decode(kind: "hex", value: "0xABcd")
        XCTAssertEqual(h.hex, "abcd")
        XCTAssertEqual(h.shown, "hex abcd")
        XCTAssertEqual(try ContractCalls.hex("0x0xab").hex, "ab")
        XCTAssertEqual(try ContractCalls.hex("").hex, "")
        let wide = String(repeating: "ab", count: 33)
        XCTAssertEqual(try ContractCalls.hex(wide).shown, "hex " + String(repeating: "ab", count: 32) + "…")
        XCTAssertNoThrow(try ContractCalls.hex(String(repeating: "0", count: 32 * 1024)))
        for bad in ["abc", "zz", "0Xab", String(repeating: "0", count: 32 * 1024 + 2)] {
            XCTAssertThrowsError(try ContractCalls.hex(bad))
        }
        XCTAssertThrowsError(try ContractCalls.decode(kind: "bytes", value: "ab"))
    }

    func testFingerprintsGetTheirOwnRows() {
        let both = ContractCalls.view(of: "\(Self.first) \(Self.second)")
        XCTAssertEqual(both.fingerprints, [Self.first, Self.second])
        XCTAssertEqual(both.rest, "")
        let mixed = ContractCalls.view(of: "scan of \(Self.first)  page 2")
        XCTAssertEqual(mixed.fingerprints, [Self.first])
        XCTAssertEqual(mixed.rest, "scan of page 2")
        XCTAssertEqual(ContractCalls.view(of: "sha256:abc").fingerprints, [])
        XCTAssertEqual(ContractCalls.view(of: Self.first.uppercased()).fingerprints, [])
    }

    func testAContractCallGoesToTheContractItRunsOn() throws {
        let key = try EgoKey(seed: [UInt8](repeating: 7, count: 32))
        let tx = try Transactions.contractCall(key: key, contract: Self.notary, entrypoint: "notarize", argsHex: Self.vectorArgs,
                                               nonce: 5, timestamp: 1_800_000_000)
        XCTAssertEqual(tx.to, Self.notary)
        XCTAssertEqual(tx.contractAddr, Self.notary)
        XCTAssertEqual(tx.entrypoint, "notarize")
        XCTAssertEqual(tx.callArgs, Self.vectorArgs)
        XCTAssertEqual(tx.amount, 0)
        XCTAssertEqual(tx.feeUegoc, 600_000)
        XCTAssertEqual(tx.txType, "call")
        XCTAssertEqual(tx.txVersion, 3)
        XCTAssertEqual(tx.memo, "call:notarize:677933e22ab7737c")
        let bytes = Transactions.signingBytesV3(from: key.address, to: Self.notary, amount: 0, nonce: 5, timestamp: 1_800_000_000,
                                                chainId: EgoNetwork.chainId, fee: 600_000, priorityFee: 0, txType: "call",
                                                memo: "call:notarize:677933e22ab7737c")
        XCTAssertEqual(tx.hash, "0x" + Hex.encode(Blake2s.hash(bytes)))

        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tx)) as? [String: Any]
        XCTAssertEqual(json?["contract_addr"] as? String, Self.notary)
        XCTAssertEqual(json?["entrypoint"] as? String, "notarize")
        XCTAssertEqual(json?["call_args"] as? String, Self.vectorArgs)
        XCTAssertEqual(json?["tx_type"] as? String, "call")
        XCTAssertEqual(try JSONDecoder().decode(SignedTransaction.self, from: JSONEncoder().encode(tx)), tx)
    }

    func testBadCallsAreRefusedBeforeSigning() throws {
        let key = try EgoKey(seed: [UInt8](repeating: 7, count: 32))
        let call = { (contract: String, fn: String, args: String) in
            try Transactions.contractCall(key: key, contract: contract, entrypoint: fn, argsHex: args, nonce: 1)
        }
        XCTAssertThrowsError(try call("not-a-contract", "notarize", "")) { XCTAssertEqual($0 as? ContractCallError, .badContract) }
        XCTAssertThrowsError(try call(Self.notary.uppercased(), "notarize", "")) { XCTAssertEqual($0 as? ContractCallError, .badContract) }
        XCTAssertThrowsError(try call(Self.notary, "no-dash", "")) { XCTAssertEqual($0 as? ContractCallError, .badFunction) }
        XCTAssertThrowsError(try call(Self.notary, "", "")) { XCTAssertEqual($0 as? ContractCallError, .badFunction) }
        XCTAssertThrowsError(try call(Self.notary, String(repeating: "f", count: 65), "")) { XCTAssertEqual($0 as? ContractCallError, .badFunction) }
        XCTAssertThrowsError(try call(Self.notary, "notarize", "ABCD"))
        XCTAssertThrowsError(try call(Self.notary, "notarize", "abc"))
    }

    func testTransactionsWithoutContractFieldsStayTheSame() throws {
        let key = try EgoKey(seed: [UInt8](repeating: 7, count: 32))
        let you = try EgoKey(seed: [UInt8](repeating: 8, count: 32)).address
        let tx = try Transactions.transfer(key: key, to: you, amount: 5, nonce: 1, fee: 1_000, timestamp: 1_800_000_000, version: 3)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tx)) as? [String: Any]
        XCTAssertNil(json?["contract_addr"])
        XCTAssertNil(json?["entrypoint"])
    }

    func testReadsTakeTheFirstEightBytesLittleEndian() throws {
        XCTAssertEqual(ContractCalls.value(ofReturnHex: "2a00000000000000ff"), 42)
        XCTAssertEqual(ContractCalls.value(ofReturnHex: "05"), 5)
        XCTAssertEqual(ContractCalls.value(ofReturnHex: ""), 0)
        let answer = try JSONDecoder().decode(ContractQueryResult.self, from: Data(#"{"success":true,"returnHex":"0300000000000000","error":null,"ruUsed":12}"#.utf8))
        XCTAssertEqual(answer.value, 3)
        XCTAssertEqual(answer.ruUsed, 12)
    }

    func testTheSiteNamesItsContractInEgoAppJson() {
        XCTAssertEqual(ContractCalls.appContract(from: Data(#"{"contract":" BB5BE9C7F0D1569D602BD759B289B2A9B83B1258 "}"#.utf8)), Self.notary)
        XCTAssertNil(ContractCalls.appContract(from: Data(#"{"contract":"nope"}"#.utf8)))
        XCTAssertNil(ContractCalls.appContract(from: Data(#"{}"#.utf8)))
        XCTAssertNil(ContractCalls.appContract(from: Data("not json".utf8)))
    }

    func testActivityPassesThroughAsPlainValues() throws {
        let json = #"[{"seq":1,"ok":true,"error":null,"args_hex":"ab","ru_used":5,"events":[]}]"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let list = try XCTUnwrap(value.any as? [[String: Any]])
        XCTAssertEqual(list.first?["args_hex"] as? String, "ab")
        XCTAssertEqual((list.first?["ok"] as? NSNumber)?.boolValue, true)
        XCTAssertEqual((list.first?["ru_used"] as? NSNumber)?.int64Value, 5)
        XCTAssertTrue(list.first?["error"] is NSNull)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)), value)
    }

    func testASiteGetsTenRequestsAMinute() {
        var limit = SiteRateLimit(limit: 10, window: 60)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<10 { XCTAssertTrue(limit.allow("example", now: start.addingTimeInterval(Double(i)))) }
        XCTAssertFalse(limit.allow("example", now: start.addingTimeInterval(30)))
        XCTAssertTrue(limit.allow("other", now: start.addingTimeInterval(30)))
        XCTAssertTrue(limit.allow("example", now: start.addingTimeInterval(60)))
    }
}
