import UserNotifications
import EgoKit
import Foundation
import UIKit

struct ThreadMessage: Codable, Identifiable, Equatable {
    let id: String
    let from: String
    let to: String
    let ts: Int64
    var type: String
    var text: String
    var replyTo: String?
    var reactions: [String: String] = [:]
    var editedAt: Int64?
    var delivered = false
    var read = false

    func mine(_ me: String) -> Bool { from == me }

    var link: EgoShareLink? {
        type == "file_bundle" ? try? EgoShareLink(parsing: text) : nil
    }

    var preview: String {
        switch type {
        case "file_bundle": return "📎 " + (link?.name ?? "File")
        case "decrypt_key": return "🔑 File key"
        default: return text
        }
    }
}

struct PhoneContact: Codable, Identifiable, Equatable {
    var address: String
    var name: String
    var ed25519: String
    var sharedKeyHex: String
    var status: String
    var token: String
    var addedAt: Int64
    var lastRequestAt: Int64
    /// Their request came unsigned, from an app older than the post-quantum Messenger.
    var unverified = false

    // The post-quantum switch, run here only when the wallet has no Ego Desktop
    // (MESSENGER_PQ.md section 3). Same fields and meaning as Ego Desktop's contact.
    var pq = false
    var peerMlkem = ""
    var peerDm2 = false
    var prevKeyHex = ""
    var prevUntil: Int64 = 0
    var rekeyRoot = ""
    var rekeyMsg = ""
    var rekeyStarted: Int64 = 0
    var rekeySentAt: Int64 = 0
    var pqKeySentAt: Int64 = 0
    var pqKeyFirst: Int64 = 0
    /// What this side last told them about v2: 0 nothing, 1 no, 2 yes.
    var toldDm2 = 0

    var id: String { address }

    var contact: AccountRecord.Contact {
        AccountRecord.Contact(address: address, name: name, ed25519: ed25519, sharedKeyHex: sharedKeyHex,
                              prevKeyHex: prevKeyHex, prevUntil: prevUntil, pq: pq)
    }

    init(address: String, name: String, ed25519: String, sharedKeyHex: String, status: String, token: String, addedAt: Int64, lastRequestAt: Int64, unverified: Bool = false) {
        self.address = address
        self.name = name
        self.ed25519 = ed25519
        self.sharedKeyHex = sharedKeyHex
        self.status = status
        self.token = token
        self.addedAt = addedAt
        self.lastRequestAt = lastRequestAt
        self.unverified = unverified
    }

    enum CodingKeys: String, CodingKey {
        case address, name, ed25519, sharedKeyHex, status, token, addedAt, lastRequestAt, unverified
        case pq, peerMlkem, peerDm2, prevKeyHex, prevUntil, rekeyRoot, rekeyMsg, rekeyStarted, rekeySentAt, pqKeySentAt, pqKeyFirst, toldDm2
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decode(String.self, forKey: .address)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        ed25519 = try c.decode(String.self, forKey: .ed25519)
        sharedKeyHex = try c.decode(String.self, forKey: .sharedKeyHex)
        status = try c.decode(String.self, forKey: .status)
        token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
        addedAt = try c.decodeIfPresent(Int64.self, forKey: .addedAt) ?? 0
        lastRequestAt = try c.decodeIfPresent(Int64.self, forKey: .lastRequestAt) ?? 0
        unverified = try c.decodeIfPresent(Bool.self, forKey: .unverified) ?? false
        pq = try c.decodeIfPresent(Bool.self, forKey: .pq) ?? false
        peerMlkem = try c.decodeIfPresent(String.self, forKey: .peerMlkem) ?? ""
        peerDm2 = try c.decodeIfPresent(Bool.self, forKey: .peerDm2) ?? false
        prevKeyHex = try c.decodeIfPresent(String.self, forKey: .prevKeyHex) ?? ""
        prevUntil = try c.decodeIfPresent(Int64.self, forKey: .prevUntil) ?? 0
        rekeyRoot = try c.decodeIfPresent(String.self, forKey: .rekeyRoot) ?? ""
        rekeyMsg = try c.decodeIfPresent(String.self, forKey: .rekeyMsg) ?? ""
        rekeyStarted = try c.decodeIfPresent(Int64.self, forKey: .rekeyStarted) ?? 0
        rekeySentAt = try c.decodeIfPresent(Int64.self, forKey: .rekeySentAt) ?? 0
        pqKeySentAt = try c.decodeIfPresent(Int64.self, forKey: .pqKeySentAt) ?? 0
        pqKeyFirst = try c.decodeIfPresent(Int64.self, forKey: .pqKeyFirst) ?? 0
        toldDm2 = try c.decodeIfPresent(Int.self, forKey: .toldDm2) ?? 0
    }
}

/// A name or picture with when it was set, so the newest one shows.
struct Stamped: Codable, Equatable {
    var value: String
    var at: Int64
}

struct AIMessage: Codable, Identifiable, Equatable {
    let id: String
    let fromMe: Bool
    let text: String
    let ts: Int64
}

private struct SavedMessenger: Codable {
    var owner: String
    var threads: [String: [ThreadMessage]] = [:]
    var ai: [AIMessage] = []
    var lastRead: [String: Int64] = [:]
    var cursors: [String: Int64] = [:]
    var seen: [String] = []
    var phoneContacts: [PhoneContact] = []
    var avatars: [String: String] = [:]
    var myAvatar = ""
    var myToken = ""
    var myName = ""
    var historyAskedAt: Int64 = 0
    var blocks: [AccountRecord.Block] = []
    var deleted: [String] = []
    var clearedAt: [String: Int64] = [:]
    var myRenames: [String: Stamped] = [:]
    var theirNames: [String: Stamped] = [:]
    var customAvatars: [String: Stamped] = [:]
    var avatarsAt: [String: Int64] = [:]
    var myNameAt: Int64 = 0

