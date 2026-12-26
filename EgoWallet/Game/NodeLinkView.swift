import EgoKit
import SwiftUI
import UIKit

enum NL {
    static let ink = Color(red: 0.020, green: 0.031, blue: 0.024)
    static let tile = Color(red: 0.055, green: 0.082, blue: 0.071)
    static let tileOn = Color(red: 0.067, green: 0.114, blue: 0.086)
    static let edge = Color(red: 0.102, green: 0.149, blue: 0.129)
    static let bed = Color(red: 0.094, green: 0.129, blue: 0.114)
    static let bedOn = Color(red: 0.122, green: 0.227, blue: 0.094)
    static let off = Color(red: 0.204, green: 0.267, blue: 0.235)
    static let lime = Color(red: 0.714, green: 0.953, blue: 0.416)
    static let mint = Color(red: 0.369, green: 0.918, blue: 0.831)
    static let teal = Color(red: 0.176, green: 0.831, blue: 0.749)
    static let gold = Color(red: 0.961, green: 0.843, blue: 0.431)
    static let soft = Color(red: 0.62, green: 0.72, blue: 0.67)
    static let dim = Color(red: 0.37, green: 0.47, blue: 0.42)
    static let panel = Color(red: 0.047, green: 0.071, blue: 0.059)
    static let line = Color(red: 0.11, green: 0.165, blue: 0.137)
    static let button = LinearGradient(colors: [Color(red: 0.78, green: 0.97, blue: 0.52), Color(red: 0.6, green: 0.85, blue: 0.31)], startPoint: .top, endPoint: .bottom)
}

struct CableArms: Shape {
    let mask: Int

    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        let ends: [(Int, CGPoint)] = [(1, CGPoint(x: r.midX, y: r.minY)), (2, CGPoint(x: r.maxX, y: r.midY)), (4, CGPoint(x: r.midX, y: r.maxY)), (8, CGPoint(x: r.minX, y: r.midY))]
        for (bit, e) in ends where mask & bit != 0 {
            p.move(to: c)
            p.addLine(to: e)
        }
        return p
    }
}

struct FlowDashes: Shape {
    let mask: Int
    var phase: CGFloat

    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let half = r.width / 2
        let dash = r.width * 0.05
        let period = r.width * 0.18
        let dirs: [(Int, CGFloat, CGFloat)] = [(1, 0, -1), (2, 1, 0), (4, 0, 1), (8, -1, 0)]
        for (bit, dx, dy) in dirs where mask & bit != 0 {
            var s = phase.truncatingRemainder(dividingBy: 1) * period - period
            while s < half {
                let a = max(0, s)
                let b = min(half, s + dash)
                if b > a {
                    p.move(to: CGPoint(x: r.midX + dx * a, y: r.midY + dy * a))
                    p.addLine(to: CGPoint(x: r.midX + dx * b, y: r.midY + dy * b))
                }
                s += period
            }
        }
        return p
    }
}

struct Hexagon: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let pts = [
            CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + r.height * 0.25),
            CGPoint(x: r.maxX, y: r.minY + r.height * 0.75), CGPoint(x: r.midX, y: r.maxY),
            CGPoint(x: r.minX, y: r.minY + r.height * 0.75), CGPoint(x: r.minX, y: r.minY + r.height * 0.25),
        ]
        p.addLines(pts)
        p.closeSubpath()
        return p
    }
}

struct FlowLayer: View {
    let mask: Int
    let size: CGFloat
    @State private var phase: CGFloat = 0

    var body: some View {
        FlowDashes(mask: mask, phase: phase)
            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: size * 0.035, lineCap: .round))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

struct ComputerIcon: View {
    let size: CGFloat
    let on: Bool

    var body: some View {
        let stand = on ? NL.teal : NL.off
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.07, style: .continuous)
                    .fill(Color(red: 0.043, green: 0.071, blue: 0.059))
                RoundedRectangle(cornerRadius: size * 0.07, style: .continuous)
                    .stroke(on ? NL.mint : NL.off, lineWidth: size * 0.03)
                RoundedRectangle(cornerRadius: size * 0.03, style: .continuous)
                    .fill(on
                          ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.6, green: 0.965, blue: 0.894), Color(red: 0.078, green: 0.722, blue: 0.651)], startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color(red: 0.071, green: 0.106, blue: 0.09)))
                    .padding(size * 0.05)
            }
            .frame(width: size * 0.46, height: size * 0.33)
            Rectangle().fill(stand).frame(width: size * 0.1, height: size * 0.06)
            RoundedRectangle(cornerRadius: size * 0.025).fill(stand).frame(width: size * 0.28, height: size * 0.05)
        }
        .shadow(color: on ? NL.mint.opacity(0.55) : .clear, radius: size * 0.08)
        .offset(y: size * 0.04)
        .allowsHitTesting(false)
    }
}

struct CoreIcon: View {
    let size: CGFloat
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(NL.lime.opacity(0.55), lineWidth: size * 0.025)
                .frame(width: size * 0.72, height: size * 0.72)
                .scaleEffect(pulse ? 1.25 : 0.82)
                .opacity(pulse ? 0 : 0.8)
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.965, green: 1, blue: 0.878), NL.lime, Color(red: 0.247, green: 0.384, blue: 0.071)], center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: size * 0.32))
                .frame(width: size * 0.54, height: size * 0.54)
                .shadow(color: NL.lime.opacity(0.8), radius: size * 0.1)
            Hexagon()
                .fill(Color(red: 0.039, green: 0.071, blue: 0.031).opacity(0.85))
                .frame(width: size * 0.27, height: size * 0.31)
            Text("E")
                .font(.system(size: size * 0.18, weight: .black, design: .rounded))
                .foregroundStyle(NL.lime)
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

