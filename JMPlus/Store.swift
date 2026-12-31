// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation
import SwiftUI
import Security
import CryptoKit

private enum CredentialError: LocalizedError {
    case unavailable
    var errorDescription: String? { "无法保存登录凭据，请检查钥匙串后重试" }
}

enum Keychain {
    private static let service = "com.denia.jmreader.auth"

    @discardableResult static func set(_ key: String, _ value: String) -> Bool {
        let data = Data(value.utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
        let attrs: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func get(_ key: String) -> String? { try? readValue(key) }

    static func readValue(_ key: String) throws -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data,
              let value = String(data: data, encoding: .utf8) else { throw JMError.badResponse }
        return value
    }

    @discardableResult static func remove(_ key: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private static let loginLock = NSLock()
    static func readLogin() throws -> (jwt:String, avs:String)? {
        loginLock.lock()
        defer { loginLock.unlock() }
        guard let jwt = try readValue("jwttoken"), !jwt.isEmpty else { return nil }
        return (jwt, try readValue("avs") ?? "")
    }

    static func replaceLogin(token: String?, avs: String?, name: String?) -> Bool {
        loginLock.lock()
        defer { loginLock.unlock() }
        let updates = [("jwttoken", token), ("avs", avs), ("username", name)]
        var previous: [(String, String?)] = []
        func write(_ key: String, _ value: String?) -> Bool {
            if let value { return set(key, value) }
            return remove(key)
        }
        // Read all three items before the first mutation. Never treat a locked
        // or unavailable keychain as an empty account.
        do {
            for (key, _) in updates { previous.append((key, try readValue(key))) }
        } catch { return false }
        for (index, pair) in updates.enumerated() {
            guard write(pair.0, pair.1) else {
                for (k, v) in previous.prefix(index).reversed() { _ = write(k, v) }
                return false
            }
        }
        return true
    }
}


/// Main-actor isolated: this store's @Published state must only ever be
/// mutated on the main thread. Its async helpers used to run on the
/// cooperative pool (non-isolated async funcs don't inherit the caller's
/// actor), so entering the profile page at cold start published from a
/// background thread while SwiftUI's view graph waited on the main
/// thread and the main thread waited on the publisher lock — a
/// three-way deadlock the FRONTBOARD watchdog killed (0x8BADF00D,
/// logs 2026-11-03 16:16 & 16:55).
@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var sessionID = UUID()

    private func resetSession() {
        sessionID = UUID()
        cloudBulkTask?.cancel()
        cloudBulkTask = nil
        pendingChanges.removeAll()
        persistScheduled = false
        folderLoading = false
        cloudLoading = false
        cloudBulkLoading = false
        folderNotice = ""
        lastHoleRepairAt = 0
        cloudOwner = nil
        cloudFavorites = []
        cloudTotal = 0
        cloudPage = 0
        cloudPageSize = 0
        cloudAllFetched = false
        cloudFolderId = "0"
        cloudFolders = []
        folderItems = [:]
        folderTotals = [:]
        folderPages = [:]
        folderBulkDone = []
    }

    @Published private(set) var username: String?
    @Published private(set) var stats: MemberStats?

    struct MemberStats: Codable {
        var exp: Int = 0
        var nextLevelExp: Int = 0
        var level: Int = 0
        var coin: Int = 0
        var favoritesCount: Int = 0
        var favoritesMax: Int = 0
        var portraitOwner: String?
        var portraitFile: String?
    }

    private let statsKey = "jm.memberStats.v1"

    struct Auth { let jwt: String; let avs: String }

    /// Read by the API client on every request; nil when signed out.
    /// nonisolated: it only reads the keychain, and the API client calls
    /// it from background queues on every request.
    nonisolated static var currentAuth: Auth? {
        guard let login = try? Keychain.readLogin() else { return nil }
        return Auth(jwt:login.jwt, avs:login.avs)
    }

    var isLoggedIn: Bool { username != nil }

    var portrait: String? {
        guard let username, stats?.portraitOwner == username else { return nil }
        return stats?.portraitFile
    }

    /// The member id, decoded from the stored login token (SESSION.uid).
    nonisolated static var currentUserId: Int? {
        guard let jwt = Keychain.get("jwttoken") else { return nil }
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let session = obj["SESSION"] as? [String: Any] else { return nil }
        return (session["uid"] as? NSNumber)?.intValue
    }

    init() {
        username = Keychain.get("username")
        if username != nil,
           let data = UserDefaults.standard.data(forKey: statsKey),
           let st = try? JSONDecoder().decode(MemberStats.self, from: data) {
            stats = st
        }
        if let user = username { loadTombstones(for: user); loadRemovedFavs(for: user) }
    }

    private func saveStats() {
        if let st = stats, let data = try? JSONEncoder().encode(st) {
            UserDefaults.standard.set(data, forKey: statsKey)
        }
    }

    /// The favorites endpoint reports the live total on every load; fold it
    /// into the cached stats so the profile strip's 收藏 count never goes stale
    /// (exp / level / coin only exist in the login response).
    func syncFavoritesCount(_ total: Int) {
        guard var st = stats, total > 0, st.favoritesCount != total else { return }
        st.favoritesCount = total
        stats = st
        saveStats()
    }

    /// After a successful check-in the server reports the delta ("Jcoin:2 EXP:2");
    /// fold it into the cached stats so the profile strip stays current.
    func applyCheckinReward(_ msg: String) {
        guard var st = stats else { return }
        if let r = msg.range(of: "Jcoin:(\\d+)", options: .regularExpression) {
            st.coin += Int(msg[r].dropFirst(6)) ?? 0
        }
        if let r = msg.range(of: "EXP:(\\d+)", options: .regularExpression) {
            st.exp += Int(msg[r].dropFirst(4)) ?? 0
        }
        stats = st
        saveStats()
    }

    func signIn(username: String, password: String) async throws {
        let epoch = sessionID
        let info = try await JMClient.shared.login(username: username, password: password)
        guard epoch == sessionID else { throw CancellationError() }
        let jwt = anyString(info["jwttoken"])
        guard !jwt.isEmpty else { throw JMError.badResponse }
        let name = anyString(info["username"]).isEmpty ? username : anyString(info["username"])
        guard Keychain.replaceLogin(token: jwt, avs: anyString(info["s"]), name: name) else {
            throw CredentialError.unavailable
        }
        resetSession()
        self.username = name
        loadTombstones(for: name)
        loadRemovedFavs(for: name)
        loadAddedFavs(for: name)
        var st = MemberStats()
        st.exp = anyInt(info["exp"])
        st.nextLevelExp = anyInt(info["nextLevelExp"])
        st.level = anyInt(info["level"])
        st.coin = anyInt(info["coin"])
        st.favoritesCount = anyInt(info["album_favorites"])
        st.favoritesMax = anyInt(info["album_favorites_max"])
        st.portraitOwner = name
        st.portraitFile = info["photo"] as? String
        stats = st
        saveStats()
    }

    // MARK: - cloud favorites cache (memory + disk snapshot, survives relaunch)
    @Published private(set) var cloudFavorites: [Comic] = []
    @Published private(set) var cloudTotal = 0
    @Published private(set) var cloudLoading = false
    /// Published so FavoritesView can show bulk-load progress; the
    /// load used to run invisibly and looked stuck (2026-12-15 report).
    @Published private(set) var cloudBulkLoading = false
    /// The store-owned bulk-load task (see loadAllCloud). Kept here so
    /// the load outlives whichever view happened to trigger it.
    private var cloudBulkTask: Task<Void, Never>?
    /// True once a bulk load has run to completion: the union of
    /// fetched pages either covers every id the server reports
    /// (locally removed favorites included — they still count in
    /// the server total, so demanding the DISPLAYED count reach
    /// the total made this unreachable and froze earliest-first
    /// sorting) or a full pass surfaced no new ids at all, i.e.
    /// the union has converged on everything reachable.
    @Published private(set) var cloudAllFetched = false
    /// Non-default folders whose bulk load has run to completion
    /// (same semantics as cloudAllFetched, per folder).
    private var folderBulkDone: Set<String> = []
    private var cloudPage = 0
    private var cloudPageSize = 0
    private var cloudOwner: String?

    private struct CloudFavSnapshot: Codable {
        var owner: String
        var total: Int
        var pages: Int
        var pageSize: Int
        var items: [Comic]
        var allFetched: Bool = false

        enum CodingKeys: String, CodingKey { case owner, total, pages, pageSize, items, allFetched }

        init(owner: String, total: Int, pages: Int, pageSize: Int, items: [Comic], allFetched: Bool) {
            self.owner = owner; self.total = total; self.pages = pages
            self.pageSize = pageSize; self.items = items; self.allFetched = allFetched
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            owner = try c.decode(String.self, forKey: .owner)
            total = try c.decode(Int.self, forKey: .total)
            pages = try c.decode(Int.self, forKey: .pages)
            pageSize = try c.decode(Int.self, forKey: .pageSize)
            items = try c.decode([Comic].self, forKey: .items)
            // Snapshots written before build 91 have no allFetched key;
            // a missing flag decodes as false ("not known complete") —
            // displayedCloudFullyLoaded's count check still covers a
            // snapshot whose items already reach the total.
            allFetched = try c.decodeIfPresent(Bool.self, forKey: .allFetched) ?? false
        }
    }
    private let cloudKey = "jm.cloudFav.v1"

    var cloudFullyLoaded: Bool { cloudTotal > 0 && cloudFavorites.count >= cloudTotal }

    // MARK: - cloud favorite folders

    @Published private(set) var cloudFolders: [FavFolder] = []
    @Published private(set) var cloudFolderId: String = "0"
    /// Non-default folders are cached in memory only (the disk snapshot and
    /// the reconcile machinery stay scoped to the default folder).
    private var folderItems: [String: [Comic]] = [:]
    private var folderTotals: [String: Int] = [:]
    private var folderPages: [String: Int] = [:]
    private var folderLoading = false
    /// Ids of folders the user deleted, mapped to deletion time —
    /// hidden locally for good. Two measured facts force this design
    /// (live API probes, 2026-11-04):
    /// 1. JM's folder delete is broken server-side: POST
    ///    favorite_folder type=del returns envelope code 200 with a
    ///    payload of {status: fail, msg: 未知錯誤請聯繫管理員} in
    ///    every encoding/host/parameter variant tried. The delete
    ///    POST is still sent (harmless if JM ever fixes it), but
    ///    the local hide is the only deletion that actually works.
    /// 2. The API hosts disagree about folder_list for 12+ hours,
    ///    flip-flopping between responses, so no server response can
    ///    ever prove a folder is gone — tombstones never expire.
    /// Stored per account: folder ids are only unique per user, and
    /// an account switch must neither leak nor wipe another
    /// account's list. (Builds 36/37 got this wrong twice: the
    /// tombstone was dropped on the first server list missing the
    /// id, and ensureCloudCache wiped it on every cold start because
    /// cloudOwner is memory-only.)
    private var deletedFolderTombstones: [String: TimeInterval] = [:]

    private func tombstoneKey(for user: String) -> String { "jm.deletedFolders.v2.\(user)" }

    private func loadTombstones(for user: String) {
        if let saved = UserDefaults.standard.dictionary(forKey: tombstoneKey(for: user)) as? [String: TimeInterval] {
            deletedFolderTombstones = saved
        } else if let legacy = UserDefaults.standard.dictionary(forKey: "jm.deletedFolders.v1") as? [String: TimeInterval] {
            deletedFolderTombstones = legacy
        } else {
            deletedFolderTombstones = [:]
        }
    }

    private func saveTombstones() {
        guard let user = username else { return }
        UserDefaults.standard.set(deletedFolderTombstones, forKey: tombstoneKey(for: user))
    }

    /// Sign-out only: forget the outgoing account's local deletions.
    private func clearTombstones(for user: String?) {
        deletedFolderTombstones = [:]
        if let user {
            UserDefaults.standard.removeObject(forKey: tombstoneKey(for: user))
        }
        UserDefaults.standard.removeObject(forKey: "jm.deletedFolders.v1")
    }

    // MARK: - removed-favorite tombstones
    /// Albums the user unfavorited IN THIS APP. The favorites hosts
    /// flip-flop for hours (the folder-tombstone lesson), so a merge or
    /// reload can resurrect a just-removed album from a stale list —
    /// and persist the resurrection (build 43 report 2026-11-05: star
    /// turned off, album stayed in the list, back again after
    /// relaunch). While a tombstone lives, list building skips the id.
    /// Cleared when the album is favorited again in-app or the album
    /// endpoint itself reports it favorited; expires after 7 days as
    /// a cross-device safety valve.
    private var removedFavTombstones: [String: TimeInterval] = [:]

    private func removedFavKey(for user: String) -> String { "jm.removedFavs.v1.\(user)" }

    private func loadRemovedFavs(for user: String) {
        let saved = UserDefaults.standard.dictionary(forKey: removedFavKey(for: user)) as? [String: TimeInterval] ?? [:]
        let cutoff = Date().timeIntervalSince1970 - 7 * 24 * 3600
        removedFavTombstones = saved.filter { $0.value > cutoff }
    }

    private func saveRemovedFavs() {
        guard let user = username else { return }
        UserDefaults.standard.set(removedFavTombstones, forKey: removedFavKey(for: user))
    }

    private func isRemovedFav(_ id: String) -> Bool { removedFavTombstones[id] != nil }

    /// The album is favorited again (here, or the server says so):
    /// stop filtering it out of the lists.
    func clearRemovedFav(_ id: String) {
        if removedFavTombstones.removeValue(forKey: id) != nil { saveRemovedFavs() }
    }

    private func clearRemovedFavs(for user: String?) {
        removedFavTombstones = [:]
        if let user { UserDefaults.standard.removeObject(forKey: removedFavKey(for: user)) }
    }

    // MARK: - recently-added favorite pins
    /// Symmetric counterpart to removedFavTombstones: JM's favorites hosts
    /// flip-flop between stale and fresh snapshots for 12+ hours, so a
    /// newly favorited comic can be absent from a stale host's page 1 —
    /// causing reconcile/shrink repair or full-pass reload to erase it and
    /// later resurrect it when a fresh host replies. Pin recent in-app
    /// additions for 24h (cleared immediately on unfavorite or folder move)
    /// so stale mirrors can never drop them in either sort mode.
    private struct AddedFavPin: Codable {
        var comic: Comic
        let addedAt: TimeInterval
    }
    private var addedFavPins: [String: AddedFavPin] = [:]

    private func addedFavKey(for user: String) -> String { "jm.addedFavs.v1.\(user)" }

    private func loadAddedFavs(for user: String) {
        guard let data = UserDefaults.standard.data(forKey: addedFavKey(for: user)),
              let saved = try? JSONDecoder().decode([String: AddedFavPin].self, from: data) else {
            addedFavPins = [:]
            return
        }
        let cutoff = Date().timeIntervalSince1970 - 24 * 3600
        addedFavPins = saved.filter { $0.value.addedAt > cutoff && !isRemovedFav($0.key) }
    }

    private func saveAddedFavs() {
        guard let user = username else { return }
        if let data = try? JSONEncoder().encode(addedFavPins) {
            UserDefaults.standard.set(data, forKey: addedFavKey(for: user))
        }
    }

    private func clearAddedFav(_ id: String) {
        if addedFavPins.removeValue(forKey: id) != nil { saveAddedFavs() }
    }

    private func clearAddedFavs(for user: String?) {
        addedFavPins = [:]
        if let user { UserDefaults.standard.removeObject(forKey: addedFavKey(for: user)) }
    }

    /// Prepend any active pinned additions missing from `cloudFavorites`
    /// (newest addedAt first) so stale host responses never hide them.
    private func ensurePinnedAdditionsInHead() {
        guard !addedFavPins.isEmpty else { return }
        let existing = Set(cloudFavorites.map(\.id))
        let missing = addedFavPins.values
            .filter { !existing.contains($0.comic.id) && !isRemovedFav($0.comic.id) }
            .sorted { $0.addedAt > $1.addedAt }
            .map(\.comic)
        guard !missing.isEmpty else { return }
        cloudFavorites = missing + cloudFavorites
        cloudTotal = max(cloudTotal, cloudFavorites.count)
    }



    /// Folders as shown in pickers: the default folder always comes first.
    var displayFolders: [FavFolder] {
        if cloudFolders.contains(where: { $0.id == "0" }) { return cloudFolders }
        return [FavFolder(id: "0", name: "默认收藏")] + cloudFolders
    }

    var displayedCloud: [Comic] {
        cloudFolderId == "0" ? cloudFavorites : (folderItems[cloudFolderId] ?? [])
    }
    var displayedCloudTotal: Int {
        cloudFolderId == "0" ? cloudTotal : (folderTotals[cloudFolderId] ?? 0)
    }
    var displayedCloudFullyLoaded: Bool {
        if cloudFolderId == "0" {
            if cloudAllFetched { return true }
        } else if folderBulkDone.contains(cloudFolderId) { return true }
        return displayedCloudTotal > 0 && displayedCloud.count >= displayedCloudTotal
    }

    private func noteFolders(_ folders: [FavFolder]) {
        let visible = folders.filter { deletedFolderTombstones[$0.id] == nil }
        if !visible.isEmpty { cloudFolders = visible }
    }

    func switchFolder(_ id: String) async {
        guard id != cloudFolderId else { return }
        cloudFolderId = id
        if id != "0", folderItems[id] == nil { await loadFolderPage() }
    }

    func loadFolderPage(folderId targetFolder: String? = nil, reset: Bool = false) async {
        let epoch = sessionID
        let fid = targetFolder ?? cloudFolderId
        guard fid != "0", !folderLoading, isLoggedIn else { return }
        if reset { folderItems[fid] = []; folderPages[fid] = 0; folderTotals[fid] = 0 }
        let requestingUser = username
        let loaded = folderItems[fid] ?? []
        if !loaded.isEmpty, let t = folderTotals[fid], loaded.count >= t { return }
        folderLoading = true
        cloudLoading = true
        defer { if epoch == sessionID { folderLoading = false; cloudLoading = false } }
        let page = (folderPages[fid] ?? 0) + 1
        for attempt in 0..<2 {
            do {
                let res = try await JMClient.shared.favorites(page: page, folderId: fid)
                guard epoch == sessionID else { return }
                guard username == requestingUser else { return }
                noteFolders(res.folders)
                fillFavoriteCategories(res.items)
                folderTotals[fid] = res.total
                folderPages[fid] = page
                let known = Set(loaded.map(\.id))
                folderItems[fid] = loaded + res.items.filter { !known.contains($0.id) && !isRemovedFav($0.id) }
                return
            } catch {
                if attempt == 0 { try? await Task.sleep(nanoseconds: 300_000_000) }
                guard epoch == sessionID else { return }
            }
        }
    }

    func createFolder(name: String) async {
        let epoch = sessionID
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        // Optimistic: show the folder right away under a pending id. The
        // favorites endpoint can serve a stale folder_list for a few
        // seconds after a write (a created folder only showed up after
        // leaving and re-entering the page), so poll until the real
        // folder (with its server id) shows up and swap the placeholder.
        let pendingId = "pending-" + UUID().uuidString
        cloudFolders.append(FavFolder(id: pendingId, name: name))
        do {
            try await JMClient.shared.favoriteFolderAdd(name: name)
            guard epoch == sessionID else { return }
        } catch {
            guard epoch == sessionID else { return }
            cloudFolders.removeAll { $0.id == pendingId }
            return
        }
        for _ in 0..<5 {
            guard epoch == sessionID else { return }
            if let res = try? await JMClient.shared.favorites(page: 1, folderId: "0"), epoch == sessionID,
               res.folders.contains(where: { $0.name == name }) {
                noteFolders(res.folders)
                return
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard epoch == sessionID else { return }
        }
        cloudFolders.removeAll { $0.id == pendingId }
        await refreshFolderList()
    }

    func deleteFolder(id: String) async {
        let epoch = sessionID
        guard id != "0" else { return }
        let response = try? await JMClient.shared.favorites(page:1,folderId:id)
        guard epoch == sessionID else { return }
        guard let data = response else { folderNotice = "无法检查收藏夹"; return }
        guard data.total == 0 && data.items.isEmpty else { folderNotice = "请先清空收藏夹"; return }
        // Optimistic removal, same stale-read problem as create. The
        // tombstone keeps later (stale) server lists from bringing
        // the folder back — see noteFolders.
        deletedFolderTombstones[id] = Date().timeIntervalSince1970
        saveTombstones()

        let backup = cloudFolders
        cloudFolders.removeAll { $0.id == id }
        folderItems[id] = nil; folderTotals[id] = nil; folderPages[id] = nil
        if cloudFolderId == id { cloudFolderId = "0" }
        do {
            try await JMClient.shared.favoriteFolderDelete(folderId: id)
            guard epoch == sessionID else { return }
        } catch {
            guard epoch == sessionID else { return }
            deletedFolderTombstones[id] = nil
            saveTombstones()
            cloudFolders = backup
            folderNotice = "删除失败，请刷新"
            return
        }
        for _ in 0..<3 {
            guard epoch == sessionID else { return }
            if let res = try? await JMClient.shared.favorites(page: 1, folderId: "0"), epoch == sessionID,
               !res.folders.contains(where: { $0.id == id }) {
                noteFolders(res.folders)
                return
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard epoch == sessionID else { return }
        }
        deletedFolderTombstones[id] = nil
        saveTombstones()
        cloudFolders = backup
        folderNotice = "删除尚未得到云端确认"
    }

    func setFavorite(_ comic:Comic,_ desired:Bool) async throws {
        let epoch = sessionID
        let owner = username
        guard isLoggedIn, pendingChanges.insert(comic.id).inserted else { throw JMError.badResponse }
        defer { if epoch == sessionID { pendingChanges.remove(comic.id) } }
        try await FavoriteSync.set(desired,read:{
            guard epoch == self.sessionID else { throw CancellationError() }
            let state = try await JMClient.shared.album(id:comic.id)
            guard epoch == self.sessionID, owner == self.username, state.id == comic.id else { throw JMError.badResponse }
            return state.isFavorite
        },toggle:{
            guard epoch == self.sessionID, owner == self.username else { throw JMError.badResponse }
            return try await JMClient.shared.toggleFavorite(albumId:comic.id)
        })
        guard epoch == sessionID, owner == username else { throw JMError.badResponse }
        if desired { applyCloudAddition(comic) } else { applyCloudRemoval(aid:comic.id) }
    }
    private var pendingChanges = Set<String>()
    func refreshCurrentFolder() async {
        let epoch = sessionID
        if cloudFolderId == "0" { await reconcileCloudCache() }
        else { folderBulkDone.remove(cloudFolderId); await loadFolderPage(reset:true) }
        guard epoch == sessionID else { return }
        await refreshFolderList()
    }
    func refreshFolderList() async {
        let epoch = sessionID
        if let res = try? await JMClient.shared.favorites(page: 1, folderId: cloudFolderId) {
            guard epoch == sessionID else { return }
            noteFolders(res.folders)
        }
    }

    func moveFavorite(aid: String, toFolder: String) async {
        let epoch = sessionID
        do { try await assign(aid,to:toFolder) }
        catch { guard epoch == sessionID else { return }; folderNotice = "未能确认收藏夹归属，请刷新" }
    }

    @Published var folderNotice = ""
    func rename(_ id:String,name:String) async {
        let epoch = sessionID
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty,id != "0",!id.hasPrefix("pending-") else { return }
        do {
            try await JMClient.shared.renameFolder(id,name:clean)
            guard epoch == sessionID else { return }
            await refreshFolderList()
            guard epoch == sessionID else { return }
            if !cloudFolders.contains(where:{$0.id == id && $0.name == clean}) { folderNotice = "云端暂未确认新名称，请刷新后查看" }
        } catch { guard epoch == sessionID else { return }; folderNotice = "重命名失败" }
    }
    func membership(_ id:String,in folder:String) async throws -> Bool {
        let epoch = sessionID
        let owner = username
        var page = 1
        var seen = Set<String>()
        while true {
            try Task.checkCancellation()
            let r = try await JMClient.shared.favorites(page:page,folderId:folder)
            guard epoch == sessionID, owner == username else { throw JMError.badResponse }
            if r.items.contains(where:{$0.id == id}) { return true }
            let prior = seen.count
            seen.formUnion(r.items.map(\.id))
            if seen.count >= r.total && r.total > 0 || r.items.isEmpty && seen.count >= r.total { return false }
            guard seen.count > prior else { throw JMError.badResponse }
            page += 1
        }
    }
    func applyFolderMove(aid:String,toFolder:String) async {
        // Invalidate custom views only. The default list is owned by the server.
        folderItems.removeAll(); folderTotals.removeAll(); folderPages.removeAll(); folderBulkDone.removeAll()
        if cloudFolderId != "0" { await loadFolderPage(reset:true) }
    }
    func assign(_ id:String,to folder:String) async throws {
        let epoch = sessionID
        let owner = username
        guard isLoggedIn,FavoriteSync.target(folder),pendingChanges.insert(id).inserted else { throw JMError.badResponse }
        defer { if epoch == sessionID { pendingChanges.remove(id) } }
        try await JMClient.shared.favoriteFolderMove(albumId:id,folderId:folder)
        guard epoch == sessionID, owner == username else { throw JMError.badResponse }
        await applyFolderMove(aid:id,toFolder:folder)
        guard epoch == sessionID, owner == username else { throw JMError.badResponse }
        guard try await membership(id,in:folder) else { throw JMError.badResponse }
    }

    /// After a favorite addition: clear any removal tombstone and prepend
    /// the comic to the hydrated default-folder cache so FavoritesView reflects
    /// the change immediately without waiting for a server round-trip.
    func fillFavoriteCategories(_ sources:[Comic]) {
        guard let owner=cloudOwner,owner==username,!sources.isEmpty else { return }
        var changed=false
        for item in sources where !item.categoryTitle.isEmpty && addedFavPins[item.id]?.comic.categoryTitle.isEmpty==true {
            addedFavPins[item.id]?.comic.categoryTitle=item.categoryTitle
            changed=true
        }
        if changed { saveAddedFavs() }
        let filled=Comic.fillingCategories(cloudFavorites,from:sources)
        if filled != cloudFavorites {
            cloudFavorites=filled
            persistCloudSnapshot()
        }
    }

    func applyCloudAddition(_ comic: Comic) {
        clearRemovedFav(comic.id)
        addedFavPins[comic.id] = AddedFavPin(comic: comic, addedAt: Date().timeIntervalSince1970)
        saveAddedFavs()
        guard cloudOwner == username else { return }
        if !cloudFavorites.contains(where: { $0.id == comic.id }) {
            cloudFavorites.insert(comic, at: 0)
            cloudTotal = max(cloudTotal + 1, cloudFavorites.count)
            syncFavoritesCount(cloudTotal)
            persistCloudSnapshot()
        }
    }

    /// After an unfavorite: drop the comic from every cached list and
    /// fix the totals (mirrors applyFolderMove's cache surgery).
    func applyCloudRemoval(aid: String) {
        clearAddedFav(aid)
        removedFavTombstones[aid] = Date().timeIntervalSince1970
        saveRemovedFavs()
        if cloudFavorites.contains(where: { $0.id == aid }) {
            cloudFavorites.removeAll { $0.id == aid }
            cloudTotal = max(0, cloudTotal - 1)
            syncFavoritesCount(cloudTotal)
            persistCloudSnapshot()
        }
        for key in Array(folderItems.keys) {
            if folderItems[key]?.contains(where: { $0.id == aid }) == true {
                folderItems[key]?.removeAll { $0.id == aid }
                if let items = folderItems[key] { folderTotals[key] = items.count }
            }
        }
    }

    private var persistScheduled = false
    private var persistGen = 0

    /// Encoding a 1000+ item snapshot on the main thread was part of the
    /// profile-page hitch: encode detached, and coalesce bursts (paging
    /// calls this per page) into one write with the latest state.
    private func persistCloudSnapshot() {
        guard let owner = cloudOwner else { return }
        persistGen += 1
        if persistScheduled { return }
        persistScheduled = true
        writeCloudSnapshot(owner: owner)
    }

    /// The writer re-checks the generation when it lands: if the list
    /// changed while a write was in flight, the coalescing used to drop
    /// the newer state entirely — a removal right after a page load
    /// never reached disk and the album resurrected on relaunch. Now
    /// the latest state is written again instead of just clearing the
    /// flag.
    private func writeCloudSnapshot(owner: String) {
        let gen = persistGen
        let snap = CloudFavSnapshot(owner: owner, total: cloudTotal, pages: cloudPage,
                                    pageSize: cloudPageSize, items: cloudFavorites,
                                    allFetched: cloudAllFetched)
        let key = cloudKey
        let epoch = sessionID
        Task { [weak self] in
            let data = await Task.detached(priority: .utility) {
                try? JSONEncoder().encode(snap)
            }.value
            guard let self, self.sessionID == epoch else { return }
            self.persistScheduled = false
            guard self.username == owner, self.cloudOwner == owner else { return }
            if self.persistGen != gen {
                self.persistScheduled = true
                self.writeCloudSnapshot(owner: owner)
            } else if let data {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }

    private func hydrateCloudFromDisk() async {
        let epoch = sessionID
        guard let data = UserDefaults.standard.data(forKey: cloudKey) else { return }
        let snap = await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(CloudFavSnapshot.self, from: data)
        }.value
        guard epoch == sessionID else { return }
        guard let snap, snap.owner == username else { return }
        cloudFavorites = snap.items.filter { !isRemovedFav($0.id) }
        cloudTotal = snap.total
        cloudPage = snap.pages
        cloudPageSize = snap.pageSize
        cloudAllFetched = snap.allFetched
        ensurePinnedAdditionsInHead()
        // Self-heal: a snapshot claiming completeness while holding far
        // fewer items than the server total is a half-load persisted by
        // the old completion rule (failed pages counted as converged).
        // Distrust the flag so the next ensure/reconcile re-runs the
        // union loader. Locally removed favorites legitimately explain
        // a small shortfall, hence the tombstone allowance.
        if snap.allFetched, snap.items.count + removedFavTombstones.count < snap.total {
            cloudAllFetched = false
        }
    }

    /// Reset only when the signed-in account changes. Warm cache (memory or disk)
    /// is shown instantly; a one-page check in the background catches changes.
    // Read the account-wide list without switching the user's selected folder.
    // A failed refresh may only fall back to a snapshot from the same owner.
    func currentRecommendationCloud(_ snapshot:[Comic]) -> [Comic] {
        guard isLoggedIn else { return [] }
        return (snapshot + addedFavPins.values.map(\.comic)).filter { !isRemovedFav($0.id) }
    }

    func recommendationCloud() async -> (items:[Comic],partial:Bool) {
        let epoch = sessionID
        guard let owner = username else { return ([],false) }
        var cached = cloudOwner == owner ? cloudFavorites : []
        if cached.isEmpty, let data = UserDefaults.standard.data(forKey:cloudKey) {
            let snapshot = await Task.detached {
                try? JSONDecoder().decode(CloudFavSnapshot.self,from:data)
            }.value
            guard epoch == sessionID else { return ([],true) }
            if snapshot?.owner == owner { cached = snapshot?.items ?? [] }
        }
        var result = [Comic]()
        var seen = Set<String>()
        var complete = false
        var page = 1
        while username == owner && !Task.isCancelled {
            guard let batch = try? await JMClient.shared.favorites(page:page,folderId:"0",preferSingleHost:true) else { break }
            guard epoch == sessionID else { return ([],true) }
            let before = seen.count
            for comic in batch.items where !comic.id.isEmpty && seen.insert(comic.id).inserted {
                result.append(comic)
            }
            if batch.total > 0 && seen.count >= batch.total { complete = true; break }
            if batch.items.isEmpty { complete = batch.total == 0; break }
            if before == seen.count { break }
            page += 1
        }
        guard username == owner, !Task.isCancelled else { return ([],true) }
        loadAddedFavs(for:owner)
        if !complete { result += cached }
        return (currentRecommendationCloud(result),!complete)
    }

    private var lastCloudCheck=Date.distantPast
    func ensureCloudCache() async {
        let epoch = sessionID
        guard isLoggedIn else { return }
        if cloudOwner != username {
            lastCloudCheck = .distantPast
            cloudOwner = username
            cloudBulkTask?.cancel()
            cloudBulkTask = nil
            cloudFavorites = []; cloudPage = 0; cloudTotal = 0; cloudPageSize = 0; cloudAllFetched = false; folderBulkDone = []
            cloudFolders = []; cloudFolderId = "0"
            folderItems = [:]; folderTotals = [:]; folderPages = [:]
            if let user = username { loadTombstones(for: user); loadRemovedFavs(for: user); loadAddedFavs(for: user) }
            await hydrateCloudFromDisk()
            guard epoch == sessionID else { return }
        }

        if cloudFavorites.isEmpty {
            await loadCloudPage()
        } else if Date().timeIntervalSince(lastCloudCheck)>300 {
            await reconcileCloudCache()
        }
    }

    /// Cache check that does NOT nuke the whole cache on any change.
    /// The old validate cleared everything whenever the newest favorite
    /// or the total moved — for an active account that meant a full
    /// 55-page refetch on most profile visits, which is exactly the
    /// heavy path behind the intermittent profile freezes. Now:
    /// additions at the front are prepended after a short overlap walk,
    /// and a SHRINK must first be confirmed by a second read and is
    /// then repaired in place by id (see repairShrunkCloudCache).
    private func reconcileCloudCache() async {
        let epoch = sessionID
        guard let user=username,let res = try? await JMClient.shared.favorites(page: 1),user==username else { return }
        guard epoch == sessionID else { return }
        lastCloudCheck=Date()
        noteFolders(res.folders)
        fillFavoriteCategories(res.items)
        if res.total == cloudTotal && res.items.first?.id == cloudFavorites.first?.id {
            if cloudAllFetched || cloudFavorites.count + removedFavTombstones.count >= cloudTotal {
                cloudAllFetched = true
                return // cache is fresh
            }
            // Total and head match but the list itself is short: an
            // earlier load was holed by shifting host snapshots and
            // declared itself complete. Heal with union passes.
            await loadAllCloud()
            return
        }
        // Recent in-app additions may not yet exist on a stale mirror;
        // discount pinned additions before treating a smaller server total
        // as a real shrink.
        let unpinnedCount = max(0, cloudFavorites.count - addedFavPins.count)
        if res.total < unpinnedCount {
            // A single page-1 read saying the total SHRANK used to
            // clear the whole cache and reload from page 1. But the
            // favorites hosts serve shifting snapshots for hours, so a
            // transiently small total nuked a complete 1000+ list —
            // and until the slow reload finished, the shelf fell back
            // to server order, silently flipping earliest-first
            // sorting to newest-first. Confirm the shrink with a
            // second read before touching anything; an unconfirmed
            // shrink leaves the cache exactly as it is.
            guard let confirm = try? await JMClient.shared.favorites(page: 1),
                  epoch == sessionID, confirm.total < unpinnedCount else { return }
            if confirm.items.count > 0 { cloudPageSize = confirm.items.count }
            await repairShrunkCloudCache(serverTotal: confirm.total)
            return
        }
        // Match against ANY known cached id (not only cloudFavorites.first):
        // when a newly added comic sits at index 0 locally but a stale mirror
        // hasn't synced it yet, checking only .first missed the overlap and
        // nuked the entire cache, making the new comic disappear and reappear.
        let knownIds = Set(cloudFavorites.map(\.id))
        var fresh: [Comic] = []
        var freshIds = Set<String>()
        var pageItems = res.items
        var overlapped = false
        for page in 1...3 {
            if page > 1 {
                guard let next = try? await JMClient.shared.favorites(page: page) else { break }
                guard epoch == sessionID else { return }
                pageItems = next.items
            }
            for item in pageItems {
                if knownIds.contains(item.id) { overlapped = true; break }
                if isRemovedFav(item.id) || !freshIds.insert(item.id).inserted { continue }
                fresh.append(item)
            }
            if overlapped { break }
        }
        if overlapped {
            if !fresh.isEmpty {
                cloudFavorites = fresh + cloudFavorites
            }
            ensurePinnedAdditionsInHead()
            let nextTotal = max(res.total, cloudFavorites.count)
            if !fresh.isEmpty || nextTotal != cloudTotal {
                cloudTotal = nextTotal
                syncFavoritesCount(nextTotal)
                persistCloudSnapshot()
            }
        } else {
            cloudFavorites = []; cloudPage = 0; cloudTotal = 0; cloudPageSize = 0; cloudAllFetched = false; folderBulkDone = []
            await loadCloudPage()
        }
    }

    /// Confirmed-shrink repair, in place: fetch every page once and
    /// keep only the cached albums the server still lists, dropping
    /// the rest by id. Local order is preserved and the on-screen
    /// list is never cleared, so a shrink can no longer flip
    /// earliest-first display back to server order while a
    /// from-scratch reload crawls. The repair only runs when EVERY
    /// page actually arrived — a partial picture would delete albums
    /// that merely sit on a page that failed.
    private func repairShrunkCloudCache(serverTotal: Int) async {
        let epoch = sessionID
        guard cloudPageSize > 0, serverTotal > 0 else { return }
        let totalPages = Int(ceil(Double(serverTotal) / Double(cloudPageSize)))
        let fetched = await fetchFavoritePages(Array(1...totalPages))
        guard epoch == sessionID else { return }
        guard fetched.count == totalPages else { return }
        var serverIds = Set<String>()
        for p in 1...totalPages { for item in fetched[p] ?? [] { serverIds.insert(item.id) } }
        let before = cloudFavorites.count
        cloudFavorites = cloudFavorites.filter { serverIds.contains($0.id) || addedFavPins[$0.id] != nil }
        ensurePinnedAdditionsInHead()
        cloudTotal = max(serverTotal, cloudFavorites.count)
        syncFavoritesCount(cloudTotal)
        if cloudFavorites.count >= serverTotal { cloudAllFetched = true }
        if cloudFavorites.count != before { persistCloudSnapshot() }
        // The shrink may coincide with additions at the head (the
        // overlap walk above never ran): union whatever is missing.
        if cloudFavorites.count < serverTotal { await loadAllCloud() }
    }

    private var lastHoleRepairAt: TimeInterval = 0

    /// Re-run the union loader when the cached list is short of the
    /// server total, at most once a minute — a total that counts items
    /// this folder can never see must not spin the loader.
    private func repairCloudHoles() async {
        let now = Date().timeIntervalSince1970
        guard now - lastHoleRepairAt > 60 else { return }
        lastHoleRepairAt = now
        // Direct perform, NOT loadAllCloud(): this is called from
        // loadCloudPage, which the bulk task itself calls — joining
        // the store task from inside it would wait on itself forever.
        await performLoadAllCloud(fromPageLoad: true)
    }

    func loadCloudPage() async {
        let epoch = sessionID
        guard !cloudLoading, isLoggedIn else { return }
        if cloudFolderId != "0" { await loadFolderPage(); return }
        if !cloudFavorites.isEmpty && cloudFullyLoaded { return }
        if cloudPageSize > 0, cloudTotal > 0,
           cloudPage >= Int(ceil(Double(cloudTotal) / Double(cloudPageSize))) {
            // Pages attempted is NOT completeness: shifting host
            // snapshots can leave holes between pages. Only the
            // unique count vs the server total proves the list whole.
            if cloudFavorites.count + removedFavTombstones.count >= cloudTotal {
                cloudAllFetched = true
            } else {
                await repairCloudHoles()
            }
            return
        }
        cloudLoading = true
        defer { if epoch == sessionID { cloudLoading = false } }
        do {
            let user=username
            let res = try await JMClient.shared.favorites(page: cloudPage + 1)
            guard epoch == sessionID else { return }
            guard user==username else { return }
            fillFavoriteCategories(res.items)
            if cloudPage==0 { lastCloudCheck=Date() }
            noteFolders(res.folders)
            cloudTotal = res.total
            syncFavoritesCount(res.total)
            if cloudPageSize == 0 { cloudPageSize = res.items.count }
            cloudPage += 1
            let known = Set(cloudFavorites.map(\.id))
            cloudFavorites += res.items.filter { !known.contains($0.id) && !isRemovedFav($0.id) }
            ensurePinnedAdditionsInHead()
            persistCloudSnapshot()
        } catch { /* keep cache */ }
    }

    /// Mirrors FavoritesView's @AppStorage("jm.favSortNewest")
    /// (absent key = the view's default, newest first).
    private var favSortNewest: Bool {
        UserDefaults.standard.object(forKey: "jm.favSortNewest") as? Bool ?? true
    }

    /// Bulk-load entry point. The WORK runs in a store-owned
    /// unstructured task, not in the caller's: view .task lifetimes
    /// are cancelled the moment the view goes away (switching tabs
    /// mid-load was enough), which used to kill the load halfway and
    /// leave the list permanently short — and, for earliest-first
    /// sorting, permanently un-reversed. Callers that arrive while a
    /// load is already running join it instead of starting a second.
    func loadAllCloud() async {
        let epoch = sessionID
        if let task = cloudBulkTask { await task.value; return }
        cloudBulkTask = Task { [weak self] in
            guard let self, self.sessionID == epoch else { return }
            await self.performLoadAllCloud()
            guard self.sessionID == epoch else { return }
            self.cloudBulkTask = nil
        }
        if let task = cloudBulkTask { await task.value }
    }

    /// Load every remaining page CONCURRENTLY (sequential paging was the slow part).
    /// fromPageLoad: repairCloudHoles calls this from inside
    /// loadCloudPage, where cloudLoading is already true (held by the
    /// caller) — waiting for it would wait on ourselves.
    private func performLoadAllCloud(fromPageLoad: Bool = false) async {
        let epoch = sessionID
        if cloudFolderId != "0" {
            guard !cloudBulkLoading else { return }
            cloudBulkLoading = true
            defer { if epoch == sessionID { cloudBulkLoading = false } }
            // Non-default folders: page through everything, then pass
            // again from page 1 while the count is short of the total —
            // the same shifting-snapshot holes as the default folder,
            // and loadFolderPage already unions by id.
            let fid = cloudFolderId
            let folderCount: () -> Int = { self.folderItems[fid]?.count ?? 0 }
            let folderFull: () -> Bool = {
                if self.folderBulkDone.contains(fid) { return true }
                let t = self.folderTotals[fid] ?? 0
                return t > 0 && folderCount() >= t
            }
            var passes = 0
            while passes < 3 {
                passes += 1
                let before = folderCount()
                var guardPages = 0
                while !folderFull(), guardPages < 200 {
                    let b = folderCount()
                    await loadFolderPage(folderId: fid)
                    guard epoch == sessionID else { return }
                    guardPages += 1
                    if folderCount() == b { break }
                }
                if folderFull() { break }
                if folderCount() <= before { break }
                folderPages[fid] = 0
            }
            // Only a genuinely complete folder counts as done; marking
            // a short folder done froze it half-loaded (same lesson as
            // the default folder's completion rule below).
            if folderFull() { folderBulkDone.insert(fid) }
            return
        }
        // Two view tasks can ask for this at once; overlapping runs used to
        // interleave their mutations of the published favorites array.
        guard !cloudBulkLoading else { return }
        // A single-page load may be in flight (sort toggled mid-load);
        // wait for it instead of silently abandoning the bulk load.
        var waited = 0
        while cloudLoading, !fromPageLoad, waited < 25 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard epoch == sessionID else { return }
            waited += 1
        }
        guard !cloudBulkLoading, !cloudLoading || fromPageLoad else { return }
        cloudBulkLoading = true
        defer { if epoch == sessionID { cloudBulkLoading = false } }
        if cloudFavorites.isEmpty { await loadCloudPage() }
        guard epoch == sessionID else { return }
        guard isLoggedIn, cloudTotal > 0, cloudPageSize > 0 else { return }
        let totalPages = Int(ceil(Double(cloudTotal) / Double(cloudPageSize)))
        // Completeness is unique items vs the server total — NEVER
        // pages attempted. (The build-42 crash fix made "all pages
        // fetched" mean complete; that was crash-safe but lossy.) The
        // favorites hosts serve shifting snapshots for hours, so one
        // pass over the pages skips whatever fell between two
        // snapshots, and a failed page used to merge as an empty one.
        // The holed list was then marked complete and persisted —
        // a 1125-total account showing far fewer in the shelf while
        // the official app showed them all (2026-12-05 report).
        // Union passes over the pages until the count reaches the
        // total or a pass adds nothing new; each pass gaps different
        // items, so the union converges on the full set.
        // Merge into a LOCAL array and publish ONCE. Appending item-by-item
        // fired objectWillChange per comic (~1000 publishes for a big
        // account), each re-rendering the whole favorites grid on the main
        // thread — the profile page froze solid and the scene watchdog
        // killed the app (0x8BADF00D, crash log 2026-11-03). The one
        // exception is earliest-first mode, which publishes per fetched
        // wave so the tail lands early (see the branch below).
        // Completeness is measured against serverSeen — every unique
        // id the server returned, locally removed ones included. They
        // still count in the server total, so measuring the displayed
        // (post-filter) count against the total never reaches it once
        // a single favorite was removed in-app, and earliest-first
        // sorting stayed locked off forever (build 91 report). A pass
        // that surfaces no new ids at all also completes the load:
        // the union has converged on everything the shifting
        // snapshots will ever show.
        var merged = cloudFavorites
        var serverSeen = Set(merged.map(\.id))
        var complete = serverSeen.count >= cloudTotal
        var pass = 0
        while !complete, pass < 4 {
            pass += 1
            let pages: [Int]
            if pass == 1, cloudPage > 0, cloudPage < totalPages {
                pages = Array((cloudPage + 1)...totalPages)
            } else {
                pages = Array(1...totalPages)
            }
            if pages.isEmpty { break }
            let seenBefore = serverSeen.count
            let baseMerged = merged
            let baseSeen = serverSeen
            let isFullPass = (pages.first == 1 && pages.last == totalPages)
            var buffered: [Int: [Comic]] = [:]
            var missingPages: [Int] = []

            func rebuildFromBuffer() {
                var waveMerged: [Comic] = []
                var waveSeen = Set<String>()
                // Keep active in-app additions pinned at the head so a stale
                // host pass never makes a newly favorited comic disappear.
                let activePins = self.addedFavPins.values
                    .filter { !self.isRemovedFav($0.comic.id) }
                    .sorted { $0.addedAt > $1.addedAt }
                    .map(\.comic)
                if isFullPass {
                    for pin in activePins where waveSeen.insert(pin.id).inserted {
                        waveMerged.append(pin)
                    }
                    // Full pass: place any cached items not yet covered by
                    // buffered pages first so count never drops mid-load, then
                    // append buffered pages in strict ascending page order so
                    // earliest-first reversal always shows the true tail first
                    // and the finished pass heals into canonical 1...N order.
                    var bufferedIds = Set<String>()
                    for p in pages {
                        for item in buffered[p] ?? [] { bufferedIds.insert(item.id) }
                    }
                    for item in baseMerged where !bufferedIds.contains(item.id) && !isRemovedFav(item.id) {
                        if waveSeen.insert(item.id).inserted { waveMerged.append(item) }
                    }
                    for p in pages {
                        for item in buffered[p] ?? [] where waveSeen.insert(item.id).inserted && !isRemovedFav(item.id) {
                            waveMerged.append(item)
                        }
                    }
                } else {
                    waveMerged = baseMerged
                    waveSeen = baseSeen
                    for p in pages {
                        for item in buffered[p] ?? [] where waveSeen.insert(item.id).inserted && !isRemovedFav(item.id) {
                            waveMerged.append(item)
                        }
                    }
                }
                let labels=cloudFavorites.filter { !$0.categoryTitle.isEmpty } + buffered.values.flatMap { $0 }
                merged = Comic.fillingCategories(waveMerged,from:labels)
                serverSeen = waveSeen
                if merged.count != cloudFavorites.count { cloudFavorites = merged }
            }

            // Fetch in waves of 12 (aligned with httpMaximumConnectionsPerHost).
            // Earliest-first fetches tail-first so the earliest comics land on
            // the very first wave; newest-first fetches head-first. Never break
            // early on pass 1 before all pages are fetched: a stale cloudTotal
            // slightly smaller than the true count would otherwise skip entire
            // pages at the end of the pass.
            let fetchOrder = favSortNewest ? pages : pages.sorted(by: >)
            for chunkStart in stride(from: 0, to: fetchOrder.count, by: 12) {
                let chunk = Array(fetchOrder[chunkStart..<min(chunkStart + 12, fetchOrder.count)])
                let fetched = await fetchFavoritePages(chunk, preferSingleHost: true)
                guard epoch == sessionID else { return }
                for p in chunk {
                    if let items = fetched[p] { buffered[p] = items }
                    else { missingPages.append(p) }
                }
                rebuildFromBuffer()
                if pass > 1, serverSeen.count >= cloudTotal { complete = true; break }
            }

            // Targeted retries for ONLY the failed pages in this pass (instead
            // of re-blasting all ~55 pages), falling back to multi-host racing
            // so a flaky pinned host cannot leave permanent holes.
            var retryRound = 0
            while !missingPages.isEmpty, retryRound < 3 {
                retryRound += 1
                try? await Task.sleep(nanoseconds: UInt64(retryRound) * 500_000_000)
                guard epoch == sessionID else { return }
                let toRetry = missingPages
                missingPages = []
                let recovered = await fetchFavoritePages(toRetry, preferSingleHost: false)
                guard epoch == sessionID else { return }
                for p in toRetry {
                    if let items = recovered[p] { buffered[p] = items }
                    else { missingPages.append(p) }
                }
                rebuildFromBuffer()
            }

            let failedPages = missingPages.count
            if failedPages == 0, serverSeen.count >= cloudTotal { complete = true; break }
            // Converged ONLY when every page actually returned and a
            // full pass surfaced no new ids. With failed pages, loop
            // again; if passes run out with failures outstanding, complete
            // stays false so the next visit or retry button resumes cleanly.
            if failedPages == 0, serverSeen.count == seenBefore { complete = true; break }
        }
        if merged != cloudFavorites { cloudFavorites = merged }
        fillFavoriteCategories(merged)
        if complete { cloudPage = totalPages }
        cloudAllFetched = complete
        persistCloudSnapshot()
    }

    /// Fetch a set of default-folder favorites pages in waves of 12
    /// (matching URLSession's per-host connection limit so requests do not
    /// queue behind 6-socket contention and cascade into 12s timeouts).
    /// A page whose request fails is retried twice more; a page that still
    /// fails is ABSENT from the result — never present-but-empty — so a hole
    /// is distinguishable from a genuinely empty page.
    private func fetchFavoritePages(_ pages: [Int], preferSingleHost: Bool = true) async -> [Int: [Comic]] {
        let epoch = sessionID
        var out: [Int: [Comic]] = [:]
        for waveStart in stride(from: 0, to: pages.count, by: 12) {
            let wave = Array(pages[waveStart..<min(waveStart + 12, pages.count)])
            let waveResult = await withTaskGroup(of: (Int, [Comic]?).self, returning: [Int: [Comic]?].self) { group in
                for p in wave {
                    group.addTask {
                        for attempt in 0..<3 {
                            guard !Task.isCancelled, await self.sessionID == epoch else { return (p, nil) }
                            // First attempt uses the pinned host for snapshot
                            // consistency; retries race all hosts to recover.
                            let single = preferSingleHost && attempt == 0
                            if let r = try? await JMClient.shared.favorites(page: p, preferSingleHost: single) {
                                return (p, r.items)
                            }
                            if attempt < 2 {
                                try? await Task.sleep(nanoseconds: 300_000_000)
                            }
                        }
                        return (p, nil)
                    }
                }
                var o: [Int: [Comic]?] = [:]
                for await (p, items) in group { o[p] = items }
                return o
            }
            guard epoch == sessionID else { return [:] }
            for (p, items) in waveResult { if let items { out[p] = items } }
        }
        return out
    }

    func signOut() {
        let outgoing = username
        guard Keychain.replaceLogin(token: nil, avs: nil, name: nil) else {
            folderNotice = "钥匙串未能清除，注销未完成，请重试"
            return
        }
        resetSession()
        username = nil
        stats = nil
        cloudFavorites = []; cloudTotal = 0; cloudPage = 0; cloudPageSize = 0; cloudOwner = nil; lastCloudCheck = .distantPast; cloudAllFetched = false; folderBulkDone = []
        cloudFolders = []; cloudFolderId = "0"
        folderItems = [:]; folderTotals = [:]; folderPages = [:]

        clearRemovedFavs(for: outgoing)
        clearAddedFavs(for: outgoing)
        UserDefaults.standard.removeObject(forKey: cloudKey)
        UserDefaults.standard.removeObject(forKey: statsKey)
    }
}

final class AppState: ObservableObject {
    @Published var selectedTab: Int = 0
    var pendingScope = 0
    @Published var pendingSearch: String?
    @Published var searchFocusToken: Int = 0
    @Published var gridColumns: Int {
        didSet { UserDefaults.standard.set(gridColumns, forKey: "jm.gridColumns") }
    }

    init() {
        let saved = UserDefaults.standard.integer(forKey: "jm.gridColumns")
        gridColumns = [2, 3, 4].contains(saved) ? saved : 4
    }

    func requestSearch(_ query: String, scope:Int = 0) {
        pendingScope = scope
        pendingSearch = query
        goSearch()
    }

    func goSearch() {
        selectedTab = 1
        searchFocusToken += 1
    }

    func cycleColumns() {
        gridColumns = gridColumns >= 4 ? 2 : gridColumns + 1
    }
}

final class LibraryStore: ObservableObject {
    @Published private(set) var favorites: [Comic] = []
    /// albumId -> timeIntervalSince1970 when it was favorited (for sorting)
    @Published private(set) var favDates: [String: Double] = [:]
    /// albumId -> (chapterId, pageIndex). Deliberately NOT @Published: the
    /// reader saves progress on every page turn, and publishing each save
    /// re-rendered the detail view underneath mid-push, popping the reader
    /// straight back (same failure as the tag/author caches). Saves are
    /// silent; `noteProgressChanged()` is called when the reader closes
    /// so surfaces showing progress refresh once, at a safe moment.
    private(set) var progress: [String: ProgressEntry] = [:]
    @Published private(set) var progressTick = 0

    func noteProgressChanged() { progressTick &+= 1 }

    struct ProgressEntry: Codable {
        var chapterId: String
        var chapterName: String
        var page: Int
        var updatedAt: Double
        var albumName: String? = nil
        var point:ReadingPoint? = nil
        var chapterNumber:Int?
        var chapterCount:Int?
        var isSingleChapter:Bool?
        var directoryName:String?
    }

    private(set) var favoritesReadable = true
    private var favURL: URL
    private var progKey = "jm.progress.v1"
    private var favDatesKey = "jm.favdates.v1"

    init() {
        SourceMigration.run()
        favURL = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Profiles")
        switchUser(Profile.current)
    }

    @Published private(set) var activeProfile = ""
    func switchUser(_ profile:String) {
        let docs = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Profiles").appendingPathComponent(profile)
        try? FileManager.default.createDirectory(at:docs,withIntermediateDirectories:true)
        favURL = docs.appendingPathComponent("favorites.json")
        progKey = "jm.progress.v1." + profile
        defer { activeProfile = profile; journal = ReaderJournal.load(profile)
            let key = "jm.readMigrated."+profile
            if !UserDefaults.standard.bool(forKey:key) {
                updateJournal { $0.read.formUnion(progress.values.map(\.chapterId)) }
                UserDefaults.standard.set(true,forKey:key)
            }
        }
        favDatesKey = "jm.favdates.v1." + profile
        favorites = []
        favDates = [:]
        progress = [:]
        noteProgressChanged()
        favoritesReadable = true
        do { favorites = try JSONDecoder().decode([Comic].self, from: Data(contentsOf: favURL)) }
        catch CocoaError.fileReadNoSuchFile { favorites = [] }
        catch { favoritesReadable = false }
        if let data = UserDefaults.standard.data(forKey: progKey),
           let map = try? JSONDecoder().decode([String: ProgressEntry].self, from: data) {
            progress = map
        }
        if let data = UserDefaults.standard.data(forKey: favDatesKey),
           let map = try? JSONDecoder().decode([String: Double].self, from: data) {
            favDates = map
        }
        if favDates.isEmpty && !favorites.isEmpty {
            // legacy favorites have no timestamps; synthesize from list order (newest first)
            let now = Date().timeIntervalSince1970
            for (i, c) in favorites.enumerated() { favDates[c.id] = now - Double(i) * 3600 }
            saveFavDates()
        }
    }

    func favDate(for comic: Comic) -> Double { favDates[comic.id] ?? 0 }

    private func saveFavDates() {
        if let data = try? JSONEncoder().encode(favDates) {
            UserDefaults.standard.set(data, forKey: favDatesKey)
        }
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains { $0.id == id } }

    func fillFavoriteCategory(_ comic:Comic) {
        guard favoritesReadable else { return }
        guard !comic.categoryTitle.isEmpty,let index=favorites.firstIndex(where:{ $0.id==comic.id && $0.categoryTitle.isEmpty }) else { return }
        favorites[index].categoryTitle=comic.categoryTitle
        if let data=try? JSONEncoder().encode(favorites) { try? data.write(to:favURL,options:[.atomic,.completeFileProtection]) }
    }

    func toggleFavorite(_ comic: Comic) {
        guard favoritesReadable else { return }
        if isFavorite(comic.id) {
            favorites.removeAll { $0.id == comic.id }
            favDates[comic.id] = nil
        } else {
            favorites.insert(comic, at: 0)
            favDates[comic.id] = Date().timeIntervalSince1970
        }
        saveFavDates()
        if let data = try? JSONEncoder().encode(favorites) {
            try? data.write(to: favURL, options: [.atomic,.completeFileProtection])
        }
    }

    @Published var journal = ReaderJournal()
    func acceptRestoredJournal(_ value: ReaderJournal) { journal = value }
    func updateJournal(_ change:(inout ReaderJournal)->Void) {
        var copy = journal
        change(&copy)
        journal = copy
        if let data = try? JSONEncoder().encode(copy) { UserDefaults.standard.set(data,forKey:"jm.journal."+activeProfile) }
    }
    private var hiddenKey:String { progKey+".hidden" }
    private var hidden:Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey:hiddenKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue),forKey:hiddenKey) }
    }
    var visibleHistory:[String:ProgressEntry] {
        let excluded = hidden
        return progress.filter { !excluded.contains($0.key) }
    }
    func removeHistory(_ ids:Set<String>,erase:Bool) {
        updateJournal { j in for id in ids { j.activity[id] = nil } }
        if erase {
            for id in ids { progress[id] = nil }
            hidden.subtract(ids)
            persistProgress()
        } else { hidden.formUnion(ids) }
        noteProgressChanged()
    }

    func progressFor(albumId: String) -> ProgressEntry? { progress[albumId] }

    func saveProgress(albumId: String, chapterId: String, chapterName: String, page: Int, albumName: String = "",point:ReadingPoint? = nil,episode:Episode = Episode()) {
        guard !PrivateMode.enabled else { return }
        if hidden.contains(albumId) { hidden.remove(albumId) }
        let name = albumName.isEmpty ? progress[albumId]?.albumName : albumName
        var entry = ProgressEntry(chapterId: chapterId, chapterName: chapterName,
                                          page: page, updatedAt: Date().timeIntervalSince1970,
                                          albumName: name,point:point)
        let previous=progress[albumId]
        entry.episode=previous?.chapterId==chapterId ? episode.keeping(previous?.episode ?? Episode()):episode
        progress[albumId]=entry
        persistProgress()
    }

    func removeProgress(albumId: String) {
        updateJournal { $0.activity[albumId] = nil }
        progress[albumId] = nil
        persistProgress()
        noteProgressChanged()
    }

    func clearProgress() {
        updateJournal { $0.activity.removeAll() }
        progress = [:]
        persistProgress()
        noteProgressChanged()
    }

    /// Fill in a missing album title (entries recorded before titles were stored).
    @MainActor func enrich(_ album:String,chapter:String,profile:String,title:String,episode:Episode) {
        guard !PrivateMode.enabled,profile==activeProfile,var entry=progress[album],entry.chapterId==chapter else { return }
        let merged=episode.keeping(entry.episode)
        let missing=(entry.albumName ?? "").isEmpty && !title.isEmpty
        guard missing || entry.episode != merged else { return }
        if missing { entry.albumName=title }
        entry.episode=merged
        progress[album]=entry
        persistProgress()
        noteProgressChanged()
    }

    func backfillProgressName(albumId: String, name: String) {
        guard var e = progress[albumId], (e.albumName ?? "").isEmpty, !name.isEmpty else { return }
        e.albumName = name
        progress[albumId] = e
        persistProgress()
    }

    private func persistProgress() {
        if let data = try? JSONEncoder().encode(progress) {
            UserDefaults.standard.set(data, forKey: progKey)
        }
    }

    /// Merge a user backup into the local library (see UserDataBackup):
    /// favorites union by id, the newer favorite date wins per album,
    /// progress keeps the newer entry per album. Persists everything and
    /// bumps progressTick so open pages refresh immediately.
    func restoreFromBackup(favorites incoming: [Comic], favDates incomingDates: [String: Double],
                           progress incomingProgress: [String: ProgressEntry]) throws {
        guard favoritesReadable, Profile.readable, activeProfile == Profile.current else { throw BackupError.badFile }
        let original: Data?
        do { original = try Data(contentsOf: favURL) }
        catch CocoaError.fileReadNoSuchFile { original = nil }
        if let original { _ = try JSONDecoder().decode([Comic].self, from: original) }
        var merged = favorites
        var dates = favDates
        var existingIds = Set(merged.map(\.id))
        for comic in incoming where existingIds.insert(comic.id).inserted { merged.append(comic) }
        for (id, date) in incomingDates where date > (dates[id] ?? 0) { dates[id] = date }
        merged.sort { (dates[$0.id] ?? 0) > (dates[$1.id] ?? 0) }
        var next = progress
        for (id, entry) in incomingProgress {
            if let cur = next[id], cur.updatedAt >= entry.updatedAt { continue }
            next[id] = entry
        }
        let encoded = try JSONEncoder().encode(merged)
        let encodedDates = try JSONEncoder().encode(dates)
        let encodedProgress = try JSONEncoder().encode(next)
        let defaults = UserDefaults.standard
        let oldDates = defaults.object(forKey: favDatesKey)
        let oldProgress = defaults.object(forKey: progKey)
        if let oldDates {
            guard let data = oldDates as? Data else { throw BackupError.badFile }
            _ = try JSONDecoder().decode([String:Double].self, from:data)
        }
        if let oldProgress {
            guard let data = oldProgress as? Data else { throw BackupError.badFile }
            _ = try JSONDecoder().decode([String:ProgressEntry].self, from:data)
        }
        try encoded.write(to: favURL, options: [.atomic, .completeFileProtection])
        do {
            guard try Data(contentsOf: favURL) == encoded else { throw BackupError.badFile }
            defaults.set(encodedDates, forKey: favDatesKey)
            defaults.set(encodedProgress, forKey: progKey)
            guard defaults.data(forKey: favDatesKey) == encodedDates,
                  defaults.data(forKey: progKey) == encodedProgress else { throw BackupError.badFile }
        } catch {
            defaults.set(oldDates, forKey: favDatesKey)
            defaults.set(oldProgress, forKey: progKey)
            do {
                if let original { try original.write(to: favURL, options: [.atomic, .completeFileProtection]) }
                else { try FileManager.default.removeItem(at: favURL) }
            } catch { throw BackupError.rollbackFailed }
            throw error
        }
        favorites = merged
        favDates = dates
        progress = next
        noteProgressChanged()
    }
}