    init(owner: String) { self.owner = owner }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        owner = try c.decode(String.self, forKey: .owner)
        threads = try c.decodeIfPresent([String: [ThreadMessage]].self, forKey: .threads) ?? [:]
        ai = try c.decodeIfPresent([AIMessage].self, forKey: .ai) ?? []
        lastRead = try c.decodeIfPresent([String: Int64].self, forKey: .lastRead) ?? [:]
        cursors = try c.decodeIfPresent([String: Int64].self, forKey: .cursors) ?? [:]
        seen = try c.decodeIfPresent([String].self, forKey: .seen) ?? []
        phoneContacts = try c.decodeIfPresent([PhoneContact].self, forKey: .phoneContacts) ?? []
        avatars = try c.decodeIfPresent([String: String].self, forKey: .avatars) ?? [:]
        myAvatar = try c.decodeIfPresent(String.self, forKey: .myAvatar) ?? ""
        myToken = try c.decodeIfPresent(String.self, forKey: .myToken) ?? ""
        myName = try c.decodeIfPresent(String.self, forKey: .myName) ?? ""
        historyAskedAt = try c.decodeIfPresent(Int64.self, forKey: .historyAskedAt) ?? 0
        blocks = try c.decodeIfPresent([AccountRecord.Block].self, forKey: .blocks) ?? []
        deleted = try c.decodeIfPresent([String].self, forKey: .deleted) ?? []
        clearedAt = try c.decodeIfPresent([String: Int64].self, forKey: .clearedAt) ?? [:]
        myRenames = try c.decodeIfPresent([String: Stamped].self, forKey: .myRenames) ?? [:]
        theirNames = try c.decodeIfPresent([String: Stamped].self, forKey: .theirNames) ?? [:]
        customAvatars = try c.decodeIfPresent([String: Stamped].self, forKey: .customAvatars) ?? [:]
        avatarsAt = try c.decodeIfPresent([String: Int64].self, forKey: .avatarsAt) ?? [:]
        myNameAt = try c.decodeIfPresent(Int64.self, forKey: .myNameAt) ?? 0
    }
}

@MainActor
final class MessengerStore: ObservableObject {
    static let shared = MessengerStore()

    @Published private(set) var threads: [String: [ThreadMessage]] = [:]
    @Published private(set) var ai: [AIMessage] = []
    @Published private(set) var lastRead: [String: Int64] = [:]
    @Published private(set) var phoneContacts: [PhoneContact] = []
    @Published private(set) var avatars: [String: String] = [:]
    @Published private(set) var myAvatar = ""
    @Published private(set) var myName = ""
    @Published private(set) var thinking = false

    /// Your messages on their way: shown at once, marked "Sending" until a gateway takes them.
    @Published private(set) var outgoing: Set<String> = []
    /// Edits and saves in flight (reactions and new messages don't block the composer).
    @Published private(set) var sending = false
    @Published private(set) var refreshing = false
    @Published private(set) var historyAskedAt: Int64 = 0
    @Published private(set) var blocks: [AccountRecord.Block] = []
    @Published private(set) var myRenames: [String: Stamped] = [:]
    @Published private(set) var theirNames: [String: Stamped] = [:]
    @Published private(set) var customAvatars: [String: Stamped] = [:]
    @Published var problem: String?
    @Published var notice: String?
    var viewing: String?

    private var cursors: [String: Int64] = [:]
    private var seen: [String] = []
    private var seenSet: Set<String> = []
    private var deleted: [String] = []
    private var deletedSet: Set<String> = []
    private var clearedAt: [String: Int64] = [:]
    private var avatarsAt: [String: Int64] = [:]
    private var myNameAt: Int64 = 0
    private var myToken = ""
    private var owner = ""
    private let url: URL
    private let ratchet = RatchetCache()

    private static let maxSeen = 4_000
    private static let maxPerThread = 1_000
    private static let maxAI = 200
    private static let pagesPerGateway = 5
    private static let requestRetry: Int64 = 120
    private static let requestGiveUp: Int64 = 7 * 86_400
    private static let receiptWindow: Int64 = 2 * 86_400
    private static let maxAvatarBytes = 96 * 1024
    private static let alertWindow: Int64 = 10 * 60

