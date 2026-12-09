import EgoKit
import SwiftUI
import UIKit
import WebKit

enum EoProblem: LocalizedError {
    case offline
    case switchedOff
    case noOwner(String)
    case disagree(String)
    case unverified(String)

    var errorDescription: String? {
        switch self {
        case .offline: "This iPhone can't reach an Ego Desktop gateway right now."
        case .switchedOff: "The gateway's Ego Desktop doesn't open .eo sites yet. It needs an update."
        case .noOwner(let name): "Nobody owns \(name).eo on the Ego chain right now."
        case .disagree(let name): "Two gateways disagree about who owns \(name).eo, so it isn't shown."
        case .unverified(let name): "\(name).eo came back without a valid owner signature, so it isn't shown."
        }
    }
}

struct EoSiteInfo: Equatable {
    let name: String
    let owner: String
    let checkedBy: Int
    let quantumSigned: Bool
    let fileCount: Int
}

actor EoSiteLoader {
    static let shared = EoSiteLoader()

    private struct Held {
        let manifest: EoManifest
        let info: EoSiteInfo
        let at: Date
    }

    private var held: [String: Held] = [:]
    private let maxCacheBytes: Int64 = 200 * 1024 * 1024
    private let maxAge: TimeInterval = 14 * 86_400
    private let fresh: TimeInterval = 600

    private var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("eo-files", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func slow(_ c: GatewayClient) -> GatewayClient {
        GatewayClient(gateway: c.gateway, timeout: 30)
    }

    func forget(_ name: String) {
        held[name] = nil
    }

    func site(_ name: String, gateways: [GatewayClient]) async throws -> (EoManifest, EoSiteInfo) {
        if let h = held[name], Date().timeIntervalSince(h.at) < fresh { return (h.manifest, h.info) }
        guard !gateways.isEmpty else { throw EoProblem.offline }
        var owners: [String?] = []
        var lastError: Error = EoProblem.offline
        for c in gateways.prefix(4) where owners.count < 2 {
            do {
                let answer: EoNameAnswer = try await c.call("eo.name", ["name": name])
                guard answer.switchedOn else { throw EoProblem.switchedOff }
                owners.append(answer.owner)
            } catch EoProblem.switchedOff {
                throw EoProblem.switchedOff
            } catch {
                lastError = error
            }
        }
        guard let first = owners.first else { throw lastError }
        guard let owner = first else { throw EoProblem.noOwner(name) }
        if owners.count > 1, owners[1] != owner { throw EoProblem.disagree(name) }
        for c in gateways.prefix(4) {
            do {
                let answer: EoSiteAnswer = try await slow(c).call("eo.site", ["name": name])
                guard answer.owner == owner, EoSites.verify(answer.manifest, name: name, owner: owner) else {
                    lastError = EoProblem.unverified(name)
                    continue
                }
                let info = EoSiteInfo(name: name, owner: owner, checkedBy: owners.count, quantumSigned: answer.manifest.hasDilithium, fileCount: answer.manifest.files.count)
                held[name] = Held(manifest: answer.manifest, info: info, at: Date())
                return (answer.manifest, info)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    func file(_ name: String, _ f: EoSiteFile, gateways: [GatewayClient]) async throws -> Data {
        let path = dir.appendingPathComponent(f.cid)
        if let d = try? Data(contentsOf: path), d.count == Int(f.size), EoSites.cid(of: [UInt8](d)) == f.cid {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
            return d
        }
        var lastError: Error = EoProblem.offline
        for c in gateways.prefix(4) {
            do {
                let client = slow(c)
                var out = Data()
                var offset: UInt64 = 0
                while true {
                    let chunk: EoFileChunk = try await client.call("eo.file", EoFileParams(name: name, cid: f.cid, offset: offset))
                    guard chunk.offset == offset, let bytes = Data(base64Encoded: chunk.dataB64) else { throw EoProblem.unverified(name) }
                    out.append(bytes)
                    offset += UInt64(bytes.count)
                    if chunk.done || bytes.isEmpty || UInt64(out.count) > EoSites.maxFileBytes { break }
                }
                guard out.count == Int(f.size), EoSites.cid(of: [UInt8](out)) == f.cid else {
                    lastError = EoProblem.unverified(name)
                    continue
                }
                try? out.write(to: path, options: .atomic)
                prune()
                return out
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func prune() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, date: Date, size: Int64)] = items.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return nil }
            return (u, v.contentModificationDate ?? .distantPast, Int64(v.fileSize ?? 0))
        }
        entries.sort { $0.date > $1.date }
        let cutoff = Date().addingTimeInterval(-maxAge)
        var total: Int64 = 0
        for e in entries {
            total += e.size
            if e.date < cutoff || total > maxCacheBytes { try? fm.removeItem(at: e.url) }
        }
    }
}

@MainActor
final class EoSchemeHandler: NSObject, WKURLSchemeHandler {
    var gateways: () async -> [GatewayClient] = { [] }
    var onSite: (EoSiteInfo) -> Void = { _ in }
    var onProblem: () -> Void = {}
    private var live = Set<ObjectIdentifier>()

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        live.insert(id)
        guard let url = task.request.url, let name = url.host.flatMap(EoSites.name(from:)) else {
            answer(task, id, status: 400, mime: "text/html", body: Self.page(title: "Not a .eo address", text: "This address can't be opened."))
            return
        }
        let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path
        let isPage = task.request.mainDocumentURL == url
        Task { [weak self] in
            guard let self else { return }
            do {
                let found = await self.gateways()
                let (manifest, info) = try await EoSiteLoader.shared.site(name, gateways: found)
                if isPage { self.onSite(info) }
                guard let file = EoSites.lookup(manifest, path: raw) else {
                    self.answer(task, id, status: 404, mime: "text/html", body: Self.page(title: "Not found", text: "\(raw) is not part of \(name).eo."))
                    return
                }
                let data = try await EoSiteLoader.shared.file(name, file, gateways: found)
                self.answer(task, id, status: 200, mime: EoSites.mime(for: file), body: data)
            } catch {
                if isPage { self.onProblem() }
                self.answer(task, id, status: 502, mime: "text/html", body: Self.page(title: "\(name).eo", text: error.localizedDescription))
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        live.remove(ObjectIdentifier(task))
    }

    private func answer(_ task: any WKURLSchemeTask, _ id: ObjectIdentifier, status: Int, mime: String, body: Data) {
        guard live.remove(id) != nil, let url = task.request.url else { return }
        let headers = [
            "Content-Type": mime,
            "Content-Length": "\(body.count)",
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-cache",
        ]
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        task.didReceive(response)
        task.didReceive(body)
        task.didFinish()
    }

    static func page(title: String, text: String) -> Data {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        let html = """
        <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>\(esc(title))</title>
        <body style="margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#05070c;color:#f5f8fc;font:16px -apple-system,system-ui,sans-serif">
        <div style="max-width:420px;padding:28px;text-align:center"><h2 style="margin:0 0 10px">\(esc(title))</h2><p style="color:#9aa6ba;line-height:1.5">\(esc(text))</p></div></body>
        """
        return Data(html.utf8)
    }
}

enum ExplorerSecurity: Equatable {
    case checking
    case eo(EoSiteInfo)
    case secure(String)
    case mixed(String)

    var label: String {
        switch self {
        case .checking: "Checking"
        case .eo(let info): info.checkedBy > 1 ? "Verified" : "Checked once"
        case .secure: "Secure"
        case .mixed: "Partly secure"
        }
    }

    var icon: String {
        switch self {
        case .checking: "shield"
        case .eo: "checkmark.shield.fill"
        case .secure: "lock.fill"
        case .mixed: "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .checking: Brand.muted
        case .eo(let info): info.checkedBy > 1 ? Brand.lime : Brand.amber
        case .secure: Brand.emerald
        case .mixed: Brand.amber
        }
    }

    var title: String {
        switch self {
        case .checking: "Checking this site"
        case .eo(let info): "\(info.name).eo, verified on this iPhone"
        case .secure(let host), .mixed(let host): host
        }
    }

    var lines: [String] {
        switch self {
        case .checking:
            return ["Checking who owns this site and its signature…"]
        case .eo(let info):
            var out = ["It comes from the Ego computers that keep it, through Ego Desktop gateways, not from a web server."]
            out.append(info.checkedBy > 1
                ? "Two gateways agree that \(Self.short(info.owner)) owns \(info.name).eo on the Ego chain."
                : "Only one gateway could be asked who owns \(info.name).eo.")
            out.append("This iPhone checked the owner's Ed25519 signature on the file list, and every file's fingerprint (BLAKE2s) before showing it.")
            out.append(info.quantumSigned
                ? "The file list also carries the owner's Dilithium (post-quantum) signature, which the Ego Desktop gateway checked."
                : "The file list has no post-quantum signature yet. It gets one when the owner updates Ego Desktop.")
            out.append("The link to the gateway is encrypted and pinned to its certificate.")
            return out
        case .secure(let host):
            return ["The connection to \(host) is encrypted with HTTPS (TLS).", "Its certificate was checked, so this really is \(host)."]
        case .mixed(let host):
            return ["The connection to \(host) is encrypted, but some parts of this page are not.", "Don't type passwords or card numbers here."]
        }
    }

    static func short(_ a: String) -> String {
        a.count > 20 ? "\(a.prefix(12))…\(a.suffix(6))" : a
    }
}

struct ExplorerFile: Identifiable {
    let url: URL
    var id: URL { url }
}

@MainActor
final class ExplorerModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var address = ""
    @Published var shownURL: URL?
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var progress: Double = 0
    @Published var loading = false
    @Published var site: EoSiteInfo?
    @Published var problem: String?
    @Published var approval: EoApproval?
    @Published var status: String?
    @Published var shareFile: ExplorerFile?
    @Published var showSecurity = false
    @Published var notice: String?
    let webView: WKWebView
    weak var app: AppModel?
    var visible = false
    private(set) var page = 0
    private let handler: EoSchemeHandler
    private let bridge: EoBridge
    private var watchers: [NSKeyValueObservation] = []
    private var waiting: CheckedContinuation<Bool, Never>?
    private var downloads: [ObjectIdentifier: URL] = [:]
    private static let promptSeconds: UInt64 = 300

    override init() {
        let handler = EoSchemeHandler()
        let bridge = EoBridge()
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(handler, forURLScheme: EoSites.scheme)
        config.userContentController.addUserScript(EoBridge.script)
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: EoBridge.handlerName)
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = false
        view.isOpaque = false
        view.backgroundColor = UIColor(Brand.ink)
        view.scrollView.backgroundColor = UIColor(Brand.ink)
        view.scrollView.keyboardDismissMode = .interactive
        self.handler = handler
        self.bridge = bridge
        self.webView = view
        super.init()
        bridge.model = self
        view.navigationDelegate = self
        view.uiDelegate = self
        handler.gateways = { [weak self] in await self?.app?.gatewayCandidates() ?? [] }
        handler.onSite = { [weak self] info in self?.site = info }
        handler.onProblem = { [weak self] in self?.site = nil }
        watchers = [
            view.observe(\.url) { [weak self] _, _ in Task { @MainActor in self?.sync() } },
            view.observe(\.canGoBack) { [weak self] _, _ in Task { @MainActor in self?.sync() } },
            view.observe(\.canGoForward) { [weak self] _, _ in Task { @MainActor in self?.sync() } },
            view.observe(\.isLoading) { [weak self] _, _ in Task { @MainActor in self?.sync() } },
            view.observe(\.estimatedProgress) { [weak self] _, _ in Task { @MainActor in self?.sync() } },
        ]
    }

    var security: ExplorerSecurity? {
        guard let url = shownURL else { return nil }
        if url.scheme == EoSites.scheme { return site.map(ExplorerSecurity.eo) ?? .checking }
        guard url.scheme == "https", let host = url.host else { return nil }
        return webView.hasOnlySecureContent ? .secure(host) : .mixed(host)
    }

    func canPrompt(_ page: Int) -> Bool {
        visible && page == self.page && approval == nil && !showSecurity && shareFile == nil
            && UIApplication.shared.applicationState == .active && shownURL?.scheme == EoSites.scheme
    }

    func ask(_ request: EoApproval) async -> Bool {
        guard canPrompt(request.page), waiting == nil else { return false }
        let id = request.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.promptSeconds * 1_000_000_000)
            if self?.approval?.id == id { self?.answer(false) }
        }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            approval = request
        }
    }

    func answer(_ ok: Bool) {
        let continuation = waiting
        waiting = nil
        approval = nil
        continuation?.resume(returning: ok)
    }

    func hidden() {
        visible = false
        answer(false)
    }

    func go(_ input: String) {
        guard let target = EoSites.target(for: input) else { return }
        problem = nil
        switch target {
        case .eo(let name, let path):
            if let url = EoSites.url(name: name, path: path) {
                site = nil
                webView.load(URLRequest(url: url))
            }
        case .web(let url):
            webView.load(URLRequest(url: url))
        }
    }

    func reload() {
        guard let url = webView.url else {
            go(address)
            return
        }
        if url.scheme == EoSites.scheme, let host = url.host {
            Task {
                await EoSiteLoader.shared.forget(host)
                self.webView.reload()
            }
        } else {
            webView.reload()
        }
    }

    func stop() {
        webView.stopLoading()
    }

    func home() {
        webView.stopLoading()
        if let blank = URL(string: "about:blank") { webView.load(URLRequest(url: blank)) }
        shownURL = nil
        address = ""
        site = nil
        problem = nil
    }

    private func sync() {
        let url = webView.url
        shownURL = url?.absoluteString == "about:blank" ? nil : url
        address = EoSites.display(shownURL)
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        loading = webView.isLoading
        progress = webView.estimatedProgress
        if shownURL?.scheme != EoSites.scheme { site = nil }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        switch scheme {
        case EoSites.scheme, "https", "about", "blob", "data":
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                return .cancel
            }
            return .allow
        case "http":
            if let host = url.host?.lowercased(), host.hasSuffix(".eo"), let name = EoSites.name(from: host),
               let eo = EoSites.url(name: name, path: URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/") {
                webView.load(URLRequest(url: eo))
            } else {
                var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
                parts?.scheme = "https"
                if let secure = parts?.url { webView.load(URLRequest(url: secure)) }
            }
            return .cancel
        default:
            _ = await UIApplication.shared.open(url)
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("eo-downloads", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            completionHandler(nil)
            return
        }
        let target = folder.appendingPathComponent(Self.safeFileName(suggestedFilename))
        downloads[ObjectIdentifier(download)] = target
        completionHandler(target)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        if approval == nil && !showSecurity {
            shareFile = ExplorerFile(url: url)
        } else {
            show("The download finished while another window was open. Download it again to save it.")
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        show("The download didn't finish: \(error.localizedDescription)")
    }

    func show(_ text: String) {
        notice = text
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.notice == text { self?.notice = nil }
        }
    }

    static func safeFileName(_ raw: String) -> String {
        let last = (raw as NSString).lastPathComponent
        let cleaned = String(last.unicodeScalars.filter { !CharacterSet(charactersIn: "/\\:\0").contains($0) && !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = cleaned.hasPrefix(".") || cleaned.isEmpty ? "download" + cleaned : cleaned
        return String(name.suffix(120))
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        page += 1
        answer(false)
        problem = nil
        sync()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sync()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        problem = error.localizedDescription
        sync()
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(message, cancel: false)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(message, cancel: true)
    }

    private func ask(_ message: String, cancel: Bool) async -> Bool {
        await withCheckedContinuation { done in
            guard let top = Self.topController() else {
                done.resume(returning: false)
                return
            }
            let alert = UIAlertController(title: EoSites.display(shownURL), message: message, preferredStyle: .alert)
            if cancel { alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: false) }) }
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume(returning: true) })
            top.present(alert, animated: true)
        }
    }

    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

