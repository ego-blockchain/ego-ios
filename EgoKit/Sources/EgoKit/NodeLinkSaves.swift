import Foundation

/// A wallet's Node Link progress on this phone: boards, stars and the level reached.
///
/// Boards and stars used to be saved per phone, so a second wallet got the first one's. Those
/// old saves now belong to one wallet, the first to open the game after the update.
public struct NodeLinkSaves {
    private let defaults: UserDefaults
    private let net: String
    private let address: String

    public init(net: String, address: String, defaults: UserDefaults = .standard) {
        self.net = net
        self.address = address
        self.defaults = defaults
    }

    public func board(day: Int, level: Int) -> Data? {
        defaults.data(forKey: boardKey(day, level)) ?? old("nodelink2.\(net).\(day).\(level)")
    }

    public func setBoard(_ data: Data, day: Int, level: Int) {
        defaults.set(data, forKey: boardKey(day, level))
    }

    /// The best stars by level.
    public func stars(day: Int) -> [Int: Int] {
        let data = defaults.data(forKey: starsKey(day)) ?? old("nodelink2.local.\(net).\(day)")
        return data.flatMap { try? JSONDecoder().decode([Int: Int].self, from: $0) } ?? [:]
    }

    public func setStars(_ stars: [Int: Int], day: Int) {
        guard let data = try? JSONEncoder().encode(stars) else { return }
        defaults.set(data, forKey: starsKey(day))
    }

    /// The level reached, worked out from the last 30 days' wins when it was never saved.
    public func reached(today: Int) -> Int {
        if defaults.object(forKey: reachedKey) != nil { return defaults.integer(forKey: reachedKey) }
        return (max(0, today - 30)...max(0, today)).map { (stars(day: $0).keys.max() ?? -1) + 1 }.max() ?? 0
    }

    public func setReached(_ level: Int) {
        // Before this wallet has a level saved: whose the old saves are depends on it.
        _ = ownsOldSaves
        defaults.set(level, forKey: reachedKey)
    }

    public func hopBest() -> Int {
        if defaults.object(forKey: hopKey) != nil { return defaults.integer(forKey: hopKey) }
        let before = net == EgoChain.testnet.rawValue ? defaults.integer(forKey: "blockhop.best") : 0
        return before > 0 && ownsOldSaves ? before : 0
    }

    public func setHopBest(_ metres: Int) { defaults.set(metres, forKey: hopKey) }

    private var hopKey: String { "blockhop.best.\(net).\(address)" }
    private func boardKey(_ day: Int, _ level: Int) -> String { "nodelink3.board.\(net).\(address).\(day).\(level)" }
    private func starsKey(_ day: Int) -> String { "nodelink3.stars.\(net).\(address).\(day)" }
    private var reachedKey: String { "nodelink2.reached.\(net).\(address)" }

    private func old(_ key: String) -> Data? {
        guard let data = defaults.data(forKey: key), ownsOldSaves else { return nil }
        return data
    }

    private var ownsOldSaves: Bool {
        guard !address.isEmpty else { return false }
        let key = "nodelink3.owner.\(net)"
        if let owner = defaults.string(forKey: key) { return owner == address }
        // Another wallet has played here and this one hasn't: the old saves are the other one's.
        let prefix = "nodelink2.reached.\(net)."
        if defaults.object(forKey: reachedKey) == nil,
           let played = defaults.dictionaryRepresentation().keys.filter({ $0.hasPrefix(prefix) })
               .max(by: { (defaults.integer(forKey: $0), $0) < (defaults.integer(forKey: $1), $1) }) {
            defaults.set(String(played.dropFirst(prefix.count)), forKey: key)
            return false
        }
        defaults.set(address, forKey: key)
        return true
    }
}
