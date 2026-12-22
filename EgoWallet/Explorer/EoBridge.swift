import EgoKit
import Foundation
import UIKit
@preconcurrency import WebKit

struct EoBridgeProblem: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

struct EoSendDetails: Equatable {
    let function: String
    let args: ContractArgs
    let contract: String
    let own: Bool
    let fee: UInt64
    let balance: UInt64?
}

struct EoApproval: Identifiable {
    enum Kind {
        case send(EoSendDetails)
        case share
    }

    let id = UUID()
    let site: String
    let address: String
    let security: ExplorerSecurity?
    let kind: Kind
    let page: Int
}

enum EoConsent {
    private static func key(_ address: String) -> String { "ego.eo.shared.\(address)" }

    static func allowed(_ site: String, address: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key(address)) ?? []).contains(site)
    }

    static func allow(_ site: String, address: String) {
        var list = UserDefaults.standard.stringArray(forKey: key(address)) ?? []
        guard !list.contains(site) else { return }
        list.append(site)
        UserDefaults.standard.set(list, forKey: key(address))
    }
}

@MainActor
final class EoBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let handlerName = "ego"

    weak var model: ExplorerModel?
    private var prompts = SiteRateLimit(limit: 10, window: 60)
    private var reads = SiteRateLimit(limit: 120, window: 60)
    private var busy = false
    private var sentFrom = Set<String>()

    static var script: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        Task { @MainActor in
            do {
                let value = try await self.handle(message)
                replyHandler(value, nil)
            } catch {
                replyHandler(nil, self.text(for: error))
            }
        }
    }

    private func text(for error: Error) -> String {
        if case VaultError.cancelled = error { return "You declined the transaction." }
        if let app = model?.app { return app.message(for: error) }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func handle(_ message: WKScriptMessage) async throws -> Any {
        guard let model, let app = model.app, let webView = message.webView, webView === model.webView else {
            throw EoBridgeProblem("This page is closed.")
        }
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, let url = webView.url, url.scheme == EoSites.scheme,
              let site = url.host.flatMap(EoSites.name(from:)), origin.protocol == EoSites.scheme, origin.host == site
        else {
            throw EoBridgeProblem("window.ego works on .eo sites only.")
        }
        guard let body = message.body as? [String: Any], let op = body["op"] as? String else {
            throw EoBridgeProblem("Unknown ego call.")
        }
        let page = model.page
        switch op {
        case "app":
            try limitRead(site)
            let contract = try? await siteContract(site, app)
            let answer: [String: Any] = ["site": "\(site).eo", "contract": contract.map { $0 as Any } ?? NSNull()]
            return answer
        case "account":
            return try await account(site, app: app, model: model, page: page)
        case "c.read", "c.activity", "c.state":
            try limitRead(site)
            let contract = try await contractFor(site, wanted: body["contract"] as? String, app: app)
            return try await read(op, body, contract: contract, app: app)
        case "c.send":
            return try await send(body, site: site, app: app, model: model, page: page)
        default:
            throw EoBridgeProblem("Unknown ego call.")
        }
    }

    private func limitRead(_ site: String) throws {
        guard reads.allow(site) else { throw EoBridgeProblem("This site is asking too often. Wait a minute and try again.") }
    }

    private func claimPrompt(_ site: String, model: ExplorerModel, page: Int) throws {
        guard !busy, model.approval == nil else { throw EoBridgeProblem("This site is already waiting for your answer.") }
        guard model.canPrompt(page) else { throw EoBridgeProblem("This page isn't on screen, so it can't ask you anything.") }
        guard prompts.allow(site) else { throw EoBridgeProblem("This site asked too often. Wait a minute and try again.") }
        busy = true
    }

    func siteContract(_ site: String, _ app: AppModel) async throws -> String {
        let gateways = await app.gatewayCandidates()
        let (manifest, _) = try await EoSiteLoader.shared.site(site, gateways: gateways)
        guard let file = manifest.files.first(where: { $0.path == ContractCalls.appFile }) else {
            throw EoBridgeProblem("\(site).eo has no ego-app.json, so it isn't linked to a contract.")
        }
        let data = try await EoSiteLoader.shared.file(site, file, gateways: gateways)
        guard let contract = ContractCalls.appContract(from: data) else {
            throw EoBridgeProblem("ego-app.json needs \"contract\" set to the address of a deployed contract.")
        }
        return contract
    }

    private func contractFor(_ site: String, wanted: String?, app: AppModel) async throws -> String {
        let wanted = (wanted ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if wanted.isEmpty { return try await siteContract(site, app) }
        guard ContractCalls.isContractAddress(wanted) else { throw EoBridgeProblem("That is not a contract address.") }
        return wanted
    }

    private func function(_ raw: Any?) throws -> String {
        let entry = (raw as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else { throw EoBridgeProblem("Say which function to call.") }
        guard ContractCalls.isFunctionName(entry) else { throw ContractCallError.badFunction }
        return entry
    }

    private func arguments(_ body: [String: Any]) throws -> ContractArgs {
        let args = body["args"] as? [String: Any]
        return try ContractCalls.decode(kind: args?["t"] as? String, value: args?["v"])
    }

    private func read(_ op: String, _ body: [String: Any], contract: String, app: AppModel) async throws -> Any {
        switch op {
        case "c.read":
            let entry = try function(body["entry"])
            let args = try arguments(body)
            let caller = app.address
            let result = try await app.perform { try await $0.contractQuery(contract: contract, entrypoint: entry, caller: caller, argsHex: args.hex) }
            guard result.success else { throw EoBridgeProblem(result.error ?? "The read failed.") }
            return ["value": String(result.value), "raw": result.returnHex]
        case "c.activity":
            let limit = (body["limit"] as? NSNumber)?.intValue ?? 100
            let list = try await app.perform { try await $0.contractActivity(contract: contract, limit: limit) }
            return list.any
        default:
            let key = body["key"] as? String ?? ""
            let prefix = body["prefix"] as? String ?? ""
            let value = try await app.perform { try await $0.contractState(contract: contract, prefix: prefix, key: key) }
            return value.map { $0 as Any } ?? NSNull()
        }
    }

    private func account(_ site: String, app: AppModel, model: ExplorerModel, page: Int) async throws -> Any {
        let address = app.address
        guard !address.isEmpty else { throw EoBridgeProblem("Open a wallet first.") }
        if EoConsent.allowed(site, address: address) || sentFrom.contains(site) { return address }
        try claimPrompt(site, model: model, page: page)
        defer { busy = false }
        let ok = await model.ask(EoApproval(site: site, address: address, security: model.security, kind: .share, page: page))
        guard ok else { throw EoBridgeProblem("You didn't share your address with this site.") }
        EoConsent.allow(site, address: address)
        return address
    }

    private func send(_ body: [String: Any], site: String, app: AppModel, model: ExplorerModel, page: Int) async throws -> Any {
        try claimPrompt(site, model: model, page: page)
        defer {
            busy = false
            model.status = nil
        }
        let args = try arguments(body)
        let entry = try function(body["entry"])
        let address = app.address
        guard !address.isEmpty else { throw EoBridgeProblem("Open a wallet first.") }
        let wanted = (body["contract"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let contract = try await contractFor(site, wanted: wanted, app: app)
        let own: Bool
        if wanted.isEmpty {
            own = true
        } else {
            own = (try? await siteContract(site, app)) == contract
        }
        let dry = try await app.perform { try await $0.contractQuery(contract: contract, entrypoint: entry, caller: address, argsHex: args.hex) }
        guard dry.success else {
            throw EoBridgeProblem("This call would fail, so it was not sent: \(dry.error ?? "unknown error")")
        }
        let fresh = try? await app.perform { try await $0.balance(of: address).uegoc }
        let details = EoSendDetails(function: entry, args: args, contract: contract, own: own, fee: ContractCalls.fee, balance: fresh ?? app.balance)
        guard model.canPrompt(page) else { throw EoBridgeProblem("This page isn't on screen, so it can't ask you anything.") }
        let ok = await model.ask(EoApproval(site: site, address: address, security: model.security, kind: .send(details), page: page))
        guard ok else { throw EoBridgeProblem("You declined the transaction.") }
        let key = try await app.contractSigningKey(reason: "Send \(entry)() for \(site).eo")
        model.status = "Sending \(entry)()…"
        let info = try await app.perform { try await $0.nonce(of: address) }
        let tx = try Transactions.contractCall(key: key, contract: contract, entrypoint: entry, argsHex: args.hex, nonce: info.next)
        model.status = "Waiting for a second gateway to see it…"
        let sent = try await app.submitContractCall(tx)
        sentFrom.insert(site)
        return ["txHash": sent.hash, "status": sent.confirmed ? "confirmed" : "pending"]
    }

    static let source = #"""
    (() => {
      if (location.protocol !== 'eo:' || window.top !== window || Object.prototype.hasOwnProperty.call(window, 'ego')) return;
      const handlers = window.webkit && window.webkit.messageHandlers;
      const handler = handlers && handlers.ego;
      if (!handler) return;
      const post = handler.postMessage.bind(handler);
      const assign = Object.assign;
      const call = (op, args) =>
        post(assign({ op }, args)).then(
          (v) => v,
          (e) => {
            throw new Error(e && e.message ? e.message : String(e));
          }
        );
      const name = (v, what) => {
        if (typeof v !== 'string' || !v) throw new TypeError(what + ' must be a non-empty string');
        return v;
      };
      const encodeArgs = (a) => {
        if (a === undefined || a === null || a === '') return { t: 'none' };
        if (typeof a === 'string') return { t: 'text', v: a };
        if (typeof a === 'number' || typeof a === 'bigint') return { t: 'u64', v: [String(a)] };
        if (Array.isArray(a)) return { t: 'u64', v: a.map((x) => String(x)) };
        if (typeof a === 'object' && typeof a.hex === 'string') return { t: 'hex', v: a.hex };
        throw new TypeError('Arguments must be text, a number, a list of numbers, or { hex: "…" }');
      };
      const pick = (opts) => (opts && typeof opts.contract === 'string' ? opts.contract : '');
      let appContract = '';
      const api = {
        version: 1,
        get contract() {
          return appContract;
        },
        app: () =>
          call('app', {}).then((a) => {
            if (a && a.contract) appContract = a.contract;
            return a;
          }),
        account: () => call('account', {}),
        read: (fn, args, opts) => call('c.read', { entry: name(fn, 'function'), args: encodeArgs(args), contract: pick(opts) }),
        send: (fn, args, opts) => call('c.send', { entry: name(fn, 'function'), args: encodeArgs(args), contract: pick(opts) }),
        activity: (limit, opts) => call('c.activity', { limit: Math.max(1, Math.min(1000, Number(limit) || 100)), contract: pick(opts) }),
        state: (key, prefix, opts) => call('c.state', { key: key || '', prefix: prefix || '', contract: pick(opts) }),
      };
      Object.defineProperty(window, 'ego', { value: Object.freeze(api), writable: false, configurable: false, enumerable: false });
    })();
    """#
}

extension AppModel {
    func contractSigningKey(reason: String) async throws -> EgoKey {
        let context = try await vault.authenticate(reason: reason)
        let seed = try await vault.readSeed(reason: reason, context: context)
        let key = try EgoKey(seed: seed)
        guard key.address == address else { throw WalletError.locked }
        return key
    }

    func submitContractCall(_ tx: SignedTransaction, tries: Int = 15, every: Duration = .seconds(3)) async throws -> (hash: String, confirmed: Bool) {
        guard online else { throw WalletError.offline }
        let all = await gatewayCandidates()
        guard !all.isEmpty else { throw WalletError.offline }
        var acceptedBy: URL?
        var firstError: Error?
        for client in all.prefix(3) {
            do {
                _ = try await client.submit(tx)
                acceptedBy = client.gateway.endpoint
                break
            } catch {
                if firstError == nil { firstError = error }
                if case GatewayError.rpc(let code, _) = error, code != AppModel.notHere { break }
            }
        }
        guard acceptedBy != nil else { throw firstError ?? WalletError.offline }
        let others = all.filter { $0.gateway.endpoint != acceptedBy }.prefix(2)
        for attempt in 0..<tries where !others.isEmpty {
            for client in others {
                if (try? await client.isConfirmed(hash: tx.hash)) == true {
                    Task { await refresh() }
                    return (tx.hash, true)
                }
            }
            if attempt < tries - 1 { try? await Task.sleep(for: every) }
        }
        Task { await refresh() }
        return (tx.hash, false)
    }
}
