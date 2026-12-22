import SwiftUI
import UIKit

// The shared look of Ego Wallet's flows: a living background, a glowing mark,
// a step header, glass fields, a review card, hold-to-confirm and a success burst.

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func firm() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

extension Brand {
    static let violet = Color(red: 0.49, green: 0.36, blue: 1.0)
    static let glow = LinearGradient(colors: [Brand.lime, Brand.mint], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let aurora = [Brand.lime, Brand.mint, Brand.violet]

    // P2P Trade: warm market light; buying is green, selling is coral.
    static let amber = Color(red: 1.0, green: 0.71, blue: 0.24)
    static let coral = Color(red: 1.0, green: 0.42, blue: 0.40)
    static let emerald = Color(red: 0.20, green: 0.88, blue: 0.56)
    static let tradeAurora = [Brand.amber, Brand.coral, Color(red: 0.95, green: 0.30, blue: 0.62)]

    // Chat: violet to sky, with a touch of pink.
    static let sky = Color(red: 0.27, green: 0.78, blue: 1.0)
    static let pink = Color(red: 1.0, green: 0.42, blue: 0.78)
    static let chatAurora = [Brand.violet, Brand.sky, Brand.pink]
    static let chatGlow = LinearGradient(colors: [Brand.violet, Brand.sky], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Slow drifting light behind the dark background.
struct AuroraBackground: View {
    var intensity: Double = 1
    var colors: [Color] = Brand.aurora
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack {
                    Brand.ink
                    blob(colors[0], size: w * 0.9, x: w * (0.15 + 0.12 * sin(t * 0.11)), y: h * (0.12 + 0.06 * cos(t * 0.09)), opacity: 0.22)
                    blob(colors[1], size: w * 0.8, x: w * (0.85 + 0.10 * cos(t * 0.07)), y: h * (0.38 + 0.08 * sin(t * 0.13)), opacity: 0.16)
                    blob(colors[2], size: w * 1.0, x: w * (0.30 + 0.15 * sin(t * 0.05 + 1)), y: h * (0.92 + 0.05 * cos(t * 0.08)), opacity: 0.20)
                }
            }
        }
        .ignoresSafeArea()
        .opacity(intensity)
        .background(Brand.ink.ignoresSafeArea())
    }

    private func blob(_ color: Color, size: CGFloat, x: CGFloat, y: CGFloat, opacity: Double) -> some View {
        Circle()
            .fill(color.opacity(opacity))
            .frame(width: size, height: size)
            .blur(radius: size * 0.28)
            .position(x: x, y: y)
    }
}

/// The Ego mark with a turning ring of light and a soft pulse.
struct GlowingMark: View {
    var size: CGFloat = 88
    @State private var spin = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(Brand.lime.opacity(0.18))
                .frame(width: size * 1.7, height: size * 1.7)
                .blur(radius: size * 0.35)
                .scaleEffect(pulse ? 1.12 : 0.9)
            Circle()
                .stroke(
                    AngularGradient(colors: [Brand.lime, Brand.mint, Brand.violet.opacity(0.6), .clear, Brand.lime], center: .center),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .frame(width: size * 1.45, height: size * 1.45)
                .rotationEffect(.degrees(spin ? 360 : 0))
            Circle()
                .fill(Brand.card.opacity(0.85))
                .frame(width: size * 1.25, height: size * 1.25)
                .overlay(Circle().stroke(Color.white.opacity(0.06)))
            EgoMark(size: size * 0.72)
                .shadow(color: Brand.lime.opacity(0.55), radius: 16)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 7).repeatForever(autoreverses: false)) { spin = true }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

/// A view that rises and fades in after `delay`.
struct Reveal: ViewModifier {
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.85).delay(delay)) { shown = true } }
    }
}

extension View {
    func reveal(_ delay: Double = 0) -> some View { modifier(Reveal(delay: delay)) }
}

/// Details → Review → Done.
struct StepDots: View {
    let step: Int
    var labels = ["Details", "Review", "Done"]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(labels.indices, id: \.self) { i in
                Capsule()
                    .fill(i <= step ? AnyShapeStyle(Brand.glow) : AnyShapeStyle(Color.white.opacity(0.12)))
                    .frame(width: i == step ? 26 : 8, height: 8)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: step)
        .accessibilityElement()
        .accessibilityLabel("Step \(step + 1) of \(labels.count): \(labels[min(step, labels.count - 1)])")
    }
}