    private init() {
        let support = EgoNetwork.folder(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        url = support.appendingPathComponent("messenger.json")
    }

    func load(for address: String) {
        guard owner != address else { return }
        owner = address
        var saved = SavedMessenger(owner: address)
        if let data = try? Data(contentsOf: url),
           let found = try? JSONDecoder().decode(SavedMessenger.self, from: data),
           found.owner == address {
            saved = found
        }
        threads = saved.threads
        ai = saved.ai
        lastRead = saved.lastRead
        cursors = saved.cursors
        seen = saved.seen
        seenSet = Set(saved.seen)
        phoneContacts = saved.phoneContacts
        avatars = saved.avatars
        myAvatar = saved.myAvatar
        myToken = saved.myToken
        myName = saved.myName
        historyAskedAt = saved.historyAskedAt
        blocks = saved.blocks
        deleted = saved.deleted
        deletedSet = Set(saved.deleted)
        clearedAt = saved.clearedAt
        myRenames = saved.myRenames
        theirNames = saved.theirNames
        customAvatars = saved.customAvatars
        avatarsAt = saved.avatarsAt
        myNameAt = saved.myNameAt
    }

    func forget() {
        try? FileManager.default.removeItem(at: url)
        owner = ""
        threads = [:]
        ai = []
        lastRead = [:]
        cursors = [:]
        seen = []
        seenSet = []
        phoneContacts = []
        avatars = [:]
        myAvatar = ""
        myToken = ""
        myName = ""
        historyAskedAt = 0
        blocks = []
        deleted = []
        deletedSet = []
        clearedAt = [:]
        myRenames = [:]
        theirNames = [:]
        customAvatars = [:]
        avatarsAt = [:]
        myNameAt = 0
    }

    private func save() {
        guard !owner.isEmpty else { return }
        writeAlertBook()
        var saved = SavedMessenger(owner: owner)
        saved.threads = threads
        saved.ai = ai
        saved.lastRead = lastRead
        saved.cursors = cursors
        saved.seen = seen
        saved.phoneContacts = phoneContacts
        saved.avatars = avatars
        saved.myAvatar = myAvatar
        saved.myToken = myToken
        saved.myName = myName
        saved.historyAskedAt = historyAskedAt
        saved.blocks = blocks
        saved.deleted = deleted
        saved.clearedAt = clearedAt
        saved.myRenames = myRenames
        saved.theirNames = theirNames
        saved.customAvatars = customAvatars
        saved.avatarsAt = avatarsAt
        saved.myNameAt = myNameAt
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Names and preview keys for the notification extension, so a chat alert
    /// can show who wrote and what, while Ego Wallet is closed.
    private func writeAlertBook() {
        var book: [String: ChatAlerts.Entry] = [:]
        for c in contacts where !isBlocked(c.address) {
            guard let key = ChatAlerts.previewKeyHex(sharedKeyHex: c.sharedKeyHex) else { continue }
            book[c.address] = ChatAlerts.Entry(name: name(for: c.address), key: key)
        }
        if book != lastAlertBook {
            ChatAlerts.save(book)
            lastAlertBook = book
        }
    }

    private var lastAlertBook: [String: ChatAlerts.Entry]?

    var contacts: [AccountRecord.Contact] {
        var out = AccountStore.shared.contacts
        let known = Set(out.map(\.address))
        out += phoneContacts.filter { $0.status == "approved" && !known.contains($0.address) }.map(\.contact)
        return out
    }

    var requests: [PhoneContact] {
        let known = Set(AccountStore.shared.contacts.map(\.address))
        return phoneContacts.filter { $0.status == "pending_in" && !known.contains($0.address) && !isBlocked($0.address) }
    }

    var waiting: [PhoneContact] {
        phoneContacts.filter { $0.status == "pending_out" }
    }

    func contact(_ address: String) -> AccountRecord.Contact? {
        contacts.first { $0.address == address }
    }

    /// Their own picture, unless you set one for them after they last changed theirs.
    func avatar(for address: String) -> String {
        if address == owner { return myAvatar }
        if let mine = customAvatars[address], mine.at > (avatarsAt[address] ?? 0) { return mine.value }
        return avatars[address] ?? ""
    }

    /// The newest of: the name on Ego Desktop, the one you gave them here, and the one they chose themselves.
    func name(for address: String) -> String {
        var best = Stamped(value: "", at: -1)
        if let c = AccountStore.shared.contacts.first(where: { $0.address == address }) {
            best = Stamped(value: c.name, at: c.nameAt)
        } else if let p = phoneContacts.first(where: { $0.address == address }) {
            best = Stamped(value: p.name, at: 0)
        }
        for candidate in [theirNames[address], myRenames[address]].compactMap({ $0 }) where candidate.at > best.at && !candidate.value.isEmpty {
            best = candidate
        }
        return best.value.isEmpty ? shortAddress(address) : best.value
    }

    /// Your name: the newer of the one set here and the one on Ego Desktop.
    var displayedName: String {
        let desk = AccountStore.shared.desktopName
        if myName.isEmpty || desk.isEmpty { return myName.isEmpty ? desk : myName }
        return myNameAt >= (AccountStore.shared.desktop?.nameAt ?? 0) ? myName : desk
    }

    // MARK: - Blocking, deleting, renaming

    func isBlocked(_ address: String) -> Bool {
        blocks.contains { $0.address == address && $0.blocked }
    }

    var blockedAddresses: [String] {
        blocks.filter(\.blocked).map(\.address)
    }

    func setBlocked(_ address: String, _ blocked: Bool, app: AppModel) async {
        let now = Int64(Date().timeIntervalSince1970)
        blocks.removeAll { $0.address == address }
        blocks.insert(AccountRecord.Block(address: address, blocked: blocked, at: now), at: 0)
        if blocks.count > 1_000 { blocks.removeLast(blocks.count - 1_000) }
        save()
        Haptics.tap()
        let list = blocks
        await AccountStore.shared.updatePhone(app) { $0.blocks = list }
    }

    private func forgetForever(_ id: String) {
        deleted.append(id)
        deletedSet.insert(id)
        if deleted.count > Self.maxSeen {
            let drop = deleted.prefix(deleted.count - Self.maxSeen)
            drop.forEach { deletedSet.remove($0) }
            deleted.removeFirst(drop.count)
        }
    }

    /// Removes a message from this iPhone; it won't come back with older history either.
    func deleteForMe(_ message: ThreadMessage, with peer: String) {
        threads[peer]?.removeAll { $0.id == message.id }
        forgetForever(message.id)
        save()
    }

    /// Removes one of your own messages here and on the other person's phone and Ego Desktop.
    func deleteForEveryone(_ message: ThreadMessage, with contact: AccountRecord.Contact, app: AppModel) async {
        guard message.from == app.address else { return }
        if await send(.delete(target: message.id), to: contact, app: app) {
            deleteForMe(message, with: contact.address)
        }
    }

    /// Empties a conversation on this iPhone. Nothing older than now comes back.
    func clear(_ peer: String) {
        threads[peer] = []
        clearedAt[peer] = Int64(Date().timeIntervalSince1970)
        save()
    }

    /// Your own name for a contact. Synced to Ego Desktop; their next change of name replaces it.
    func rename(_ address: String, to name: String, app: AppModel) async {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard !clean.isEmpty else { return }
        myRenames[address] = Stamped(value: clean, at: Int64(Date().timeIntervalSince1970))
        save()
        let renames = myRenames.map { AccountRecord.Rename(address: $0.key, name: $0.value.value, at: $0.value.at) }
            .sorted { $0.at > $1.at }.prefix(500)
        await AccountStore.shared.updatePhone(app) { $0.renames = Array(renames) }
    }

    /// Your own picture for a contact, on this iPhone. Their next new picture replaces it.
    func setPicture(_ image: UIImage, for address: String) {
        guard let dataURL = Self.avatarURL(image) else {
            problem = "That picture couldn't be used."
            return
        }
        customAvatars[address] = Stamped(value: dataURL, at: Int64(Date().timeIntervalSince1970))
        save()
    }

    func resetPicture(for address: String) {
        customAvatars[address] = nil
        save()
    }

    private var tokens: Set<String> {
        var out: Set<String> = []
        if !myToken.isEmpty { out.insert(myToken) }
        if let desk = Messenger.ContactCard(parsing: AccountStore.shared.desktopCard), !desk.token.isEmpty { out.insert(desk.token) }
        return out
    }

    func myCard(_ app: AppModel) -> String {
        let desk = AccountStore.shared.desktopCard
        if Messenger.ContactCard(parsing: desk) != nil { return desk }
        guard let key = app.key else { return "" }
        return Messenger.ContactCard(address: key.address, ed25519: key.publicKey, name: displayedName, endpoint: "", token: myToken).text
    }

    var cardFromDesktop: Bool {
        Messenger.ContactCard(parsing: AccountStore.shared.desktopCard) != nil
    }

    func messages(with contact: String) -> [ThreadMessage] {
        threads[contact] ?? []
    }

    func last(with contact: String) -> ThreadMessage? {
        threads[contact]?.last
    }

    func unread(with contact: String) -> Int {
        let read = lastRead[contact] ?? 0
        return (threads[contact] ?? []).filter { $0.from == contact && $0.ts > read }.count
    }

    var totalUnread: Int {
        threads.keys.reduce(0) { $0 + unread(with: $1) } + requests.count
    }

    func markRead(_ contact: String, app: AppModel) {
        let read = lastRead[contact] ?? 0
        let fresh = (threads[contact] ?? []).filter { $0.from == contact && $0.ts > read }
        guard let newest = fresh.map(\.ts).max() else { return }
        lastRead[contact] = newest
        save()
        guard let key = app.key, let peer = self.contact(contact) else { return }
        let ids = fresh.map(\.id)
        Task { try? await post(Messenger.Outgoing.receipt(read: true, from: key.address, to: contact, ids: ids), to: contact, ed25519: peer.ed25519, app: app) }
    }

    private func post(_ fields: [String: Any], to address: String, ed25519: String, app: AppModel) async throws {
        guard let key = app.key else { throw WalletError.locked }
        guard let ed = Messenger.publicKey(ed25519: ed25519) else { throw MessengerError.badKey }
        let sealed = try Messenger.seal(try Messenger.Outgoing.data(fields), to: address, ed25519: ed, mlkem: envelopeKey(for: address),
                                        alert: Messenger.alert(for: fields, to: address))
        try await app.perform { try await $0.sendMail(sealed, with: key) }
    }

    /// Their ML-KEM key, when they said they open v2 envelopes; nil means v1.
    private func envelopeKey(for address: String) -> String? {
        phoneContacts.first { $0.address == address && $0.status == "approved" && $0.peerDm2 && MessengerPQ.isKemPublic($0.peerMlkem) }?.peerMlkem
    }

    private func ensureToken(_ app: AppModel) async {
        guard myToken.isEmpty else { return }
        let saved = AccountStore.shared.phoneContent.token
        myToken = saved.isEmpty ? Hex.encode(SecureRandom.bytes(16)) : saved
        save()
        if saved.isEmpty {
            let token = myToken
            await AccountStore.shared.updatePhone(app) { $0.token = token }
        }
    }

    private func publishContacts(_ app: AppModel) async {
        let approved = phoneContacts.filter { $0.status == "approved" }.map(\.contact)
        let token = myToken
        await AccountStore.shared.updatePhone(app) { content in
            content.contacts = approved
            content.token = token
        }
    }

    func refresh(_ app: AppModel) async {
        guard let key = app.key, !refreshing else { return }
        load(for: key.address)
        refreshing = true
        defer { refreshing = false }
        let account = AccountStore.shared
        await account.refresh(app)
        await account.announcePhone(app)
        await ensureToken(app)
        await announceDm2(app, seed: key.seed)
        let me = key.address
        let savedContacts = account.phoneContent.contacts
        if phoneContacts.isEmpty && !savedContacts.isEmpty {
            phoneContacts = savedContacts.map {
                var c = PhoneContact(address: $0.address, name: $0.name, ed25519: $0.ed25519, sharedKeyHex: $0.sharedKeyHex, status: "approved", token: "", addedAt: 0, lastRequestAt: 0)
                c.pq = $0.pq
                c.prevKeyHex = $0.prevKeyHex
                c.prevUntil = $0.prevUntil
                return c
            }
        }
        if myAvatar.isEmpty, !account.phoneContent.avatar.isEmpty { myAvatar = account.phoneContent.avatar }
        if let desk = account.desktop?.blocks, AccountRecord.merge(blocks: desk, into: &blocks, now: Int64(Date().timeIntervalSince1970)) {
            save()
        }
        mergeSent(account.allSent, me: me)
        await askForHistoryOnce(app)

        let clients = await account.places(app, for: me)
        let pages = Self.pagesPerGateway
        var fetched: [Messenger.Kept] = []
        await withTaskGroup(of: (String, [Messenger.Kept], Int64?).self) { group in
            for client in clients {
                let name = client.gateway.endpoint.absoluteString
                let start = cursors[name] ?? 0
                group.addTask {
                    var since = start
                    var all: [Messenger.Kept] = []
                    for _ in 0..<pages {
                        guard let page = try? await client.mail(for: key, since: since) else { return (name, all, all.isEmpty ? nil : since) }
                        all += page.mail
                        since = page.mail.map(\.at).max() ?? since
                        if !page.more || page.mail.isEmpty { break }
                    }
                    return (name, all, since)
                }
            }
            for await (name, mail, cursor) in group {
                fetched += mail
                if let cursor { cursors[name] = cursor }
            }
        }

        let seed = key.seed
        var inners: [(Messenger.Inner, String)] = []
        for kept in fetched.sorted(by: { $0.at < $1.at }) where !seenSet.contains(kept.sealed.id) {
            remember(kept.sealed.id)
            if let inner = Messenger.open(kept.sealed, seed: seed) { inners.append((inner, kept.sealed.id)) }
        }

        var contactsChanged = false
        var chats: [(Messenger.Bundle, UInt64, String)] = []
        for (inner, sealedID) in inners {
            switch inner.type {
            case "chat_message":
                if let text = inner.bundle, let bundle = Messenger.Bundle(parsing: text), bundle.from == me || bundle.to == me, !isBlocked(bundle.from) {
                    chats.append((bundle, inner.seq ?? 0, sealedID))
                }
            case "contact_request" where !isBlocked(inner.fromAddr ?? ""):
                let before = requests.count
                contactsChanged = await handleRequest(inner, me: me, app: app) || contactsChanged
                if requests.count > before, let from = inner.fromAddr, !app.mailAlerted(sealedID) {
                    AppModel.post(id: "request/\(from)", title: "New contact request",
                                  body: "\(inner.fromName.flatMap { $0.isEmpty ? nil : $0 } ?? shortAddress(from)) wants to connect with you.", target: .chats)
                }
            case "contact_response":
                contactsChanged = handleResponse(inner, me: me) || contactsChanged
            case "pq_key", "pq_rekey", "pq_rekey_ack":
                guard runsSwitch, let from = inner.from, !isBlocked(from) else { break }
                contactsChanged = await handleSwitch(inner, me: me, app: app) || contactsChanged
            case "profile_update":
                guard let from = inner.fromAddr, !isBlocked(from) else { break }
                let at = Int64(Date().timeIntervalSince1970)
                if let avatar = inner.avatar, Self.validAvatar(avatar), avatars[from] != avatar {
                    avatars[from] = avatar
                    avatarsAt[from] = at
                }
                // Their own name replaces whatever you called them.
                if let name = inner.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, theirNames[from]?.value != name {
                    theirNames[from] = Stamped(value: String(name.prefix(32)), at: at)
                }
            case "delivery_receipt", "read_receipt":
                if inner.to == me, let from = inner.from, let ids = inner.messageIds { mark(ids, in: from, read: inner.type == "read_receipt") }
            case "history":
                mergeHistory(inner, me: me)
            default:
                break
            }
        }

        var book = Dictionary(contacts.map { ($0.address, $0) }, uniquingKeysWith: { a, _ in a })
        var arrived: [String: [String]] = [:]
        var alerting: [String: [ThreadMessage]] = [:]
        let now = Int64(Date().timeIntervalSince1970)
        for (bundle, seq, sealedID) in chats.sorted(by: { $0.0.ts < $1.0.ts }) {
            let peer = bundle.from == me ? bundle.to : bundle.from
            guard let contact = book[peer] else { continue }
            var plain = Messenger.decrypt(bundle, seq: seq, me: me, keys: contact.keys(now: now), ratchet: ratchet)?.text
            if plain == nil, bundle.from == peer, let text = openWithPendingRoot(bundle, seq: seq, me: me, now: now) {
                plain = text
                contactsChanged = true
                book[peer] = self.contact(peer)
            }
            guard let plain else { continue }
            if apply(bundle, content: plain, me: me), bundle.from != me {
                if now - bundle.ts < Self.receiptWindow { arrived[peer, default: []].append(bundle.id) }
                if now - bundle.ts < Self.alertWindow, !app.mailAlerted(sealedID), await !Self.alertedByPush(bundle.id),
                   let message = threads[peer]?.last(where: { $0.id == bundle.id }) {
                    alerting[peer, default: []].append(message)
                }
            }
        }
        for (peer, messages) in alerting {
            guard let newest = messages.last else { continue }
            let body = messages.count == 1 ? newest.preview : "\(messages.count) new messages. Latest: \(newest.preview)"
            AppModel.post(id: "chat/\(peer)", title: name(for: peer), body: body, target: .chat(peer))
        }
        save()
        if await runSwitch(app, me: me, seed: seed) { contactsChanged = true }
        if contactsChanged { await publishContacts(app) }
        for (peer, ids) in arrived {
            guard let contact = book[peer] else { continue }
            try? await post(Messenger.Outgoing.receipt(read: false, from: me, to: peer, ids: ids), to: peer, ed25519: contact.ed25519, app: app)
        }
        await resendRequests(app)
    }

    /// Whether the push alert for this message is already on the iPhone.
    private static func alertedByPush(_ id: String) async -> Bool {
        await UNUserNotificationCenter.current().deliveredNotifications().contains {
            ($0.request.content.userInfo["ego"] as? [String: Any])?["id"] as? String == id
        }
    }

    private func askForHistoryOnce(_ app: AppModel) async {
        guard historyAskedAt == 0, cardFromDesktop else { return }
        await askForHistory(app)
    }

    func askForHistory(_ app: AppModel) async {
        let now = Int64(Date().timeIntervalSince1970)
        historyAskedAt = now
        save()
        await AccountStore.shared.updatePhone(app) { $0.wantHistory = now }
    }

    func hasOpened(_ sealedID: String) -> Bool {
        seenSet.contains(sealedID)
    }

    private func remember(_ id: String) {
        seen.append(id)
        seenSet.insert(id)
        if seen.count > Self.maxSeen {
            let drop = seen.prefix(seen.count - Self.maxSeen)
            drop.forEach { seenSet.remove($0) }
            seen.removeFirst(drop.count)
        }
    }

    private static func validAvatar(_ avatar: String) -> Bool {
        avatar.isEmpty || (avatar.utf8.count <= maxAvatarBytes && avatar.hasPrefix("data:image/") && avatar.contains(";base64,"))
    }

    private func handleRequest(_ inner: Messenger.Inner, me: String, app: AppModel) async -> Bool {
        guard let from = inner.fromAddr, from != me, from.hasPrefix("ego"),
              let ed = inner.fromEd25519, Messenger.publicKey(ed25519: ed) != nil,
              let shared = inner.fromSharedKey, Hex.decode(shared)?.count == 32,
              tokens.contains(inner.bundleToken ?? "") else { return false }
        let unverified: Bool
        switch MessengerPQ.check(inner, me: me) {
        case .signed: unverified = false
        case .unsigned: unverified = true
        case .bad: return false
        }
        if AccountStore.shared.contacts.contains(where: { $0.address == from }) { return false }
        if let existing = phoneContacts.first(where: { $0.address == from }) {
            // Asking again means their side lost us. Answer, unless the pair already moved to a
            // post-quantum key: that key must not go out again in a classical envelope.
            if existing.status == "approved", !existing.pq, let key = app.key {
                try? await post(Messenger.Outgoing.contactResponse(from: key.address, to: from, name: displayedName, ed25519Hex: Hex.encode(key.publicKey),
                                                                   approved: true, sharedKeyHex: existing.sharedKeyHex, seed: key.seed),
                                to: from, ed25519: existing.ed25519, app: app)
            }
            return false
        }
        let now = Int64(Date().timeIntervalSince1970)
        phoneContacts.append(PhoneContact(address: from, name: inner.fromName ?? "", ed25519: ed, sharedKeyHex: shared, status: "pending_in",
                                          token: "", addedAt: now, lastRequestAt: 0, unverified: unverified))
        notice = "\(inner.fromName.flatMap { $0.isEmpty ? nil : $0 } ?? shortAddress(from)) wants to connect with you"
        return false
    }

    private func handleResponse(_ inner: Messenger.Inner, me: String) -> Bool {
        if case .bad = MessengerPQ.check(inner, me: me) { return false }
        guard let shared = inner.sharedKey, let from = inner.fromAddr,
              let i = phoneContacts.firstIndex(where: { $0.sharedKeyHex == shared && $0.address == from && !$0.pq
                                                        && ($0.status == "pending_out" || $0.status == "approved") }) else { return false }
        if inner.approved == true {
            let first = phoneContacts[i].status != "approved"
            phoneContacts[i].address = from
            if first, let name = inner.fromName, !name.isEmpty { phoneContacts[i].name = name }
            if let ed = inner.fromEd25519, Messenger.publicKey(ed25519: ed) != nil { phoneContacts[i].ed25519 = ed }
            phoneContacts[i].status = "approved"
            if first { notice = "\(phoneContacts[i].name.isEmpty ? shortAddress(from) : phoneContacts[i].name) accepted your request" }
            return true
        }
        if phoneContacts[i].status == "pending_out" {
            phoneContacts.remove(at: i)
            notice = "Your contact request was declined."
        }
        return false
    }

    // MARK: - Post-quantum switch (MESSENGER_PQ.md sections 3 and 4)

    /// With an Ego Desktop on the wallet, the desktop runs the switch and the new key
    /// reaches this phone through the account record. Without one, this phone runs it.
    private var runsSwitch: Bool { AccountStore.shared.desktop == nil }

    /// Tells Ego Desktop, through the phone's account record, that this phone opens v2
    /// envelopes, so contacts may seal to the wallet with ML-KEM.
    private func announceDm2(_ app: AppModel, seed: [UInt8]) async {
        guard !AccountStore.shared.phoneContent.dm2, (try? MessengerPQ.kemPublic(seed: seed)) != nil else { return }
        await AccountStore.shared.updatePhone(app) { $0.dm2 = true }
    }

    private func switchRoot(_ i: Int, root: String, keepCurrent: Bool, now: Int64) {
        if keepCurrent { phoneContacts[i].prevKeyHex = phoneContacts[i].sharedKeyHex }
        phoneContacts[i].sharedKeyHex = root
        phoneContacts[i].prevUntil = now + MessengerPQ.graceSeconds
        phoneContacts[i].pq = true
        phoneContacts[i].rekeyRoot = ""
        phoneContacts[i].rekeyMsg = ""
        phoneContacts[i].rekeySentAt = 0
        phoneContacts[i].rekeyStarted = 0
    }

    /// The lower side also switches when the contact's first message opens with the pending root.
    private func openWithPendingRoot(_ bundle: Messenger.Bundle, seq: UInt64, me: String, now: Int64) -> String? {
        guard runsSwitch,
              let i = phoneContacts.firstIndex(where: { $0.address == bundle.from && $0.status == "approved" && !$0.pq && !$0.rekeyRoot.isEmpty }),
              let text = Messenger.decrypt(bundle, seq: seq, me: me, sharedKeyHex: phoneContacts[i].rekeyRoot, ratchet: ratchet) else { return nil }
        switchRoot(i, root: phoneContacts[i].rekeyRoot, keepCurrent: true, now: now)
        return text
    }

    /// One received `pq_key`, `pq_rekey` or `pq_rekey_ack`. True when the conversation key changed.
    private func handleSwitch(_ inner: Messenger.Inner, me: String, app: AppModel) async -> Bool {
        guard let seed = app.key?.seed, inner.to == me, let from = inner.from, from != me,
              let i = phoneContacts.firstIndex(where: { $0.address == from && $0.status == "approved" }) else { return false }
        let now = Int64(Date().timeIntervalSince1970)
        let lower = !MessengerPQ.isUpper(me: me, peer: from)
        let c = phoneContacts[i]
        switch inner.type {
        case "pq_key":
            guard let mlkem = inner.mlkem, MessengerPQ.isKemPublic(mlkem), MessengerPQ.verifyKey(inner, ed25519: c.ed25519) else { return false }
            phoneContacts[i].peerDm2 = inner.dm2 ?? false
            if c.peerMlkem != mlkem {
                phoneContacts[i].peerMlkem = mlkem
                if !c.pq {
                    phoneContacts[i].rekeyMsg = ""
                    phoneContacts[i].rekeyRoot = ""
                    phoneContacts[i].rekeyStarted = 0
                }
            } else if lower && !c.pq {
                // Asked again: send the switch now, and for another 7 days if it had given up.
                phoneContacts[i].rekeySentAt = 0
                if now - c.rekeyStarted > MessengerPQ.rekeyGiveUp { phoneContacts[i].rekeyStarted = now }
            }
            save()
            return false
        case "pq_rekey":
            guard !lower, let base = inner.base, let kemCt = inner.kemCt, let eph = inner.eph, let confirm = inner.confirm,
                  MessengerPQ.verifyRekey(inner, ed25519: c.ed25519) else { return false }
            if let mlkem = inner.mlkem, MessengerPQ.isKemPublic(mlkem) {
                phoneContacts[i].peerMlkem = mlkem
                phoneContacts[i].peerDm2 = inner.dm2 ?? false
            }
            defer { save() }
            let old: String, keepCurrent: Bool
            if (try? MessengerPQ.base(c.sharedKeyHex)) == base {
                (old, keepCurrent) = (c.sharedKeyHex, true)
            } else if !c.prevKeyHex.isEmpty, now <= c.prevUntil, (try? MessengerPQ.base(c.prevKeyHex)) == base {
                (old, keepCurrent) = (c.prevKeyHex, false)
            } else {
                return false
            }
            guard let accepted = try? MessengerPQ.acceptRekey(seed: seed, me: me, from: from, oldKey: old, kemCt: kemCt, eph: eph, confirm: confirm) else { return false }
            let changed = c.sharedKeyHex != accepted.root
            if changed { switchRoot(i, root: accepted.root, keepCurrent: keepCurrent, now: now) }
            try? await post(MessengerPQ.ackMessage(me: me, to: from, confirm: accepted.ack), to: from, ed25519: c.ed25519, app: app)
            return changed
        case "pq_rekey_ack":
            guard lower, !c.rekeyRoot.isEmpty, let confirm = inner.confirm,
                  (try? MessengerPQ.tag(root: c.rekeyRoot, label: "ack")) == confirm else { return false }
            switchRoot(i, root: c.rekeyRoot, keepCurrent: true, now: now)
            save()
            return true
        default:
            return false
        }
    }

    /// Ego Desktop's `pq_msg::tick` for the phone's own contacts: the upper side sends its
    /// key once a day for 30 days, the lower side its switch every 10 minutes for 7 days.
    /// True when a contact's keys changed and the account record needs publishing.
    private func runSwitch(_ app: AppModel, me: String, seed: [UInt8]) async -> Bool {
        guard runsSwitch, let myKem = try? MessengerPQ.kemPublic(seed: seed) else { return false }
        let dm2 = AccountStore.shared.phoneContent.dm2
        let told = dm2 ? 2 : 1
        let now = Int64(Date().timeIntervalSince1970)
        var outgoing: [(address: String, ed25519: String, fields: [String: Any])] = []
        var changed = false
        for i in phoneContacts.indices {
            var c = phoneContacts[i]
            guard c.status == "approved", c.sharedKeyHex.count == 64, c.address != me, !isBlocked(c.address) else { continue }
            if !c.prevKeyHex.isEmpty, now > c.prevUntil {
                c.prevKeyHex = ""
                changed = true
            }
            let upper = MessengerPQ.isUpper(me: me, peer: c.address)
            let tell: Bool
            if c.pq {
                tell = c.toldDm2 != told && now - c.pqKeySentAt >= MessengerPQ.tellResend
            } else if upper {
                if c.pqKeyFirst == 0 { c.pqKeyFirst = now }
                tell = now - c.pqKeyFirst <= MessengerPQ.keyGiveUp && now - c.pqKeySentAt >= MessengerPQ.keyResend
            } else {
                tell = false
            }
            if tell, let m = try? MessengerPQ.keyMessage(seed: seed, me: me, to: c.address, mlkem: myKem, dm2: dm2) {
                c.pqKeySentAt = now
                c.toldDm2 = told
                outgoing.append((c.address, c.ed25519, m))
            }
            if !(c.pq || upper || c.peerMlkem.isEmpty) {
                if c.rekeyMsg.isEmpty || c.toldDm2 != told,
                   let (m, r) = try? MessengerPQ.rekeyMessage(seed: seed, me: me, peer: c.address, sharedKey: c.sharedKeyHex, peerEd25519: c.ed25519,
                                                              peerMlkem: c.peerMlkem, mlkem: myKem, dm2: dm2),
                   let data = try? Messenger.Outgoing.data(m) {
                    c.rekeyMsg = String(decoding: data, as: UTF8.self)
                    c.rekeyRoot = r.root
                    if c.rekeyStarted == 0 { c.rekeyStarted = now }
                    c.rekeySentAt = 0
                    c.toldDm2 = told
                }
                if !c.rekeyMsg.isEmpty, now - c.rekeyStarted <= MessengerPQ.rekeyGiveUp, now - c.rekeySentAt >= MessengerPQ.rekeyResend,
                   let m = (try? JSONSerialization.jsonObject(with: Data(c.rekeyMsg.utf8))) as? [String: Any] {
                    c.rekeySentAt = now
                    outgoing.append((c.address, c.ed25519, m))
                }
            }
            phoneContacts[i] = c
        }
        save()
        for o in outgoing {
            try? await post(o.fields, to: o.address, ed25519: o.ed25519, app: app)
        }
        return changed
    }

    private func mark(_ ids: [String], in peer: String, read: Bool) {
        guard var list = threads[peer] else { return }
        let wanted = Set(ids)
        var changed = false
        for i in list.indices where wanted.contains(list[i].id) && list[i].from != peer {
            if !list[i].delivered { list[i].delivered = true; changed = true }
            if read && !list[i].read { list[i].read = true; changed = true }
        }
        if changed { threads[peer] = list }
    }

    private func mergeHistory(_ inner: Messenger.Inner, me: String) {
        for m in inner.messages ?? [] {
            let peer = m.from == me ? m.to : m.from
            var message = ThreadMessage(id: m.id, from: m.from, to: m.to, ts: m.ts, type: m.type == "reply" ? "text" : m.type,
                                        text: m.content, replyTo: m.replyTo, editedAt: m.editedAt, delivered: m.delivered, read: m.read)
            message.reactions = Dictionary(m.reactions.map { ($0.from, $0.emoji) }, uniquingKeysWith: { a, _ in a })
            insert(message, peer: peer)
            if m.from != me, (lastRead[peer] ?? 0) < m.ts { lastRead[peer] = m.ts }
        }
        for p in inner.profiles ?? [] {
            guard let avatar = p.avatar, Self.validAvatar(avatar) else { continue }
            if p.address == me {
                if myAvatar.isEmpty { myAvatar = avatar }
            } else {
                avatars[p.address] = avatar
            }
        }
    }

    private func mergeSent(_ sent: [AccountRecord.Sent], me: String) {
        for s in sent where !(threads[s.to] ?? []).contains(where: { $0.id == s.id }) {
            insert(ThreadMessage(id: s.id, from: me, to: s.to, ts: s.ts, type: s.messageType, text: s.content), peer: s.to)
        }
    }

    @discardableResult
    private func insert(_ message: ThreadMessage, peer: String) -> Bool {
        guard !deletedSet.contains(message.id), message.ts > (clearedAt[peer] ?? 0) else { return false }
        var list = threads[peer] ?? []
        guard !list.contains(where: { $0.id == message.id }) else { return false }
        let at = list.lastIndex { $0.ts <= message.ts }.map { $0 + 1 } ?? 0
        list.insert(message, at: at)
        if list.count > Self.maxPerThread { list.removeFirst(list.count - Self.maxPerThread) }
        threads[peer] = list
        return true
    }

    @discardableResult
    private func apply(_ bundle: Messenger.Bundle, content: String, me: String) -> Bool {
        let peer = bundle.from == me ? bundle.to : bundle.from
        func message(_ type: String, _ text: String, replyTo: String? = nil) -> ThreadMessage {
            ThreadMessage(id: bundle.id, from: bundle.from, to: bundle.to, ts: bundle.ts, type: type, text: text, replyTo: replyTo)
        }
        switch Messenger.body(type: bundle.type, content: content) {
        case .reaction(let target, let code, let remove):
            guard var list = threads[peer], let i = list.firstIndex(where: { $0.id == target }) else { return false }
            if remove { list[i].reactions.removeValue(forKey: bundle.from) } else { list[i].reactions[bundle.from] = code }
            threads[peer] = list
            return false
        case .edit(let target, let text):
            guard var list = threads[peer], let i = list.firstIndex(where: { $0.id == target }),
                  list[i].from == bundle.from, bundle.ts - list[i].ts <= Messenger.editWindow + 300 else { return false }
            list[i].text = text
            list[i].editedAt = bundle.ts
            threads[peer] = list
            return false
        case .delete(let target):
            guard var list = threads[peer], let i = list.firstIndex(where: { $0.id == target }), list[i].from == bundle.from else {
                forgetForever(target)
                return false
            }
            list.remove(at: i)
            threads[peer] = list
            forgetForever(target)
            return false
        case .text(let text):
            return insert(message("text", text), peer: peer)
        case .reply(let text, let to):
            return insert(message("text", text, replyTo: to), peer: peer)
        case .file(let link):
            return insert(message("file_bundle", link), peer: peer)
        case .other(let type, let text):
            return insert(message(type, text), peer: peer)
        }
    }

    @discardableResult
    func send(_ body: Messenger.Body, to contact: AccountRecord.Contact, app: AppModel) async -> Bool {
        guard let key = app.key else {
            problem = WalletError.locked.errorDescription
            return false
        }
        let shownEarly: Bool = switch body {
        case .text, .reply, .file: true
        default: false
        }
        if case .edit = body { sending = true }
        defer { if case .edit = body { sending = false } }
        var early: String?
        do {
            let (type, content) = Messenger.encode(body)
            let ts = Int64(Date().timeIntervalSince1970)
            let message = try AccountRecord.chatMessage(from: key.address, to: contact.address, ts: ts, type: type, text: content, sharedKeyHex: contact.sharedKeyHex)
            let delivery = try AccountRecord.delivery(of: message.bundle, to: contact, ts: ts, with: key)
            let bundle = Messenger.Bundle(parsing: message.bundle)
            if shownEarly, let bundle {
                early = message.id
                outgoing.insert(message.id)
                apply(bundle, content: content, me: key.address)
            }
            defer { outgoing.remove(message.id) }
            try await app.perform { try await $0.deliver(delivery) }
            if !shownEarly, let bundle {
                apply(bundle, content: content, me: key.address)
            }
            problem = nil
            save()
            // The copy for Ego Desktop's history is saved in the background: the
            // message is already delivered, so the composer shouldn't wait for it.
            let sent: AccountRecord.Sent? = switch body {
            case .text(let text), .reply(let text, _):
                AccountRecord.Sent(id: message.id, to: contact.address, content: text, messageType: "text", ts: ts)
            case .file(let link):
                AccountRecord.Sent(id: message.id, to: contact.address, content: link, messageType: "file_bundle", ts: ts)
            default:
                nil
            }
            if let sent {
                Task { await AccountStore.shared.recordSent(sent, app: app) }
                let preview = ChatAlerts.seal(sent.messageType == "text" ? sent.content : "📎 Photo or file", sharedKeyHex: contact.sharedKeyHex) ?? ""
                let to = contact.address
                Task { await PushRelay.shared.notify(key, to: to, id: message.id, preview: preview) }
            }
            return true
        } catch {
            if let early {
                threads[contact.address]?.removeAll { $0.id == early }
            }
            problem = app.message(for: error)
            return false
        }
    }

    func toggle(_ code: String, on message: ThreadMessage, with contact: AccountRecord.Contact, app: AppModel) async {
        let mine = message.reactions[app.address]
        Haptics.tap()
        await send(.reaction(target: message.id, code: code, remove: mine == code), to: contact, app: app)
    }

    func addContact(_ text: String, app: AppModel) async -> String? {
        guard let key = app.key else { return WalletError.locked.errorDescription }
        load(for: key.address)
        guard let card = Messenger.ContactCard(parsing: text) else {
            return "That isn't an Ego contact card. A card starts with egocontact1:"
        }
        if card.address == key.address { return "That's your own contact card." }
        if contacts.contains(where: { $0.address == card.address }) { return "They're already in your contacts." }
        if waiting.contains(where: { $0.address == card.address }) { return "A request to them is already waiting for an answer." }
        if let i = phoneContacts.firstIndex(where: { $0.address == card.address && $0.status == "pending_in" }) {
            await approve(phoneContacts[i], app: app)
            return nil
        }
        await ensureToken(app)
        let now = Int64(Date().timeIntervalSince1970)
        let entry = PhoneContact(address: card.address, name: card.name, ed25519: Hex.encode(card.ed25519),
                                 sharedKeyHex: Hex.encode(SecureRandom.bytes(32)), status: "pending_out",
                                 token: card.token, addedAt: now, lastRequestAt: now)
        phoneContacts.append(entry)
        save()
        do {
            try await sendRequest(entry, app: app)
            if let key = app.key {
                Task { await PushRelay.shared.notify(key, to: entry.address, id: "request-\(now)", kind: "request") }
            }
            return nil
        } catch {
            return app.message(for: error)
        }
    }

    private func sendRequest(_ entry: PhoneContact, app: AppModel) async throws {
        guard let key = app.key else { throw WalletError.locked }
        try await post(Messenger.Outgoing.contactRequest(from: key.address, to: entry.address, name: displayedName, ed25519Hex: Hex.encode(key.publicKey),
                                                          sharedKeyHex: entry.sharedKeyHex, token: entry.token, seed: key.seed),
                       to: entry.address, ed25519: entry.ed25519, app: app)
    }

    private func resendRequests(_ app: AppModel) async {
        let now = Int64(Date().timeIntervalSince1970)
        for i in phoneContacts.indices where phoneContacts[i].status == "pending_out"
            && now - phoneContacts[i].addedAt < Self.requestGiveUp
            && now - phoneContacts[i].lastRequestAt >= Self.requestRetry {
            phoneContacts[i].lastRequestAt = now
            try? await sendRequest(phoneContacts[i], app: app)
        }
        save()
    }

    func cancelRequest(_ entry: PhoneContact) {
        phoneContacts.removeAll { $0.address == entry.address && $0.status == "pending_out" }
        save()
    }

    func approve(_ request: PhoneContact, app: AppModel) async {
        guard let key = app.key, let i = phoneContacts.firstIndex(where: { $0.address == request.address && $0.status == "pending_in" }) else { return }
        phoneContacts[i].status = "approved"
        save()
        do {
            try await post(Messenger.Outgoing.contactResponse(from: key.address, to: request.address, name: displayedName, ed25519Hex: Hex.encode(key.publicKey),
                                                              approved: true, sharedKeyHex: request.sharedKeyHex, seed: key.seed),
                           to: request.address, ed25519: request.ed25519, app: app)
            if !myAvatar.isEmpty {
                try? await post(Messenger.Outgoing.profile(from: key.address, avatar: myAvatar), to: request.address, ed25519: request.ed25519, app: app)
            }
            problem = nil
        } catch {
            problem = app.message(for: error)
        }
        await publishContacts(app)
    }

    func decline(_ request: PhoneContact, app: AppModel) async {
        guard let key = app.key else { return }
        phoneContacts.removeAll { $0.address == request.address && $0.status == "pending_in" }
        save()
        try? await post(Messenger.Outgoing.contactResponse(from: key.address, to: request.address, name: displayedName, ed25519Hex: Hex.encode(key.publicKey),
                                                           approved: false, sharedKeyHex: request.sharedKeyHex, seed: key.seed),
                        to: request.address, ed25519: request.ed25519, app: app)
    }

    func setName(_ name: String, app: AppModel) {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard !clean.isEmpty, clean != displayedName else { return }
        let now = Int64(Date().timeIntervalSince1970)
        myName = clean
        myNameAt = now
        save()
        Task {
            await AccountStore.shared.updatePhone(app) { content in
                content.name = clean
                content.nameAt = now
            }
            guard let key = app.key else { return }
            for contact in contacts {
                try? await post(Messenger.Outgoing.profile(from: key.address, avatar: myAvatar, name: clean), to: contact.address, ed25519: contact.ed25519, app: app)
            }
        }
    }

    func setAvatar(_ image: UIImage, app: AppModel) async {
        guard let key = app.key, let dataURL = Self.avatarURL(image) else {
            problem = "That picture couldn't be used."
            return
        }
        myAvatar = dataURL
        save()
        let now = Int64(Date().timeIntervalSince1970)
        await AccountStore.shared.updatePhone(app) { content in
            content.avatar = dataURL
            content.avatarAt = now
        }
        for contact in contacts {
            try? await post(Messenger.Outgoing.profile(from: key.address, avatar: dataURL, name: displayedName), to: contact.address, ed25519: contact.ed25519, app: app)
        }
    }

    static func avatarURL(_ image: UIImage) -> String? {
        let side: CGFloat = 192
        let scale = side / max(image.size.width, image.size.height, 1)
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let resized = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        for quality in [0.8, 0.6, 0.45, 0.3, 0.2] {
            if let jpeg = resized.jpegData(compressionQuality: quality), jpeg.count <= 40_000 {
                return "data:image/jpeg;base64," + jpeg.base64EncodedString()
            }
        }
        return nil
    }

    static func image(fromDataURL text: String) -> UIImage? {
        guard let comma = text.firstIndex(of: ","), text.hasPrefix("data:image/") else { return nil }
        return Data(base64Encoded: String(text[text.index(after: comma)...])).flatMap(UIImage.init(data:))
    }

    func ask(_ question: String, app: AppModel) async {
        let clean = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !thinking else { return }
        if let key = app.key { load(for: key.address) }
        let history = ai.suffix(10).map { Messenger.AITurn(role: $0.fromMe ? "user" : "assistant", content: $0.text) }
        let lastQuestion = ai.last(where: { $0.fromMe })?.text
        let now = Int64(Date().timeIntervalSince1970)
        ai.append(AIMessage(id: UUID().uuidString, fromMe: true, text: clean, ts: now))
        thinking = true
        defer { thinking = false }
        if let local = EgoAI.answer(clean, after: lastQuestion) {
            try? await Task.sleep(for: .milliseconds(400))
            ai.append(AIMessage(id: UUID().uuidString, fromMe: false, text: local, ts: Int64(Date().timeIntervalSince1970)))
            problem = nil
        } else {
            do {
                let answer = try await app.perform { try await $0.askEgoAI(clean, history: history) }
                ai.append(AIMessage(id: UUID().uuidString, fromMe: false, text: answer, ts: Int64(Date().timeIntervalSince1970)))
                problem = nil
            } catch {
                problem = app.message(for: error)
            }
        }
        if ai.count > Self.maxAI { ai.removeFirst(ai.count - Self.maxAI) }
        save()
    }

    func clearAI() {
        ai = []
        save()
    }
}
