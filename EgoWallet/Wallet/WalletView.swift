import CoreImage.CIFilterBuiltins
import EgoKit
import SwiftUI

struct WalletView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var auth = Authenticator.shared
    @State private var sending = false
    @State private var receiving = false
    @State private var remindAuth = false
    @State private var settingUpAuth = false

    var body: some View {
        Group {
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: "Wallet") { WavingBuddy() }
                    balanceCard
                    if !model.queued.isEmpty {
                        QueuedPaymentsCard()
                    }
                    EarningsCard()
                    #if !APP_STORE
                    BuyCard()
                    #endif
                    EGUSDCard()
                    if EgoNetwork.current == .testnet {
                        ShieldedCard()
                    }
                    OtherCoinsCard()
                    if let problem = model.problem {
                        ProblemBanner(text: problem)
                    }
                    ActivitySection {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            scroller.scrollTo(ActivitySection.end, anchor: .bottom)
                        }
                    }
                }
                .padding(16)
            }
            }
            .refreshable {
                async let ego: Void = model.refresh()
                async let others: Void = model.refreshExternal()
                _ = await (ego, others)
            }
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $sending) { SendView() }
            .sheet(isPresented: $receiving) { ReceiveView(address: model.address) }
            .sheet(isPresented: $settingUpAuth) { AuthenticatorSetupSheet(address: model.address) }
            .task {
                // Wait for the slide into Wallet to finish: a refresh starting mid-swipe redraws the page while it moves.
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                if let last = model.lastUpdated, Date().timeIntervalSince(last) < 20 { return }
                await model.refresh()
            }
            .task { remindAuth = AuthReminder.due(enabled: auth.enabled) }
            .alert("Protect your wallet", isPresented: $remindAuth) {
                Button("Set up") {
                    AuthReminder.snooze(days: 1)
                    settingUpAuth = true
                }
                Button("Later", role: .cancel) { AuthReminder.snooze(days: 7) }
            } message: {
                Text("Turn on an authenticator app such as Google Authenticator. Payments and showing your 24 words will then also need a 6-digit code.")
            }
        }
    }

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(text: "Balance")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.balance.map { Amount.format($0, maxDecimals: 2) } ?? "…")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .foregroundStyle(Brand.text)
                    .contentTransition(.numericText())
                Text("EGOC")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(Brand.lime)
            }
            Text(shortAddress(model.address))
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Brand.muted)
            if model.problem != nil, let updated = model.lastUpdated {
                Label("Last known balance, updated \(relativeTime(Int64(updated.timeIntervalSince1970)))", systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(Brand.warning)
            }
            if let warning = model.balanceWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Brand.warning)
            }
            HStack(spacing: 12) {
                Button {
                    sending = true
                } label: {
                    Label("Send", systemImage: "arrow.up.right")
                }
                .buttonStyle(PrimaryButtonStyle())
                Button {
                    receiving = true
                } label: {
                    Label("Receive", systemImage: "arrow.down.left")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .card()
    }
}

/// Payments made while no node could be reached, waiting to go out.
struct QueuedPaymentsCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var cancelling: QueuedPayment?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(text: "Waiting for the network")
                Spacer()
                if model.queued.contains(where: \.waiting) {
                    ProgressView().controlSize(.small).tint(Brand.warning)
                }
            }
            ForEach(model.queued) { item in
                row(item)
            }
            Text("Sent automatically, in order, as soon as an Ego node answers. Keep the app open or come back to it; iOS doesn't let it send in the background.")
                .font(.caption)
                .foregroundStyle(Brand.muted)
        }
        .card()
        .confirmationDialog("Cancel this payment?", isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }), titleVisibility: .visible, presenting: cancelling) { item in
            Button("Cancel payment", role: .destructive) {
                model.cancelQueued(item.id)
                cancelling = nil
            }
            Button("Keep it", role: .cancel) { cancelling = nil }
        } message: { item in
            Text(item.signed == nil
                 ? "It hasn't left this iPhone yet."
                 : "If the connection dropped just after it was sent, it may still go through.")
        }
    }

    private func row(_ item: QueuedPayment) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.waiting ? "clock.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(item.waiting ? Brand.warning : Brand.danger)
                .frame(width: 34, height: 34)
                .background((item.waiting ? Brand.warning : Brand.danger).opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind == .egoc ? "\(Amount.format(item.amount)) EGOC" : EGUSD.format(item.amount))
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Brand.text)
                Text("To \(shortAddress(item.to)) · \(relativeTime(item.createdAt))")
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
                if let why = item.rejected {
                    Text("Not sent: \(why)").font(.caption).foregroundStyle(Brand.danger)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                if !item.waiting {
                    Button("Try again") { Task { await model.retryQueued(item.id) } }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Brand.lime)
                }
                Button("Cancel") { cancelling = item }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.muted)
            }
        }
    }
}