final class SearchHistory: ObservableObject {
    @Published private(set) var items: [String] = []
    private var key = "jm.searchHistory.v1." + Profile.current
    func switchUser(_ profile:String) {
        key = "jm.searchHistory.v1." + profile
        items = UserDefaults.standard.stringArray(forKey:key) ?? []
    }

    func belongs(to profile: String) -> Bool { key == "jm.searchHistory.v1." + profile }
    init() { items = UserDefaults.standard.stringArray(forKey: key) ?? [] }

    var signals:[String] { UserDefaults.standard.stringArray(forKey:key+".manual") ?? [] }
    func learn(_ word:String) {
        guard !PrivateMode.enabled else { return }
        UserDefaults.standard.set(Array(([word]+signals.filter { $0 != word }).prefix(40)),forKey:key+".manual")
    }
    func add(_ q: String) {
        guard !PrivateMode.enabled else { return }
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        items.removeAll { $0 == q }
        items.insert(q, at: 0)
        items = Array(items.prefix(100))
        UserDefaults.standard.set(items, forKey: key)
    }

    func remove(_ query:String) {
        UserDefaults.standard.set(signals.filter { $0 != query },forKey:key+".manual")
        items.removeAll { $0 == query }
        UserDefaults.standard.set(items,forKey:key)
    }

