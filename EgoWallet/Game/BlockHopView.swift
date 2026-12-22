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
                    Text(kind.title)
                        .font(.system(.subheadline, design: .rounded, weight: .heavy))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(on ? AnyShapeStyle(NL.button) : AnyShapeStyle(NL.panel), in: Capsule())
                        .overlay(Capsule().stroke(on ? Color.clear : NL.line))
                        .foregroundStyle(on ? NL.ink : NL.soft)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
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
        case playing
        case paused
        case over
    }

    @Published private(set) var game = BlockHop(seed: 1)
    @Published private(set) var phase: Phase = .ready
    var targetX: Double?
    var viewHeight: Double = 700
    var onOver: (BlockHop) -> Void = { _ in }
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private let bump = UIImpactFeedbackGenerator(style: .light)

    func play() {
        game = BlockHop(seed: UInt64.random(in: 1...UInt64.max))
        targetX = nil
        phase = .playing
        run()
    }

    func pause() {
        guard phase == .playing else { return }
        phase = .paused
        stop()
    }

    func resume() {
        guard phase == .paused else { return }
        phase = .playing
        run()
    }

    private func run() {
        stop()
        last = 0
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
        for event in game.step(dt: now - last, targetX: targetX, viewHeight: viewHeight) {
            switch event {
            case .bounce:
                bump.impactOccurred(intensity: 0.55)
            case .crumble:
                Haptics.firm()
            case .died:
                Haptics.warning()
                phase = .over
                stop()
                onOver(game)
            }
        }
    }
}

struct BlockHopView: View {
    @Binding var tabsShown: Bool
    @Binding var games: GameKind
    @StateObject private var engine = HopEngine()
    @AppStorage("blockhop.best") private var bestMetres = 0
    @State private var newBest = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GamePicker(selection: $games)
                Spacer(minLength: 0)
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
        .onAppear {
            engine.onOver = { game in
                newBest = game.metres > bestMetres
                if newBest { bestMetres = game.metres }
            }
        }
        .onDisappear { engine.pause() }
        .onChange(of: scenePhase) { _, now in
            if now != .active { engine.pause() }
        }
    }

    private var board: some View {
        GeometryReader { geo in
            let scale = geo.size.width / BlockHop.width
            ZStack {
                HopCanvas(game: engine.game)
                SteerPad(active: engine.phase == .playing) { x in
                    engine.targetX = x.map { Double($0 / scale) }
                }
                hud
                switch engine.phase {
                case .ready: startCard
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
                Label("\(bestMetres) m", systemImage: "crown.fill")
                    .font(.system(.footnote, design: .rounded, weight: .bold))
                    .foregroundStyle(NL.gold)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            Spacer()
        }
        .allowsHitTesting(engine.phase == .playing)
    }

    private var startCard: some View {
        card {
            Text("Block Hop")
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.text)
            VStack(alignment: .leading, spacing: 10) {
                rule("hand.draw.fill", NL.lime, "Drag left and right to steer. The ball bounces on every block it lands on.")
                rule("arrow.up.to.line", Brand.coral, "The red line rises and takes the blocks below it. Keep climbing.")
                rule("exclamationmark.triangle.fill", Brand.coral, "Spikes and spiked bars smash the ball.")
                rule("square.dashed", NL.gold, "Gold blocks give one bounce, then break.")
            }
            playButton("Play")
        }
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
                engine.play()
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
            playButton("Play again")
        }
    }

    private var deathTitle: String {
        switch engine.game.death {
        case .spikes: "Smashed on spikes"
        case .bar: "Smashed on a bar"
        case .fell, nil: "The red line got you"
        }
    }

    private func playButton(_ title: String) -> some View {
        Button {
            Haptics.tap()
            newBest = false
            engine.play()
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
                .font(.subheadline)
                .foregroundStyle(NL.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 16) { content() }
            .padding(22)
            .frame(maxWidth: 340)
            .background(NL.ink.opacity(0.92), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(NL.line))
            .padding(18)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
    }
}

/// Draws the climb: height marks, the red line, bars, blocks and the ball.
private struct HopCanvas: View {
    let game: BlockHop

    var body: some View {
        Canvas { ctx, size in
            let s = size.width / BlockHop.width
            let cam = game.camera
            func px(_ x: Double) -> CGFloat { CGFloat(x) * s }
            func py(_ y: Double) -> CGFloat { size.height - CGFloat(y - cam) * s }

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
                    ctx.stroke(line, with: .color(NL.line), style: StrokeStyle(lineWidth: 1, dash: [4, 6]))
                    let metres = Int(((mark - base) / BlockHop.unitsPerMetre).rounded())
                    ctx.draw(Text("\(metres) m").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(NL.dim),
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
                let h = CGFloat(BlockHop.barHeight) * s
                let rect = CGRect(x: px(bar.x0), y: y - h / 2, width: px(bar.x1) - px(bar.x0), height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: h / 2), with: .color(Brand.coral))
                ctx.fill(spikes(from: px(bar.x0), to: px(bar.x1), at: y - h / 2, up: true, s: s), with: .color(Brand.coral))
                ctx.fill(spikes(from: px(bar.x0), to: px(bar.x1), at: y + h / 2, up: false, s: s), with: .color(Brand.coral))
            }

            // Blocks.
            for b in game.blocks {
                let top = py(b.y)
                guard top > -30, top < size.height + 10 else { continue }
                let rect = CGRect(x: px(b.left), y: top, width: px(b.right) - px(b.left), height: CGFloat(BlockHop.blockHeight) * s)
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
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 1.9, y: c.y - r * 1.9, width: r * 3.8, height: r * 3.8)),
                     with: .radialGradient(Gradient(colors: [NL.lime.opacity(0.35), .clear]), center: c, startRadius: r * 0.6, endRadius: r * 1.9))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [.white, NL.lime, Color(red: 0.36, green: 0.62, blue: 0.16)]),
                                           center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.35), startRadius: 0, endRadius: r * 1.4))
        }
        .allowsHitTesting(false)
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
