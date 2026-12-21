import Foundation

public struct EoSiteFile: Codable, Equatable, Sendable {
    public let path: String
    public let cid: String
    public let mime: String
    public let size: UInt64

    public init(path: String, cid: String, mime: String, size: UInt64) {
        self.path = path
        self.cid = cid
        self.mime = mime
        self.size = size
    }
}

public struct EoManifest: Codable, Equatable, Sendable {
    public let owner: String
    public let name: String
    public let domain: String
    public let files: [EoSiteFile]
    public let updatedAt: Int64
    public let pubkey: String
    public let signature: String
    public let dilPubkey: String?
    public let dilSignature: String?

    enum CodingKeys: String, CodingKey {
        case owner, name, domain, files, pubkey, signature
        case updatedAt = "updated_at"
        case dilPubkey = "dil_pubkey"
        case dilSignature = "dil_signature"
    }

    public init(owner: String, name: String, domain: String, files: [EoSiteFile], updatedAt: Int64, pubkey: String, signature: String, dilPubkey: String? = nil, dilSignature: String? = nil) {
        self.owner = owner
        self.name = name
        self.domain = domain
        self.files = files
        self.updatedAt = updatedAt
        self.pubkey = pubkey
        self.signature = signature
        self.dilPubkey = dilPubkey
        self.dilSignature = dilSignature
    }

    public var hasDilithium: Bool { !(dilPubkey ?? "").isEmpty && !(dilSignature ?? "").isEmpty }
}

public struct EoNameAnswer: Decodable, Equatable, Sendable {
    public let name: String
    public let owner: String?
    public let expiresAt: Int64?
    public let switchedOn: Bool
    public let synced: Bool

    enum CodingKeys: String, CodingKey {
        case name, owner, synced
        case expiresAt = "expires_at"
        case switchedOn = "switched_on"
    }
}

public struct EoSiteAnswer: Decodable, Equatable, Sendable {
    public let owner: String
    public let manifest: EoManifest
}

public struct EoFileChunk: Decodable, Equatable, Sendable {
    public let cid: String
    public let size: UInt64
    public let offset: UInt64
    public let dataB64: String
    public let done: Bool

    enum CodingKeys: String, CodingKey {
        case cid, size, offset, done
        case dataB64 = "data_b64"
    }
}

public struct EoFileParams: Encodable, Sendable {
    public let name: String
    public let cid: String
    public let offset: UInt64

    public init(name: String, cid: String, offset: UInt64) {
        self.name = name
        self.cid = cid
        self.offset = offset
    }
}

public enum ExplorerTarget: Equatable, Sendable {
    case eo(name: String, path: String)
    case web(URL)
}

public enum EoSites {
    public static let scheme = "eo"
    public static let maxFiles = 5_000
    public static let maxFileBytes: UInt64 = 50 * 1024 * 1024
    public static let searchURL = "https://www.google.com/search"