struct NodeLinkTile: View {
    let mask: Int
    let turns: Int
    let on: Bool
    let leaf: Bool
    let hub: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                .fill(on ? NL.tileOn : NL.tile)
                .overlay(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous).stroke(on ? NL.bedOn : NL.edge, lineWidth: 1))
                .padding(size * 0.04)
            ZStack {
                CableArms(mask: mask)
                    .stroke(on ? NL.bedOn : NL.bed, style: StrokeStyle(lineWidth: size * 0.26, lineCap: .round))
                CableArms(mask: mask)
                    .stroke(on ? NL.lime : NL.off, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .shadow(color: on ? NL.lime.opacity(0.75) : .clear, radius: size * 0.07)
                Circle()
                    .fill(on ? NL.lime : NL.off)
                    .frame(width: size * 0.2, height: size * 0.2)
                if on {
                    FlowLayer(mask: mask, size: size)
                }
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(Double(turns) * 90))
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: turns)
            if hub { CoreIcon(size: size) }
            if leaf { ComputerIcon(size: size, on: on) }
        }
        .frame(width: size, height: size)
    }
}

struct NodeLinkBoard: View {
    let level: NodeLink.Level
    let turns: [Int]
    let dist: [Int]
    let wave: Int
    let onTap: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let size = floor(min(geo.size.width / CGFloat(level.w), geo.size.height / CGFloat(level.h)))
            VStack(spacing: 0) {
                ForEach(0..<level.h, id: \.self) { y in
                    HStack(spacing: 0) {
                        ForEach(0..<level.w, id: \.self) { x in
                            let i = y * level.w + x
                            let mask = level.tiles[i]
                            NodeLinkTile(
                                mask: mask,
                                turns: i < turns.count ? turns[i] : 0,
                                on: i < dist.count && dist[i] >= 0,
                                leaf: NodeLink.degree(mask) == 1 && i != level.hub,
                                hub: i == level.hub,
                                size: size
                            )
                            .keyframeAnimator(initialValue: 0.0, trigger: wave) { content, glow in
                                content
                                    .brightness(glow)
                                    .saturation(1 + glow * 1.2)
                            } keyframes: { _ in
                                KeyframeTrack {
                                    LinearKeyframe(0, duration: max(0.001, Double(max(i < dist.count ? dist[i] : 0, 0)) * 0.055))
                                    CubicKeyframe(0.42, duration: 0.245)
                                    CubicKeyframe(0, duration: 0.455)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { onTap(i) }
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(CGFloat(level.w) / CGFloat(level.h), contentMode: .fit)
    }
}

struct StarRow: View {
    let stars: Int
    var size: CGFloat = 12
    var pop = false
    @State private var shown = false

    var body: some View {
        HStack(spacing: size * 0.15) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: "star.fill")
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(i < stars ? NL.gold : Color(red: 0.14, green: 0.19, blue: 0.17))
                    .shadow(color: i < stars ? NL.gold.opacity(0.6) : .clear, radius: pop ? size * 0.25 : 0)
                    .scaleEffect(pop && i < stars ? (shown ? 1 : 0.2) : 1)
                    .rotationEffect(.degrees(pop && i < stars && !shown ? -25 : 0))
                    .opacity(pop && i < stars ? (shown ? 1 : 0) : 1)
                    .animation(.spring(response: 0.35, dampingFraction: 0.5).delay(0.25 + Double(i) * 0.22), value: shown)
            }
        }
        .onAppear {
            guard pop else { return }
            shown = true
            for i in 0..<min(stars, 3) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 + Double(i) * 0.22) {
                    UIImpactFeedbackGenerator(style: i == 2 ? .medium : .light).impactOccurred()
                }
            }
        }
    }
}

struct ConfettiBurst: View {
    private struct Bit {
        let x: CGFloat
        let dx: CGFloat
        let dy: CGFloat
        let spin: Double
        let color: Color
        let delay: Double
    }

    @State private var bits: [Bit] = (0..<36).map { i in
        Bit(
            x: 0.5 + CGFloat.random(in: -0.1...0.1),
            dx: CGFloat.random(in: -260...260),
            dy: -120 - CGFloat.random(in: 0...260),
            spin: Double.random(in: -450...450),
            color: [NL.lime, NL.mint, NL.gold, Color(red: 0.9, green: 1, blue: 0.984)][i % 4],
            delay: Double.random(in: 0...0.12)
        )
    }
    @State private var start = Date()
    @State private var done = false

    var body: some View {
        TimelineView(.animation(paused: done)) { timeline in
            let t = timeline.date.timeIntervalSince(start)
            Canvas { ctx, size in
                for b in bits {
                    let k = min(1, max(0, (t - b.delay) / 1.6))
                    guard k < 1 else { continue }
                    let e = 1 - pow(1 - k, 2.2)
                    let m = CGFloat(e)
                    var c = ctx
                    c.translateBy(x: size.width * b.x + b.dx * m, y: size.height * 0.55 + b.dy * m)
                    c.rotate(by: .degrees(b.spin * e))
                    c.opacity = 1 - e
                    c.fill(Path(roundedRect: CGRect(x: -4, y: -6, width: 8, height: 12), cornerRadius: 2), with: .color(b.color))
                }
            }
        }
        .allowsHitTesting(false)
        .task {
            try? await Task.sleep(for: .seconds(1.9))
            done = true
        }
    }
}

private struct CountUpValue: View, Animatable {
    var value: Double

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text("+\(Int(value.rounded()).formatted())")
    }
}

struct CountUpPoints: View {
    let target: Int
    @State private var shown: Double = 0

    var body: some View {
        CountUpValue(value: shown)
            .onAppear { run() }
            .onChange(of: target) { run() }
    }

    private func run() {
        withAnimation(.timingCurve(0.33, 1, 0.68, 1, duration: 0.9)) { shown = Double(target) }
    }
}

struct PopIn: ViewModifier {
    var delay: Double = 0
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.2)
            .rotationEffect(.degrees(shown ? 0 : -25))
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.55).delay(delay)) { shown = true }
            }
    }
}