    func clear() {
        items = []
        UserDefaults.standard.removeObject(forKey:key+".manual")
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// Replace the history with a restored backup's list.
    func restore(_ newItems: [String]) {
        items = Array(newItems.prefix(100))
        UserDefaults.standard.set(items, forKey: key)
    }
}


// MARK: - blocked tags (custom browse filter)

/// User-defined tag blocklist. Browse surfaces (home shelves, channels,
/// categories, search) hide matching comics two ways: immediately when the
/// title / author / category contains a blocked word, and — once an album's
/// real tags are known — when its detail tags contain a blocked tag. List
/// endpoints return no tags, so tags are learned from detail fetches
/// (opening a detail page, plus background prefetch from lists) and kept
/// in a persisted cache. Favorites and history are never filtered.
/// Main-actor isolated for the same reason as AccountStore: prefetch
/// learned tags in a background task and published them off the main
/// thread, which is one of the three parties in the profile deadlock.
@MainActor
final class BlockTagStore: ObservableObject {
    @Published private(set) var blockedTags: [String] = []
    // Tags/authors learned from album fetches. Deliberately NOT @Published:
    // a detail view records its album here the moment it finishes loading,
    // and publishing on every learn re-rendered the grid underneath while
    // the push transition was still settling — on iOS 27 that tore down the
    // tapped cell's link and popped the just-opened detail straight back.
    // The author page hit it every time because its albums are never in
    // the cache yet. Filtering reads the caches on the next natural
    // render; only the blocked lists themselves stay published.
    private(set) var tagCache: [String: [String]] = [:]
    @Published private(set) var blockedAuthors: [String] = []
    private(set) var authorCache: [String: [String]] = [:]
    // Preserve existing filter data while keeping private lookups memory-only.
    private var savedFilters: (tags:[String:[String]], authors:[String:[String]])?
    func discardPrivateFilters() {
        guard let saved = savedFilters else { return }
        tagCache = saved.tags
        authorCache = saved.authors
        savedFilters = nil
        scheduleFilterBump()
    }
    private var inFlight: Set<String> = []
    private var persistTask: Task<Void, Never>?
    /// Filter refresh counter for browse views. The caches above stay
    /// unpublished (publishing on every learn tore down navigation on
    /// iOS 27 — the v2.19 bug), but that left grids stale: prefetch could
    /// learn a listed album is blocked and nothing re-ran the filter, so
    /// it stayed visible until an unrelated render. This counter is the
    /// narrow exception: bumped only when learned data makes an album
    /// blocked, and debounced past any push transition (see apply()).
    @Published private(set) var filterVersion = 0
    private var filterBumpTask: Task<Void, Never>?

