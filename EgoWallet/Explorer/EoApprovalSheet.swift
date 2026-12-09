import EgoKit
import SwiftUI

struct EoApprovalSheet: View {
    let request: EoApproval
    let onAnswer: (Bool) -> Void

    @State private var armed = false
    @State private var answered = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                switch request.kind {
                case .send(let details): sendBody(details)
                case .share: shareBody
                }
                buttons
            }
            .padding(22)
        }
        .background(Brand.ink.ignoresSafeArea())
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            armed = true
        }
    }

    private var isSend: Bool {
        if case .send = request.kind { return true }
        return false
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(String(request.site.prefix(1)).uppercased())
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(Brand.ink)
                .frame(width: 48, height: 48)
                .background(Brand.glow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("\(request.site).eo")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(Brand.text)
                Text(isSend ? "wants to send a contract transaction" : "wants to see your Ego address")
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
                if let security = request.security {
                    Label(security.label, systemImage: security.icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(security.tint)
                }
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Brand.muted)
    }

    private func mono(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(Brand.text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func arguments(_ args: ContractArgs) -> some View {
        if let text = args.text {
            let parts = ContractCalls.view(of: text)
            if !parts.rest.isEmpty || parts.fingerprints.isEmpty {
                mono(parts.fingerprints.isEmpty ? args.shown : "\"\(parts.rest)\"")
            }
            ForEach(Array(parts.fingerprints.enumerated()), id: \.offset) { i, fp in
                VStack(alignment: .leading, spacing: 4) {
                    Text(parts.fingerprints.count > 1 ? "Fingerprint \(i + 1)" : "Fingerprint")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Brand.muted)
                    mono(fp)
                }
            }
        } else {
            mono(args.shown.isEmpty ? "none" : args.shown)
        }
    }

    private func row<V: View>(_ title: String, @ViewBuilder value: () -> V) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Brand.muted)
            Spacer(minLength: 16)
            value()
        }
        .font(.subheadline)
        .padding(.vertical, 10)
    }

    private func sendBody(_ d: EoSendDetails) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                label("Function")
                Text("\(d.function)()")
                    .font(.system(.title3, design: .monospaced, weight: .semibold))
                    .foregroundStyle(Brand.mint)
                label("Arguments").padding(.top, 6)
                arguments(d.args)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(spacing: 0) {
                row("Contract") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(ExplorerSecurity.short(d.contract))
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(Brand.text)
                        Text(d.own ? "this site's own contract" : "another contract")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(d.own ? Brand.mint : Brand.danger)
                    }
                }
                Divider().overlay(Brand.line)
                row("Fee") {
                    Text("\(Amount.format(d.fee)) EGOC").fontWeight(.semibold).foregroundStyle(Brand.text)
                }
                Divider().overlay(Brand.line)
                row("From") {
                    Text(ExplorerSecurity.short(request.address))
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(Brand.text)
                }
                Divider().overlay(Brand.line)
                row("Balance after") {
                    if let balance = d.balance {
                        Text(balance >= d.fee ? "\(Amount.format(balance - d.fee, maxDecimals: 4)) EGOC" : "not enough")
                            .foregroundStyle(balance >= d.fee ? Brand.text : Brand.danger)
                    } else {
                        Text("unknown").foregroundStyle(Brand.muted)
                    }
                }
            }
            .padding(.horizontal, 16)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            if !d.own {
                NoteCard(text: "This isn't the contract \(request.site).eo names as its own. Only approve if you trust the site.",
                         icon: "exclamationmark.octagon.fill", tint: Brand.danger)
            }
            if let balance = d.balance, balance < d.fee {
                NoteCard(text: "Your balance may be too low for the fee.", icon: "exclamationmark.triangle.fill", tint: Brand.danger)
            }
            Text("Every Ego node runs this call and the result is public. A sent transaction can't be undone. Face ID or your passcode is asked next.")
                .font(.footnote)
                .foregroundStyle(Brand.muted)
        }
    }

    private var shareBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                label("Your Ego address")
                mono(request.address)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 10) {
                point(true, "Show your address and read contracts as you")
                point(false, "Your address is public on the Ego chain")
                point(false, "Contract transactions still ask you every time, with Face ID")
            }
        }
    }

    private func point(_ good: Bool, _ text: String) -> some View {
        Label {
            Text(text).foregroundStyle(Brand.text)
        } icon: {
            Image(systemName: good ? "checkmark" : "info.circle")
                .foregroundStyle(good ? Brand.emerald : Brand.muted)
        }
        .font(.subheadline)
    }

    private var buttons: some View {
        let no: String = isSend ? "Reject" : "Don't allow"
        let yes: String = isSend ? "Approve · \(Amount.format(ContractCalls.fee)) EGOC" : "Allow"
        return HStack(spacing: 12) {
            Button(no) { answer(false) }
                .buttonStyle(SecondaryButtonStyle())
            Button(yes) { answer(true) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!armed || answered)
                .opacity(armed && !answered ? 1 : 0.5)
        }
        .padding(.top, 4)
    }

    private func answer(_ ok: Bool) {
        guard !answered else { return }
        answered = true
        onAnswer(ok)
    }
}