private struct GameResult: Equatable {
    let level: Int
    let stars: Int
    var points: Int
    var improved: Bool
    let practice: Bool
    var me: NodeLink.Me?
    var error: String?
    var coins: UInt64?
    var coinNote: String?
    var saved = false
}

private struct Progress: Codable {
    var turns: [Int]
    var moves: [Int]
}

struct NodeLinkView: View {
    @Environment(\.scenePhase) private var scenePhase
    /// Shown as a main tab: draws its own title, with the trophy button beside it.
    var inTab = false
    /// Whether the tab bar is showing over the game, when it's a tab.
    var tabsShown: Binding<Bool>? = nil
    /// The switch between the games, in the Game tab.
    var games: Binding<GameKind>? = nil
    @EnvironmentObject private var model: AppModel
    @State private var day: NodeLink.Day?
    @State private var top: [NodeLink.Ranked] = []
    @State private var problem: String?
    @State private var idx = 0
    @State private var progress = Progress(turns: [], moves: [])
    @State private var result: GameResult?
    @State private var sending = false
    @State private var attempt = 0
    @State private var reached = 0
    @State private var wave = 0
    @State private var local: [Int: Int] = [:]
    @State private var intro = !UserDefaults.standard.bool(forKey: "nodelink.intro.v2")
    private let introKey = "nodelink.intro.v2"
    @State private var now = Date()
    @State private var online = 0
    @State private var reloadingDay = false
    @State private var fresh = false
    @State private var touched = false
    @State private var inFlight: NodeLinkPending.Item?
    @State private var showPot = false

    #if APP_STORE
    private let earning = false
    #else
    private let earning = true
    #endif

    private var net: EgoChain { EgoNetwork.current }

    private var level: NodeLink.Level? {
        guard let day, day.levels.indices.contains(idx) else { return nil }
        return day.levels[idx]
    }

    private var masks: [Int] {
        guard let level, progress.turns.count == level.tiles.count else { return level?.tiles ?? [] }
        return level.tiles.enumerated().map { NodeLink.turned($0.element, progress.turns[$0.offset]) }
    }

    private var dist: [Int] {
        guard let level else { return [] }
        return NodeLink.distances(masks, w: level.w, h: level.h, hub: level.hub)
    }

    private var solved: Bool {
        guard let level else { return false }
        return NodeLink.solved(masks, w: level.w, h: level.h, hub: level.hub)
    }

    private var leaves: [Int] {
        guard let level else { return [] }
        return level.tiles.indices.filter { NodeLink.degree(level.tiles[$0]) == 1 && $0 != level.hub }
    }

    private var onlineNow: Int {
        let dist = self.dist
        return leaves.filter { dist.indices.contains($0) && dist[$0] >= 0 }.count
    }

    private var paying: Bool { earning && (day?.open ?? false) }

    private func stars(of i: Int) -> Int {
        max(day?.me?.levels[String(i)]?.stars ?? 0, local[i] ?? 0)
    }

    private func unlocked(_ i: Int) -> Bool {
        i <= reached || stars(of: i - 1) > 0
    }