    private let listKey = "jm.blockedTags.v1"
    private let cacheKey = "jm.tagCache.v1"
    private let authorListKey = "jm.blockedAuthors.v1"
    private let authorCacheKey = "jm.authorCache.v1"

    init() {
        if let arr = UserDefaults.standard.array(forKey: listKey) as? [String] {
            blockedTags = arr
        }
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let map = try? JSONDecoder().decode([String: [String]].self, from: data) {
            tagCache = map
        }
        if let arr = UserDefaults.standard.array(forKey: authorListKey) as? [String] {
            blockedAuthors = arr
        }
        if let data = UserDefaults.standard.data(forKey: authorCacheKey),
           let map = try? JSONDecoder().decode([String: [String]].self, from: data) {
            authorCache = map
        }
    }

    func add(_ raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !blockedTags.contains(t) else { return }
        blockedTags.append(t)
        UserDefaults.standard.set(blockedTags, forKey: listKey)
    }

    func remove(_ tag: String) {
        blockedTags.removeAll { $0 == tag }
        UserDefaults.standard.set(blockedTags, forKey: listKey)
    }

    func addAuthor(_ raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !blockedAuthors.contains(t) else { return }
        blockedAuthors.append(t)
        UserDefaults.standard.set(blockedAuthors, forKey: authorListKey)
    }

