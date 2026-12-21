import Foundation

public enum TransactionError: Error, Equatable {
    case memoTooLong
    case badRecipient
    case zeroAmount
}

public struct SignedTransaction: Codable, Equatable {
    public let hash: String
    public let from: String
    public let to: String
    public let amount: UInt64
    public let memo: String?
    public let timestamp: Int64
    public let signature: String
    public let status: String
    public let nonce: UInt64
    public let publicKeyEd25519: String
    public let feeUegoc: UInt64
    public let txType: String
    public let txVersion: Int
    public let chainId: Int
    /// The body of a DAO or hold operation. Not signed itself: the signed memo commits to it.
    public var callArgs: String = ""
    /// The wallet's Dilithium (ML-DSA-44) public key and its signature over the same
    /// bytes as `signature`, both hex. Empty in transactions saved by older builds.
    public var dilithiumPubkey: String = ""
    public var dilithiumSignature: String = ""
    public var contractAddr: String = ""
    public var entrypoint: String = ""

    enum CodingKeys: String, CodingKey {
        case hash, from, to, amount, memo, timestamp, signature, status, nonce
        case publicKeyEd25519 = "public_key_ed25519"
        case feeUegoc = "fee_uegoc"
        case txType = "tx_type"
        case txVersion = "tx_version"
        case chainId = "chain_id"
        case callArgs = "call_args"
        case dilithiumPubkey = "dilithium_pubkey"
        case dilithiumSignature = "dilithium_signature"
        case contractAddr = "contract_addr"
        case entrypoint
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(hash, forKey: .hash)
        try c.encode(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try c.encode(amount, forKey: .amount)
        if let memo { try c.encode(memo, forKey: .memo) } else { try c.encodeNil(forKey: .memo) }
        try c.encode(timestamp, forKey: .timestamp)
        try c.encode(signature, forKey: .signature)
        try c.encode(status, forKey: .status)
        try c.encode(nonce, forKey: .nonce)
        try c.encode(publicKeyEd25519, forKey: .publicKeyEd25519)
        try c.encode(feeUegoc, forKey: .feeUegoc)
        try c.encode(txType, forKey: .txType)
        try c.encode(txVersion, forKey: .txVersion)
        try c.encode(chainId, forKey: .chainId)
        if !callArgs.isEmpty { try c.encode(callArgs, forKey: .callArgs) }
        if !dilithiumPubkey.isEmpty { try c.encode(dilithiumPubkey, forKey: .dilithiumPubkey) }
        if !dilithiumSignature.isEmpty { try c.encode(dilithiumSignature, forKey: .dilithiumSignature) }
        if !contractAddr.isEmpty { try c.encode(contractAddr, forKey: .contractAddr) }
        if !entrypoint.isEmpty { try c.encode(entrypoint, forKey: .entrypoint) }
    }
}

extension SignedTransaction {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            hash: try c.decode(String.self, forKey: .hash),
            from: try c.decode(String.self, forKey: .from),
            to: try c.decode(String.self, forKey: .to),
            amount: try c.decode(UInt64.self, forKey: .amount),
            memo: try c.decodeIfPresent(String.self, forKey: .memo),
            timestamp: try c.decode(Int64.self, forKey: .timestamp),
            signature: try c.decode(String.self, forKey: .signature),
            status: try c.decode(String.self, forKey: .status),
            nonce: try c.decode(UInt64.self, forKey: .nonce),
            publicKeyEd25519: try c.decode(String.self, forKey: .publicKeyEd25519),
            feeUegoc: try c.decode(UInt64.self, forKey: .feeUegoc),
            txType: try c.decode(String.self, forKey: .txType),
            txVersion: try c.decode(Int.self, forKey: .txVersion),
            chainId: try c.decode(Int.self, forKey: .chainId),
            callArgs: try c.decodeIfPresent(String.self, forKey: .callArgs) ?? "",
            dilithiumPubkey: try c.decodeIfPresent(String.self, forKey: .dilithiumPubkey) ?? "",
            dilithiumSignature: try c.decodeIfPresent(String.self, forKey: .dilithiumSignature) ?? "",
            contractAddr: try c.decodeIfPresent(String.self, forKey: .contractAddr) ?? "",
            entrypoint: try c.decodeIfPresent(String.self, forKey: .entrypoint) ?? ""
        )
    }
}

public enum Transactions {
    public static let maxMemoBytes = 256

    public static func signingBytesV2(
        from: String,
        to: String,
        amount: UInt64,
        nonce: UInt64,
        timestamp: Int64,
        chainId: UInt8,
        memo: String
    ) -> [UInt8] {
        let memoBytes = Array(memo.utf8.prefix(maxMemoBytes))
        let colon = UInt8(ascii: ":")
        var out = Array("ego/tx/v2:".utf8)
        out.append(chainId)
        out.append(colon)
        out.append(contentsOf: from.utf8)
        out.append(colon)
        out.append(contentsOf: to.utf8)
        out.append(colon)
        out.append(contentsOf: amount.littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: nonce.littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: UInt64(bitPattern: timestamp).littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: UInt32(memoBytes.count).littleEndianBytes)
        out.append(contentsOf: memoBytes)
        return out
    }