struct ExplorerWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct ExplorerView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model = ExplorerModel()
    @FocusState private var typing: Bool

    private let suggestions = ["egoblockchain.com", "wikipedia.org", "github.com"]

    var body: some View {
        VStack(spacing: 0) {
            bar
            ZStack(alignment: .top) {
                ExplorerWebView(webView: model.webView)
                    .opacity(model.shownURL == nil ? 0 : 1)
                if model.shownURL == nil { start }
                if model.loading {
                    ProgressView(value: model.progress)
                        .tint(Brand.coral)
                        .scaleEffect(x: 1, y: 0.6, anchor: .top)
                }
            }
            .overlay(alignment: .bottom) { banner }
        }
        .background(Brand.ink.ignoresSafeArea())
        .onAppear {
            model.app = app
            model.visible = true
        }
        .onDisappear { model.hidden() }
        .sheet(isPresented: $model.showSecurity) {
            if let security = model.security { SecuritySheet(security: security).presentationDetents([.medium, .large]) }
        }
        .sheet(item: $model.approval, onDismiss: { model.answer(false) }) { request in
            EoApprovalSheet(request: request) { model.answer($0) }
                .presentationDetents([.large])
        }
        .sheet(item: $model.shareFile) { file in
            ExplorerShareSheet(items: [file.url])
        }
    }

    @ViewBuilder
    private var banner: some View {
        if let text = model.status ?? model.notice {
            HStack(spacing: 10) {
                if model.status != nil { ProgressView().tint(Brand.lime) }
                Text(text)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Brand.text)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Brand.raised, in: Capsule())
            .overlay(Capsule().stroke(Brand.line))
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!model.canGoBack)
            Button { model.webView.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!model.canGoForward)
            HStack(spacing: 6) {
                if let security = model.security, !typing {
                    Button { model.showSecurity = true } label: {
                        Image(systemName: security.icon)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(security.tint)
                    }
                    .accessibilityLabel(security.label)
                }
                TextField("Search, .eo name or address", text: $model.address)
                    .font(.system(.subheadline, design: .rounded))
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($typing)
                    .onSubmit { model.go(model.address) }
                if typing && !model.address.isEmpty {
                    Button { model.address = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Brand.muted) }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Brand.card, in: Capsule())
            .overlay(Capsule().stroke(typing ? Brand.coral.opacity(0.6) : Brand.line, lineWidth: 1))
            Button { model.loading ? model.stop() : model.reload() } label: {
                Image(systemName: model.loading ? "xmark" : "arrow.clockwise")
            }
            .disabled(model.shownURL == nil && model.address.isEmpty)
            Button { model.home() } label: { Image(systemName: "house") }
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(Brand.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Brand.ink)
    }

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageTitle("Explorer", subtitle: "Open .eo sites and the web")
                if let problem = model.problem { ProblemBanner(text: problem) }
                VStack(alignment: .leading, spacing: 10) {
                    Label(".eo sites", systemImage: "checkmark.shield.fill")
                        .font(.system(.headline, design: .rounded))
                        .foregroundStyle(Brand.lime)
                    Text("Type a name like myshop.eo. The site comes from the Ego computers that keep it, and this iPhone checks the owner's signature and every file before showing it.")
                        .font(.subheadline)
                        .foregroundStyle(Brand.muted)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Brand.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 10) {
                    Text("Try")
                        .font(.system(.caption, design: .rounded, weight: .heavy))
                        .foregroundStyle(Brand.muted)
                    ForEach(suggestions, id: \.self) { s in
                        Button {
                            model.address = s
                            model.go(s)
                        } label: {
                            HStack {
                                Image(systemName: "globe").foregroundStyle(Brand.coral)
                                Text(s).foregroundStyle(Brand.text)
                                Spacer()
                                Image(systemName: "arrow.up.right").foregroundStyle(Brand.muted)
                            }
                            .font(.system(.subheadline, design: .rounded))
                            .padding(14)
                            .background(Brand.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                NoteCard(text: ".eo sites can ask to use your wallet. Every transaction shows you what it does and asks for Face ID first. Links to other apps open outside Ego.", icon: "lock.shield.fill", tint: Brand.muted)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

struct ExplorerShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SecuritySheet: View {
    let security: ExplorerSecurity

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: security.icon)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(security.tint)
                Text(security.title)
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(security.tint)
            }
            ForEach(security.lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(security.tint).frame(width: 6, height: 6).padding(.top, 7)
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(Brand.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if case .eo(let info) = security {
                Text("Owner: \(info.owner)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Brand.muted)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.ink.ignoresSafeArea())
    }
}