    func removeAuthor(_ author: String) {
        blockedAuthors.removeAll { $0 == author }
        UserDefaults.standard.set(blockedAuthors, forKey: authorListKey)
    }

    /// Overwrite the blocklists from a restored backup. The learned
    /// tag/author caches are derived data and re-learn on their own, so
    /// they are not part of the backup.
    func restoreBlocked(tags: [String], authors: [String]) {
        blockedTags = tags
        blockedAuthors = authors
        UserDefaults.standard.set(blockedTags, forKey: listKey)
        UserDefaults.standard.set(blockedAuthors, forKey: authorListKey)
    }

    /// Record tags/authors learned from an album detail fetch (empty is
    /// recorded too, so tag-less albums are not refetched forever).
    func remember(albumId: String, tags: [String], authors: [String]) {
        if apply(entries: [(albumId, tags, authors)]) { schedulePersist() }
    }

    /// Merge learned tags/authors into the caches; returns true when
    /// anything actually changed (one publish per batch, not per album).
    private func apply(entries: [(String, [String], [String])]) -> Bool {
        if PrivateMode.enabled {
            if savedFilters == nil { savedFilters = (tagCache,authorCache) }
        } else { discardPrivateFilters() }
        var changed = false
        var becameBlocked = false
        for (id, tags, authors) in entries {
            let entryChanged = tagCache[id] != tags || authorCache[id] != authors
            if tagCache[id] != tags { tagCache[id] = tags }
            if authorCache[id] != authors { authorCache[id] = authors }
            guard entryChanged else { continue }
            changed = true
            // Relevance gate: only albums the new data actually blocks can
            // make an on-screen list stale. Mirrors isBlocked()'s cache
            // branches (exact tag match, case-insensitive author match).
            if !becameBlocked
                && (tags.contains(where: { blockedTags.contains($0) })
                    || authors.contains(where: { author in
                        blockedAuthors.contains(where: {
                            $0.localizedCaseInsensitiveCompare(author) == .orderedSame
                        })
                    })) {
                becameBlocked = true
            }
        }
        // The caches are not @Published (see their declaration), so merging
        // here triggers no view updates at all — except this one nudge when
        // a listed album turned out to be blocked.
        if becameBlocked { scheduleFilterBump() }
        return changed
    }

