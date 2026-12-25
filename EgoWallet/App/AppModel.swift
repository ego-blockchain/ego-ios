import EgoKit
import Foundation
import Network
import SwiftUI

enum WalletError: LocalizedError {
    case locked
    case offline

    var errorDescription: String? {
        switch self {
        case .locked: return "Unlock your wallet first."
        case .offline: return "You're offline. Connect to the internet and try again."
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case onboarding
        case locked
        case ready
    }

    @Published var phase: Phase
    @Published var address = ""
    @Published var balance: UInt64?
    /// EGUSD credits (cents). Nil until a gateway that knows them answers.
    @Published var credits: UInt64?
    /// Coins on other chains, at the addresses Ego Desktop derives from the same seed.
    @Published var externalAssets: [ExternalAsset] = []
    @Published var externalBalances: [String: ExternalBalance] = [:]
    @Published var externalProblems: [String: String] = [:]
    /// Shielded notes in every device's domain, found by asking a gateway.
    @Published var shieldedNotes: [Shielded.Note] = []
    @Published var shieldedProblem: String?
    @Published var shieldedScanning = false
    @Published var history: [HistoryItem] = []
    /// The gateway returns the newest transactions up to a limit, with no way
    /// to skip ahead, so older pages are reached by asking for more.
    @Published private(set) var historyLimit = AppModel.historyStep
    static let historyStep = 50
    static let historyMax = 500
    static let historySources = 3
    static let historyKeep = 2_000

    /// Whether the gateway may have transactions older than the ones loaded.
    var mayHaveOlderHistory: Bool {
        history.count >= historyLimit && historyLimit < AppModel.historyMax
    }
    @Published var gatewayHost: String?
    @Published var alertTarget: AlertTarget?
    @Published private(set) var balanceWarning: String?
    @Published var problem: String?
    @Published var seedMissing = false
    @Published var refreshing = false
    @Published private(set) var online = true
    /// Payments confirmed while no node could be reached, for this wallet.
    @Published private(set) var queued: [QueuedPayment] = []
    /// When the balance and history were last fetched; shown when they're out of date.
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var savedByKind: [String: [HistoryItem]] = [:]

    enum SendOutcome: Equatable {
        case sent(String)
        /// Saved to send as soon as a node answers.
        case queued
    }

    private(set) var key: EgoKey?
    let vault = SeedVault()
    let directory: GatewayDirectory
    private let nearby: LocalGatewayBrowser
    private let pathMonitor = NWPathMonitor()
    private var pathSignature = ""
    private var outbox: Outbox
    private let snapshotURL: URL
    private let kindHistoryURL: URL
    let buyBook: BuyBook
    let nodeLinkPending: NodeLinkPending
    let gameWins: GameWinStore
    private var flushing = false
    private var flushLoop: Task<Void, Never>?

    init() {
        let support = EgoNetwork.folder(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
        let directory = GatewayDirectory(store: FileGatewayStore(url: support.appendingPathComponent("gateways.json")))
        self.directory = directory
        outbox = Outbox(url: support.appendingPathComponent("outbox.json"))
        snapshotURL = support.appendingPathComponent("wallet-snapshot.json")
        kindHistoryURL = support.appendingPathComponent("history-by-kind.json")
        buyBook = BuyBook(url: support.appendingPathComponent("buys.json"))
        nodeLinkPending = NodeLinkPending(url: support.appendingPathComponent("nodelink-pending.json"))
        gameWins = GameWinStore(url: support.appendingPathComponent("game-wins.json"))
        nearby = LocalGatewayBrowser { gateways in
            Task { await directory.setLocal(gateways) }
        }
        if vault.hasWallet {
            let stored = vault.storedAddress ?? ""
            address = stored
            phase = .locked
            if !stored.isEmpty, let snapshot = WalletSnapshot.load(from: snapshotURL, address: stored) {
                balance = snapshot.balance
                credits = snapshot.credits
                history = snapshot.history
                lastUpdated = Date(timeIntervalSince1970: TimeInterval(snapshot.updatedAt))
            }
            savedByKind = KindHistorySnapshot.load(from: kindHistoryURL, address: stored)?.lists ?? [:]
            queued = outbox.items(from: stored)
        } else {
            phase = .onboarding
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let signature = "\(online)|" + path.availableInterfaces.map { "\($0.type):\($0.name)" }.joined(separator: ",")
            Task { @MainActor [weak self] in
                self?.pathChanged(online: online, signature: signature)
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.egoblockchain.wallet.path"))
        nearby.start()
    }

    private func pathChanged(online: Bool, signature: String) {
        let wasOnline = self.online
        let changed = signature != pathSignature
        pathSignature = signature
        self.online = online
        guard online, changed else { return }
        nearby.restart()
        let directory = self.directory
        Task {
            await directory.networkChanged()
            if !wasOnline && phase == .ready {
                await refresh()
            }
        }
    }

    func gateway() async throws -> GatewayClient {
        let client = try await directory.client()
        gatewayHost = client.gateway.endpoint.host
        return client
    }

    func perform<T>(_ work: (GatewayClient) async throws -> T) async throws -> T {
        guard online else { throw WalletError.offline }
        let client = try await gateway()
        do {
            return try await work(client)
        } catch GatewayError.rpc(let code, let message) where code == AppModel.notHere || AppModel.tooOld(code, message) {
            // An older Ego Desktop may not have this method yet. Ask other
            // gateways rather than failing, without leaving this one.
            for other in await gatewayCandidates() where other.gateway.endpoint != client.gateway.endpoint {
                if let answer = try? await work(other) {
                    return answer
                }
            }
            throw GatewayError.rpc(code, message)
        } catch GatewayError.rpc(let code, let message) {
            throw GatewayError.rpc(code, message)
        } catch {
            guard online else { throw WalletError.offline }
            await directory.reportFailure()
            return try await work(try await gateway())
        }
    }

    /// An older Ego Desktop refuses kinds of message it doesn't know yet, such as chat reactions.
    static func tooOld(_ code: Int, _ message: String) -> Bool {
        code == -32602 && message.contains("network understands")
    }

    /// Gateways to try in order: the current one first, then the others this phone knows.
    func gatewayCandidates() async -> [GatewayClient] {
        var out: [GatewayClient] = []
        if let current = try? await gateway() { out.append(current) }
        // Other Ego Desktops on this Wi-Fi first. An internet entry with the same
        // certificate as one of them is that same computer behind this router,
        // which usually can't be reached through its own public address from inside.
        let nearby = await directory.nearby
        let homeCerts = Set(nearby.compactMap(\.certSha256))
        func add(_ g: Gateway, timeout: TimeInterval? = nil) {
            guard !out.contains(where: { $0.gateway.endpoint == g.endpoint || ($0.gateway.certSha256 != nil && $0.gateway.certSha256 == g.certSha256) }) else { return }
            out.append(timeout.map { GatewayClient(gateway: g, timeout: $0) } ?? GatewayClient(gateway: g))
        }
        for g in nearby { add(g) }
        for other in await directory.known.prefix(AppModel.notHereTries) {
            guard let g = other.announcement.gateway, !homeCerts.contains(g.certSha256 ?? "") else { continue }
            add(g, timeout: 8)
        }
        return out
    }

    func finishSetup(with key: EgoKey) throws {
        try vault.store(seed: key.seed, key: key)
        self.key = key
        address = key.address
        savedByKind = KindHistorySnapshot.load(from: kindHistoryURL, address: key.address)?.lists ?? [:]
        AccountStore.shared.load(for: key)
        phase = .ready
        Task { await refresh() }
    }

    func unlock() async {
        do {
            let seed = try await vault.readSeed(reason: "Unlock your Ego wallet")
            let unlocked = try EgoKey(seed: seed)
            key = unlocked
            if address != unlocked.address {
                address = unlocked.address
                vault.remember(unlocked.address)
                savedByKind = KindHistorySnapshot.load(from: kindHistoryURL, address: unlocked.address)?.lists ?? [:]
                queued = outbox.items(from: unlocked.address)
            }
            AccountStore.shared.load(for: unlocked)
            phase = .ready
            problem = nil
            askForAlerts()
            renewAlertKey()
            await refresh()
            Task { await AccountStore.shared.refresh(self) }
            if queued.contains(where: \.waiting) { keepFlushing() }
        } catch VaultError.cancelled {
            problem = nil
        } catch VaultError.missing {
            seedMissing = true
            problem = message(for: VaultError.missing)
        } catch {
            problem = message(for: error)
        }
    }

    static let claimResendAfter: Int64 = 30 * 60

    func followPurchase(_ purchase: Buy.Purchase) async throws -> Buy.Purchase {
        var p = purchase
        if p.voucher == nil, !p.received {
            p = try await Buy.refresh(p)
            buyBook.save(p)
        }
        guard let voucher = p.voucher, !p.received else { return p }
        guard let key, key.address == p.address else { return p }
        if !p.claimTx.isEmpty {
            let sent = p.claimTx
            if (try? await perform({ try await $0.isConfirmed(hash: sent) })) == true {
                p.status = "received"
                buyBook.save(p)
                Task { await refresh() }
                return p
            }
            if Int64(Date().timeIntervalSince1970) - p.claimSentAt < AppModel.claimResendAfter { return p }
        }
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        let hash = try await submit(try Buy.claim(key: key, voucher: voucher, nonce: info.next))
        p.claimTx = hash
        p.claimSentAt = Int64(Date().timeIntervalSince1970)
        p.status = "claiming"
        buyBook.save(p)
        return p
    }

    func revealPhrase() async throws -> [String] {
        let reason = "Show your recovery phrase"
        let context = try await vault.authenticate(reason: reason)
        let seed = try await vault.readSeed(reason: reason, context: context)
        return Mnemonic.words(for: seed)
    }

    /// Removes the wallet from this iPhone once its owner confirms with Face ID.
    func logOut() async throws {
        _ = try await vault.authenticate(reason: "Log out of Ego Wallet on this iPhone")
        deleteWallet()
    }

    func lock() {
        guard vault.hasWallet else { return }
        key = nil
        phase = .locked
    }

    func refresh() async {
        #if DEBUG
        if DemoFlow.sample {
            fillSample()
            return
        }
        #endif
        guard !address.isEmpty else { return }
        refreshing = true
        defer { refreshing = false }
        let address = self.address
        do {
            balance = try await perform { try await $0.balance(of: address).uegoc }
            Task { await crossCheckBalance() }
            let limit = historyLimit
            let fetched = try await perform { try await $0.history(of: address, limit: limit) }
            noteTransactions(fetched, owner: address)
            await confirmJustSent(missingFrom: fetched)
            history = withJustSent(fetched)
            credits = (try? await perform { try await $0.credits(of: address).credits }) ?? credits
            problem = nil
            let now = Date()
            lastUpdated = now
            WalletSnapshot(address: address, balance: balance, credits: credits, history: history,
                           updatedAt: Int64(now.timeIntervalSince1970)).save(to: snapshotURL)
        } catch {
            problem = message(for: error)
        }
        if problem == nil { await flushOutbox() }
    }

    // MARK: - Payments that wait for the network

    /// EGOC that queued payments haven't taken yet, so it isn't promised twice.
    var spendableEGOC: UInt64? {
        balance.map { b in
            let held = outbox.committed(.egoc, from: address)
            return b > held ? b - held : 0
        }
    }

    /// EGUSD that queued payments from `owner` will take.
    func heldCredits(from owner: String) -> UInt64 { outbox.committed(.egusd, from: owner) }

    var spendableCredits: UInt64? {
        credits.map { c in
            let held = outbox.committed(.egusd, from: address)
            return c > held ? c - held : 0
        }
    }

    /// No node answered at all, as opposed to one answering with a refusal.
    static func isUnreachable(_ error: Error) -> Bool {
        switch error {
        case WalletError.offline, GatewayError.unreachable: return true
        case GatewayError.http(let code): return code == 0 || code >= 500
        case is URLError: return true
        default: return false
        }
    }

    /// Signs and sends a payment, or keeps it to send later if no node can be reached.
    /// Payments this iPhone just sent, shown as pending in the history until a
    /// gateway lists them (most gateways list only confirmed transactions).
    private var justSent: [HistoryItem] = []

    private func withJustSent(_ list: [HistoryItem]) -> [HistoryItem] {
        let known = Set(list.map { $0.hash.lowercased() })
        // Kept a day once confirmed: a busy node's rewards can push a payment off
        // the newest page, and it shouldn't vanish from the list then.
        let now = Int64(Date().timeIntervalSince1970)
        justSent.removeAll {
            known.contains($0.hash.lowercased())
                || $0.timestamp < now - ($0.blockHeight == nil ? 30 * 60 : 24 * 3_600)
        }
        guard !justSent.isEmpty else { return list }
        return (justSent + list).sorted { $0.timestamp > $1.timestamp }
    }

    /// Asks for each still-pending payment by its hash, since the newest page of
    /// history may be all block rewards and not include it.
    private func confirmJustSent(missingFrom list: [HistoryItem]) async {
        let known = Set(list.map { $0.hash.lowercased() })
        for item in justSent where item.blockHeight == nil && !known.contains(item.hash.lowercased()) {
            let hash = item.hash
            guard let found = try? await perform({ try await $0.transaction(hash: hash) }),
                  found.hash.lowercased() == hash.lowercased(), found.blockHeight != nil,
                  let i = justSent.firstIndex(where: { $0.hash == hash }) else { continue }
            justSent[i] = found
        }
    }

    private func notePending(_ item: QueuedPayment, hash: String) {
        let fee = item.signed?.feeUegoc
        let pending = HistoryItem(hash: hash, from: item.from, to: item.to, amount: item.amount,
                                  timestamp: Int64(Date().timeIntervalSince1970), memo: item.memo.isEmpty ? nil : item.memo,
                                  txType: item.kind == .egoc ? "transfer" : "credits_pay", blockHeight: nil, feeUegoc: fee)
        justSent.removeAll { $0.hash == hash }
        justSent.append(pending)
        history = withJustSent(history.filter { $0.hash != hash })
        watchJustSent()
    }

    private var watchingJustSent = false

    /// Refreshes every few seconds until the network confirms what was just sent
    /// (two minutes at most), so "Pending" turns into the payment by itself.
    private func watchJustSent() {
        guard !watchingJustSent else { return }
        watchingJustSent = true
        Task {
            defer { watchingJustSent = false }
            for _ in 0..<24 {
                try? await Task.sleep(for: .seconds(5))
                guard justSent.contains(where: { $0.blockHeight == nil }) else { return }
                await refresh()
            }
        }
    }

    private func pay(_ item: QueuedPayment) async throws -> SendOutcome {
        var item = item
        do {
            if item.signed == nil { item.signed = try await sign(item) }
            let hash = try await submit(item.signed!)
            notePending(item, hash: hash)
            return .sent(hash)
        } catch where AppModel.isUnreachable(error) {
            outbox.add(item)
            queued = outbox.items(from: address)
            keepFlushing()
            return .queued
        }
    }

    private func sign(_ item: QueuedPayment) async throws -> SignedTransaction {
        guard let key, key.address == item.from else { throw WalletError.locked }
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        switch item.kind {
        case .egoc:
            return try Transactions.transfer(key: key, to: item.to, amount: item.amount, nonce: info.next, fee: info.feeUegoc, memo: item.memo, version: info.txVersion)
        case .egusd:
            return try Transactions.creditsPay(key: key, to: item.to, credits: item.amount, nonce: info.next, fee: info.feeUegoc, version: info.txVersion)
        }
    }

    /// Whether the network already has this transaction, pending or confirmed.
    private func alreadySent(_ tx: SignedTransaction) async throws -> Bool {
        if history.contains(where: { $0.hash == tx.hash }) { return true }
        let hash = tx.hash
        return try await perform { try await $0.isConfirmed(hash: hash) }
    }

    /// Sends waiting payments in the order they were made. Stops at the first
    /// one that can't reach a node, so a later payment never overtakes it.
    func flushOutbox() async {
        guard key != nil, !flushing, online else { return }
        flushing = true
        defer {
            flushing = false
            queued = outbox.items(from: address)
        }
        var sentAny = false
        for id in outbox.items(from: address).filter(\.waiting).map(\.id) {
            guard var item = outbox.items.first(where: { $0.id == id }) else { continue }
            do {
                if let signed = item.signed, try await alreadySent(signed) {
                    outbox.remove(id)
                    sentAny = true
                    continue
                }
                if item.signed == nil {
                    item.signed = try await sign(item)
                    outbox.update(item)
                }
                let hash = try await submit(item.signed!, refreshAfter: false)
                notePending(item, hash: hash)
                outbox.remove(id)
                sentAny = true
            } catch where AppModel.isUnreachable(error) {
                return
            } catch {
                item.rejected = message(for: error)
                outbox.update(item)
            }
        }
        if sentAny {
            Task { await refresh() }
        }
    }

    /// Retries every 30 seconds while payments are waiting.
    private func keepFlushing() {
        guard flushLoop == nil else { return }
        flushLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                if !self.queued.contains(where: \.waiting) { break }
                if self.phase == .ready { await self.flushOutbox() }
            }
            self?.flushLoop = nil
        }
    }

    /// Sends a payment the network turned down again, signed afresh, unless
    /// the first one turns out to have gone through after all.
    func retryQueued(_ id: UUID) async {
        guard var item = outbox.items.first(where: { $0.id == id }) else { return }
        if let signed = item.signed, (try? await alreadySent(signed)) == true {
            outbox.remove(id)
            queued = outbox.items(from: address)
            return
        }
        item.signed = nil
        item.rejected = nil
        outbox.update(item)
        queued = outbox.items(from: address)
        await flushOutbox()
        keepFlushing()
    }

    func cancelQueued(_ id: UUID) {
        outbox.remove(id)
        queued = outbox.items(from: address)
    }

    func networkFee() async -> UInt64? {
        let address = self.address
        return try? await perform { try await $0.nonce(of: address).feeUegoc }
    }

    func send(to recipient: String, amount: UInt64, memo: String) async throws -> SendOutcome {
        guard let key else { throw WalletError.locked }
        return try await pay(QueuedPayment(kind: .egoc, from: key.address, to: recipient, amount: amount, memo: memo))
    }

    /// Pays for an Ego Storage plan in EGUSD, the same payment Ego Desktop makes.
    func payStoragePlan(_ plan: EgoStorage.Plan, billing: EgoStorage.Billing) async throws -> String {
        guard let key else { throw WalletError.locked }
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        let tx = try Transactions.storagePlan(key: key, plan: plan, billing: billing, nonce: info.next, fee: info.feeUegoc, version: info.txVersion)
        return try await submit(tx)
    }

    func recordStoredFile(_ record: StorageRecord.Record, delete: Bool = false) async throws -> String {
        guard let key else { throw WalletError.locked }
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        let tx = try Transactions.storageFile(key: key, record: record, delete: delete, nonce: info.next, fee: info.feeUegoc, version: info.txVersion)
        return try await submit(tx, refreshAfter: false)
    }

    /// As much history as a gateway gives, for finding an older plan payment.
    func longHistory() async throws -> [HistoryItem] {
        let address = self.address
        return try await perform { try await $0.history(of: address, limit: AppModel.historyMax) }
    }

    /// The EGOC price validators will check a mint against, in µUSD.
    func egocPriceMicroUsd() async throws -> UInt64 {
        EGUSD.priceMicroUsd(try await perform { try await $0.egocPriceUsd() })
    }

    /// Burns `amount` µEGOC for EGUSD at the current price, like Convert in Ego Desktop.
    func convertToEGUSD(amount: UInt64, priceMicroUsd: UInt64) async throws -> String {
        guard let key else { throw WalletError.locked }
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        let tx = try Transactions.creditsMint(key: key, amount: amount, priceMicroUsd: priceMicroUsd, nonce: info.next, fee: info.feeUegoc, version: info.txVersion)
        return try await submit(tx)
    }

    func payEGUSD(to recipient: String, credits: UInt64) async throws -> SendOutcome {
        guard let key else { throw WalletError.locked }
        return try await pay(QueuedPayment(kind: .egusd, from: key.address, to: recipient, amount: credits))
    }

    /// Sends a signed transaction. If the gateway errors after accepting it,
    /// checks whether it landed anyway before reporting a failure.
    func submit(_ tx: SignedTransaction, refreshAfter: Bool = true) async throws -> String {
        var hash = tx.hash
        let current = try? await gateway()
        let backupClient = await gatewayCandidates().first { $0.gateway.endpoint != current?.gateway.endpoint }
        let backup = Task { () -> Bool in
            guard let backupClient else { return false }
            return (try? await backupClient.submit(tx)) != nil
        }
        do {
            hash = try await perform { try await $0.submit(tx) }.txHash
        } catch {
            let submitted = tx.hash
            let viaBackup = await backup.value
            let landed = viaBackup ? true : (try? await perform({ try await $0.isConfirmed(hash: submitted) })) == true
            guard landed else { throw error }
        }
        if refreshAfter { Task { await refresh() } }
        return hash
    }

    static let balanceRecheck: Duration = .seconds(3)

    private func balancesFromTwo() async -> (Balance?, Balance?) {
        let address = self.address
        let clients = Array(await gatewayCandidates().prefix(2))
        guard clients.count == 2 else { return (nil, nil) }
        var answers: [Int: Balance] = [:]
        await withTaskGroup(of: (Int, Balance?).self) { group in
            for (i, client) in clients.enumerated() {
                group.addTask { (i, try? await client.balance(of: address)) }
            }
            for await (i, b) in group {
                if let b { answers[i] = b }
            }
        }
        return (answers[0], answers[1])
    }

    func crossCheckBalance() async {
        var (a, b) = await balancesFromTwo()
        if SecondOpinion.disagree(a, b) {
            try? await Task.sleep(for: AppModel.balanceRecheck)
            (a, b) = await balancesFromTwo()
        }
        if SecondOpinion.disagree(a, b), let a, let b {
            balanceWarning = "Two Ego Desktops show different balances at the same block (\(Amount.format(a.uegoc, maxDecimals: 2)) and \(Amount.format(b.uegoc, maxDecimals: 2)) EGOC). One of them is wrong, so don't rely on this number until they agree."
        } else {
            balanceWarning = nil
        }
    }

    enum BlockCheck: Equatable {
        case pending
        case checking(UInt64)
        case confirmed(UInt64)
        case oneSource(UInt64)
    }

    func blockCheck(of item: HistoryItem) async -> BlockCheck {
        guard let height = item.blockHeight else { return .pending }
        let hash = item.hash
        let clients = Array(await gatewayCandidates().prefix(3))
        var answers: [HistoryItem?] = []
        await withTaskGroup(of: HistoryItem?.self) { group in
            for client in clients {
                group.addTask { (try? await client.transaction(hash: hash)) ?? nil }
            }
            for await answer in group { answers.append(answer) }
        }
        let seen = SecondOpinion.confirmations(of: hash, in: answers)
        if seen.count >= 2 { return .confirmed(seen.height ?? height) }
        return .oneSource(seen.height ?? height)
    }

    enum NodeLookup {
        case found(NodeEarnings)
        case notFound
        case unreachable(String)
    }

    /// The Earnings page of the Ego Desktop that uses this wallet, asked
    /// directly from that computer. When that fails, other gateways are asked
    /// to forward the request to it over the network.
    func myNodeEarnings() async -> NodeLookup {
        guard let key else { return .unreachable(message(for: WalletError.locked)) }
        var own = await directory.gateways(runBy: key.address)
        if own.isEmpty, let more = try? await perform({ try await $0.gatewayList() }) {
            await directory.merge(more)
            own = await directory.gateways(runBy: key.address)
        }
        var problem: String?
        for gateway in own.prefix(3) {
            do {
                return .found(try await GatewayClient(gateway: gateway, timeout: 8).nodeEarnings(key: key))
            } catch {
                problem = message(for: error)
            }
        }
        // A forwarding gateway's "your desktop isn't there" outranks a network error from our own.
        let tried = Set(own.prefix(3).map(\.endpoint))
        let forwarders = await directory.known.compactMap(\.announcement.gateway)
            .filter { !tried.contains($0.endpoint) }
            .prefix(AppModel.notHereTries)
        for gateway in forwarders {
            do {
                return .found(try await GatewayClient(gateway: gateway, timeout: 8).nodeEarnings(key: key))
            } catch GatewayError.rpc(let code, _) where code == AppModel.cannotForward || code == AppModel.notHere {
                continue
            } catch GatewayError.rpc(let code, let message) where code == AppModel.desktopAbsent {
                return .unreachable(message)
            } catch {
                problem = problem ?? message(for: error)
            }
        }
        return problem.map(NodeLookup.unreachable) ?? .notFound
    }

    /// node.earnings from a gateway too old to forward it to the wallet's own Ego Desktop.
    static let cannotForward = -32003
    /// node.earnings forwarded, but the wallet's Ego Desktop is offline or didn't answer.
    static let desktopAbsent = -32004

    func nodeStatus() async -> NodeWatch.Summary? {
        let owner = address
        guard !owner.isEmpty, let summary = await NodeWatch.ask(await gatewayCandidates(), address: owner) else { return nil }
        if owner == address { _ = noteNode(owner, summary) }
        return summary
    }

    func rewards() async throws -> RewardsSummary {
        let address = self.address
        return try await perform { try await $0.rewards(of: address) }
    }

    /// Only sent, received or rewards, asked of the network: a busy node's rewards
    /// would otherwise fill every page of the newest history.
    func history(kind: String, limit: Int) async throws -> [HistoryItem] {
        guard online else { throw WalletError.offline }
        let address = self.address
        var clients = [try await gateway()]
        // Every Ego Desktop on this Wi-Fi (asking them is cheap, and one may hold
        // older blocks the others lack), then the internet up to historySources.
        let sources = max(AppModel.historySources, 1 + (await directory.nearby.count))
        for other in await gatewayCandidates() where clients.count < sources
            && !clients.contains(where: { $0.gateway.endpoint == other.gateway.endpoint }) {
            clients.append(other)
        }
        var answers: [[HistoryItem]] = []
        var failure: Error?
        await withTaskGroup(of: Result<[HistoryItem], Error>.self) { group in
            for client in clients {
                group.addTask {
                    do { return .success(try await client.history(of: address, limit: limit, kind: kind)) }
                    catch { return .failure(error) }
                }
            }
            for await answer in group {
                switch answer {
                case .success(let list): answers.append(list.only(kind: kind, for: address))
                case .failure(let error): failure = failure ?? error
                }
            }
        }
        if answers.isEmpty {
            await directory.reportFailure()
            throw failure ?? (WalletError.offline as Error)
        }
        let fromDesktop = AccountStore.shared.payments.only(kind: kind, for: address)
        let merged = [HistoryItem].union(answers + [fromDesktop, (savedByKind[kind] ?? []).only(kind: kind, for: address)], keep: AppModel.historyKeep)
        remember(merged, kind: kind, for: address)
        return merged
    }

    private func remember(_ list: [HistoryItem], kind: String, for address: String) {
        guard address == self.address else { return }
        savedByKind[kind] = list
        KindHistorySnapshot(address: address, lists: savedByKind).save(to: kindHistoryURL)
    }

    func loadOlderHistory() async {
        guard mayHaveOlderHistory else { return }
        historyLimit = min(historyLimit + AppModel.historyStep, AppModel.historyMax)
        await refresh()
    }

    /// JSON-RPC "method not found", what a gateway answers for a method it's too old to have.
    static let notHere = -32601
    static let notHereTries = 4

    /// Works out the other-chain addresses (once per unlock) and asks each
    /// chain's public service for its balance, all at the same time.
    func refreshExternal() async {
        guard let key else { return }
        if externalAssets.isEmpty {
            do {
                externalAssets = try ExternalWallet.assets(seed: key.seed)
            } catch {
                externalProblems["*"] = message(for: error)
                return
            }
        }
        externalProblems["*"] = nil
        await withTaskGroup(of: (String, Result<ExternalBalance, Error>).self) { group in
            for asset in externalAssets {
                group.addTask {
                    do {
                        return (asset.asset, .success(try await ExternalBalances.balance(of: asset)))
                    } catch {
                        return (asset.asset, .failure(error))
                    }
                }
            }
            for await (id, result) in group {
                switch result {
                case .success(let balance):
                    externalBalances[id] = balance
                    externalProblems[id] = nil
                case .failure(let error):
                    externalProblems[id] = message(for: error)
                }
            }
        }
    }

    /// Signs a transfer of another coin for review. Nothing is sent yet.
    func prepareExternalSend(_ asset: ExternalAsset, to: String, amount: String, destinationTag: UInt32? = nil) async throws -> PreparedTransfer {
        guard let key else { throw WalletError.locked }
        let native = externalAssets.first { $0.asset == asset.chain && $0.contract == nil }
        return try await ExternalSend.prepare(
            asset, seed: key.seed, to: to, amount: amount,
            balance: externalBalances[asset.id], nativeBalance: native.flatMap { externalBalances[$0.id] },
            destinationTag: destinationTag
        )
    }

    /// The mainnet address (ego1…) pre-sale IOUs record.
    var mainnetAddress: String { key.map { EgoAddress.mainnet(publicKey: $0.publicKey) } ?? "" }

    var shieldedBalance: UInt64 { shieldedNotes.filter { !$0.spent }.map(\.value).reduce(0, +) }

    func refreshShielded() async {
        guard let key else { return }
        shieldedScanning = true
        defer { shieldedScanning = false }
        do {
            let notes = try await perform { client in
                let pool = try await Shielded.pool(using: client)
                return try await Shielded.scan(seed: key.seed, pool: pool, using: client)
            }
            shieldedNotes = notes
            shieldedProblem = nil
        } catch GatewayError.rpc(AppModel.notHere, _) {
            shieldedProblem = "No gateway can look up shielded notes yet. It needs a gateway running the latest Ego Desktop."
        } catch {
            shieldedProblem = message(for: error)
        }
    }

    /// Deposits `amount` µEGOC into the shielded pool as fixed-size notes, one transaction each.
    func shield(amount: UInt64) async throws -> [String] {
        guard let key else { throw WalletError.locked }
        let plan = try Shielded.planDeposit(seed: key.seed, amount: amount, notes: shieldedNotes)
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        var hashes: [String] = []
        for (i, note) in plan.notes.enumerated() {
            let tx = try Transactions.sign(
                key: key, to: Shielded.poolAddress, amount: note.value, nonce: info.next + UInt64(i),
                fee: info.feeUegoc, memo: note.memo, txType: "shield", timestamp: Int64(Date().timeIntervalSince1970),
                version: info.txVersion
            )
            hashes.append(try await submit(tx))
        }
        Task { await refreshShielded() }
        return hashes
    }

    /// Proves the notes on this iPhone and withdraws them to `recipient`.
    func unshield(_ notes: [Shielded.Note], to recipient: String) async throws -> (hash: String, payout: UInt64) {
        guard let key else { throw WalletError.locked }
        let seed = key.seed
        return try await perform { client in
            let pool = try await Shielded.pool(using: client)
            let withdrawal = try await Task.detached(priority: .userInitiated) {
                try Shielded.prove(seed: seed, notes: notes, pool: pool, recipient: recipient)
            }.value
            let result = try await client.submit(json: Shielded.transaction(withdrawal))
            return (result.txHash, withdrawal.amount - withdrawal.fee)
        }
    }

    func deleteWallet() {
        ChatAlerts.clear()
        if let key { Task { await PushRelay.shared.unregister(key) } }
        outbox.removeAll(from: address)
        queued = []
        flushLoop?.cancel()
        flushLoop = nil
        try? FileManager.default.removeItem(at: snapshotURL)
        try? FileManager.default.removeItem(at: kindHistoryURL)
        savedByKind = [:]
        AccountStore.shared.forget()
        MessengerStore.shared.forget()
        forgetAlerts()
        lastUpdated = nil
        vault.delete()
        key = nil
        address = ""
        balance = nil
        history = []
        historyLimit = AppModel.historyStep
        credits = nil
        externalAssets = []
        externalBalances = [:]
        externalProblems = [:]
        shieldedNotes = []
        shieldedProblem = nil
        problem = nil
        seedMissing = false
        phase = .onboarding
    }

    func message(for error: Error) -> String {
        if case GatewayError.rpc(let code, _) = error, code == AppModel.notHere {
            return "The Ego Desktop that connects this iPhone to the network is too old for this. Update Ego Desktop to the latest version, then try again."
        }
        if let error = error as? LocalizedError, let text = error.errorDescription {
            return text.replacingOccurrences(of: "rejected: ", with: "")
        }
        return error.localizedDescription
    }
}

#if DEBUG
extension AppModel {
    /// Made-up wallet contents for App Store screenshots: launch with `-sample`.
    func fillSample() {
        let me = "egot1yr99jpx3lq7s6m5kt0dz4n8c2w9vfh3g5qvqckfx"
        address = me
        balance = 12_480_350_000
        credits = 2_500
        gatewayHost = "Ego Desktop"
        lastUpdated = Date()
        let now = Int64(Date().timeIntervalSince1970)
        func item(_ n: Int, _ from: String, _ to: String, _ amount: UInt64, _ ago: Int64, _ type: String = "transfer") -> String {
            #"{"hash":"0x\#(String(repeating: String(n), count: 64))","from":"\#(from)","to":"\#(to)","amount":\#(amount),"timestamp":\#(now - ago),"memo":null,"tx_type":"\#(type)","block_height":\#(90_000 - n),"fee_uegoc":2000}"#
        }
        let friend = "egot1qk2v8xw0a9m3lena7d0c4f8h2j6n0r4t8w2y6"
        let shop = "egot1zz8y7rp4c2ndcafe3s5u7w9y1a3c5e7g9j1l3"
        let json = "[" + [
            item(1, friend, me, 250_000_000, 3_600),
            item(2, me, shop, 18_500_000, 26_000),
            item(3, "egot1rewards000000000000000000000000000000", me, 4_120_000, 90_000, "reward"),
            item(4, me, friend, 75_000_000, 200_000),
            item(5, friend, me, 1_000_000_000, 400_000),
        ].joined(separator: ",") + "]"
        history = (try? JSONDecoder().decode([HistoryItem].self, from: Data(json.utf8))) ?? []
    }
}
#endif