    /// Version 3 also signs the fee, the priority fee and the transaction type, so a node
    /// relaying the transaction can't raise the fee it charges. Mirrors the node's
    /// `ledger::tx_signing_bytes_v3` byte for byte.
    public static func signingBytesV3(
        from: String,
        to: String,
        amount: UInt64,
        nonce: UInt64,
        timestamp: Int64,
        chainId: UInt8,
        fee: UInt64,
        priorityFee: UInt64,
        txType: String,
        memo: String
    ) -> [UInt8] {
        let memoBytes = Array(memo.utf8)
        let typeBytes = Array(txType.utf8)
        let colon = UInt8(ascii: ":")
        var out = Array("ego/tx/v3:".utf8)
        out.append(chainId)
        out.append(colon)
        out.append(contentsOf: from.utf8)
        out.append(colon)
        out.append(contentsOf: to.utf8)
        out.append(colon)
        out.append(contentsOf: amount.littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: nonce.littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: UInt64(bitPattern: timestamp).littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: fee.littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: priorityFee.littleEndianBytes)
        out.append(colon)
        out.append(contentsOf: UInt32(typeBytes.count).littleEndianBytes)
        out.append(contentsOf: typeBytes)
        out.append(colon)
        out.append(contentsOf: UInt32(memoBytes.count).littleEndianBytes)
        out.append(contentsOf: memoBytes)
        return out
    }

    public static func transfer(
        key: EgoKey,
        to: String,
        amount: UInt64,
        nonce: UInt64,
        fee: UInt64,
        memo: String = "",
        timestamp: Int64 = Int64(Date().timeIntervalSince1970),
        version: Int = 2
    ) throws -> SignedTransaction {
        guard memo.utf8.count <= maxMemoBytes else { throw TransactionError.memoTooLong }
        guard EgoAddress.isValid(to) else { throw TransactionError.badRecipient }
        guard amount > 0 else { throw TransactionError.zeroAmount }
        return try sign(key: key, to: to, amount: amount, nonce: nonce, fee: fee, memo: memo, txType: "transfer", timestamp: timestamp, version: version)
    }

    public static func contractCall(
        key: EgoKey,
        contract: String,
        entrypoint: String,
        argsHex: String,
        nonce: UInt64,
        fee: UInt64 = ContractCalls.fee,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970)
    ) throws -> SignedTransaction {
        guard ContractCalls.isContractAddress(contract) else { throw ContractCallError.badContract }
        guard ContractCalls.isFunctionName(entrypoint) else { throw ContractCallError.badFunction }
        guard ContractCalls.isArgsHex(argsHex) else { throw ContractCallError.badArguments(ContractCallError.hexRule) }
        var tx = try sign(key: key, to: contract, amount: 0, nonce: nonce, fee: fee,
                          memo: ContractCalls.memo(entrypoint: entrypoint, argsHex: argsHex),
                          txType: ContractCalls.txType, timestamp: timestamp, version: 3)
        tx.contractAddr = contract
        tx.entrypoint = entrypoint
        tx.callArgs = argsHex
        return tx
    }

    public static func sign(
        key: EgoKey,
        to: String,
        amount: UInt64,
        nonce: UInt64,
        fee: UInt64,
        memo: String,
        txType: String,
        timestamp: Int64,
        version: Int = 2
    ) throws -> SignedTransaction {
        guard memo.utf8.count <= maxMemoBytes else { throw TransactionError.memoTooLong }
        let from = key.address
        guard !from.isEmpty else { throw Dilithium.Failure.unavailable }
        let version = EgoNetwork.current == .mainnet ? 3 : version
        let bytes = version >= 3
            ? signingBytesV3(from: from, to: to, amount: amount, nonce: nonce, timestamp: timestamp, chainId: EgoNetwork.chainId,
                             fee: fee, priorityFee: 0, txType: txType, memo: memo)
            : signingBytesV2(from: from, to: to, amount: amount, nonce: nonce, timestamp: timestamp, chainId: EgoNetwork.chainId, memo: memo)
        let signature = try key.sign(bytes)
        let dilithium = try Dilithium.sign(seed: key.seed, message: bytes)
        return SignedTransaction(
            hash: "0x" + Hex.encode(Blake2s.hash(bytes)),
            from: from,
            to: to,
            amount: amount,
            memo: memo.isEmpty ? nil : memo,
            timestamp: timestamp,
            signature: Hex.encode(signature),
            status: "Pending",
            nonce: nonce,
            publicKeyEd25519: Hex.encode(key.publicKey),
            feeUegoc: fee,
            txType: txType,
            txVersion: version >= 3 ? 3 : 2,
            chainId: Int(EgoNetwork.chainId),
            dilithiumPubkey: Hex.encode(dilithium.publicKey),
            dilithiumSignature: Hex.encode(dilithium.signature)
        )
    }
}

public enum Amount {
    public static let unitsPerEgoc: UInt64 = 1_000_000

    public static func parse(_ text: String) -> UInt64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let whole = parts[0].isEmpty ? "0" : String(parts[0])
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard whole.allSatisfy(\.isASCII), whole.allSatisfy(\.isNumber),
              fraction.allSatisfy(\.isASCII), fraction.allSatisfy(\.isNumber),
              fraction.count <= 6,
              let w = UInt64(whole) else { return nil }
        let f = UInt64(fraction.padding(toLength: 6, withPad: "0", startingAt: 0)) ?? 0
        let (scaled, overflow) = w.multipliedReportingOverflow(by: unitsPerEgoc)
        guard !overflow else { return nil }
        let (total, overflow2) = scaled.addingReportingOverflow(f)
        return overflow2 ? nil : total
    }

    public static func format(_ units: UInt64, maxDecimals: Int = 6) -> String {
        let whole = units / unitsPerEgoc
        var fraction = String(units % unitsPerEgoc)
        fraction = String(repeating: "0", count: 6 - fraction.count) + fraction
        fraction = String(fraction.prefix(maxDecimals))
        while fraction.hasSuffix("0") { fraction.removeLast() }
        let grouped = groupThousands(whole)
        return fraction.isEmpty ? grouped : "\(grouped).\(fraction)"
    }

    private static func groupThousands(_ value: UInt64) -> String {
        let digits = Array(String(value))
        var out = [Character]()
        for (i, d) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(d)
        }
        return String(out)
    }
}