    /// One debounced filter refresh, delayed past any push transition:
    /// browse views observe blockStore, so bumping filterVersion re-runs
    /// their visible() filtering in place. Ordinary learns (albums that
    /// are not blocked) never schedule this — see the gate in apply().
    private func scheduleFilterBump() {
        filterBumpTask?.cancel()
        filterBumpTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            filterVersion += 1
        }
    }

    /// Persist the caches off the main actor, debounced: bursts of learned
    /// albums (list prefetch) used to JSON-encode the whole cache and write
    /// UserDefaults on the main thread for EVERY album, which visibly
    /// stuttered scrolling after the v2.18 upgrade backfilled author data
    /// for every previously cached album.
    private func schedulePersist() {
        guard savedFilters == nil, !PrivateMode.enabled else { return }
        let context = ImagePipe.shared.privacyContext
        persistTask?.cancel()
        let tagsSnapshot = tagCache
        let authorsSnapshot = authorCache
        let tagsKey = cacheKey
        let authorsKey = authorCacheKey
        persistTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            if let data = try? JSONEncoder().encode(tagsSnapshot) {
                guard !Task.isCancelled, context == ImagePipe.shared.privacyContext, !PrivateMode.enabled else { return }
                UserDefaults.standard.set(data, forKey: tagsKey)
            }
            if let data = try? JSONEncoder().encode(authorsSnapshot) {
                guard !Task.isCancelled, context == ImagePipe.shared.privacyContext, !PrivateMode.enabled else { return }
                UserDefaults.standard.set(data, forKey: authorsKey)
            }
        }
    }

    func isBlocked(_ comic: Comic) -> Bool {
        guard !blockedTags.isEmpty || !blockedAuthors.isEmpty else { return false }
        let hay = comic.name + "\n" + comic.author + "\n" + comic.categoryTitle
        for t in blockedTags where hay.localizedCaseInsensitiveContains(t) { return true }
        if let tags = tagCache[comic.id] {
            for t in blockedTags where tags.contains(t) { return true }
        }
        for a in blockedAuthors where comic.author.localizedCaseInsensitiveContains(a) { return true }
        if let authors = authorCache[comic.id] {
            for a in blockedAuthors
            where authors.contains(where: { $0.localizedCaseInsensitiveCompare(a) == .orderedSame }) {
                return true
            }
        }
        return false
    }

    func visible(_ items: [Comic]) -> [Comic] {
        guard !blockedTags.isEmpty || !blockedAuthors.isEmpty else { return items }
        return items.filter { !isBlocked($0) }
    }

    /// True when the cheap sync checks pass but a cache the ACTIVE
    /// filter still needs is missing, so the verdict could still flip
    /// once the album's details are learned. Mirrors prefetch()'s
    /// needTags / needAuthors split.
    func verdictPending(_ comic: Comic) -> Bool {
        if !blockedTags.isEmpty && tagCache[comic.id] == nil { return true }
        if !blockedAuthors.isEmpty && authorCache[comic.id] == nil { return true }
        return false
    }

    /// Fetch detail tags/authors for the given ids (3 at a time) and
    /// merge them into the caches. Shared by the background prefetch
    /// and the publish gate; callers manage inFlight membership.
    private func learnDetails(_ ids: [String], context: UUID) async {
        for chunkStart in stride(from: 0, to: ids.count, by: 3) {
            let chunk = Array(ids[chunkStart..<min(chunkStart + 3, ids.count)])
            let results = await withTaskGroup(of: (String, [String]?, [String]?).self) { group in
                for id in chunk {
                    group.addTask {
                        let d = try? await JMClient.shared.album(id: id)
                        return (id, d?.tags, d?.authors)
                    }
                }
                var out: [(String, [String]?, [String]?)] = []
                for await r in group { out.append(r) }
                return out
            }
            // Remember fetched albums even when their tag/author lists are
            // empty — otherwise they were re-fetched on every appearance.
            // Failures (nil) stay uncached and retry another time.
            // Applied as ONE batch per chunk (see apply/schedulePersist).
            let entries = results.compactMap { (id, tags, authors) -> (String, [String], [String])? in
                guard let tags, let authors else { return nil }
                return (id, tags, authors)
            }
            guard context == ImagePipe.shared.privacyContext else { return }
            if self.apply(entries: entries) { self.schedulePersist() }
        }
    }

    /// Publish gate for list pages: resolve the verdict of every item
    /// whose tags/authors are still unknown BEFORE the page joins the
    /// displayed list, so a blocked album never appears on screen and
    /// then vanishes when its tags land (the old flow: show first,
    /// learn in the background, re-filter — the grid visibly lost
    /// rows and reflowed). Cached verdicts resolve instantly.
    /// Resolution is bounded: after 1.5 s the still-unknown items
    /// pass through unchecked (the pre-gate behavior) and keep
    /// learning in the background — the learn runs in a store-owned
    /// task, so the caller's view going away cannot cancel it; if a
    /// straggler later turns out blocked, apply()'s filterVersion
    /// bump removes it the old way.
    func gatedVisible(_ items: [Comic]) async -> [Comic] {
        guard !blockedTags.isEmpty || !blockedAuthors.isEmpty else { return items }
        let pending = items.filter { !isBlocked($0) && verdictPending($0) }
        guard !pending.isEmpty else { return visible(items) }
        let fresh = pending.map(\.id).filter { !inFlight.contains($0) }
        if !fresh.isEmpty {
            fresh.forEach { inFlight.insert($0) }
            let context = ImagePipe.shared.privacyContext
            Task {
                await self.learnDetails(fresh, context:context)
                fresh.forEach { self.inFlight.remove($0) }
            }
        }
        // Bounded wait for the verdicts (ours or an in-flight
        // prefetch's); poll the caches, never block the main thread.
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if Task.isCancelled { break }
            if pending.allSatisfy({ !verdictPending($0) }) { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return visible(items)
    }

    /// Background: learn tags for listed albums whose tags are still
    /// unknown (4 at a time, at most 40 per call). Once known, the
    /// tag-based filter applies to them here and on future visits.
    func prefetch(_ items: [Comic]) {
        guard !blockedTags.isEmpty || !blockedAuthors.isEmpty else { return }
        // Fetch only what an ACTIVE filter still needs: with no blocked
        // authors, a missing authorCache must not trigger fetches (and the
        // reverse) — otherwise every list appearance re-fetches the world.
        let unknown = items.map(\.id).filter { id in
            if inFlight.contains(id) { return false }
            let needTags = !blockedTags.isEmpty && tagCache[id] == nil
            let needAuthors = !blockedAuthors.isEmpty && authorCache[id] == nil
            return needTags || needAuthors
        }
        guard !unknown.isEmpty else { return }
        let batch = Array(unknown.prefix(24))
        batch.forEach { inFlight.insert($0) }
        let context = ImagePipe.shared.privacyContext
        Task {
            await self.learnDetails(batch, context:context)
            batch.forEach { self.inFlight.remove($0) }
        }
    }
}

