import EgoKit
import SwiftUI

struct BuyCard: View {
    @State private var open = false
    @State private var config: Buy.Config?

    private var mainnet: Bool { EgoNetwork.current == .mainnet }

    var body: some View {
        Button {
            guard mainnet else { return }
            Haptics.tap()
            open = true
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Label(mainnet ? (config.map { "\($0.tierLabel) price" } ?? "Buy EGOC") : "Opens January 1, 2027", systemImage: "sparkles")
                    .font(.system(.caption, design: .rounded, weight: .heavy))
                    .foregroundStyle(Brand.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Brand.glow, in: Capsule())
                Text(mainnet ? "Buy EGOC" : "Buy opens with the mainnet")
                    .font(.system(.title3, design: .rounded, weight: .heavy))
                    .foregroundStyle(Brand.text)
                if mainnet, let config {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(String(format: "$%.3f", config.priceUsd))
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(Brand.glow)
                        Text("per EGOC").font(.subheadline).foregroundStyle(Brand.muted)
                    }
                } else if !mainnet {
                    Text("On January 1, 2027 you can buy EGOC here and get them in your mainnet wallet right away.")
                        .font(.subheadline).foregroundStyle(Brand.muted)
                }
                if mainnet {
                    HStack {
                        Text("Pay with card or crypto. The coins arrive in your wallet.")
                            .font(.footnote).foregroundStyle(Brand.muted)
                        Spacer()
                        Image(systemName: "arrow.right").foregroundStyle(Brand.lime)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Brand.lime.opacity(0.5), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .task {
            if mainnet, config == nil { config = try? await Buy.config() }
        }
        .sheet(isPresented: $open) { BuyView() }
    }
}

struct BuyView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    enum Method: String, CaseIterable { case card = "Card", crypto = "Crypto" }

    static let coins = ["BTC", "ETH", "USDT", "USDC", "SOL", "BNB", "TRX", "XRP", "LTC", "DOGE"]

    @State private var config: Buy.Config?
    @State private var method = Method.card
    @State private var usdText = ""
    @State private var coin = "ETH"
    @State private var coinText = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var purchases: [Buy.Purchase] = []
    @State private var copied = ""

    private var usd: Double { Double(usdText.replacingOccurrences(of: ",", with: ".")) ?? 0 }
    private var coinAmount: Double { Double(coinText.replacingOccurrences(of: ",", with: ".")) ?? 0 }
    private var egocForUsd: Double {
        guard let price = config?.priceUsd, price > 0 else { return 0 }
        return (usd / price * 100).rounded(.down) / 100
    }

    var body: some View {
        FlowSheet(icon: "sparkles", title: "Buy EGOC", subtitle: "The coins go to \(short(model.address))") {
            if EgoNetwork.current != .mainnet {
                NoteCard(text: Buy.Failure.closed.errorDescription ?? "", icon: "calendar", tint: Brand.warning)
            } else {
                if let config {
                    GlassField(label: "Price now", icon: "dollarsign.circle") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: "$%.3f per EGOC, %@ price", config.priceUsd, config.tierLabel))
                                .font(.system(.body, design: .rounded, weight: .bold)).foregroundStyle(Brand.text)
                            Text("\(Amount.format(UInt64(max(0, config.availableEgoc)) * Amount.unitsPerEgoc, maxDecimals: 0)) EGOC for sale right now")
                                .font(.caption).foregroundStyle(Brand.muted)
                        }
                    }
                    GlassSegments(selection: $method, options: Method.allCases) { $0.rawValue }
                    if method == .card {
                        AmountInput(label: "Dollars", unit: "USD", text: $usdText,
                                    caption: String(format: "From $%.0f to $%.0f", config.minUsd, config.maxUsd),
                                    quickPicks: [("$50", "50"), ("$100", "100"), ("$500", "500")])
                        GlassField(label: "You get about", icon: "arrow.down.circle") {
                            Text("\(String(format: "%.2f", egocForUsd)) EGOC")
                                .font(.system(.body, design: .rounded, weight: .bold)).foregroundStyle(Brand.text)
                        }
                        NoteCard(text: "Checkout runs on Stripe in your browser. Come back here after paying.", icon: "lock.fill")
                    } else {
                        GlassField(label: "Pay with", icon: "bitcoinsign.circle") {
                            Picker("Coin", selection: $coin) {
                                ForEach(BuyView.coins, id: \.self) { Text($0).tag($0) }
                            }
                            .pickerStyle(.menu)
                            .tint(Brand.lime)
                        }
                        AmountInput(label: "Amount", unit: coin, text: $coinText, caption: "Swapped to dollars, then your EGOC are sent at the price then.", quickPicks: [])
                        if !config.crypto {
                            NoteCard(text: "Paying with crypto is not open yet. Use a card for now.", icon: "clock.fill", tint: Brand.warning)
                        }
                    }
                }
                NoteCard(text: "EGOC is new and its price can go down as well as up. Only spend what you can afford to lose.",
                         icon: "exclamationmark.shield.fill", tint: Brand.warning)
            }
            if let problem { ProblemBanner(text: problem) }
            if !purchases.isEmpty { purchaseList }
        } footer: {
            if EgoNetwork.current != .mainnet || config == nil {
                Button("Close") { dismiss() }.buttonStyle(GlowButtonStyle())
            } else if method == .card {
                Button(busy ? "Opening checkout…" : "Pay by card") { Task { await payByCard() } }
                    .buttonStyle(GlowButtonStyle())
                    .disabled(busy || usd < (config?.minUsd ?? 10) || usd > (config?.maxUsd ?? 0) || model.address.isEmpty)
            } else {
                Button(busy ? "Getting the address…" : "Get deposit address") { Task { await payByCrypto() } }
                    .buttonStyle(GlowButtonStyle())
                    .disabled(busy || coinAmount <= 0 || config?.crypto != true || model.address.isEmpty)
            }
        }
        .task { await load() }
    }

    private var purchaseList: some View {
        GlassCard {
            SectionLabel(text: "Your purchases")
            ForEach(purchases) { p in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(Amount.format(p.egocMicro, maxDecimals: 2)) EGOC")
                            .font(.system(.subheadline, design: .rounded, weight: .bold)).foregroundStyle(Brand.text)
                        Spacer()
                        Text(statusText(p.status)).font(.caption.weight(.semibold)).foregroundStyle(statusTint(p.status))
                    }
                    Text(p.method == "card" ? String(format: "Card, $%.2f", p.usd) : "\(p.payCoin) \(p.payAmount)")
                        .font(.caption).foregroundStyle(Brand.muted)
                    if p.method == "crypto", p.status == "pending" {
                        Text("Send exactly \(p.payAmount) \(p.payCoin) to:").font(.caption).foregroundStyle(Brand.muted)
                        copyRow(p.depositAddress)
                        if !p.depositExtraId.isEmpty {
                            Text("With this memo or tag:").font(.caption).foregroundStyle(Brand.muted)
                            copyRow(p.depositExtraId)
                        }
                    }
                    HStack(spacing: 10) {
                        if p.method == "card", p.status == "pending", let url = URL(string: p.checkoutURL) {
                            Button("Open checkout") { openURL(url) }.buttonStyle(OutlineButtonStyle())
                        }
                        if !p.received {
                            Button("Check") { Task { await follow(p) } }.buttonStyle(OutlineButtonStyle()).disabled(busy)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private func copyRow(_ text: String) -> some View {
        Button {
            UIPasteboard.general.string = text
            Haptics.success()
            copied = text
        } label: {
            HStack {
                Text(text).font(.system(.footnote, design: .monospaced)).foregroundStyle(Brand.text).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: copied == text ? "checkmark" : "doc.on.doc").foregroundStyle(Brand.lime)
            }
        }
        .buttonStyle(.plain)
    }

    private func statusText(_ s: String) -> String {
        switch s {
        case "pending": return "Waiting for payment"
        case "paid": return "Paid, sending your coins"
        case "claiming": return "Coins on the way"
        case "received": return "In your wallet"
        case "expired": return "Not paid"
        case "failed": return "Payment failed"
        case "refunded": return "Refunded"
        default: return s
        }
    }

    private func statusTint(_ s: String) -> Color {
        switch s {
        case "received": return Brand.mint
        case "paid", "claiming": return Brand.lime
        case "pending": return Brand.warning
        default: return Brand.muted
        }
    }

    private func short(_ a: String) -> String {
        a.count > 18 ? "\(a.prefix(10))…\(a.suffix(6))" : a
    }

    private func load() async {
        purchases = model.buyBook.all().filter { $0.address == model.address }
        guard EgoNetwork.current == .mainnet else { return }
        do {
            config = try await Buy.config()
        } catch {
            problem = model.message(for: error)
        }
        let now = Int64(Date().timeIntervalSince1970)
        for p in purchases where !p.received && (p.voucher != nil || (p.status == "pending" && now - p.created < 3 * 86_400)) {
            await follow(p, quiet: true)
        }
    }

    private func follow(_ p: Buy.Purchase, quiet: Bool = false) async {
        if !quiet { busy = true }
        defer { if !quiet { busy = false } }
        do {
            _ = try await model.followPurchase(p)
            if !quiet { problem = nil }
        } catch {
            if !quiet { problem = model.message(for: error) }
        }
        purchases = model.buyBook.all().filter { $0.address == model.address }
    }

    private func payByCard() async {
        busy = true
        defer { busy = false }
        do {
            let p = try await Buy.card(usd: usd, address: model.address)
            model.buyBook.save(p)
            purchases = model.buyBook.all().filter { $0.address == model.address }
            problem = nil
            if let url = URL(string: p.checkoutURL) { openURL(url) }
        } catch {
            problem = model.message(for: error)
        }
    }

    private func payByCrypto() async {
        busy = true
        defer { busy = false }
        do {
            let p = try await Buy.crypto(coin: coin, amount: coinAmount, address: model.address)
            model.buyBook.save(p)
            purchases = model.buyBook.all().filter { $0.address == model.address }
            problem = nil
        } catch {
            problem = model.message(for: error)
        }
    }
}
