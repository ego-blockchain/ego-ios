import Foundation

/// Block Hop: a ball climbs by bouncing from block to block. A red line rises from
/// below and takes the blocks it passes, so the climb can't stop. Spikes on some
/// blocks and spiked bars between them smash the ball.
///
/// Everything is in world units: the world is `width` wide, and y grows upwards.
/// A block's `y` is its top surface. The game runs the same way for the same seed.
public struct BlockHop: Sendable {
    public static let width: Double = 360
    public static let ballRadius: Double = 11
    public static let gravity: Double = 1_900
    /// Speed after a bounce: the ball rises about 232 above the block.
    public static let bounceSpeed: Double = 940
    public static let maxSpeedX: Double = 470
    public static let blockHeight: Double = 12
    public static let barHeight: Double = 6
    /// The red line waits this long before it starts to rise.
    public static let grace: Double = 1.5
    /// The red line is never further than this below the highest point reached.
    public static let maxLag: Double = 620
    /// A world unit per this many is a metre on the score.
    public static let unitsPerMetre: Double = 30
    /// How long a block below the ball takes to fade away.
    public static let fadeTime: Double = 0.45
    /// How long a star keeps spikes and bars from hurting the ball.
    public static let shieldTime: Double = 6
    public static let starRadius: Double = 13

    public enum Kind: Equatable, Sendable {
        case plain
        /// Slides sideways and turns at the edges.
        case moving
        /// Gives one bounce, then falls apart.
        case crumbling
    }

    public struct Block: Equatable, Sendable, Identifiable {
        public let id: Int
        /// Centre.
        public var x: Double
        /// Top surface.
        public let y: Double
        public let w: Double
        public let kind: Kind
        public var vx: Double
        /// The spiked part, measured from the block's left edge.
        public let spikes: ClosedRange<Double>?
        /// When the block started to fade, once the ball has climbed past it. A fading block holds nothing.
        public var fading: Double? = nil

        public var left: Double { x - w / 2 }
        public var right: Double { x + w / 2 }
    }

    /// A spiked bar: touching it from any side smashes the ball.
    public struct Bar: Equatable, Sendable, Identifiable {
        public let id: Int
        public let x0: Double
        public let x1: Double
        /// Centre line.
        public let y: Double
        public var fading: Double? = nil
    }

    /// A star: catching it shields the ball for a while.
    public struct Star: Equatable, Sendable, Identifiable {
        public let id: Int
        public let x: Double
        public let y: Double
    }

    public enum Death: Equatable, Sendable {
        case fell
        case spikes
        case bar
    }

    public enum Event: Equatable, Sendable {
        case bounce
        case crumble
        case star
        /// Spikes or a bar hit the ball while it was shielded.
        case shieldHit
        case died(Death)
    }

    public internal(set) var x: Double
    public internal(set) var y: Double
    public internal(set) var vx: Double = 0
    public internal(set) var vy: Double = BlockHop.bounceSpeed
    public internal(set) var blocks: [Block] = []
    public internal(set) var bars: [Bar] = []
    public internal(set) var stars: [Star] = []
    /// Until when, in game time, spikes and bars can't hurt the ball.
    public private(set) var shieldUntil: Double = 0
    public var shielded: Bool { time < shieldUntil }
    /// Seconds of shield left.
    public var shieldLeft: Double { max(0, shieldUntil - time) }
    /// The rising red line.
    public private(set) var floor: Double = -80
    /// The bottom of the view. It only moves up.
    public private(set) var camera: Double = 0
    /// The highest the ball has been, which the camera and the red line follow.
    public private(set) var best: Double
    /// The highest block the ball has bounced on, which is the score.
    public private(set) var landed: Double
    public private(set) var time: Double = 0
    public private(set) var death: Death?
    public var alive: Bool { death == nil }

    private let start: Double
    private var rng: SplitMix64
    private var frontier: Double
    private var nextId = 0
    private var lastBlock: Block?
    private var lastStar = -Double.infinity

    public init(seed: UInt64) {
        rng = SplitMix64(seed: seed)
        let first = Block(id: 0, x: Self.width / 2, y: 40, w: 150, kind: .plain, vx: 0, spikes: nil)
        nextId = 1
        blocks = [first]
        lastBlock = first
        frontier = first.y
        x = first.x
        y = first.y + Self.ballRadius
        start = y
        best = y
        landed = y
        generate(upTo: 1_200)
    }