/// Which transactions Activity shows.
enum ActivityFilter: String, CaseIterable {
    case all, sent, received, rewards

    /// What the network's history call takes to send only these.
    var kind: String? { self == .all ? nil : rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .sent: "Sent"
        case .received: "Received"
        case .rewards: "Rewards"
        }
    }

    func includes(_ item: HistoryItem, me: String) -> Bool {
        switch self {
        case .all: !item.isNetworkRecord
        case .sent: item.direction(for: me) == .sent
        case .received: item.direction(for: me) == .received
        case .rewards: item.direction(for: me) == .reward
        }
    }

    var empty: String {
        switch self {
        case .all: "No transactions yet."
        case .sent: "Nothing sent yet."
        case .received: "Nothing received yet."
        case .rewards: "No rewards yet. Running Ego Desktop earns them."
        }
    }
}

/// The wallet's transactions a page at a time, 5, 10 or 50 to a page,
/// all of them or only what was sent, received or paid as rewards.
struct ActivitySection: View {
    static let pageSizes = [5, 10, 50]
    /// Marks the end of Activity, for scrolling down to it.
    static let end = "activity.end"

    /// Scrolls the wallet down to the end of Activity.
    var scrollToEnd: () -> Void = {}

    @EnvironmentObject private var model: AppModel
    @AppStorage("ego.activity.pageSize") private var pageSize = 10
    @AppStorage("ego.activity.filter") private var filter = ActivityFilter.all
    @State private var page = 0
    @State private var loadingOlder = false
    @State private var selected: HistoryItem?
    /// Sent, received or rewards as the network listed them, and how many were asked for.
    @State private var fetched: [HistoryItem] = []
    @State private var fetchedLimit = AppModel.historyStep
    @State private var fetching = false
    /// A tab was just picked: once its list is in, scroll down to it.
    @State private var followTab = false