/// The page every money flow uses: header, content, and a pinned action area.
struct FlowSheet<Content: View, Footer: View>: View {
    let icon: String
    let title: String
    var subtitle: String?
    var step: Int?
    var tint: Color = Brand.lime
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AuroraBackground(intensity: 0.7)
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Brand.muted)
                            .frame(width: 32, height: 32)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                ScrollView {
                    VStack(spacing: 16) {
                        header
                        content()
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .closesKeyboardOnTapOutside()
                VStack(spacing: 10) { footer() }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .background(.ultraThinMaterial.opacity(0.9))
                    .overlay(Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1), alignment: .top)
            }
        }
        .presentationBackground(Brand.ink)
        .presentationCornerRadius(28)
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.18)).frame(width: 74, height: 74).blur(radius: 14)
                Circle()
                    .fill(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 60, height: 60)
                    .overlay(Circle().stroke(tint.opacity(0.45), lineWidth: 1))
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, value: step ?? 0)
            }
            Text(title)
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.text)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
                    .multilineTextAlignment(.center)
            }
            if let step { StepDots(step: step) }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
    }
}

/// A frosted card with a small label.
struct GlassField<Content: View>: View {
    let label: String
    var icon: String?
    var trailing: AnyView?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(Brand.lime)
                }
                Text(label.uppercased())
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(Brand.muted)
                Spacer()
                trailing
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(Brand.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
        )
    }
}

/// An address field with paste, checked as you type.
struct AddressInput: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var problem: String?
    @FocusState private var focused: Bool

    /// While typing, an address is "wrong" until its last letter: only say so once
    /// the field is left, or the text is as long as an address (a paste, say).
    private var showProblem: Bool {
        guard problem != nil, !text.isEmpty else { return false }
        return !focused || text.count >= 42
    }

    var body: some View {
        GlassField(label: label, icon: "person.crop.circle", trailing: AnyView(
            Button {
                text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? text
                Haptics.tap()
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard").font(.caption.weight(.semibold))
            }
            .foregroundStyle(Brand.lime)
        )) {
            // Two lines kept from the start, so a long address doesn't push the screen down as it wraps.
            TextField(placeholder, text: $text, axis: .vertical)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(Brand.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(2, reservesSpace: true)
                .focused($focused)
            if showProblem, let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Brand.danger)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: showProblem)
    }
}

/// A large centred amount with its unit, and optional quick picks under it.
struct AmountInput: View {
    let label: String
    let unit: String
    @Binding var text: String
    var caption: String?
    var problem: String?
    var quickPicks: [(String, String)] = []
    @FocusState private var focused: Bool

    var body: some View {
        GlassField(label: label, icon: "number") {
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    TextField("0", text: $text)
                        .keyboardType(.decimalPad)
                        .focused($focused)
                        .font(.system(size: 44, weight: .heavy, design: .rounded))
                        .foregroundStyle(Brand.text)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(unit)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(Brand.lime)
                }
                .frame(maxWidth: .infinity)
                if let caption {
                    Text(caption).font(.footnote).foregroundStyle(Brand.muted)
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle.fill").font(.caption).foregroundStyle(Brand.danger)
                }
                if !quickPicks.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(quickPicks, id: \.0) { pick in
                            Button(pick.0) {
                                text = pick.1
                                Haptics.tap()
                            }
                            .font(.system(.caption, design: .rounded, weight: .bold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Brand.lime.opacity(0.12), in: Capsule())
                            .overlay(Capsule().stroke(Brand.lime.opacity(0.35)))
                            .foregroundStyle(Brand.lime)
                        }
                    }
                }
            }
        }
        .onTapGesture { focused = true }
    }
}

/// What will happen, in rows, with the bottom line set apart.
struct SummaryCard: View {
    struct Row: Identifiable {
        let label: String
        let value: String
        var mono = false
        var id: String { label }
    }

    let rows: [Row]
    var total: Row?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                HStack(alignment: .top) {
                    Text(row.label).foregroundStyle(Brand.muted)
                    Spacer(minLength: 16)
                    Text(row.value)
                        .font(row.mono ? .system(.subheadline, design: .monospaced) : .subheadline.weight(.semibold))
                        .foregroundStyle(Brand.text)
                        .multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
                .padding(.vertical, 12)
                if i < rows.count - 1 || total != nil {
                    Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
                }
            }
            if let total {
                HStack {
                    Text(total.label).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.text)
                    Spacer()
                    Text(total.value)
                        .font(.system(.title3, design: .rounded, weight: .heavy))
                        .foregroundStyle(Brand.glow)
                }
                .padding(.top, 14)
            }
        }
        .padding(18)
        .background(.ultraThinMaterial.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(Brand.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.1)))
    }
}