    /// Whole metres climbed.
    public var metres: Int { Int(max(0, landed - start) / Self.unitsPerMetre) }

    /// How hard the climb is at this height, from 0 to 1.
    public static func difficulty(at height: Double) -> Double {
        min(1, max(0, height) / 6_000)
    }

    /// How fast the red line rises at this height, in world units a second.
    public static func riseSpeed(at height: Double) -> Double {
        min(170, 48 + max(0, height) * 0.018)
    }

    /// Moves the game on by `dt` seconds. `targetX` is where the player's finger is, or nil.
    /// `viewHeight` is how much of the world the screen shows.
    @discardableResult
    public mutating func step(dt: Double, targetX: Double?, viewHeight: Double) -> [Event] {
        guard alive, dt > 0 else { return [] }
        let dt = min(dt, 1.0 / 30)
        var events: [Event] = []
        let parts = 4
        let h = dt / Double(parts)
        for _ in 0..<parts {
            events += tick(h, targetX: targetX)
            if !alive { return events }
        }
        time += dt
        if time > Self.grace {
            floor += Self.riseSpeed(at: best - start) * dt
        }
        floor = max(floor, best - Self.maxLag)
        camera = max(camera, y - viewHeight * 0.42)
        let bottom = max(floor, camera)
        blocks.removeAll { $0.y < bottom - 20 || $0.fading.map { time - $0 > Self.fadeTime } == true }
        bars.removeAll { $0.y < bottom - 20 || $0.fading.map { time - $0 > Self.fadeTime } == true }
        stars.removeAll { $0.y < bottom - 20 }
        if y < bottom - Self.ballRadius {
            death = .fell
            events.append(.died(.fell))
            return events
        }
        generate(upTo: camera + viewHeight + 600)
        return events
    }

    private mutating func tick(_ dt: Double, targetX: Double?) -> [Event] {
        let r = Self.ballRadius
        for i in blocks.indices where blocks[i].kind == .moving {
            blocks[i].x += blocks[i].vx * dt
            if blocks[i].left < 0 { blocks[i].x = blocks[i].w / 2; blocks[i].vx = abs(blocks[i].vx) }
            if blocks[i].right > Self.width { blocks[i].x = Self.width - blocks[i].w / 2; blocks[i].vx = -abs(blocks[i].vx) }
        }
        if let targetX {
            let wanted = max(-Self.maxSpeedX, min(Self.maxSpeedX, (targetX - x) * 6))
            vx += (wanted - vx) * min(1, 10 * dt)
        } else {
            vx *= exp(-5 * dt)
        }
        x += vx * dt
        if x < r { x = r; vx = 0 }
        if x > Self.width - r { x = Self.width - r; vx = 0 }

        let before = y - r
        vy -= Self.gravity * dt
        y += vy * dt
        let after = y - r
        var events: [Event] = []
        if vy < 0, let i = blocks.firstIndex(where: { $0.fading == nil && before >= $0.y && after <= $0.y && abs(x - $0.x) <= $0.w / 2 + r * 0.5 }) {
            let b = blocks[i]
            if let spikes = b.spikes {
                let at = x - b.left
                if at >= spikes.lowerBound - r * 0.4 && at <= spikes.upperBound + r * 0.4 {
                    if shielded {
                        events.append(.shieldHit)
                    } else {
                        death = .spikes
                        return [.died(.spikes)]
                    }
                }
            }
            y = b.y + r
            vy = Self.bounceSpeed
            landed = max(landed, y)
            events.append(.bounce)
            if b.kind == .crumbling {
                blocks[i].fading = time
                events.append(.crumble)
            }
            // Everything below the block the ball stands on fades away: there's no going back down.
            for j in blocks.indices where blocks[j].y < b.y - 1 && blocks[j].fading == nil {
                blocks[j].fading = time
            }
            for j in bars.indices where bars[j].y < b.y && bars[j].fading == nil {
                bars[j].fading = time
            }
        }
        for i in bars.indices where bars[i].fading == nil && hits(bars[i]) {
            if shielded {
                bars[i].fading = time
                events.append(.shieldHit)
            } else {
                death = .bar
                return events + [.died(.bar)]
            }
        }
        if let i = stars.firstIndex(where: { hypot($0.x - x, $0.y - y) < r + Self.starRadius }) {
            stars.remove(at: i)
            shield(for: Self.shieldTime)
            events.append(.star)
        }
        best = max(best, y)
        return events
    }

