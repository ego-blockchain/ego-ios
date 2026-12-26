import EgoKit
import QuartzCore
import SwiftUI
import UIKit

// MARK: The Game tab

enum GameKind: String, CaseIterable {
    case nodeLink
    case blockHop

    var title: String {
        switch self {
        case .nodeLink: "Node Link"
        case .blockHop: "Block Hop"
        }
    }

    var icon: String {
        switch self {
        case .nodeLink: "🧩"
        case .blockHop: "🟢"
        }
    }
}

/// The Game tab: Node Link and Block Hop, with a switch between them at the top.
struct GamesTab: View {
    @Binding var tabsShown: Bool
    @AppStorage("game.kind") private var kind: GameKind = .nodeLink

    var body: some View {
        switch kind {
        case .nodeLink: NodeLinkView(inTab: true, tabsShown: $tabsShown, games: $kind)
        case .blockHop: BlockHopView(tabsShown: $tabsShown, games: $kind)
        }
    }
}

struct GamePicker: View {
    @Binding var selection: GameKind

    var body: some View {
        HStack(spacing: 6) {
            ForEach(GameKind.allCases, id: \.self) { kind in
                let on = kind == selection
                Button {
                    guard !on else { return }
                    Haptics.tap()
                    selection = kind
                } label: {
                    HStack(spacing: 5) {
                        Text(kind.icon).font(.subheadline)
                        Text(kind.title)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .font(.system(.subheadline, design: .rounded, weight: .heavy))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(on ? AnyShapeStyle(NL.button) : AnyShapeStyle(NL.panel), in: Capsule())
                    .overlay(Capsule().stroke(on ? Color.clear : NL.line))
                    .foregroundStyle(on ? NL.ink : NL.soft)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .layoutPriority(1)
    }
}

/// Shows or hides the tab bar over a game.
struct GameTabsButton: View {
    @Binding var shown: Bool

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.easeOut(duration: 0.25)) { shown.toggle() }
        } label: {
            Image(systemName: shown ? "dock.arrow.down.rectangle" : "dock.arrow.up.rectangle")
                .foregroundStyle(NL.lime)
        }
        .accessibilityLabel(shown ? "Hide the tabs" : "Show the tabs")
    }
}

// MARK: Block Hop

@MainActor
final class HopEngine: NSObject, ObservableObject {
    enum Phase {
        case ready
        case starting
        case playing
        case paused
        case over
    }

    /// What a finished run earned.
    enum Coins: Equatable {
        /// Played without a run from the game server, so it pays nothing.
        case practice
        case sending
        case counted(metres: Int, uegoc: UInt64?, note: String?)
        case failed(String)
    }

    @Published private(set) var game = BlockHop(seed: 1)
    @Published private(set) var phase: Phase = .ready
    /// The bottom of the view in world units. It only moves up.
    @Published private(set) var camera: Double = 0
    @Published private(set) var coins: Coins?
    /// Why this run is practice, when the game server didn't give it a seed.
    @Published private(set) var practiceNote: String?
    @Published private(set) var me: NodeLink.Me?
    /// Where the last run put the player on the top lists.
    @Published private(set) var ranks: NodeLink.HopRanks?
    /// Whether this run pays coins; before the opening it only counts for the top list.
    @Published private(set) var paying = false
    private var run: NodeLink.HopRun?
    private var net = EgoNetwork.current
    private var address = ""
    private var inputs = HopInputs()
    private var target: Int?
    private var held: Int?
    /// Where the finger and the ball were when the finger came down: the ball moves with
    /// the finger, so a tap doesn't throw it across the screen.
    private var anchor: (finger: Double, ball: Double)?
    var viewHeight: Double = 700
    var onOver: (BlockHop) -> Void = { _ in }
    var onPaid: () -> Void = {}
    var starter: (EgoChain, String) async throws -> NodeLink.HopRun = { try await NodeLink.hopStart(net: $0, address: $1) }
    var finisher: (EgoChain, String, String, HopInputs) async throws -> NodeLink.HopResult = { try await NodeLink.hopFinish(net: $0, address: $1, run: $2, inputs: $3) }
    /// The next run's seed, fetched while this one is played so "Try again" starts at once.
    private var spare: (run: NodeLink.HopRun, net: EgoChain, address: String, at: Date)?
    private var fetchingSpare = false
    /// The last run played for coins, and the network and wallet it was for.
    private var lastRun: (run: String, net: EgoChain, address: String)?
    /// Goes up with every start, so a start that was left while it waited doesn't begin later.
    private var attempt = 0
    /// True while a start waits for the next block, because the last climb used the newest one.
    @Published private(set) var waitingForBlock = false
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var pending: Double = 0
    private let bump = UIImpactFeedbackGenerator(style: .light)

    var earning: Bool { run != nil }

    /// Starts a run. When `earning`, the game server gives it a seed so it can pay for it.
    func play(earning: Bool, address: String) async {
        guard phase != .starting else { return }
        if phase == .paused { finishRun() }
        phase = .starting
        attempt += 1
        let mine = attempt
        waitingForBlock = false
        coins = nil
        practiceNote = nil
        ranks = nil
        paying = false
        run = nil
        // Another wallet or network: today's total is not this one's.
        if net != EgoNetwork.current || self.address != address { me = nil }
        net = EgoNetwork.current
        self.address = address
        var seed = UInt64.random(in: 1...UInt64.max)
        if earning && !address.isEmpty, let r = takeSpare(net: net, address: address) {
            seed = r.seedValue ?? seed
            run = r
            paying = r.paying ?? true
        } else if earning && !address.isEmpty {
            do {
                let net = net
                let r = try await GameChain.nextRun(after: lastRun(net: net, address: address), pause: {
                    guard self.attempt == mine else { throw CancellationError() }
                    self.waitingForBlock = true
                    try await Task.sleep(for: .seconds(1))
                }, fetch: { try await self.starter(net, address) })
                guard attempt == mine else { return }
                if let r, let s = r.seedValue {
                    seed = s
                    run = r
                    paying = r.paying ?? true
                } else if r == nil {
                    practiceNote = "the network has no new block yet. Try again in a moment."
                }
            } catch {
                guard attempt == mine else { return }
                let why = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                practiceNote = why == "Not found" ? "the game server doesn't run Block Hop yet." : why
            }
        }
        game = BlockHop(seed: seed)
        inputs = HopInputs()
        camera = 0
        steer(nil)
        phase = .playing
        start()
        waitingForBlock = false
        if let run { lastRun = (run.run, net, address) }
        if earning && !address.isEmpty && !(run.map { GameChain.height(ofRun: $0.run) != nil } ?? false) { fetchSpare(net: net, address: address) }
    }