    private var trophyButton: some View {
        Button {
            Haptics.tap()
            showPot = true
        } label: {
            Image(systemName: "trophy.fill").foregroundStyle(NL.lime)
        }
        .accessibilityLabel("Pot, top players and history")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if inTab, let games {
                HStack(spacing: 14) {
                    GamePicker(selection: games)
                    Spacer(minLength: 0)
                    if paying { trophyButton }
                    if let tabsShown { GameTabsButton(shown: tabsShown) }
                }
                .font(.system(size: 19, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.top, 4)
            } else if inTab {
                PageTitle(title: "Node Link") {
                    HStack(spacing: 18) {
                        if paying { trophyButton }
                        if let tabsShown { GameTabsButton(shown: tabsShown) }
                    }
                }
                .padding(.horizontal, 8)
            }
            if let day {
                header(day)
                levelStrip(day)
                if let level {
                    boardSection(day, level)
                } else {
                    Spacer()
                }
            } else if let problem {
                Spacer()
                VStack(spacing: 12) {
                    Text("The game can't be reached right now.")
                        .foregroundStyle(NL.soft)
                    Text(problem).font(.caption).foregroundStyle(NL.dim)
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(PrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(NL.panel)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                Spacer()
            } else {
                Spacer()
                HStack { Spacer(); ProgressView().tint(NL.lime); Spacer() }
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomForBar(!inTab)
        .toolbar {
            if paying && !inTab {
                ToolbarItem(placement: .topBarTrailing) { trophyButton }
            }
        }
        .sheet(isPresented: $showPot) { potSheet }
        .background(
            ZStack {
                NL.ink
                RadialGradient(colors: [NL.lime.opacity(0.08), .clear], center: .topTrailing, startRadius: 0, endRadius: 420)
                RadialGradient(colors: [NL.mint.opacity(0.06), .clear], center: .topLeading, startRadius: 0, endRadius: 380)
            }
            .ignoresSafeArea()
        )
        .navigationTitle("Node Link")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if intro { introOverlay }
        }
        .task { await load() }
        .onDisappear { model.sendGameWinsBeforeLeaving() }
        .onChange(of: scenePhase) { _, now in if now != .active { model.sendGameWinsBeforeLeaving() } }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { t in
            now = t
            if let day, Int64(t.timeIntervalSince1970) >= day.endsAt + 2, !reloadingDay {
                reloadingDay = true
                Task {
                    await load()
                    try? await Task.sleep(for: .seconds(30))
                    reloadingDay = false
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if fresh {
                    await loadTop()
                    await flushPending()
                } else {
                    await load()
                }
            }
        }
    }

    private func header(_ day: NodeLink.Day) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("DAILY PUZZLE · \(net.name.uppercased())")
                    .font(.caption2.weight(.bold))
                    .tracking(2)
                    .foregroundStyle(NL.lime.opacity(0.8))
                Spacer()
                Text("New in ").font(.caption2).foregroundStyle(NL.dim)
                    + Text(countdown(day.endsAt)).font(.system(.caption, design: .rounded).weight(.bold).monospacedDigit()).foregroundStyle(.white)
                Button { withAnimation { intro = true } } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(NL.soft)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("How to play")
            }
            if paying, let me = day.me {
                Button { showPot = true } label: {
                    HStack(spacing: 6) {
                        tile("WON TODAY", "\(Egoc.format(Double(me.earned), digits: 2)) EGOC", NL.lime, wide: true)
                        tile("RANK", me.rank.map { "#\($0) of \(day.players)" } ?? "–", .white)
                        tile("POINTS", me.points.formatted(), .white)
                        tile("STREAK", "🔥\(me.streak)d", .white)
                    }
                }
                .buttonStyle(.plain)
                if !top.isEmpty {
                    rankRow
                }
            }
        }
    }

    private func tile(_ label: String, _ value: String, _ color: Color, wide: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .tracking(1)
                .foregroundStyle(NL.dim)
            Text(value)
                .font(.system(.footnote, design: .rounded).weight(.heavy).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(wide ? 1 : 0)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(wide ? AnyShapeStyle(NL.lime.opacity(0.1)) : AnyShapeStyle(NL.panel))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(wide ? NL.lime.opacity(0.35) : NL.line))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func medal(_ i: Int) -> String {
        i < 3 ? ["🥇", "🥈", "🥉"][i] : "#\(i + 1)"
    }

    private var rankRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(top.prefix(10).enumerated()), id: \.element.id) { i, p in
                    let mine = p.address == model.address
                    Button { showPot = true } label: {
                        HStack(spacing: 4) {
                            Text(medal(i)).font(.system(size: 11, weight: .bold))
                            Text(NodeLink.short(p.address)).font(.system(size: 11, design: .monospaced))
                            Text(p.points.formatted()).font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                        }
                        .foregroundStyle(mine ? Color(red: 0.04, green: 0.07, blue: 0.02) : NL.soft)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(mine ? AnyShapeStyle(NL.button) : AnyShapeStyle(NL.panel))
                        .overlay(Capsule().stroke(mine ? Color.clear : NL.line))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var potSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let day {
                        potCard(day)
                        topCard(day)
                        historyCard(day)
                    }
                }
                .padding(16)
            }
            .background(NL.ink.ignoresSafeArea())
            .navigationTitle("Today's pot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showPot = false }.foregroundStyle(NL.lime)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(NL.ink)
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(NL.dim)
            Text(value)
                .font(.system(.footnote, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(NL.panel)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(NL.line))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func levelStrip(_ day: NodeLink.Day) -> some View {
        let first = max(0, min(idx, reached - 20))
        return ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(day.levels.indices.dropFirst(first)), id: \.self) { i in
                        if i > first {
                            Capsule()
                                .fill(i <= reached || stars(of: i - 1) > 0 ? AnyShapeStyle(LinearGradient(colors: [NL.mint, NL.lime], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(NL.line))
                                .frame(width: 8, height: 2)
                        }
                        let s = stars(of: i)
                        let open = unlocked(i)
                        let done = s > 0 || i < reached
                        Button {
                            guard open else { return }
                            Haptics.tap()
                            select(i)
                        } label: {
                            VStack(spacing: 3) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(done ? AnyShapeStyle(NL.button) : AnyShapeStyle(i == idx ? NL.tileOn : NL.panel))
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(i == idx ? NL.lime : NL.line, lineWidth: i == idx ? 2 : 1)
                                    if open {
                                        Text("\(i + 1)")
                                            .font(.system(.footnote, design: .rounded).weight(.black))
                                            .foregroundStyle(done ? Color(red: 0.04, green: 0.07, blue: 0.02) : .white)
                                    } else {
                                        Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(NL.dim)
                                    }
                                }
                                .frame(width: 29, height: 29)
                                .shadow(color: i == idx ? NL.lime.opacity(0.5) : .clear, radius: 6)
                                StarRow(stars: s, size: 6)
                            }
                            .opacity(open ? 1 : 0.45)
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
            }
            .onAppear { reader.scrollTo(idx, anchor: .center) }
            .onChange(of: idx) { _, i in withAnimation { reader.scrollTo(i, anchor: .center) } }
        }
    }

    private func boardSection(_ day: NodeLink.Day, _ level: NodeLink.Level) -> some View {
        let dist = self.dist
        let leaves = self.leaves
        let solved = self.solved
        let lit = leaves.filter { dist.indices.contains($0) && dist[$0] >= 0 }.count
        let taps = progress.moves.count
        let best = day.me?.levels[String(level.id)]
        let limits = NodeLink.starLimits(par: level.par)
        return VStack(spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Level \(level.id + 1) · \(level.w)×\(level.h)")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                    HStack(spacing: 6) {
                        Text("Online \(lit)/\(leaves.count)")
                        if let best {
                            Text("· best")
                            StarRow(stars: best.stars, size: 8)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(NL.dim)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(taps <= limits.three ? "3★ up to \(limits.three) taps" : taps <= limits.two ? "2★ up to \(limits.two) taps" : "Taps").font(.caption2).foregroundStyle(NL.dim)
                    HStack(spacing: 6) {
                        Text("\(taps)")
                            .font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                        StarRow(stars: taps == 0 ? 3 : NodeLink.stars(taps: taps, par: level.par), size: 9)
                    }
                }
                Button { undo() } label: {
                    Image(systemName: "arrow.uturn.backward").font(.footnote.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(NL.panel)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(NL.line))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .foregroundStyle(NL.soft)
                Button { restart() } label: {
                    Image(systemName: "arrow.counterclockwise").font(.footnote.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(NL.panel)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(NL.line))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .foregroundStyle(NL.soft)
            }
            GeometryReader { geo in
                Capsule().fill(NL.line)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(LinearGradient(colors: [NL.mint, NL.lime], startPoint: .leading, endPoint: .trailing))
                            .frame(width: leaves.isEmpty ? 0 : geo.size.width * CGFloat(lit) / CGFloat(leaves.count))
                            .animation(.easeOut(duration: 0.35), value: lit)
                    }
            }
            .frame(height: 4)
            ZStack {
                NodeLinkBoard(level: level, turns: progress.turns, dist: dist, wave: wave) { i in tap(i) }
                    .id("\(day.day)-\(level.id)")
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(RadialGradient(colors: [NL.lime.opacity(0.07), NL.ink], center: .center, startRadius: 0, endRadius: 320))
                            .shadow(color: solved ? NL.lime.opacity(0.35) : .black.opacity(0.5), radius: solved ? 24 : 18)
                            .animation(.easeOut(duration: 0.4), value: solved)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(solved ? NL.lime.opacity(0.5) : NL.line, lineWidth: solved ? 1.5 : 1)
                            .animation(.easeOut(duration: 0.4), value: solved)
                    )
                    .overlay {
                        if let result, result.level == level.id {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color.black.opacity(0.55))
                                .transition(.opacity)
                        }
                    }
                if let result, result.level == level.id {
                    ConfettiBurst()
                        .clipped()
                        .transition(.identity)
                    resultCard(result, level, last: idx == day.levels.count - 1)
                        .transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity), removal: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if solved && result == nil {
                HStack(spacing: 10) {
                    Button("Play again for more stars") { restart() }
                        .buttonStyle(SecondaryButtonStyle())
                    if idx < day.levels.count - 1 {
                        Button("Next level") { select(idx + 1) }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                }
            } else if paying, let me = day.me, me.earned > 0, me.capLeftUegoc == 0 {
                line("You won today's \(Egoc.format(Double(day.dailyCap), digits: 0)) EGOC. More coins in \(countdown(day.endsAt)).", NL.mint)
            } else if paying, let note = model.gameWalletNote(day) {
                line(note, Brand.warning)
            } else if earning && !paying {
                line("Practice: points and coins are not open on \(net.name) yet.", Brand.warning)
            } else if level.id == 0 && taps == 0 {
                line("Tap a tile to turn it. Connect every computer to the core.", NL.dim)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func line(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private func resultCard(_ r: GameResult, _ level: NodeLink.Level, last: Bool) -> some View {
        VStack(spacing: 10) {
            Text("LEVEL \(level.id + 1) CONNECTED")
                .font(.caption2.weight(.heavy))
                .tracking(2.5)
                .foregroundStyle(NL.lime.opacity(0.85))
            StarRow(stars: r.stars, size: 34, pop: true)
            if sending {
                Text("Saving your points…").font(.subheadline).foregroundStyle(NL.soft)
            } else if let error = r.error {
                Text(error).font(.footnote).foregroundStyle(Brand.warning).multilineTextAlignment(.center)
            } else {
                CountUpPoints(target: r.points)
                    .font(.system(size: 44, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text(r.practice ? "practice points" : r.improved ? "points · new best" : "points · your best here is higher")
                    .font(.caption)
                    .foregroundStyle(NL.soft)
                if let coins = r.coins, coins > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("+\(Egoc.format(Double(coins), digits: 2)) EGOC \(r.saved ? "won" : "to your wallet")")
                    }
                    .font(.system(.subheadline, design: .rounded).weight(.heavy))
                    .foregroundStyle(Color(red: 0.04, green: 0.07, blue: 0.02))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(NL.button)
                    .clipShape(Capsule())
                    .shadow(color: NL.lime.opacity(0.5), radius: 10)
                    .modifier(PopIn(delay: 0.7))
                }
                if r.saved, (r.coins ?? 0) > 0 {
                    Text("Sent together with your next wins, or a minute after your last one.")
                        .font(.caption).foregroundStyle(NL.soft).multilineTextAlignment(.center)
                }
                if let note = r.coinNote {
                    Text(note).font(.caption).foregroundStyle(Brand.warning).multilineTextAlignment(.center)
                }
                if let me = r.me {
                    HStack(spacing: 8) {
                        stat("Today", "\(me.points.formatted()) pts", .white)
                        stat("Earned today", "\(Egoc.format(Double(me.earned), digits: 2)) EGOC", NL.lime)
                    }
                }
            }
            HStack(spacing: 8) {
                if r.stars < 3 {
                    Button("Try for 3 stars") { restart() }
                    .buttonStyle(SecondaryButtonStyle())
                }
                if last {
                    Button("Done") { withAnimation { leaveResult() } }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Next level") { select(idx + 1) }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.top, 4)
        }
        .padding(20)
        .background(LinearGradient(colors: [Color(red: 0.051, green: 0.078, blue: 0.067), Color(red: 0.031, green: 0.047, blue: 0.039)], startPoint: .top, endPoint: .bottom))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(NL.lime.opacity(0.25)))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(18)
        .shadow(color: .black.opacity(0.6), radius: 30)
    }

    private func gamePool(_ day: NodeLink.Day) -> String {
        guard let c = day.ceilingUegoc else { return "the game pool" }
        return "the game pool, up to \(Egoc.format(Double(c), digits: 0)) EGOC a day for all players"
    }

    private func potCard(_ day: NodeLink.Day) -> some View {
        let earned = day.me?.earned ?? 0
        let share = day.dailyCap > 0 ? Double(earned) / Double(day.dailyCap) : 0
        return VStack(alignment: .leading, spacing: 10) {
            if day.noPot {
                Text("PAID TODAY").font(.caption2.weight(.bold)).tracking(2).foregroundStyle(NL.dim)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Egoc.format(Double(day.paidUegoc ?? 0), digits: 0))
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text(day.ceilingUegoc.map { "of \(Egoc.format(Double($0), digits: 0)) EGOC for all players" } ?? "EGOC to all players").font(.headline.weight(.heavy)).foregroundStyle(NL.lime)
                }
                Text("\(day.pointsPerEgoc ?? 100) points = 1 EGOC, \(day.mode == "chain" ? "sent a few wins at a time" : "sent after every win") · max \(Egoc.format(Double(day.dailyCap), digits: 0)) EGOC per wallet a day · paid from the game pool set aside from the Ecosystem")
                    .font(.caption)
                    .foregroundStyle(NL.dim)
            } else {
                Text("COINS LEFT TODAY").font(.caption2.weight(.bold)).tracking(2).foregroundStyle(NL.dim)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Egoc.format(Double(day.leftUegoc ?? day.potUegoc), digits: 0))
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text("of \(Egoc.format(Double(day.potUegoc), digits: 0)) EGOC").font(.headline.weight(.heavy)).foregroundStyle(NL.lime)
                }
                Text("\(day.pointsPerEgoc ?? 100) points = 1 EGOC, sent after every win · max \(Egoc.format(Double(day.dailyCap), digits: 0)) EGOC per wallet a day · new coins at 00:00 UTC")
                    .font(.caption)
                    .foregroundStyle(NL.dim)
            }
            HStack(spacing: 8) {
                stat("Players", "\(day.players)", .white)
                stat("All points", day.totalPoints.formatted(), .white)
            }
            Text("You earned \(Egoc.format(Double(earned), digits: 2)) of \(Egoc.format(Double(day.dailyCap), digits: 0)) EGOC today").font(.caption2).foregroundStyle(NL.dim)
            GeometryReader { geo in
                Capsule().fill(NL.line).overlay(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: [NL.mint, NL.lime], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * min(1, share))
                }
            }
            .frame(height: 6)
        }
        .padding(16)
        .background(NL.panel)
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(NL.line))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func topCard(_ day: NodeLink.Day) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("HIGH SCORES TODAY").font(.caption2.weight(.bold)).tracking(2).foregroundStyle(NL.dim)
            if top.isEmpty {
                Text("No one has played today yet. Be the first.").font(.footnote).foregroundStyle(NL.dim)
            }
            ForEach(Array(top.prefix(20).enumerated()), id: \.element.id) { i, p in
                let mine = p.address == model.address
                HStack(spacing: 10) {
                    Text(medal(i))
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(NL.dim)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(NodeLink.short(p.address))
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(mine ? NL.lime : NL.soft)
                            .lineLimit(1)
                        if mine {
                            Text("You").font(.caption2.weight(.bold)).foregroundStyle(NL.lime)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(p.points.formatted()) pts")
                            .font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                        if let u = p.uegoc, u > 0 {
                            Text("+\(Egoc.format(Double(u), digits: 2)) EGOC")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(NL.lime)
                        }
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .background(mine ? NL.lime.opacity(0.1) : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if let me = day.me, let rank = me.rank, rank > min(20, top.count) {
                HStack(spacing: 10) {
                    Text("#\(rank)").font(.footnote.weight(.bold)).foregroundStyle(NL.dim).frame(width: 28)
                    Text("You · \(NodeLink.short(me.address))").font(.system(.footnote, design: .monospaced)).foregroundStyle(NL.lime)
                    Spacer()
                    Text("\(me.points.formatted()) pts").font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit()).foregroundStyle(.white)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .background(NL.lime.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NL.panel)
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(NL.line))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func historyCard(_ day: NodeLink.Day) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("YOUR COINS").font(.caption2.weight(.bold)).tracking(2).foregroundStyle(NL.dim)
            let history = day.me?.history ?? []
            if history.isEmpty {
                Text("Win a level and its coins reach your wallet in seconds.").font(.footnote).foregroundStyle(NL.dim)
            }
            ForEach(history) { h in
                HStack {
                    Text(h.isHop ? "Block Hop · \(dayLabel(h.day))" : h.level.map { "Level \($0 + 1) · \(dayLabel(h.day))" } ?? dayLabel(h.day)).font(.footnote).foregroundStyle(NL.soft)
                    Spacer()
                    Text(h.isHop ? "\(h.points.formatted()) m" : "\(h.points.formatted()) pts").font(.footnote.monospacedDigit()).foregroundStyle(NL.dim)
                    Spacer()
                    payoutLabel(h, day)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NL.panel)
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(NL.line))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder private func payoutLabel(_ h: NodeLink.Payout, _ day: NodeLink.Day) -> some View {
        switch h.status {
        case "paid":
            Text("+\(Egoc.format(Double(h.uegoc), digits: 2)) EGOC").font(.footnote.weight(.bold)).foregroundStyle(NL.lime)
        case "sent", "todo", "queued":
            Text("Sending \(Egoc.format(Double(h.uegoc), digits: 2))…").font(.footnote).foregroundStyle(NL.mint)
        case "low_balance":
            Text("Under \(Egoc.format(Double(day.minBalanceUegoc), digits: 0)) EGOC").font(.caption).foregroundStyle(Brand.warning)
        case "holding":
            Text("Waits for the 24 hours").font(.caption).foregroundStyle(Brand.warning)
        case "unfunded":
            Text("Game wallet empty").font(.caption).foregroundStyle(Brand.warning)
        default:
            Text("Share too small").font(.caption).foregroundStyle(NL.dim)
        }
    }

    private var introOverlay: some View {
        let steps: [(String, String)] = [
            ("Tap a tile to turn it", "Every tap turns a tile a quarter to the right."),
            ("Light up every computer", "Connect all computers to the glowing core. No loose cables."),
            ("Fewer taps, more stars", "Stars and bigger boards give more points."),
            earning
                ? ("Every win pays EGOC", "100 points = 1 EGOC. The coins reach your wallet seconds after you finish a level.")
                : ("New levels every day", "Fresh levels every day. Come back for a streak."),
        ]
        let card = VStack(alignment: .leading, spacing: 14) {
            Text("HOW TO PLAY").font(.caption2.weight(.heavy)).tracking(2.5).foregroundStyle(NL.lime.opacity(0.85))
            Text("Node Link").font(.system(size: 26, weight: .black, design: .rounded)).foregroundStyle(.white)
            ForEach(steps.indices, id: \.self) { i in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(i + 1)")
                        .font(.system(.subheadline, design: .rounded).weight(.black))
                        .foregroundStyle(Color(red: 0.04, green: 0.07, blue: 0.02))
                        .frame(width: 30, height: 30)
                        .background(NL.button)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(steps[i].0).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(steps[i].1).font(.footnote).foregroundStyle(NL.soft)
                    }
                }
            }
            if earning, let day {
                introEarnings(day)
            }
            Button("Let's play") {
                UserDefaults.standard.set(true, forKey: introKey)
                withAnimation { intro = false }
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.top, 6)
        }
        .padding(24)
        .background(NL.panel)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(NL.line))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(24)
        return ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                card
                ScrollView(showsIndicators: false) { card }
            }
        }
        .transition(.opacity)
    }

    private func introCap(_ day: NodeLink.Day) -> UInt64 {
        day.canStart(balance: model.balance) ? day.start?.capUegoc ?? day.dailyCap : day.dailyCap
    }

    private func introNeed(_ day: NodeLink.Day) -> String {
        let need = "\(Egoc.format(Double(day.minBalanceUegoc), digits: 0)) EGOC"
        guard day.start?.on == true else { return "needs \(need) in the wallet" }
        return "new wallets need no coins and win up to \(need) in total this way, then \(Egoc.format(Double(day.capUegoc), digits: 0)) EGOC a day"
    }

    private func introEarnings(_ day: NodeLink.Day) -> some View {
        let perEgoc = Double(day.pointsPerEgoc ?? 100)
        let pts = day.levels.map { NodeLink.points($0, stars: 3, bonusPct: 0) }
        let low = Double(pts.min() ?? 0) / perEgoc * 1_000_000
        let high = Double(pts.max() ?? 0) / perEgoc * 1_000_000
        return VStack(alignment: .leading, spacing: 6) {
            Text("WHAT YOU CAN EARN")
                .font(.caption2.weight(.heavy))
                .tracking(2)
                .foregroundStyle(NL.dim)
            if day.open {
                HStack(alignment: .top, spacing: 8) {
                    introFigure("\(Egoc.format(low, digits: 1))–\(Egoc.format(high, digits: 1))", "EGOC a level with 3 stars")
                    introFigure(Egoc.format(Double(introCap(day)), digits: 0), "EGOC most a day, both games")
                    introFigure("+50%", "after 5 days in a row")
                }
                Text("\(Int(perEgoc)) points = 1 EGOC · levels never run out · \(introNeed(day)) · \(day.noPot ? "paid from \(gamePool(day))" : "\(Egoc.format(Double(day.potUegoc), digits: 0)) EGOC pot a day, shared with Block Hop")")
                    .font(.caption)
                    .foregroundStyle(NL.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Coins aren't open on this network yet. Wins still count for the top list.")
                    .font(.footnote)
                    .foregroundStyle(Brand.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NL.ink.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(NL.line))
    }

    private func introFigure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(.headline, design: .rounded, weight: .heavy))
                .foregroundStyle(NL.lime)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption2)
                .foregroundStyle(NL.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func countdown(_ endsAt: Int64) -> String {
        let s = max(0, Int(endsAt) - Int(now.timeIntervalSince1970))
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    private func dayLabel(_ d: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(d) * 86_400))
    }

    private func key(_ level: Int) -> String {
        "nodelink2.\(net.rawValue).\(day?.day ?? 0).\(level)"
    }

    private func localKey() -> String {
        "nodelink2.local.\(net.rawValue).\(day?.day ?? 0)"
    }

    private func reachedKey() -> String {
        "nodelink2.reached.\(net.rawValue).\(model.address)"
    }

    private func noteReached(_ me: NodeLink.Me?, today: Int, won: Int = -1) {
        let defaults = UserDefaults.standard
        let key = reachedKey()
        var stored = defaults.integer(forKey: key)
        if defaults.object(forKey: key) == nil {
            for d in max(0, today - 30)...max(0, today) {
                guard let data = defaults.data(forKey: "nodelink2.local.\(net.rawValue).\(d)"),
                      let old = try? JSONDecoder().decode([Int: Int].self, from: data) else { continue }
                stored = max(stored, (old.keys.max() ?? -1) + 1)
            }
        }
        reached = NodeLink.reached(me, stored: max(stored, won + 1))
        defaults.set(reached, forKey: key)
    }

    private func withLevels(_ d: NodeLink.Day) async -> NodeLink.Day {
        noteReached(d.me, today: d.day)
        let (level, last) = (reached, day)
        return await Task.detached { d.reaching(level, from: last) }.value
    }

    private func loadProgress() {
        guard let level else { return }
        if let data = UserDefaults.standard.data(forKey: key(level.id)),
           let p = try? JSONDecoder().decode(Progress.self, from: data),
           p.turns.count == level.tiles.count {
            progress = p
        } else {
            progress = Progress(turns: Array(repeating: 0, count: level.tiles.count), moves: [])
        }
        online = onlineNow
    }

    private func leaveResult() {
        attempt += 1
        sending = false
        result = nil
    }

    private func saveProgress() {
        guard let level, let data = try? JSONEncoder().encode(progress) else { return }
        UserDefaults.standard.set(data, forKey: key(level.id))
    }

    private func select(_ i: Int) {
        guard let day, day.levels.indices.contains(i), unlocked(i) else { return }
        withAnimation { leaveResult() }
        touched = true
        idx = i
        loadProgress()
    }

    private func tap(_ i: Int) {
        guard let level, result == nil, !solved, progress.turns.indices.contains(i) else { return }
        touched = true
        progress.turns[i] += 1
        progress.moves.append(i)
        saveProgress()
        Haptics.tap()
        let nowOnline = onlineNow
        if nowOnline > online {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.8)
        }
        online = nowOnline
        if solved {
            Haptics.success()
            wave += 1
            let moves = progress.moves
            let mine = attempt
            if paying, let day {
                let win = pendingWin(day, level, moves)
                inFlight = win
                model.nodeLinkPending.add(win)
            }
            Task {
                try? await Task.sleep(for: .milliseconds(750))
                await finish(level, moves, mine)
            }
        }
    }

    private func undo() {
        guard result == nil, !solved, let last = progress.moves.last else { return }
        progress.moves.removeLast()
        progress.turns[last] -= 1
        saveProgress()
        Haptics.tap()
    }

    private func restart() {
        guard let level else { return }
        withAnimation { leaveResult() }
        progress = Progress(turns: Array(repeating: 0, count: level.tiles.count), moves: [])
        saveProgress()
        online = onlineNow
    }

    private func pendingWin(_ day: NodeLink.Day, _ level: NodeLink.Level, _ moves: [Int]) -> NodeLinkPending.Item {
        .init(net: net.rawValue, day: day.day, level: level.id, moves: moves, address: model.address)
    }

    private func finish(_ level: NodeLink.Level, _ moves: [Int], _ mine: Int) async {
        guard let day else { return }
        let win = pendingWin(day, level, moves)
        defer { if inFlight == win { inFlight = nil } }
        let stars = NodeLink.stars(taps: moves.count, par: level.par)
        local[level.id] = max(local[level.id] ?? 0, stars)
        if let data = try? JSONEncoder().encode(local) {
            UserDefaults.standard.set(data, forKey: localKey())
        }
        noteReached(nil, today: day.day, won: level.id)
        self.day = self.day?.reaching(reached)
        if !paying {
            guard attempt == mine else { return }
            withAnimation(.easeOut(duration: 0.5)) {
                result = GameResult(level: level.id, stars: stars, points: NodeLink.points(level, stars: stars, bonusPct: 0), improved: true, practice: true)
            }
            return
        }
        if attempt == mine {
            sending = true
            withAnimation(.easeOut(duration: 0.5)) {
                result = GameResult(level: level.id, stars: stars, points: 0, improved: false, practice: false)
            }
        }
        model.nodeLinkPending.add(win)
        do {
            let r = try await model.gameSolve(net: net, day: day.day, level: level.id, moves: moves)
            model.nodeLinkPending.remove(win)
            self.day?.me = r.me
            let coins = r.payout?.uegoc
            var note: String?
            switch r.coins {
            case "cap_reached": note = "You reached today's coin limit. New coins after 00:00 UTC. Points still count for the top list."
            case "pot_empty": note = "Today's coins are all given out. New coins at 00:00 UTC."
            case "pool_empty": note = "The game pool has no coins left."
            case "day_limit": note = "Today's limit for all players is reached. New coins at 00:00 UTC."
            case "holding": note = "Your coins are sent once this wallet has held 100 EGOC for 24 hours."
            case "low_balance": note = model.gameWalletNote(day) ?? "Hold 100 EGOC in this wallet to get coins. Points still count."
            default:
                note = nil
            }
            if attempt == mine {
                withAnimation(.easeOut(duration: 0.3)) {
                    sending = false
                    result = GameResult(level: level.id, stars: r.stars, points: r.points, improved: r.improved, practice: false, me: r.me, coins: coins, coinNote: note, saved: r.payout?.status == "saved")
                }
                if coins != nil { Haptics.success() }
            }
            await refreshDay()
            await loadTop()
            if coins != nil || r.coins == "low_balance" {
                Task {
                    for wait in [6, 15, 30] {
                        try? await Task.sleep(for: .seconds(wait))
                        await refreshDay()
                        await loadTop()
                        await model.refresh()
                    }
                }
            }
        } catch NodeLink.Failure.offline {
            guard attempt == mine else { return }
            sending = false
            result?.error = "No connection. Your solve is saved and is sent when the connection is back."
        } catch {
            let kept = NodeLinkPending.keeps(after: error)
            if !kept { model.nodeLinkPending.remove(win) }
            guard attempt == mine else { return }
            sending = false
            result?.error = kept ? "The game server is busy. Your solve is saved and is sent again soon." : error.localizedDescription
        }
    }

    private func show(_ d: NodeLink.Day) {
        let newDay = d.day != day?.day
        day = d
        problem = nil
        if let data = UserDefaults.standard.data(forKey: localKey()),
           let saved = try? JSONDecoder().decode([Int: Int].self, from: data) {
            local = saved
        } else {
            local = [:]
        }
        if newDay || (!fresh && !touched) {
            idx = max(0, min(reached, d.levels.count - 1))
            leaveResult()
            loadProgress()
        }
    }

    private func load() async {
        if day == nil, let start = NodeLink.Day.starting(net: net, now: Int64(Date().timeIntervalSince1970)) {
            let d = await withLevels(start)
            if day == nil { show(d) }
        }
        await flushPending()
        await model.sendGameWins()
        do {
            show(await withLevels(try await model.gameDay(net: net)))
            fresh = true
        } catch {
            problem = error.localizedDescription
        }
        await loadTop()
    }

    private func loadTop() async {
        guard paying else { return }
        if let t = try? await model.gameTop(net: net) { top = t.top }
    }

    private func refreshDay() async {
        guard let got = try? await model.gameDay(net: net), got.day == day?.day else { return }
        let d = await withLevels(got)
        guard d.day == day?.day else { return }
        day = d
    }

    private func flushPending() async {
        guard earning else { return }
        let list = model.nodeLinkPending.all()
        for p in list where p != inFlight && p.net == net.rawValue && (p.address ?? model.address) == model.address {
            do {
                _ = try await model.gameSolve(net: net, day: p.day, level: p.level, moves: p.moves)
            } catch {
                if NodeLinkPending.keeps(after: error) { return }
            }
            model.nodeLinkPending.remove(p)
        }
    }
}