    public static func name(from input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasSuffix(".eo") { s.removeLast(3) }
        guard (3...63).contains(s.count), !s.hasPrefix("-"), !s.hasSuffix("-") else { return nil }
        guard s.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }) else { return nil }
        return s
    }

    public static func cid(of data: [UInt8]) -> String {
        "egocid1" + Hex.encode(Blake2s.hash(data))
    }

    public static func signingBytes(_ m: EoManifest) -> [UInt8] {
        var s = "ego/site-manifest/v1\n\(m.owner)\n\(m.name)\n\(m.domain)\n\(m.updatedAt)\n"
        for f in m.files {
            s += "\(f.path)\t\(f.cid)\t\(f.mime)\t\(f.size)\n"
        }
        return Array(s.utf8)
    }

    static func validCid(_ cid: String) -> Bool {
        cid.count == 71 && cid.hasPrefix("egocid1") && cid.dropFirst(7).allSatisfy(\.isHexDigit)
    }

    public static func wellFormed(_ m: EoManifest) -> Bool {
        guard !m.files.isEmpty, m.files.count <= maxFiles else { return false }
        return m.files.allSatisfy { f in
            f.path.hasPrefix("/") && !f.path.split(separator: "/").contains("..") && !f.path.contains("\n") && !f.path.contains("\t")
                && validCid(f.cid) && f.size <= maxFileBytes
        }
    }

    public static func verify(_ m: EoManifest, name: String, owner: String) -> Bool {
        guard m.name == name, m.owner == owner, wellFormed(m),
              let pk = Hex.decode(m.pubkey),
              let sig = Hex.decode(m.signature), sig.count == 64,
              EgoAddress.of(key: pk, on: EgoNetwork.current) == owner
        else { return false }
        return EgoKey.verify(signature: sig, message: signingBytes(m), publicKey: Array(pk.prefix(32)))
    }

    public static func lookup(_ m: EoManifest, path raw: String) -> EoSiteFile? {
        var path = String(raw.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        path = path.removingPercentEncoding ?? path
        if path.isEmpty { path = "/" }
        if !path.hasPrefix("/") { path = "/" + path }
        if path.hasSuffix("/") { path += "index.html" }
        if let f = m.files.first(where: { $0.path == path }) { return f }
        let last = path.split(separator: "/").last.map(String.init) ?? ""
        guard !last.contains(".") else { return nil }
        return m.files.first(where: { $0.path == path + "/index.html" }) ?? m.files.first(where: { $0.path == "/index.html" })
    }

    public static func mime(for file: EoSiteFile) -> String {
        if !file.mime.isEmpty, file.mime.allSatisfy(\.isASCII) { return file.mime }
        let ext = file.path.split(separator: ".").last.map { $0.lowercased() } ?? ""
        let known: [String: String] = [
            "html": "text/html", "htm": "text/html", "css": "text/css", "js": "application/javascript", "mjs": "application/javascript",
            "json": "application/json", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
            "svg": "image/svg+xml", "webp": "image/webp", "ico": "image/x-icon", "txt": "text/plain", "xml": "application/xml",
            "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "pdf": "application/pdf", "mp4": "video/mp4",
            "webm": "video/webm", "mp3": "audio/mpeg", "wav": "audio/wav", "wasm": "application/wasm",
        ]
        return known[ext] ?? "application/octet-stream"
    }

    public static func url(name: String, path: String = "/") -> URL? {
        var raw = path.hasPrefix("/") ? path : "/" + path
        var query: String?
        if let i = raw.firstIndex(of: "#") { raw = String(raw[..<i]) }
        if let i = raw.firstIndex(of: "?") {
            query = String(raw[raw.index(after: i)...])
            raw = String(raw[..<i])
        }
        let decoded = raw.removingPercentEncoding ?? raw
        guard let encoded = decoded.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        var c = URLComponents()
        c.scheme = scheme
        c.host = name
        c.percentEncodedPath = encoded
        if let query, !query.isEmpty { c.query = query.removingPercentEncoding ?? query }
        return c.url
    }

    static func search(_ text: String) -> URL? {
        var c = URLComponents(string: searchURL)
        c?.queryItems = [URLQueryItem(name: "q", value: text)]
        return c?.url
    }

    public static func target(for input: String) -> ExplorerTarget? {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let lower = t.lowercased()
        if lower.hasPrefix("eo://"), let u = URL(string: t), let n = u.host.flatMap(name(from:)) {
            return .eo(name: n, path: u.path.isEmpty ? "/" : u.path)
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard var c = URLComponents(string: t), let host = c.host?.lowercased() else { return search(t).map(ExplorerTarget.web) }
            if host.hasSuffix(".eo"), let n = name(from: host) {
                return .eo(name: n, path: c.percentEncodedPath.isEmpty ? "/" : c.percentEncodedPath)
            }
            c.scheme = "https"
            return c.url.map(ExplorerTarget.web)
        }
        if !t.contains(where: \.isWhitespace) {
            let host = String(t.split(whereSeparator: { "/?#".contains($0) }).first ?? "")
            let bare = host.split(separator: ":").first.map { $0.lowercased() } ?? ""
            let rest = String(t.dropFirst(host.count))
            if bare.hasSuffix(".eo"), let n = name(from: bare) {
                return .eo(name: n, path: rest.isEmpty ? "/" : (rest.hasPrefix("/") ? rest : "/" + rest))
            }
            if let dot = bare.lastIndex(of: ".") {
                let tld = bare[bare.index(after: dot)...]
                if (2...63).contains(tld.count), tld.allSatisfy({ $0.isASCII && $0.isLetter }), let u = URL(string: "https://" + t) {
                    return .web(u)
                }
            }
        }
        return search(t).map(ExplorerTarget.web)
    }

    public static func display(_ url: URL?) -> String {
        guard let url else { return "" }
        if url.scheme == scheme, let host = url.host {
            var path = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path)
            if let q = url.query { path += "?" + q }
            return path == "/" || path.isEmpty ? "\(host).eo" : "\(host).eo\(path)"
        }
        let s = url.absoluteString
        if url.path == "/" || url.path.isEmpty, url.query == nil, s.hasSuffix("/") { return String(s.dropLast()) }
        return s
    }
}