/// Press and hold to send: money only moves after a deliberate second.
struct HoldToConfirm: View {
    let title: String
    var busyTitle = "Sending…"
    var busy = false
    var enabled = true
    let action: () -> Void

    @State private var progress: CGFloat = 0
    @State private var holding = false
    private let duration = 1.0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Brand.raised)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Brand.glow)
                    .frame(width: max(0, geo.size.width * (busy ? 1 : progress)))
                HStack(spacing: 10) {
                    if busy {
                        ProgressView().tint(Brand.ink)
                    } else {
                        Image(systemName: holding ? "lock.open.fill" : "hand.tap.fill")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    Text(busy ? busyTitle : holding ? "Keep holding…" : title)
                        .font(.system(.headline, design: .rounded))
                }
                .foregroundStyle(busy || progress > 0.5 ? Brand.ink : Brand.text)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 58)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Brand.lime.opacity(enabled ? 0.45 : 0.1)))
        .opacity(enabled || busy ? 1 : 0.45)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: duration, maximumDistance: 60) {
            guard enabled, !busy else { return }
            holding = false
            Haptics.success()
            action()
            withAnimation(.easeOut(duration: 0.3)) { progress = 0 }
        } onPressingChanged: { pressing in
            guard enabled, !busy else { return }
            holding = pressing
            if pressing {
                Haptics.firm()
                withAnimation(.linear(duration: duration)) { progress = 1 }
            } else if progress < 1 {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { progress = 0 }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityHint("Double tap to confirm")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled && !busy { action() } }
    }
}

/// A big glowing primary button for the steps before confirming.
struct GlowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Brand.glow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .foregroundStyle(Brand.ink)
            .shadow(color: Brand.lime.opacity(isEnabled ? 0.35 : 0), radius: 14, y: 6)
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// A quiet text button under the main one.
struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .foregroundStyle(Brand.muted)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A drawn ring, a check that pops, and a burst of light.
struct SuccessBurst: View {
    let title: String
    var subtitle: String?
    var icon = "checkmark"
    @State private var drawn: CGFloat = 0
    @State private var popped = false
    @State private var burst = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                ForEach(0..<14, id: \.self) { i in
                    let angle = Double(i) / 14 * 2 * .pi
                    Circle()
                        .fill(i.isMultiple(of: 2) ? Brand.lime : Brand.mint)
                        .frame(width: 7, height: 7)
                        .offset(x: burst ? cos(angle) * 78 : 0, y: burst ? sin(angle) * 78 : 0)
                        .opacity(burst ? 0 : 1)
                }
                Circle()
                    .trim(from: 0, to: drawn)
                    .stroke(Brand.glow, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 96, height: 96)
                Image(systemName: icon)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundStyle(Brand.lime)
                    .scaleEffect(popped ? 1 : 0.2)
                    .opacity(popped ? 1 : 0)
            }
            .frame(height: 170)
            Text(title)
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.text)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(Brand.muted).multilineTextAlignment(.center)
            }
        }
        .onAppear {
            Haptics.success()
            if reduceMotion {
                drawn = 1; popped = true; burst = true
                return
            }
            withAnimation(.easeOut(duration: 0.55)) { drawn = 1 }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.4)) { popped = true }
            withAnimation(.easeOut(duration: 0.9).delay(0.45)) { burst = true }
        }
    }
}

/// A transaction hash with copy and an optional explorer link.
struct HashCard: View {
    let hash: String
    var explorer: URL?
    @State private var copied = false

    var body: some View {
        GlassField(label: "Transaction", icon: "number.square") {
            Text(hash)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(Brand.text)
                .textSelection(.enabled)
            HStack(spacing: 16) {
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = hash
                    copied = true
                    Haptics.tap()
                }
                if let explorer {
                    Link("View on explorer", destination: explorer)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Brand.lime)
        }
    }
}

/// A short note in the flow, informational or a warning.
struct NoteCard: View {
    let text: String
    var icon = "info.circle.fill"
    var tint: Color = Brand.muted

    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(tint)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A frosted capsule switch between a few options.
struct GlassSegments<Option: Hashable>: View {
    @Binding var selection: Option
    let options: [Option]
    let title: (Option) -> String
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = option }
                    Haptics.tap()
                } label: {
                    Text(title(option))
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(on ? Brand.ink : Brand.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background {
                            if on { Capsule().fill(Brand.glow).matchedGeometryEffect(id: "pill", in: pill) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(.ultraThinMaterial.opacity(0.55), in: Capsule())
        .background(Brand.card.opacity(0.6), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.1)))
    }
}

