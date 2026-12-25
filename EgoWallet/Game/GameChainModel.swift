import DeviceCheck
import EgoKit
import Foundation

@MainActor
enum GameStart {
    static var refused: [String: String] = [:]
    static var running: Set<String> = []
    static var retryAt: [String: Date] = [:]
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
            return "Your wallet has to hold \(need) for 24 hours. Keep winning: your coins are sent \(time)."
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
        }
        let board = NodeLink.level(net: net.rawValue, day: day, index: level)
        guard NodeLink.replay(board, moves: moves) else { throw NodeLink.Failure.service("Those moves do not connect every node") }
        let result = GameChain.solve(view: v, level: board, moves: moves, balance: balance)
        try await gameClaim(GameChain.nodeLinkBody(day: day, level: level, moves: moves))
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
        }
        guard let v = await gameChainView() else { throw NodeLink.Failure.offline }
        let metres = HopInputs.replay(seed: seed, runs: inputs.runs).metres
        guard metres > 0 else { throw NodeLink.Failure.service("That run climbed nothing.") }
        let result = GameChain.hopResult(view: v, metres: metres, balance: balance)
        try await gameClaim(GameChain.hopBody(day: v.day, from: from, packed: inputs.packed))
        return result
    }

    private func gameClaim(_ body: String) async throws {
        guard let key else { throw WalletError.locked }
        let address = key.address
        let info = try await perform { try await $0.nonce(of: address) }
        let tx = try GameChain.claim(key: key, body: body, nonce: info.next, fee: info.feeUegoc, version: max(3, info.txVersion))
        _ = try await submit(tx)
    }
}