    func prepare(address: String) {
        guard phase == .ready, spare == nil, !address.isEmpty else { return }
        fetchSpare(net: EgoNetwork.current, address: address)
    }

    private func lastRun(net: EgoChain, address: String) -> String? {
        guard let l = lastRun, l.net == net, l.address == address else { return nil }
        return l.run
    }

    /// The seed fetched ahead, if it is for this network and wallet and still fresh: a game
    /// server run lasts two hours, and a climb on the chain starts from a recent block.
    private func takeSpare(net: EgoChain, address: String) -> NodeLink.HopRun? {
        guard let s = spare, s.net == net, s.address == address, s.run.seedValue != nil else { return nil }
        spare = nil
        return GameChain.spareUsable(s.run.run, lastRun: lastRun(net: net, address: address), age: Date().timeIntervalSince(s.at)) ? s.run : nil
    }

    private func fetchSpare(net: EgoChain, address: String) {
        guard !fetchingSpare else { return }
        fetchingSpare = true
        Task {
            defer { fetchingSpare = false }
            guard let r = try? await starter(net, address) else { return }
            spare = (r, net, address, Date())
        }
    }

    func steer(_ finger: Double?) {
        guard let finger else {
            anchor = nil
            target = nil
            return
        }
        // The ball moves a bit further than the finger, so the board can be crossed without being twitchy.
        let gain = 1.4
        var a = anchor ?? (finger, game.x)
        let wanted = a.ball + (finger - a.finger) * gain
        let edge = max(0, min(BlockHop.width, wanted))
        // Past an edge, the anchor follows the finger, so coming back moves the ball at once.
        if edge != wanted { a.ball = edge - (finger - a.finger) * gain }
        anchor = a
        target = Int(edge.rounded())
    }

    func pause() {
        if phase == .starting {
            attempt += 1
            waitingForBlock = false
            phase = .ready
            return
        }
        guard phase == .playing else { return }
        steer(nil)
        phase = .paused
        stop()
    }

    func resume() {
        guard phase == .paused else { return }
        phase = .playing
        start()
    }

    private func start() {
        stop()
        last = 0
        pending = 0
        bump.prepare()
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        defer { last = now }
        guard last > 0, phase == .playing else { return }
        // The game runs in fixed ticks, so the server can replay it exactly.
        pending += min(0.25, now - last)
        var next = game
        var died = false
        while pending >= BlockHop.dt && !died {
            pending -= BlockHop.dt
            // The finger is read every other tick: smooth enough, and half the size for long runs.
            if next.ticks % 2 == 0 { held = target }
            inputs.add(held)
            for event in next.tick(target: held) {
                switch event {
                case .bounce: bump.impactOccurred(intensity: 0.55)
                case .crumble, .shieldHit: Haptics.firm()
                case .star: Haptics.success()
                case .died: died = true
                }
            }
        }
        camera = max(camera, next.y - viewHeight * 0.42)
        game = next
        if died {
            Haptics.warning()
            phase = .over
            stop()
            onOver(game)
            finishRun()
        }
    }