    private var size: Int { ActivitySection.pageSizes.contains(pageSize) ? pageSize : 10 }
    private var items: [HistoryItem] {
        guard filter != .all else { return model.history }
        let me = model.address
        // Filtered here too, for gateways too old to filter; the wallet's own newest
        // history adds what was just sent and isn't listed yet.
        var seen = Set<String>()
        return (model.history + fetched)
            .filter { filter.includes($0, me: me) && seen.insert($0.hash).inserted }
            .sorted { $0.timestamp > $1.timestamp }
    }
    private var mayHaveOlder: Bool {
        filter == .all ? model.mayHaveOlderHistory
            : fetched.count >= fetchedLimit && fetchedLimit < AppModel.historyMax
    }
    private var pageCount: Int { max(1, (items.count + size - 1) / size) }
    private var shown: ArraySlice<HistoryItem> {
        let all = items
        let start = min(page * size, all.count)
        return all[start..<min(start + size, all.count)]
    }
    private var hasOlder: Bool { page + 1 < pageCount || mayHaveOlder }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Activity")
                Spacer()
                Picker("Per page", selection: $pageSize) {
                    ForEach(ActivitySection.pageSizes, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            Picker("Show", selection: $filter) {
                ForEach(ActivityFilter.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if items.isEmpty {
                Text(model.refreshing || loadingOlder || fetching ? "Loading…" : filter.empty)
                    .foregroundStyle(Brand.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
            } else {
                VStack(spacing: 0) {
                    ForEach(shown) { item in
                        Button { selected = item } label: {
                            ActivityRow(item: item, me: model.address)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if item.id != shown.last?.id {
                            Divider().overlay(Brand.line)
                        }
                    }
                }
                .card()
            }
            if page > 0 || (hasOlder && !(items.isEmpty && filter == .all)) {
                pager
            }
            Color.clear.frame(height: 1).id(ActivitySection.end)
        }
        .sheet(item: $selected) { TransactionDetailView(item: $0, me: model.address) }
        .onChange(of: pageSize) { _, _ in page = 0 }
        .onChange(of: filter) { _, _ in
            page = 0
            fetched = []
            fetchedLimit = AppModel.historyStep
            followTab = filter.kind != nil
            scrollDown()
        }
        // Again whenever the wallet refreshes, so a new payment shows in its tab.
        .task(id: "\(filter.rawValue)|\(model.lastUpdated?.timeIntervalSince1970 ?? 0)") { await fetch() }
        .onChange(of: model.history.count) { _, _ in page = min(page, pageCount - 1) }
    }

    private var pager: some View {
        HStack {
            Button {
                page -= 1
            } label: {
                Label("Newer", systemImage: "chevron.left")
            }
            .disabled(page == 0)
            Spacer()
            Text(shown.isEmpty ? "None loaded" : "\(page * size + 1)–\(page * size + shown.count) of \(items.count)\(mayHaveOlder ? "+" : "")")
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(Brand.muted)
                .monospacedDigit()
            Spacer()
            Button {
                Task { await older() }
            } label: {
                if loadingOlder {
                    ProgressView()
                } else {
                    Label("Older", systemImage: "chevron.right").labelStyle(TrailingIconLabelStyle())
                }
            }
            .disabled(!hasOlder || loadingOlder)
        }
        .font(.system(.subheadline, design: .rounded, weight: .semibold))
        .padding(.horizontal, 4)
    }

    private func older() async {
        if page + 1 < pageCount {
            page += 1
            return
        }
        loadingOlder = true
        defer { loadingOlder = false }
        if filter == .all {
            await model.loadOlderHistory()
        } else {
            fetchedLimit = min(fetchedLimit + AppModel.historyStep, AppModel.historyMax)
            await fetch()
        }
        if items.count > (page + 1) * size {
            page += 1
        }
    }

    /// Asks the network for this tab's transactions only.
    private func fetch() async {
        guard let kind = filter.kind else { fetched = []; return }
        if fetched.isEmpty, let saved = model.savedByKind[kind] { fetched = saved }
        fetching = true
        defer { fetching = false }
        if let list = try? await model.history(kind: kind, limit: fetchedLimit), filter.kind == kind {
            fetched = list
        }
        if followTab {
            followTab = false
            scrollDown()
        }
    }

    /// After the list has been laid out at its new length.
    private func scrollDown() {
        Task { @MainActor in
            await Task.yield()
            scrollToEnd()
        }
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

/// How a transaction reads from this wallet's side.
struct ActivityKind {
    let title: String
    let counterparty: String?
    let amount: String
    let incoming: Bool
    let icon: String

    init(_ item: HistoryItem, me: String) {
        let incoming = item.to == me && item.from != me
        switch item.txType {
        case "credits_mint":
            let credits = EGUSD.credits(forBurning: item.amount, priceMicroUsd: Self.memoNumber(item.memo, "credits_mint:") ?? 0)
            title = "Converted to EGUSD"
            counterparty = credits > 0 ? "Got \(EGUSD.format(credits))" : nil
            amount = "−\(Amount.format(item.amount, maxDecimals: 4))"
            self.incoming = false
            icon = "arrow.triangle.2.circlepath"
        case "credits_pay":
            let credits = Self.memoNumber(item.memo, "credits_pay:") ?? 0
            title = incoming ? "Received EGUSD" : "Paid EGUSD"
            counterparty = incoming ? "From \(shortAddress(item.from))" : "To \(shortAddress(item.to))"
            amount = "\(incoming ? "+" : "−")\(EGUSD.format(credits))"
            self.incoming = incoming
            icon = "dollarsign.circle"
        case _ where item.isReward(for: me):
            title = Self.rewardTitle(item.txType)
            counterparty = "From the Ego network"
            amount = "+\(Amount.format(item.amount, maxDecimals: 4))"
            self.incoming = true
            icon = "gift.fill"
        default:
            title = incoming ? "Received" : "Sent"
            counterparty = incoming ? "From \(shortAddress(item.from))" : "To \(shortAddress(item.to))"
            amount = "\(incoming ? "+" : "−")\(Amount.format(item.amount, maxDecimals: 4))"
            self.incoming = incoming
            icon = incoming ? "arrow.down.left" : "arrow.up.right"
        }
    }

    static func rewardTitle(_ type: String?) -> String {
        switch type {
        case "uptime_reward": "Uptime reward"
        case "storage_reward": "Storage reward"
        case "post_reward": "Post reward"
        case "fee_distribution": "Share of network fees"
        case "reward", "coinbase": "Block reward"
        default: "Reward"
        }
    }

    static func memoNumber(_ memo: String?, _ prefix: String) -> UInt64? {
        guard let memo, memo.hasPrefix(prefix) else { return nil }
        return memo.dropFirst(prefix.count).split(separator: ":").first.flatMap { UInt64($0) }
    }
}

struct ActivityRow: View {
    let item: HistoryItem
    let me: String

    var body: some View {
        let kind = ActivityKind(item, me: me)
        HStack(spacing: 12) {
            Image(systemName: kind.icon)
                .font(.system(size: 14, weight: .bold))
                .frame(width: 34, height: 34)
                .background((kind.incoming ? Brand.mint : Brand.lime).opacity(0.15))
                .foregroundStyle(kind.incoming ? Brand.mint : Brand.lime)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(kind.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.text)
                if let counterparty = kind.counterparty {
                    Text(counterparty)
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(kind.amount)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(kind.incoming ? Brand.mint : Brand.text)
                Text(item.blockHeight == nil ? "Pending" : relativeTime(item.timestamp))
                    .font(.caption)
                    .foregroundStyle(item.blockHeight == nil ? Brand.warning : Brand.muted)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Brand.muted.opacity(0.6))
        }
        .padding(.vertical, 10)
    }
}

/// Everything about one transaction, opened from Activity.
struct TransactionDetailView: View {
    let item: HistoryItem
    let me: String
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var copied: String?
    @State private var check: AppModel.BlockCheck?

    private var checkText: String {
        guard let height = item.blockHeight else { return "Pending" }
        switch check ?? .checking(height) {
        case .pending: return "Pending"
        case .checking(let h): return "In block \(h), checking with a second Ego Desktop"
        case .confirmed(let h): return "Confirmed in block \(h)"
        case .oneSource(let h): return "In block \(h), so far seen by one Ego Desktop only"
        }
    }

    private var checkTint: Color {
        switch check {
        case .confirmed: return Brand.mint
        case .none where item.blockHeight != nil: return Brand.muted
        default: return Brand.warning
        }
    }

    var body: some View {
        let kind = ActivityKind(item, me: me)
        let tint = kind.incoming ? Brand.mint : Brand.lime
        FlowSheet(icon: kind.icon, title: kind.amount + (item.txType == "credits_pay" ? "" : " EGOC"), subtitle: kind.title, tint: tint) {
            if let counterparty = kind.counterparty, item.txType == "credits_mint" {
                Text(counterparty).font(.footnote).foregroundStyle(Brand.muted)
            }
            HStack(spacing: 8) {
                Circle().fill(checkTint).frame(width: 8, height: 8)
                Text(checkText)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(checkTint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(checkTint.opacity(0.12), in: Capsule())
            .task { check = await model.blockCheck(of: item) }
            .onTapGesture {
                if let h = item.blockHeight, let url = EgoScan.block(h) { openURL(url) }
            }
            .reveal(0.02)
            SummaryCard(rows: [
                .init(label: "Date", value: Date(timeIntervalSince1970: TimeInterval(item.timestamp)).formatted(date: .abbreviated, time: .standard)),
            ] + (item.feeUegoc.map { [.init(label: "Network fee", value: "\(Amount.format($0)) EGOC")] } ?? [])
              + ((item.memo.map { !$0.isEmpty } ?? false) && item.txType != "credits_mint" && item.txType != "credits_pay"
                 ? [.init(label: "Memo", value: item.memo ?? "")] : []))
            .reveal(0.06)
            copyable("From", item.from, mine: item.from == me, link: EgoScan.address(item.from)).reveal(0.1)
            copyable("To", item.to, mine: item.to == me, link: EgoScan.address(item.to)).reveal(0.13)
            copyable("Transaction", item.hash, mine: false, link: EgoScan.tx(item.hash, height: item.blockHeight)).reveal(0.16)
        } footer: {
            Button("Done") { dismiss() }.buttonStyle(GlowButtonStyle())
        }
    }

    private func copyable(_ label: String, _ value: String, mine: Bool, link: URL?) -> some View {
        GlassField(label: label + (mine ? " (you)" : ""), icon: label == "Transaction" ? "number.square" : "person.crop.circle", trailing: AnyView(
            HStack(spacing: 14) {
                if let link {
                    Link("Open", destination: link)
                }
                Button(copied == label ? "Copied" : "Copy") {
                    UIPasteboard.general.string = value
                    copied = label
                    Haptics.tap()
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Brand.lime)
        )) {
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Brand.text)
                .textSelection(.enabled)
        }
    }
}

enum QRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// EGUSD on the Wallet screen, with Convert and Pay as in Ego Desktop.
struct EGUSDCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var converting = false
    @State private var paying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel(text: "EGUSD")
                Spacer()
                Text(model.credits.map(EGUSD.format) ?? "—")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(Brand.text)
                    .monospacedDigit()
            }
            Text(model.credits == nil
                 ? "The gateway you're connected to doesn't report EGUSD yet."
                 : "Stable dollars on Ego. 1 EGUSD is always $1.")
                .font(.footnote)
                .foregroundStyle(Brand.muted)
            HStack(spacing: 12) {
                Button {
                    converting = true
                } label: {
                    Label("Convert", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(SecondaryButtonStyle())
                Button {
                    paying = true
                } label: {
                    Label("Pay", systemImage: "dollarsign.circle")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .card()
        .sheet(isPresented: $converting) { ConvertToEGUSDView() }
        .sheet(isPresented: $paying) { PayEGUSDView() }
    }
}


/// Coins on other chains, held at the addresses Ego Desktop derives from
/// the same seed.
struct OtherCoinsCard: View {
    static let collapsedCount = 3

    @EnvironmentObject private var model: AppModel
    @State private var selected: ExternalAsset?
    @AppStorage("ego.otherCoins.expanded") private var expanded = false

    /// Coins holding something first, then Ego Desktop's order.
    private var ordered: [ExternalAsset] {
        let held = model.externalAssets.filter { model.externalBalances[$0.id].map { !$0.isZero } ?? false }
        return held + model.externalAssets.filter { a in !held.contains(a) }
    }
    private var shown: [ExternalAsset] {
        expanded ? ordered : Array(ordered.prefix(OtherCoinsCard.collapsedCount))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(text: "Other coins")
                .padding(.bottom, 6)
            if let problem = model.externalProblems["*"] {
                Text(problem).font(.footnote).foregroundStyle(Brand.danger)
            } else if model.externalAssets.isEmpty {
                Text("Loading…").font(.footnote).foregroundStyle(Brand.muted)
            }
            ForEach(shown) { asset in
                Button { selected = asset } label: { CoinRow(asset: asset) }
                    .buttonStyle(.plain)
                if asset.id != shown.last?.id {
                    Divider().overlay(Brand.line)
                }
            }
            if model.externalAssets.count > OtherCoinsCard.collapsedCount {
                Button {
                    withAnimation { expanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(expanded ? "Show less" : "Show all \(model.externalAssets.count)")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(Brand.lime)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                }
                .buttonStyle(.plain)
            }
        }
        .card()
        .task { await model.refreshExternal() }
        .sheet(item: $selected) { CoinDetailView(asset: $0) }
    }
}

enum CoinStyle {
    static func color(_ asset: String) -> Color {
        let hex: [String: UInt32] = [
            "BTC": 0xF7931A, "ETH": 0x627EEA, "BNB": 0xF3BA2F, "SOL": 0x9945FF, "ADA": 0x3CC8C8,
            "XRP": 0x00AAE4, "TRX": 0xEF0027, "LTC": 0xA5A5A5, "DOGE": 0xC2A633, "USDT": 0x26A17B, "USDC": 0x2775CA,
        ]
        let v = hex[asset] ?? 0x888888
        return Color(red: Double(v >> 16 & 0xff) / 255, green: Double(v >> 8 & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }

    static func glyph(_ asset: String) -> String {
        ["BTC": "₿", "ETH": "Ξ", "BNB": "◆", "SOL": "◎", "ADA": "₳", "XRP": "✕", "TRX": "T", "LTC": "Ł", "DOGE": "Ð", "USDT": "$", "USDC": "$"][asset] ?? "•"
    }
}

struct CoinBadge: View {
    let asset: String
    var size: CGFloat = 34

    var body: some View {
        Text(CoinStyle.glyph(asset))
            .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
            .frame(width: size, height: size)
            .background(CoinStyle.color(asset).opacity(0.18))
            .foregroundStyle(CoinStyle.color(asset))
            .clipShape(Circle())
    }
}

struct CoinRow: View {
    @EnvironmentObject private var model: AppModel
    let asset: ExternalAsset

    var body: some View {
        HStack(spacing: 12) {
            CoinBadge(asset: asset.asset)
            VStack(alignment: .leading, spacing: 3) {
                Text(asset.asset)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.text)
                Text(asset.networkLabel)
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            }
            Spacer()
            Group {
                if let balance = model.externalBalances[asset.id] {
                    Text(balance.formatted())
                        .foregroundStyle(balance.isZero ? Brand.muted : Brand.text)
                } else if model.externalProblems[asset.id] != nil {
                    Text("—").foregroundStyle(Brand.muted)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .monospacedDigit()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Brand.muted.opacity(0.6))
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// One coin: its balance, with Send and Receive.
struct CoinDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let asset: ExternalAsset
    @State private var sending = false
    @State private var receiving = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    CoinBadge(asset: asset.asset, size: 56)
                    VStack(spacing: 4) {
                        Text(model.externalBalances[asset.id].map { "\($0.formatted(maxDecimals: 8)) \(asset.asset)" } ?? "…")
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .foregroundStyle(Brand.text)
                            .monospacedDigit()
                        Text(asset.networkLabel).foregroundStyle(Brand.muted)
                        if let problem = model.externalProblems[asset.id] {
                            Text(problem).font(.caption).foregroundStyle(Brand.danger).multilineTextAlignment(.center)
                        }
                    }
                    HStack(spacing: 12) {
                        Button { sending = true } label: { Label("Send", systemImage: "arrow.up.right") }
                            .buttonStyle(PrimaryButtonStyle())
                        Button { receiving = true } label: { Label("Receive", systemImage: "arrow.down.left") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "Your \(asset.asset) address")
                        Text(asset.address)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(Brand.text)
                            .textSelection(.enabled)
                        if let url = asset.explorerURL {
                            Link("View on explorer", destination: url)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Brand.lime)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle(asset.asset)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $receiving) { CoinReceiveView(asset: asset) }
            .sheet(isPresented: $sending) { CoinSendView(asset: asset) }
        }
    }
}


/// A friendly guide in the corner who waves hello: on arrival, now and then, and when tapped.
/// Her raised hand is its own layer, turning at the wrist.
struct WavingBuddy: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wave: Double = 0
    @State private var bob = false
    @State private var greeting = false
    @State private var waving = false

    /// Her wrist, where the hand turns, as a point in the picture.
    private let wrist = UnitPoint(x: 0.175, y: 0.818)

    var body: some View {
        ZStack {
            Image("GirlBody").resizable().scaledToFit()
            Image("GirlHand").resizable().scaledToFit()
                .rotationEffect(.degrees(wave), anchor: wrist)
        }
        .frame(width: 62, height: 48)
        // The picture is cut at her waist: fade that edge rather than show a hard line.
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .offset(y: bob ? -1.5 : 1)
        .overlay(alignment: .leading) {
            if greeting {
                Text("Hi! 👋")
                    .font(.system(.caption, design: .rounded, weight: .heavy))
                    .foregroundStyle(Brand.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Brand.lime, in: Capsule())
                    .fixedSize()
                    .offset(x: -54)
                    .transition(.scale(scale: 0.5, anchor: .trailing).combined(with: .opacity))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            Haptics.tap()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { greeting = true }
            Task {
                await waveHello()
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation(.easeOut(duration: 0.2)) { greeting = false }
            }
        }
        .accessibilityLabel("Hello from Ego")
        .accessibilityAddTraits(.isButton)
        .task {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) { bob = true }
            try? await Task.sleep(for: .seconds(0.6))
            await waveHello()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                await waveHello()
            }
        }
    }

    /// A few turns of the hand at the wrist, then back to rest.
    private func waveHello() async {
        guard !reduceMotion, !waving else { return }
        waving = true
        defer { waving = false }
        for angle in [-16.0, 12, -16, 12, -10, 0] {
            withAnimation(.easeInOut(duration: 0.17)) { wave = angle }
            try? await Task.sleep(for: .seconds(0.17))
        }
    }
}

/// Pages the Wallet screen opens.
enum WalletPage: Hashable {
    case earnings
}