// MARK: - reading stats

/// Local reading statistics: distinct albums/episodes opened in the reader,
/// pages actually reached (per-episode furthest page, so opening a chapter
/// no longer counts its whole page count), and time spent with the reader
/// open. Counted from v2.18 on; nothing is backfilled from earlier reading.
@MainActor
final class ReadingStatsStore: ObservableObject {
    @Published private(set) var albumCount = 0
    @Published private(set) var chapterCount = 0
    @Published private(set) var pagesRead = 0
    @Published private(set) var secondsRead = 0

    private struct Snapshot: Codable {
        var albums: [String] = []
        var chapters: [String] = []
        var pages: Int = 0
        var seconds: Int = 0
        var episodePages: [String: Int] = [:]
    }
    private var snap = Snapshot()
    private let key = "jm.readStats.v2"
    private let legacyKey = "jm.readStats.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode(Snapshot.self, from: data) {
            snap = s
        } else if let data = UserDefaults.standard.data(forKey: legacyKey),
                  let s = try? JSONDecoder().decode(Snapshot.self, from: data) {
            // v1 added a chapter's full page count the moment it was opened,
            // so its page total is inflated and cannot be decomposed; carry
            // over the album/chapter/time counts and restart pages honestly.
            snap.albums = s.albums
            snap.chapters = s.chapters
            snap.seconds = s.seconds
        }
        publish()
    }

    private func publish() {
        albumCount = snap.albums.count
        chapterCount = snap.chapters.count
        pagesRead = snap.pages
        secondsRead = snap.seconds
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: key)
        }
        // Deliberately no publish() here: recording happens from inside the
        // reader (chapter open, every page reached, every 10 s), and
        // publishing re-rendered the reader while its push was still
        // settling — on iOS 27 the just-opened reader popped straight back
        // to the detail view. Recording is silent; display surfaces call
        // flushPublishes() at safe moments (reader exit, stats card appear).
    }

    /// Copy the silently-recorded totals into the @Published display values.
    func flushPublishes() { publish() }

    /// Called when a chapter opens in the reader. Each album and episode
    /// counts once; pages are counted separately as they are reached.
    func recordChapter(albumId: String, episodeId: String) {
        guard !PrivateMode.enabled else { return }
        var changed = false
        if !snap.albums.contains(albumId) {
            snap.albums.append(albumId)
            changed = true
        }
        if !snap.chapters.contains(episodeId) {
            snap.chapters.append(episodeId)
            changed = true
        }
        if changed { persist() }
    }

    /// Called as the reader moves through a chapter. Only pages actually
    /// reached count, each at most once per episode: the total grows by how
    /// far past the previous furthest page this position is.
    func recordPage(episodeId: String, pageIndex: Int, chapterPages: Int) {
        guard !PrivateMode.enabled else { return }
        guard !episodeId.isEmpty, chapterPages > 0 else { return }
        let reached = min(max(pageIndex + 1, 0), chapterPages)
        let prev = snap.episodePages[episodeId] ?? 0
        guard reached > prev else { return }
        snap.episodePages[episodeId] = reached
        snap.pages += reached - prev
        persist()
    }

    func addSeconds(_ s: Int) {
        guard !PrivateMode.enabled else { return }
        guard s > 0 else { return }
        snap.seconds += s
        persist()
    }

    /// Codable mirror of Snapshot for the user backup file.
    struct BackupSnapshot: Codable {
        var albums: [String] = []
        var chapters: [String] = []
        var pages: Int = 0
        var seconds: Int = 0
        var episodePages: [String: Int] = [:]
    }

    func backupSnapshot() -> BackupSnapshot {
        BackupSnapshot(albums: snap.albums, chapters: snap.chapters, pages: snap.pages,
                       seconds: snap.seconds, episodePages: snap.episodePages)
    }

    /// Overwrite the stats with a restored backup and republish the totals.
    func restoreFromBackup(_ b: BackupSnapshot) {
        snap = Snapshot(albums: b.albums, chapters: b.chapters, pages: b.pages,
                        seconds: b.seconds, episodePages: b.episodePages)
        persist()
        publish()
    }
}

