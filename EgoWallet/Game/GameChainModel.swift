import DeviceCheck
import EgoKit
import Foundation

@MainActor
enum GameStart {
    static var refused: [String: String] = [:]
    static var running: Set<String> = []
    static var retryAt: [String: Date] = [:]
    /// What a wallet has to hold for coins, by network, from the game server's last answer.
    static var minBalance: [String: UInt64] = [:]
}

extension AppModel {
    func gameChainView() async -> GameChain.View? {
        let address = self.address
        guard !address.isEmpty, let v = try? await perform({ try await $0.gameView(of: address) }), v.on else { return nil }
        return v
    }

    func gameDay(net: EgoChain) async throws -> NodeLink.Day {
        if let v = await gameChainView() { return v.dayInfo }
        var day = try await NodeLink.day(net: net, address: address)
        GameStart.minBalance[net.rawValue] = day.minBalanceUegoc
        if let me = await gameStart(net: net, day: day) { day.me = me }
        return day
    }

    private func gameStart(net: EgoChain, day: NodeLink.Day) async -> NodeLink.Me? {
        #if APP_STORE
        return nil
        #else
        let address = self.address
        let key = net.rawValue + address
        guard !address.isEmpty, day.me?.address == address, (day.me?.points ?? 0) > 0, day.canStart(balance: balance),
              GameStart.refused[key] == nil, !GameStart.running.contains(key),
              (GameStart.retryAt[key] ?? .distantPast) < Date() else { return nil }
        guard DCDevice.current.isSupported else {
            GameStart.refused[key] = "This iPhone could not be checked."
            return nil
        }
        GameStart.running.insert(key)
        defer { GameStart.running.remove(key) }
        do {
            let token = try await DCDevice.current.generateToken()
            let answer = try await NodeLink.start(net: net, address: address, token: token)
            GameStart.refused[key] = answer.refusal
            return answer.me
        } catch NodeLink.Failure.service(let why) {
            GameStart.refused[key] = why + "."
            return nil
        } catch {
            GameStart.retryAt[key] = Date().addingTimeInterval(60)
            return nil
        }
        #endif
    }

    func gameWalletNote(_ day: NodeLink.Day) -> String? {
        let need = "\(Egoc.format(Double(day.minBalanceUegoc), digits: 0)) EGOC"
        if let until = day.me?.holdUntil {
            let time = Date(timeIntervalSince1970: TimeInterval(until)).formatted(.dateTime.weekday(.abbreviated).hour().minute())
            return "Your wallet has to hold \(need) for 24 hours. Keep winning: your coins are sent \(day.mode == "chain" ? "with your first win after " : "")\(time)."
        }
        guard day.isNewWallet(balance: balance) else { return nil }
        if let why = GameStart.refused[day.net + address] { return "\(why) Coins need \(need) in this wallet." }
        if let offer = day.start, offer.on {
            return "New wallet: win up to \(Egoc.format(Double(offer.capUegoc), digits: 0)) EGOC a day, no coins needed."
        }
        return "Coins need \(need) in your wallet. They are paid on your next win once you have it."
    }

    func gameTop(net: EgoChain) async throws -> NodeLink.Top {
        if let v = await gameChainView() { return v.topInfo }
        return try await NodeLink.top(net: net)
    }

    func gameHopTop(net: EgoChain) async throws -> NodeLink.HopTop {
        if let v = await gameChainView() { return v.hopTopInfo }
        return try await NodeLink.hopTop(net: net, address: address)
    }

    func gameSolve(net: EgoChain, day: Int, level: Int, moves: [Int]) async throws -> NodeLink.Solve {
        guard let v = await gameChainView() else {
            return try await NodeLink.solve(net: net, address: address, day: day, level: level, moves: moves)
                .checked(balance: balance, minBalance: GameStart.minBalance[net.rawValue] ?? 0)
        }
        let board = NodeLink.level(net: net.rawValue, day: day, index: level)
        guard NodeLink.replay(board, moves: moves) else { throw NodeLink.Failure.service("Those moves do not connect every node") }
        let pass = await gamePass(net: net, day: v.dayInfo)
        let result = GameChain.solve(view: pass == nil ? v : GameChain.withStart(v), level: board, moves: moves, balance: balance)
        try await gameClaim(GameChain.nodeLinkBody(day: day, level: level, moves: moves), pass: pass)
        return result
    }

    func gameHopStart(net: EgoChain) async throws -> NodeLink.HopRun {
        guard let v = await gameChainView() else { return try await NodeLink.hopStart(net: net, address: address) }
        guard let block = v.seed else { throw NodeLink.Failure.service("The network has no block to start a climb from yet.") }
        return GameChain.hopRun(from: block, net: net, address: address)
    }

    func gameHopFinish(net: EgoChain, run: String, inputs: HopInputs) async throws -> NodeLink.HopResult {
        guard let from = GameChain.height(ofRun: run), let seed = GameChain.seed(ofRun: run) else {
            return try await NodeLink.hopFinish(net: net, address: address, run: run, inputs: inputs)
                .checked(balance: balance, minBalance: GameStart.minBalance[net.rawValue] ?? 0)
        }
        guard let v = await gameChainView() else { throw NodeLink.Failure.offline }
        let metres = HopInputs.replay(seed: seed, runs: inputs.runs).metres
        guard metres > 0 else { throw NodeLink.Failure.service("That run climbed nothing.") }
        let pass = metres >= 10 ? await gamePass(net: net, day: v.dayInfo) : nil
        let result = GameChain.hopResult(view: pass == nil ? v : GameChain.withStart(v), metres: metres, balance: balance)
        try await gameClaim(GameChain.hopBody(day: v.day, from: from, packed: inputs.packed), pass: pass)
        return result
    }

    private func gamePass(net: EgoChain, day: NodeLink.Day) async -> String? {
        #if APP_STORE
        return nil
        #else
        let key = net.rawValue + address
        guard !address.isEmpty, day.canStart(balance: balance), GameStart.refused[key] == nil else { return nil }
        guard DCDevice.current.isSupported, let token = try? await DCDevice.current.generateToken() else {
            GameStart.refused[key] = "This iPhone could not be checked."
            return nil
        }
        do {
            let answer = try await NodeLink.start(net: net, address: address, token: token)
            GameStart.refused[key] = answer.refusal
            return answer.refusal == nil ? answer.pass : nil
        } catch NodeLink.Failure.service(let why) {
            GameStart.refused[key] = why + "."
            return nil
        } catch {
            return nil
        }
        #endif
    }

    private func gameClaim(_ plain: String, pass: String?) async throws {
        let body = pass.map { GameChain.withPass(plain, pass: $0) } ?? plain
        guard let key else { throw WalletError.locked }
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        let tx = try GameChain.claim(key: key, body: body, nonce: info.next, fee: pass == nil ? info.feeUegoc : 0, version: max(3, info.txVersion))
        _ = try await submit(tx)
    }
}