    /// Sends the run to the game server, which replays it and pays for its height.
    private func finishRun() {
        guard let run else {
            coins = .practice
            return
        }
        self.run = nil
        let runs = inputs
        let (net, address, finisher) = (net, address, finisher)
        // The answer can come after the next run has started: then it pays, but isn't shown on that run.
        let mine = attempt
        coins = .sending
        if GameChain.height(ofRun: run.run) != nil { fetchSpare(net: net, address: address) }
        Task {
            do {
                let r = try await finisher(net, address, run.run, runs)
                // A new wallet's coins can start with this win: loading the day checks the phone for it.
                if r.payout != nil || r.coins == "low_balance" { onPaid() }
                // Today's total still counts it, unless a newer answer already has.
                if attempt == mine || (net == self.net && address == self.address && r.me.earned >= (me?.earned ?? 0)) { me = r.me }
                guard attempt == mine else { return }
                ranks = r.rank
                var note: String?
                if r.paying == false { note = "Coins start when the game opens. This run counts for the top list." }
                switch r.coins {
                case "cap_reached": note = "You reached today's coin limit. New coins after 00:00 UTC."
                case "pot_empty": note = "Today's coins are all given out. New coins at 00:00 UTC."
                case "pool_empty": note = "The game pool has no coins left."
                case "day_limit": note = "Today's limit for all players is reached. New coins at 00:00 UTC."
                case "holding": note = "Your coins are sent once this wallet has held 100 EGOC for 24 hours."
                case "low_balance": note = "New wallet: coins need 100 EGOC in this wallet or a checked iPhone."
                case "too_small": note = "Climb higher to earn coins: 10 m or more."
                default: break
                }
                coins = .counted(metres: r.metres, uegoc: r.payout?.uegoc, note: note)
                if r.payout != nil { Haptics.success() }
            } catch {
                guard attempt == mine else { return }
                coins = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }
}

struct BlockHopView: View {
    @Binding var tabsShown: Bool
    @Binding var games: GameKind
    @StateObject private var engine = HopEngine()
    @State private var bestMetres = 0
    private var saves: NodeLinkSaves { NodeLinkSaves(net: EgoNetwork.current.rawValue, address: model.address) }
    @EnvironmentObject private var model: AppModel
    #if APP_STORE
    private let earning = false
    #else
    private let earning = true
    #endif
    @State private var newBest = false
    @State private var zoneShown: HopZone?
    @State private var showTop = false
    /// Today's pot, limits and what this wallet has earned, from the game server.
    @State private var day: NodeLink.Day?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GamePicker(selection: $games)
                Spacer(minLength: 0)
                if earning {
                    Button {
                        Haptics.tap()
                        engine.pause()
                        showTop = true
                    } label: {
                        Image(systemName: "trophy.fill").foregroundStyle(NL.lime)
                    }
                    .font(.system(size: 19, weight: .semibold))
                    .padding(.trailing, 14)
                    .accessibilityLabel("Top players")
                }
                GameTabsButton(shown: $tabsShown)
                    .font(.system(size: 19, weight: .semibold))
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            board
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                NL.ink
                RadialGradient(colors: [NL.lime.opacity(0.08), .clear], center: .topTrailing, startRadius: 0, endRadius: 420)
                RadialGradient(colors: [Brand.coral.opacity(0.06), .clear], center: .bottomLeading, startRadius: 0, endRadius: 380)
            }
            .ignoresSafeArea()
        )
        .onChange(of: model.address) { _, _ in bestMetres = saves.hopBest() }
        .onAppear {
            bestMetres = saves.hopBest()
            engine.onOver = { game in
                newBest = game.metres > bestMetres
                if newBest {
                    bestMetres = game.metres
                    saves.setHopBest(game.metres)
                }
            }
            engine.onPaid = {
                Task {
                    await model.refresh()
                    await loadDay()
                }
            }
            let m = model
            engine.starter = { net, _ in try await m.gameHopStart(net: net) }
            engine.finisher = { net, _, run, inputs in try await m.gameHopFinish(net: net, run: run, inputs: inputs) }
            if earning { engine.prepare(address: model.address) }
        }
        .onDisappear { engine.pause() }
        .task { await loadDay() }
        .sheet(isPresented: $showTop) {
            HopTopSheet(address: model.address, fetch: { [m = model] in try await m.gameHopTop(net: EgoNetwork.current) })
                .presentationDetents([.medium, .large])
                .presentationBackground(NL.ink)
        }
        .onChange(of: HopZone.at(metres: engine.game.metres)) { old, zone in
            guard zone.from > old.from, engine.phase == .playing else { return }
            Haptics.success()
            withAnimation(.easeOut(duration: 0.3)) { zoneShown = zone }
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                withAnimation(.easeIn(duration: 0.4)) { if zoneShown == zone { zoneShown = nil } }
            }
        }
        .onChange(of: scenePhase) { _, now in
            if now != .active { engine.pause() }
        }
    }

    private var board: some View {
        GeometryReader { geo in
            let scale = geo.size.width / BlockHop.width
            ZStack {
                HopCanvas(game: engine.game, camera: engine.camera)
                SteerPad(active: engine.phase == .playing) { x in
                    engine.steer(x.map { Double($0 / scale) })
                }
                hud
                if let zone = zoneShown, engine.phase == .playing {
                    VStack(spacing: 2) {
                        Text(zone.name)
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                            .foregroundStyle(Brand.text)
                        Text("\(zone.from) m")
                            .font(.system(.footnote, design: .rounded, weight: .bold))
                            .foregroundStyle(NL.soft)
                    }
                    .padding(.top, 70)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .allowsHitTesting(false)
                }
                switch engine.phase {
                case .ready: startCard
                case .starting: card { ProgressView().tint(NL.lime); Text(engine.waitingForBlock ? "Waiting for the next block…" : "Starting…").foregroundStyle(NL.soft) }
                case .paused: pausedCard
                case .over: overCard
                case .playing: EmptyView()
                }
            }
            .onAppear { engine.viewHeight = Double(geo.size.height / scale) }
            .onChange(of: geo.size) { _, size in engine.viewHeight = Double(size.height / (size.width / BlockHop.width)) }
        }
        .background(NL.panel.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(NL.line))
    }

    private var hud: some View {
        VStack {
            HStack(alignment: .firstTextBaseline) {
                Text("\(engine.game.metres) m")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(Brand.text)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                if engine.phase == .playing {
                    Button {
                        Haptics.tap()
                        engine.pause()
                    } label: {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(NL.soft)
                            .frame(width: 36, height: 36)
                            .background(NL.panel.opacity(0.8), in: Circle())
                    }
                    .accessibilityLabel("Pause")
                }
                if earning && engine.phase == .playing && !engine.earning {
                    Text("Practice")
                        .font(.system(.caption, design: .rounded, weight: .heavy))
                        .foregroundStyle(NL.dim)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay(Capsule().stroke(NL.line))
                }
                Label("\(bestMetres) m", systemImage: "crown.fill")
                    .font(.system(.footnote, design: .rounded, weight: .bold))
                    .foregroundStyle(NL.gold)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            if engine.game.shielded {
                let left = engine.game.shieldLeft
                Label("Shield \(Int(left.rounded(.up)))s", systemImage: "star.fill")
                    .font(.system(.subheadline, design: .rounded, weight: .heavy))
                    .monospacedDigit()
                    .foregroundStyle(NL.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(NL.gold.opacity(left < 1.5 && Int(left * 6) % 2 == 0 ? 0.55 : 1), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            Spacer()
        }
        .allowsHitTesting(engine.phase == .playing)
    }

    private var startCard: some View {
        card {
            Text("Block Hop")
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.text)
            VStack(alignment: .leading, spacing: 8) {
                rule("hand.draw.fill", NL.lime, "Drag to steer. The ball bounces on every block it lands on.")
                rule("arrow.up.to.line", Brand.coral, "The red line rises and takes the blocks below. Keep climbing: there's no top.")
                rule("exclamationmark.triangle.fill", Brand.coral, "Spikes and spiked bars smash the ball. Gold blocks break after one bounce.")
                rule("star.fill", NL.gold, "A star shields the ball from spikes and bars for 6 seconds.")
            }
            if earning { earnBox }
            playButton("Play")
        }
    }

    /// What a player can make in EGOC today, with the server's own numbers.
    @ViewBuilder private var earnBox: some View {
        let me = engine.me ?? day?.me
        VStack(alignment: .leading, spacing: 7) {
            Text("EARN EGOC")
                .font(.caption2.weight(.heavy))
                .tracking(2)
                .foregroundStyle(NL.dim)
            let perEgoc = day?.pointsPerEgoc ?? 100
            Text("1 EGOC for every \(perEgoc) m you climb")
                .font(.system(.headline, design: .rounded, weight: .heavy))
                .foregroundStyle(NL.lime)
            Text("A 250 m run pays \(Egoc.format(250 / Double(perEgoc) * 1_000_000, digits: 2)) EGOC, sent to your wallet when the run ends.")
                .font(.footnote)
                .foregroundStyle(NL.soft)
                .fixedSize(horizontal: false, vertical: true)
            if let day {
                if !day.open {
                    Text("Coins aren't open on this network yet. Runs still count for the top list.")
                        .font(.footnote).foregroundStyle(Brand.warning)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    earnRow("Up to", "\(Egoc.format(Double(day.canStart(balance: model.balance) ? day.start?.capUegoc ?? day.dailyCap : day.dailyCap), digits: 0)) EGOC a day per wallet")
                    if let me {
                        let left = me.capLeftUegoc ?? (day.dailyCap > me.earned ? day.dailyCap - me.earned : 0)
                        earnRow("Today", "\(Egoc.format(Double(me.earned), digits: 2)) earned · \(Egoc.format(Double(left), digits: 2)) left")
                    }
                    if day.noPot {
                        earnRow("Paid by", day.ceilingUegoc.map { "the game pool, up to \(Egoc.format(Double($0), digits: 0)) EGOC a day for all players" } ?? "the game pool")
                    } else if let potLeft = day.leftUegoc {
                        earnRow("Pot", "\(Egoc.format(Double(potLeft), digits: 0)) of \(Egoc.format(Double(day.potUegoc), digits: 0)) EGOC left today, shared with Node Link")
                    }
                    if let start = day.me?.start {
                        Text("No coins needed: this wallet can still win \(Egoc.format(Double(start.leftUegoc), digits: 0)) EGOC. With \(Egoc.format(Double(day.minBalanceUegoc), digits: 0)) EGOC in it the limit is \(Egoc.format(Double(day.capUegoc), digits: 0)) a day.")
                            .font(.caption).foregroundStyle(NL.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let note = model.gameWalletNote(day) {
                        Text(note)
                            .font(.footnote).foregroundStyle(Brand.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Your wallet needs \(Egoc.format(Double(day.minBalanceUegoc), digits: 0)) EGOC or more to receive coins.\(day.noPot ? "" : " New pot every day at 00:00 UTC.")")
                            .font(.caption).foregroundStyle(NL.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NL.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(NL.line))
    }

    private func earnRow(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(NL.dim)
                .frame(width: 42, alignment: .leading)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Brand.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func loadDay() async {
        guard earning, !model.address.isEmpty else { return }
        if let d = try? await model.gameDay(net: EgoNetwork.current) { day = d }
    }

    private var pausedCard: some View {
        card {
            Text("Paused")
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.text)
            Text("\(engine.game.metres) m so far")
                .foregroundStyle(NL.soft)
            Button {
                Haptics.tap()
                engine.resume()
            } label: {
                Text("Keep going").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            Button("Start over") {
                Haptics.tap()
                Task { await engine.play(earning: earning, address: model.address) }
            }
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .foregroundStyle(NL.soft)
        }
    }

    private var overCard: some View {
        card {
            Text(deathTitle)
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.coral)
                .multilineTextAlignment(.center)
            Text("\(engine.game.metres) m")
                .font(.system(size: 44, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.text)
                .monospacedDigit()
            if newBest && engine.game.metres > 0 {
                Label("New best", systemImage: "crown.fill")
                    .font(.system(.subheadline, design: .rounded, weight: .heavy))
                    .foregroundStyle(NL.gold)
            } else {
                Text("Best \(bestMetres) m")
                    .font(.subheadline)
                    .foregroundStyle(NL.soft)
            }
            coinsLine
            if earning, let me = engine.me, let day, day.open {
                Text("Today: \(Egoc.format(Double(me.earned), digits: 2)) of \(Egoc.format(Double(me.capUegoc ?? day.dailyCap), digits: 0)) EGOC")
                    .font(.caption)
                    .foregroundStyle(NL.dim)
            }
            if let ranks = engine.ranks, let today = ranks.today {
                Button {
                    showTop = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trophy.fill")
                        Text("#\(today.rank) today" + (ranks.ever.map { " · #\($0.rank) of all time" } ?? ""))
                    }
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(NL.gold)
                }
                .buttonStyle(.plain)
            }
            playButton("Play again")
        }
    }

    @ViewBuilder private var coinsLine: some View {
        switch engine.coins {
        case .sending:
            HStack(spacing: 8) {
                ProgressView().tint(NL.lime)
                Text("Checking the run…").font(.subheadline).foregroundStyle(NL.soft)
            }
        case .counted(_, let uegoc?, _):
            Label("+\(Egoc.format(Double(uegoc), digits: 2)) EGOC to your wallet", systemImage: "bitcoinsign.circle.fill")
                .font(.system(.headline, design: .rounded, weight: .heavy))
                .foregroundStyle(NL.lime)
        case .counted(_, nil, let note):
            Text(note ?? "This run earned no coins.")
                .font(.footnote)
                .foregroundStyle(NL.soft)
                .multilineTextAlignment(.center)
        case .failed(let why):
            Text("The run wasn't counted: \(why)")
                .font(.footnote)
                .foregroundStyle(Brand.warning)
                .multilineTextAlignment(.center)
        case .practice:
            if earning {
                Text(engine.practiceNote.map { "Practice run, no coins: \($0)" } ?? "Practice run, no coins.")
                    .font(.footnote)
                    .foregroundStyle(NL.dim)
                    .multilineTextAlignment(.center)
            }
        case nil:
            EmptyView()
        }
    }

    private var deathTitle: String {
        switch engine.game.death {
        case .spikes: "Smashed on spikes"
        case .bar: "Smashed on a bar"
        case .fell, nil: fallTitle
        }
    }

    /// A fall ends the run two ways: the red line reaches the ball, or the ball drops far
    /// below the last block it bounced on. Says which, and whether it missed a block first.
    private var fallTitle: String {
        let g = engine.game
        let missed = g.y < g.landed - BlockHop.ballRadius - 60
        if g.y < g.floor - BlockHop.ballRadius {
            return missed ? "Missed a block and fell into the red line" : "The red line caught up with you"
        }
        return "Missed a block and fell"
    }

    private func playButton(_ title: String) -> some View {
        Button {
            Haptics.tap()
            newBest = false
            Task { await engine.play(earning: earning, address: model.address) }
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(PrimaryButtonStyle())
    }

    private func rule(_ icon: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 22)
            Text(text)
                .font(.footnote)
                .foregroundStyle(NL.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let body = VStack(spacing: 14) { content() }
            .padding(20)
            .frame(maxWidth: 340)
            .background(NL.ink.opacity(0.92), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(NL.line))
            .padding(14)
        // A tall card scrolls inside the board instead of being cut off.
        return ViewThatFits(in: .vertical) {
            body
            ScrollView(showsIndicators: false) { body }
        }
        .transition(.scale(scale: 0.94).combined(with: .opacity))
    }
}

/// Draws the climb: height marks, the red line, bars, blocks and the ball.
private struct HopCanvas: View {
    let game: BlockHop
    let camera: Double

    var body: some View {
        Canvas { ctx, size in
            let s = size.width / BlockHop.width
            let cam = camera
            func px(_ x: Double) -> CGFloat { CGFloat(x) * s }
            func py(_ y: Double) -> CGFloat { size.height - CGFloat(y - cam) * s }

            HopScenery.draw(in: &ctx, size: size, scale: s, camera: cam)

            // A mark every 10 m.
            let step = BlockHop.unitsPerMetre * 10
            let base = 40 + BlockHop.ballRadius
            var mark = (((cam - base) / step).rounded(.down)) * step + base
            while py(mark) > -20 {
                if mark > base {
                    let y = py(mark)
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(Color.white.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [4, 6]))
                    let metres = Int(((mark - base) / BlockHop.unitsPerMetre).rounded())
                    ctx.draw(Text("\(metres) m").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(Color.white.opacity(0.35)),
                             at: CGPoint(x: 8, y: y - 8), anchor: .leading)
                }
                mark += step
            }

            // The red line and what's below it.
            let fy = py(game.floor)
            if fy < size.height {
                let zone = CGRect(x: 0, y: fy, width: size.width, height: size.height - fy)
                ctx.fill(Path(zone), with: .linearGradient(Gradient(colors: [Brand.coral.opacity(0.45), Brand.coral.opacity(0.12)]),
                                                         startPoint: CGPoint(x: 0, y: fy), endPoint: CGPoint(x: 0, y: size.height)))
                var edge = Path()
                edge.move(to: CGPoint(x: 0, y: fy))
                edge.addLine(to: CGPoint(x: size.width, y: fy))
                ctx.stroke(edge, with: .color(Brand.coral), lineWidth: 2.5)
            }

            // Spiked bars.
            for bar in game.bars {
                let y = py(bar.y)
                guard y > -20, y < size.height + 20 else { continue }
                var ctx = ctx
                if let f = bar.fading { ctx.opacity = max(0, 1 - Double(game.ticks - f) / Double(BlockHop.fadeTicks)) }
                let h = CGFloat(BlockHop.barHeight) * s
                let rect = CGRect(x: px(bar.x0), y: y - h / 2, width: px(bar.x1) - px(bar.x0), height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: h / 2), with: .color(Brand.coral))
                ctx.fill(spikes(from: px(bar.x0), to: px(bar.x1), at: y - h / 2, up: true, s: s), with: .color(Brand.coral))
                ctx.fill(spikes(from: px(bar.x0), to: px(bar.x1), at: y + h / 2, up: false, s: s), with: .color(Brand.coral))
            }

            // Stars.
            for star in game.stars {
                let c = CGPoint(x: px(star.x), y: py(star.y))
                guard c.y > -30, c.y < size.height + 30 else { continue }
                let pulse = 1 + 0.12 * CGFloat(sin(game.time * 5 + Double(star.id)))
                let r = CGFloat(BlockHop.starRadius) * s * pulse
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 2, y: c.y - r * 2, width: r * 4, height: r * 4)),
                         with: .radialGradient(Gradient(colors: [NL.gold.opacity(0.45), .clear]), center: c, startRadius: 0, endRadius: r * 2))
                ctx.fill(starShape(center: c, radius: r, turn: game.time * 0.8), with: .color(NL.gold))
                ctx.fill(starShape(center: c, radius: r * 0.45, turn: game.time * 0.8), with: .color(.white.opacity(0.7)))
            }

            // Blocks.
            for b in game.blocks {
                var top = py(b.y)
                guard top > -30, top < size.height + 10 else { continue }
                var ctx = ctx
                var inset: CGFloat = 0
                if let f = b.fading {
                    let t: Double = min(1, Double(game.ticks - f) / Double(BlockHop.fadeTicks))
                    ctx.opacity = max(0, 1 - t)
                    inset = CGFloat(t * b.w * 0.2) * s
                    top += CGFloat(t * t * 18) * s
                }
                let rect = CGRect(x: px(b.left), y: top, width: px(b.right) - px(b.left), height: CGFloat(BlockHop.blockHeight) * s)
                    .insetBy(dx: inset, dy: 0)
                let shape = Path(roundedRect: rect, cornerRadius: 4 * s)
                switch b.kind {
                case .plain:
                    ctx.fill(shape, with: .linearGradient(Gradient(colors: [NL.lime, Color(red: 0.45, green: 0.70, blue: 0.22)]),
                                                         startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
                case .moving:
                    ctx.fill(shape, with: .linearGradient(Gradient(colors: [NL.mint, NL.teal]),
                                                         startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
                case .crumbling:
                    ctx.fill(shape, with: .color(NL.gold.opacity(0.85)))
                    ctx.stroke(shape, with: .color(NL.ink.opacity(0.6)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                }
                if let sp = b.spikes {
                    ctx.fill(spikes(from: px(b.left + sp.lowerBound), to: px(b.left + sp.upperBound), at: top, up: true, s: s),
                             with: .color(Brand.coral))
                }
            }

            // The ball.
            let c = CGPoint(x: px(game.x), y: py(game.y))
            let r = CGFloat(BlockHop.ballRadius) * s
            if game.shielded {
                let left = game.shieldLeft
                let on = left > 1.5 || Int(left * 8) % 2 == 0
                let ring = r * 1.75
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - ring * 1.4, y: c.y - ring * 1.4, width: ring * 2.8, height: ring * 2.8)),
                         with: .radialGradient(Gradient(colors: [NL.gold.opacity(on ? 0.4 : 0.15), .clear]), center: c, startRadius: r, endRadius: ring * 1.4))
                var arc = Path()
                arc.addArc(center: c, radius: ring, startAngle: .degrees(-90),
                           endAngle: .degrees(-90 + 360 * left * Double(BlockHop.tickRate) / Double(BlockHop.shieldTicks)), clockwise: false)
                ctx.stroke(arc, with: .color(NL.gold.opacity(on ? 1 : 0.35)), style: StrokeStyle(lineWidth: 3 * s, lineCap: .round))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 1.9, y: c.y - r * 1.9, width: r * 3.8, height: r * 3.8)),
                     with: .radialGradient(Gradient(colors: [NL.lime.opacity(0.35), .clear]), center: c, startRadius: r * 0.6, endRadius: r * 1.9))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [.white, NL.lime, Color(red: 0.36, green: 0.62, blue: 0.16)]),
                                           center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.35), startRadius: 0, endRadius: r * 1.4))
        }
        .allowsHitTesting(false)
    }

    private func starShape(center c: CGPoint, radius r: CGFloat, turn: Double) -> Path {
        var path = Path()
        for i in 0..<10 {
            let angle = Double(i) * .pi / 5 - .pi / 2 + turn
            let d = i % 2 == 0 ? r : r * 0.45
            let p = CGPoint(x: c.x + CGFloat(cos(angle)) * d, y: c.y + CGFloat(sin(angle)) * d)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    /// A row of spikes along a line, pointing up or down.
    private func spikes(from x0: CGFloat, to x1: CGFloat, at y: CGFloat, up: Bool, s: CGFloat) -> Path {
        var path = Path()
        let w = 8 * s
        let h = 9 * s * (up ? -1 : 1)
        let count = max(1, Int(((x1 - x0) / w).rounded()))
        let each = (x1 - x0) / CGFloat(count)
        for i in 0..<count {
            let a = x0 + CGFloat(i) * each
            path.move(to: CGPoint(x: a, y: y))
            path.addLine(to: CGPoint(x: a + each / 2, y: y + h))
            path.addLine(to: CGPoint(x: a + each, y: y))
            path.closeSubpath()
        }
        return path
    }
}

/// Follows the finger while a game runs. It holds the touch, so a sideways drag
/// steers the ball instead of moving to the next tab.
private struct SteerPad: UIViewRepresentable {
    var active: Bool
    var onMove: (CGFloat?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PadView {
        let view = PadView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        press.delegate = context.coordinator
        view.addGestureRecognizer(press)
        view.press = press
        return view
    }

    func updateUIView(_ view: PadView, context: Context) {
        context.coordinator.active = active
        context.coordinator.onMove = onMove
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var active = false
        var onMove: (CGFloat?) -> Void = { _ in }

        @objc func changed(_ press: UILongPressGestureRecognizer) {
            switch press.state {
            case .began, .changed: onMove(press.location(in: press.view).x)
            default: onMove(nil)
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { active }
    }

    final class PadView: UIView {
        weak var press: UIGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let press, window != nil else { return }
            var next = superview
            while let view = next {
                if let pager = view as? UIScrollView, pager.isPagingEnabled {
                    pager.panGestureRecognizer.require(toFail: press)
                }
                next = view.superview
            }
        }
    }
}

/// The parts of the climb, by height.
struct HopZone: Equatable {
    let name: String
    let from: Int

    static let all = [
        HopZone(name: "City", from: 0),
        HopZone(name: "Clouds", from: 40),
        HopZone(name: "Open sky", from: 120),
        HopZone(name: "Space", from: 250),
    ]

    static func at(metres: Int) -> HopZone {
        all.last { metres >= $0.from } ?? all[0]
    }
}

/// The world behind the blocks: a city at the bottom, then clouds, open sky and space.
/// Each layer moves slower than the blocks, so it feels far away.
private enum HopScenery {
    typealias RGB = (Double, Double, Double)

    /// Sky colours at each zone's height, top and bottom of the view.
    private static let stops: [(metres: Double, top: RGB, bottom: RGB)] = [
        (0, (0.05, 0.09, 0.16), (0.13, 0.10, 0.17)),
        (40, (0.08, 0.17, 0.31), (0.15, 0.25, 0.39)),
        (120, (0.14, 0.08, 0.30), (0.25, 0.12, 0.36)),
        (250, (0.01, 0.01, 0.04), (0.04, 0.03, 0.09)),
    ]

    private static func sky(_ metres: Double, top: Bool) -> Color {
        let m = max(0, metres)
        var i = 0
        while i + 1 < stops.count && stops[i + 1].metres <= m { i += 1 }
        let a = top ? stops[i].top : stops[i].bottom
        guard i + 1 < stops.count else { return Color(red: a.0, green: a.1, blue: a.2) }
        let b = top ? stops[i + 1].top : stops[i + 1].bottom
        let t = min(1, (m - stops[i].metres) / (stops[i + 1].metres - stops[i].metres))
        return Color(red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t)
    }

    private struct Building {
        let x: Double
        let w: Double
        let h: Double
        let seed: UInt64
    }

    private static func row(seed: UInt64, low: Double, high: Double) -> [Building] {
        var rng = SplitMix64(seed: seed)
        var out: [Building] = []
        var x = -10.0
        while x < BlockHop.width + 10 {
            let w = rng.double(in: 24...50)
            out.append(Building(x: x, w: w, h: rng.double(in: low...high), seed: rng.next()))
            x += w + rng.double(in: 0...6)
        }
        return out
    }

    private static let back = row(seed: 11, low: 200, high: 480)
    private static let front = row(seed: 29, low: 110, high: 300)

    static func draw(in ctx: inout GraphicsContext, size: CGSize, scale s: CGFloat, camera cam: Double) {
        let u = BlockHop.unitsPerMetre
        let viewH = Double(size.height / s)
        let full = CGRect(origin: .zero, size: size)
        ctx.fill(Path(full), with: .linearGradient(
            Gradient(colors: [sky((cam + viewH) / u, top: true), sky(cam / u, top: false)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))

        /// Where something at height `a` sits on screen, for a layer moving at `f` of the blocks' speed.
        func y(_ a: Double, _ f: Double) -> CGFloat { size.height - CGFloat((a - cam) * f) * s }

        stars(&ctx, size: size, s: s, cam: cam, viewH: viewH, y: y)

        // The moon, then a ringed planet, far away.
        let moon = CGPoint(x: CGFloat(BlockHop.width * 0.78) * s, y: y(175 * u, 0.3))
        if moon.y > -60 * s, moon.y < size.height + 60 * s {
            let r = 26 * s
            ctx.fill(Path(ellipseIn: CGRect(x: moon.x - r, y: moon.y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [Color(white: 0.95), Color(white: 0.62)]),
                                           center: CGPoint(x: moon.x - r * 0.4, y: moon.y - r * 0.4), startRadius: 0, endRadius: r * 1.6))
            for (dx, dy, cr) in [(-0.3, 0.1, 0.22), (0.25, -0.2, 0.15), (0.1, 0.4, 0.12)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fill(Path(ellipseIn: CGRect(x: moon.x + dx * r - cr * r, y: moon.y + dy * r - cr * r, width: cr * r * 2, height: cr * r * 2)),
                         with: .color(Color(white: 0.5).opacity(0.35)))
            }
        }
        let planet = CGPoint(x: CGFloat(BlockHop.width * 0.26) * s, y: y(265 * u, 0.3))
        if planet.y > -120 * s, planet.y < size.height + 120 * s {
            let r = 62 * s
            var ring = Path(ellipseIn: CGRect(x: planet.x - r * 1.8, y: planet.y - r * 0.38, width: r * 3.6, height: r * 0.76))
            ring = ring.applying(CGAffineTransform(translationX: -planet.x, y: -planet.y).concatenating(CGAffineTransform(rotationAngle: -0.25)).concatenating(CGAffineTransform(translationX: planet.x, y: planet.y)))
            ctx.stroke(ring, with: .color(NL.gold.opacity(0.45)), lineWidth: 5 * s)
            ctx.fill(Path(ellipseIn: CGRect(x: planet.x - r, y: planet.y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [Brand.coral, Brand.violet, Color(red: 0.12, green: 0.06, blue: 0.25)]),
                                           center: CGPoint(x: planet.x - r * 0.4, y: planet.y - r * 0.5), startRadius: 0, endRadius: r * 1.7))
        }

        clouds(&ctx, size: size, s: s, cam: cam, viewH: viewH, y: y)

        // The city: a far row and a near row with lit windows.
        for (list, f, tone) in [(back, 0.35, Color(red: 0.08, green: 0.11, blue: 0.17)), (front, 0.55, Color(red: 0.05, green: 0.07, blue: 0.11))] {
            guard y(0, f) > -10 else { continue }
            for b in list {
                let top = y(b.h, f)
                guard top < size.height else { continue }
                let rect = CGRect(x: CGFloat(b.x) * s, y: top, width: CGFloat(b.w) * s, height: y(0, f) - top + 400 * s)
                ctx.fill(Path(rect), with: .color(tone))
                guard f > 0.5 else { continue }
                var rng = SplitMix64(seed: b.seed)
                var wy = 12.0
                while wy < b.h - 8 {
                    var wx = 6.0
                    while wx < b.w - 8 {
                        if rng.double(in: 0...1) < 0.28 {
                            let r = CGRect(x: CGFloat(b.x + wx) * s, y: y(b.h - wy, f), width: 4 * s, height: 5 * s)
                            ctx.fill(Path(r), with: .color(NL.gold.opacity(rng.double(in: 0.25...0.7))))
                        }
                        wx += 9
                    }
                    wy += 13
                }
            }
        }
    }

    private static func stars(_ ctx: inout GraphicsContext, size: CGSize, s: CGFloat, cam: Double, viewH: Double, y: (Double, Double) -> CGFloat) {
        let f = 0.25
        let tile = 600.0
        let start = 90 * BlockHop.unitsPerMetre
        let first = Int((cam / tile).rounded(.down))
        let last = Int(((cam + viewH / f) / tile).rounded(.up))
        guard last >= 0 else { return }
        for k in max(0, first)...last {
            let base = Double(k) * tile
            guard base + tile > start else { continue }
            var rng = SplitMix64(seed: UInt64(k) &* 0x9E37_79B9 &+ 7)
            let count = min(26, 3 + Int(max(0, base - start) / 260))
            for _ in 0..<count {
                let a = base + rng.double(in: 0...tile)
                let x = CGFloat(rng.double(in: 0...BlockHop.width)) * s
                let r = CGFloat(rng.double(in: 0.6...1.8)) * s
                let alpha = rng.double(in: 0.25...0.9)
                guard a > start else { continue }
                let p = CGPoint(x: x, y: y(a, f))
                guard p.y > -4, p.y < size.height + 4 else { continue }
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(alpha)))
            }
        }
    }

    private static func clouds(_ ctx: inout GraphicsContext, size: CGSize, s: CGFloat, cam: Double, viewH: Double, y: (Double, Double) -> CGFloat) {
        let f = 0.6
        let tile = 420.0
        let low = 25 * BlockHop.unitsPerMetre
        let high = 170 * BlockHop.unitsPerMetre
        let first = Int((cam / tile).rounded(.down))
        let last = Int(((cam + viewH / f) / tile).rounded(.up))
        guard last >= 0 else { return }
        for k in max(0, first)...last {
            let base = Double(k) * tile
            guard base + tile > low, base < high else { continue }
            var rng = SplitMix64(seed: UInt64(k) &* 0x51_7CC1 &+ 3)
            for _ in 0..<2 {
                let a = base + rng.double(in: 0...tile)
                let cx = rng.double(in: -30...(BlockHop.width + 30))
                let w = rng.double(in: 90...170)
                let alpha = rng.double(in: 0.05...0.12)
                guard a > low, a < high else { continue }
                let cy = y(a, f)
                guard cy > -60 * s, cy < size.height + 60 * s else { continue }
                for i in 0..<4 {
                    let pw = w * rng.double(in: 0.45...0.7)
                    let ph = pw * rng.double(in: 0.45...0.6)
                    let px = cx - w / 2 + Double(i) * w / 4 + rng.double(in: -6...6)
                    let r = CGRect(x: CGFloat(px) * s, y: cy - CGFloat(ph) * s * 0.6, width: CGFloat(pw) * s, height: CGFloat(ph) * s)
                    ctx.fill(Path(ellipseIn: r), with: .color(.white.opacity(alpha)))
                }
            }
        }
    }
}

/// Block Hop's top lists: the best run of each player today and of all time.
struct HopTopSheet: View {
    let address: String
    let fetch: () async throws -> NodeLink.HopTop
    @State private var top: NodeLink.HopTop?
    @State private var problem: String?
    @State private var ever = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Top players", systemImage: "trophy.fill")
                    .font(.system(.title3, design: .rounded, weight: .heavy))
                    .foregroundStyle(NL.gold)
                Spacer()
            }
            Picker("", selection: $ever) {
                Text("Today").tag(false)
                Text("All time").tag(true)
            }
            .pickerStyle(.segmented)
            if let top {
                let list = ever ? top.ever : top.today
                let mine = ever ? top.me?.ever : top.me?.today
                if let mine {
                    HStack {
                        Text("You").font(.subheadline.weight(.heavy)).foregroundStyle(NL.ink)
                        Spacer()
                        Text("#\(mine.rank) · \(mine.metres) m").font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(NL.ink)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(NL.button, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if list.isEmpty {
                    Text(ever ? "No runs yet. Be the first." : "Nobody has climbed today yet. Be the first.")
                        .font(.footnote)
                        .foregroundStyle(NL.dim)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 20)
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                            row(i + 1, r)
                        }
                    }
                }
                let players = ever ? top.playersEver : top.playersToday
                if let players, players > list.count {
                    Text("\(players) players").font(.caption).foregroundStyle(NL.dim)
                }
            } else if let problem {
                Text(problem).font(.footnote).foregroundStyle(Brand.warning)
                Button("Try again") { Task { await load() } }.buttonStyle(PrimaryButtonStyle())
            } else {
                HStack { Spacer(); ProgressView().tint(NL.lime); Spacer() }.padding(.top, 30)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .task { await load() }
        .refreshable { await load() }
    }

    private func row(_ rank: Int, _ r: NodeLink.HopRanked) -> some View {
        let me = r.address == address
        return HStack(spacing: 12) {
            Text(rank <= 3 ? ["🥇", "🥈", "🥉"][rank - 1] : "\(rank)")
                .font(.system(.subheadline, design: .rounded, weight: .heavy))
                .foregroundStyle(NL.soft)
                .frame(width: 30)
            Text(me ? "You" : NodeLink.short(r.address))
                .font(.system(.subheadline, design: .monospaced, weight: me ? .bold : .regular))
                .foregroundStyle(me ? NL.lime : Brand.text)
            Spacer()
            if let runs = r.runs, !ever {
                Text(runs == 1 ? "1 run" : "\(runs) runs").font(.caption).foregroundStyle(NL.dim)
            }
            Text("\(r.metres) m")
                .font(.system(.subheadline, design: .rounded, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(me ? NL.lime : NL.gold)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(NL.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(me ? NL.lime.opacity(0.5) : NL.line))
    }

    private func load() async {
        do {
            top = try await fetch()
            problem = nil
        } catch {
            let why = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            problem = why == "Not found" ? "The game server doesn't run Block Hop yet." : why
        }
    }
}