struct ReadingPoint:Codable,Hashable {
    var chapter:String
    var page:Int
    var file:String
    var fraction:Double
    var viewport:Double = 0.25
    func offset(y:Double,height:Double,screen:Double,total:Double)->Double {
        min(max(0,total-screen),max(0,y+fraction*height-viewport*screen))
    }
    func resolve(_ files:[String])->Int {
        files.firstIndex(of:file) ?? max(0,min(files.count-1,page))
    }
}
struct PageMark:Identifiable,Codable,Hashable {
    var id = UUID()
    var album:String
    var title:String
    var chapterName:String
    var order:Int
    var episode:Episode? = nil
    var point:ReadingPoint
    var note = ""
    var created = Date()
    var offline = false
}
struct ReadingActivity:Codable {
    var seconds = 0
    var pages = Set<String>()
    var chapters = Set<String>()
    var last = Date()
    var finished = false
}
struct ReaderJournal:Codable {
    var marks = [PageMark]()
    var read = Set<String>()
    var activity = [String:ReadingActivity]()
    var rejected = Set<String>()
    static func load(_ owner:String)->Self {
        guard let data = UserDefaults.standard.data(forKey:"jm.journal."+owner),
              let value = try? JSONDecoder().decode(Self.self,from:data) else { return Self() }
        return value
    }
}

@MainActor enum FavoriteSync {
    static func set(_ desired:Bool, read:() async throws -> Bool, toggle:() async throws -> Bool) async throws {
        guard try await read() != desired else { return }
        do {
            guard try await toggle() == desired else { throw JMError.badResponse }
        } catch {
            // A lost response may follow a successful write. Never repeat a toggle.
            guard try await read() == desired else { throw error }
        }
    }
    static func target(_ id:String)->Bool {
        !id.isEmpty && id != "0" && !id.hasPrefix("pending-")
    }
}