/// Small selectable chips, such as the coin to pay with.
struct ChipPicker: View {
    @Binding var selection: String
    let options: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let on = option == selection
                    Button {
                        withAnimation(.spring(response: 0.3)) { selection = option }
                        Haptics.tap()
                    } label: {
                        Text(option)
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(on ? AnyShapeStyle(Brand.glow) : AnyShapeStyle(Color.white.opacity(0.06)), in: Capsule())
                            .overlay(Capsule().stroke(on ? Color.clear : Color.white.opacity(0.12)))
                            .foregroundStyle(on ? Brand.ink : Brand.text)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

extension View {
    /// A text field set into a glass card.
    func glassInput() -> some View {
        self
            .foregroundStyle(Brand.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.1)))
    }
}

/// An outlined button for actions inside a card. Red for the ones that stop or remove something.
struct OutlineButtonStyle: ButtonStyle {
    var tint: Color = Brand.lime
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .foregroundStyle(tint)
            .background(tint.opacity(configuration.isPressed ? 0.18 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(tint.opacity(0.4)))
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// A frosted card for a page's column; tinted when it needs attention.
struct GlassCard<Content: View>: View {
    var tint: Color?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .background((tint ?? Brand.card).opacity(tint == nil ? 0.6 : 0.14), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke((tint ?? .white).opacity(tint == nil ? 0.1 : 0.4)))
    }
}

/// A labelled value in a card, small label over a bold value.
struct StatTile: View {
    let label: String
    let value: String
    var icon: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
                Text(label.uppercased()).font(.system(size: 10, weight: .bold, design: .rounded)).tracking(0.8)
            }
            .foregroundStyle(Brand.muted)
            Text(value)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(Brand.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A pushed page in the same look as the flows: aurora behind, cards in a column.
struct GlassPage<Content: View>: View {
    var aurora: [Color] = Brand.aurora
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            AuroraBackground(intensity: 0.7, colors: aurora)
            ScrollView {
                VStack(spacing: 16) { content() }
                    .padding(.horizontal, 20)
                    // Room under the page title before the first card.
                    .padding(.top, 28)
                    .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .roomForBar()
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.visible, for: .navigationBar)
    }
}

/// Lays out chips left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let gap = rows[rows.count - 1].indices.isEmpty ? 0 : spacing
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += size.width + gap
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

/// A section's big title at the top of its page. It's part of the page, so it scrolls away with it.
struct PageTitle<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 32, weight: .heavy, design: .rounded))
                    .foregroundStyle(Brand.text)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(Brand.muted)
                }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }
}

extension PageTitle where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// The main tabs' sideways pager doesn't pass the navigation bar's height down to pages
/// opened from it, so their first card ends up under the bar. A page that finds its top
/// edge only clears the status bar adds the bar's room itself.
private struct RoomForBar: ViewModifier {
    @State private var missing: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: missing) }
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { measure(geo.safeAreaInsets.top) }
                        .onChange(of: geo.safeAreaInsets.top) { _, top in measure(top) }
                }
            }
    }

    private func measure(_ top: CGFloat) {
        let statusBar = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.top }.first ?? 0
        missing = top <= statusBar + 1 ? 44 : 0
    }
}

extension View {
    /// Keeps an opened page's first card clear of the top bar, inside the tabs too.
    func roomForBar() -> some View { modifier(RoomForBar()) }

    /// The same, only when `on`: a main tab draws its own title and needs no room for a bar.
    @ViewBuilder func roomForBar(_ on: Bool) -> some View {
        if on { modifier(RoomForBar()) } else { self }
    }
}

/// Closes the keyboard when a tap lands anywhere but a text field. Number pads have no
/// return key, so otherwise there's no easy way to put them away. Watches taps on the
/// window without taking them, so buttons and chips still work on the same tap.
final class KeyboardCloser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardCloser()
    /// How many views on screen want it; it stays out of the way when none do.
    var users = 0
    private weak var installedOn: UIWindow?

    func install() {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, window !== installedOn else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        installedOn = window
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        tap.view?.endEditing(true)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard users > 0 else { return false }
        var view = touch.view
        while let v = view {
            if v is UITextField || v is UITextView { return false }
            view = v.superview
        }
        return true
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

extension View {
    /// A tap outside any text field closes the keyboard while this view is showing.
    func closesKeyboardOnTapOutside() -> some View {
        onAppear {
            KeyboardCloser.shared.install()
            KeyboardCloser.shared.users += 1
        }
        .onDisappear { KeyboardCloser.shared.users -= 1 }
    }
}
