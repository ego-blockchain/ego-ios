import EgoKit
import Foundation

extension AppModel {
    func gameChainView() async -> GameChain.View? {
        let address = self.address
        guard !address.isEmpty, let v = try? await perform({ try await $0.gameView(of: address) }), v.on else { return nil }
        return v
    }

    func gameDay(net: EgoChain) async throws -> NodeLink.Day {
        if let v = await gameChainView() { return v.dayInfo }
        return try await NodeLink.day(net: net, address: address)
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