    mutating func shield(for seconds: Double) {
        shieldUntil = max(shieldUntil, time) + seconds
    }

    private func hits(_ bar: Bar) -> Bool {
        let r = Self.ballRadius
        let nx = max(bar.x0, min(bar.x1, x))
        let ny = max(bar.y - Self.barHeight / 2, min(bar.y + Self.barHeight / 2, y))
        let dx = x - nx
        let dy = y - ny
        return dx * dx + dy * dy < r * r * 0.8
    }

    mutating func generate(upTo top: Double) {
        while frontier < top {
            let below = lastBlock
            let height = frontier - start
            let d = Self.difficulty(at: height)
            let gap = rng.double(in: (72 + 34 * d)...(112 + 48 * d))
            let y = frontier + gap
            let w = max(52, rng.double(in: (66 - 14 * d)...(108 - 26 * d)))
            let x = rng.double(in: (w / 2 + 4)...(Self.width - w / 2 - 4))
            var kind = Kind.plain
            let roll = rng.double(in: 0...1)
            if height > 300 && roll < 0.08 + 0.27 * d {
                kind = .moving
            } else if height > 1_200 && roll < 0.20 + 0.32 * d {
                kind = .crumbling
            }
            var spikes: ClosedRange<Double>?
            if height > 500, w >= 70, kind != .crumbling, rng.double(in: 0...1) < 0.12 + 0.26 * d {
                let length = w * rng.double(in: 0.3...0.48)
                spikes = rng.double(in: 0...1) < 0.5 ? 0...length : (w - length)...w
            }
            let speed = (40 + 90 * d) * (rng.double(in: 0...1) < 0.5 ? -1 : 1)
            let block = Block(id: nextId, x: x, y: y, w: w, kind: kind, vx: kind == .moving ? speed : 0, spikes: spikes)
            nextId += 1
            if let below, height > 900, rng.double(in: 0...1) < 0.10 + 0.22 * d {
                addBar(between: below, and: block, gap: gap)
            }
            blocks.append(block)
            lastBlock = block
            frontier = y
            if height > 400, height - lastStar > 700, rng.double(in: 0...1) < 0.09 {
                stars.append(Star(id: nextId, x: x, y: y + 75))
                nextId += 1
                lastStar = height
            }
        }
    }

    /// Puts a spiked bar halfway between two blocks, clear of the columns above both,
    /// so the way up always stays open.
    private mutating func addBar(between low: Block, and high: Block, gap: Double) {
        // A moving block can slide under a bar, and every bounce on it would hit the bar.
        guard low.kind != .moving, high.kind != .moving else { return }
        let pad = Self.ballRadius * 2 + 12
        let reach = 0.0
        var blocked: [ClosedRange<Double>] = [
            (low.left - pad - reach)...(low.right + pad + reach),
            (high.left - pad - reach)...(high.right + pad + reach),
        ]
        blocked.sort { $0.lowerBound < $1.lowerBound }
        var free: [ClosedRange<Double>] = []
        var cursor = 0.0
        for b in blocked {
            if b.lowerBound > cursor { free.append(cursor...b.lowerBound) }
            cursor = max(cursor, b.upperBound)
        }
        if cursor < Self.width { free.append(cursor...Self.width) }
        guard let room = free.max(by: { ($0.upperBound - $0.lowerBound) < ($1.upperBound - $1.lowerBound) }),
              room.upperBound - room.lowerBound >= 70 else { return }
        let length = min(room.upperBound - room.lowerBound, rng.double(in: 70...150))
        let x0 = rng.double(in: room.lowerBound...(room.upperBound - length))
        bars.append(Bar(id: nextId, x0: x0, x1: x0 + length, y: low.y + gap * rng.double(in: 0.4...0.6)))
        nextId += 1
    }
}

/// A small, fast random source that gives the same numbers for the same seed.
public struct SplitMix64: Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func double(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }
}
