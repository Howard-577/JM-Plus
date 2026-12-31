// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

/// User-facing backup & restore (settings page). Deliberately separate
/// from network sessions: no token, no
/// automatic upload — the user exports a JSON file, imports one back,
/// or points the app at their own WebDAV server.
///
/// The file carries LOCAL data only: local favorites + dates, reading
/// progress, search history, blocklists, reading stats, app
/// settings + line choices, and local-book reading positions. It never
/// contains the account credentials (Keychain), book files, or
/// downloaded chapter images.
struct UserBackupFile: Codable {
    var skipped:Int?
    var journal:ReaderJournal?
    var format: Int = 2
    // Stable format-2 identifier shared with releases before the rename.
    var app:String? = "JMReader Plus"
    var deleted:[String:Double]?
    var owner:String?
    var appVersion: String = ""
    var createdAt: Double = 0
    var favorites: [Comic] = []
    var favDates: [String: Double] = [:]
    var progress: [String: LibraryStore.ProgressEntry] = [:]
    var searchHistory: [String] = []
    var blockedTags: [String] = []
    var blockedAuthors: [String] = []
    var readingStats: ReadingStatsStore.BackupSnapshot = .init()
    var localBookProgress: [String: [String: Int]] = [:]
    var settings: UserBackupSettings = .init()
}

/// The @AppStorage / line-selection settings, captured as plain values
/// so a restore can write them back in one pass.
struct UserBackupSettings: Codable {
    var gridColumns: Int = 4
    var autoCheckIn: Bool = true
    var recommendMode: String = "standard"
    var favSortNewest: Bool = true
    var plus:[String:Double]?
    static let limits:[String:ClosedRange<Double>] = [
        "theme":0...7,"appearance":(-1)...1,"width":50...100,"gap":0...24,"next":0...12,
        "ahead":0...12,"disk":256...4096,"bg":0...2
    ]
    static let toggles = ["double","cover","offset","pull","zoom","autoGrid","wifi"]
    var readerMode: String = "scroll"
    var readerRTL: Bool = false
    var novelFontSize: Double = 18
    var novelMode: String = "scroll"
    var manualAPIHost: String? = nil
    var manualIMGHost: String? = nil
}

enum BackupError: Error, LocalizedError {
    case rollbackFailed
    case tooLarge
    case insecureTransport
    case badFile
    case webdavNotConfigured
    case webdavBadURL
    case webdavAuth
    case webdavNotFound
    case webdavHTTP(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .rollbackFailed: return "无法确认恢复回滚结果"
        case .tooLarge: return "备份超过安全读取上限，请检查文件大小及内容"
        case .insecureTransport: return "请使用 HTTPS。局域网 HTTP 需要单独确认风险。"
        case .badFile: return "这不是有效的 JM Reader 备份文件"
        case .webdavNotConfigured: return "先填写 WebDAV 地址和账号"
        case .webdavBadURL: return "WebDAV 地址格式不正确"
        case .webdavAuth: return "WebDAV 账号或密码不正确"
        case .webdavNotFound: return "服务器上还没有备份文件"
        case .webdavHTTP(let code): return "WebDAV 服务器返回错误（\(code)）"
        case .network(let msg): return "网络出错：\(msg)"
        }
    }
}

enum BackupInput {
    static let limit = 64 * 1024 * 1024

    static func read(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw BackupError.badFile }
        guard (info.fileSize ?? 0) <= limit else { throw BackupError.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let part = try file.read(upToCount: 256 * 1024), !part.isEmpty {
            guard data.count <= limit - part.count else { throw BackupError.tooLarge }
            data.append(part)
        }
        return data
    }
}

@MainActor
enum UserDataBackup {
    static func collect(library: LibraryStore, history: SearchHistory,
                        blockStore: BlockTagStore,
                        readingStats: ReadingStatsStore, localBooks: LocalBookStore,
                        appState: AppState) -> UserBackupFile {
        let d = UserDefaults.standard
        var s = UserBackupSettings()
        s.gridColumns = appState.gridColumns
        s.autoCheckIn = d.object(forKey: "settings.autoCheckIn") as? Bool ?? true
        s.recommendMode = d.string(forKey: "jm.recommendMode") ?? "standard"
        s.favSortNewest = d.object(forKey: "jm.favSortNewest") as? Bool ?? true
        s.readerMode = d.string(forKey:"plus.mode") ?? "auto"
        var values = [String:Double]()
        for key in Array(UserBackupSettings.limits.keys) + UserBackupSettings.toggles {
            if let number = d.object(forKey:"plus."+key) as? NSNumber { values[key] = number.doubleValue }
        }
        s.plus = values
        s.readerRTL = d.bool(forKey: "reader.rtl")
        s.novelFontSize = d.object(forKey: "jm.novelFontSize") as? Double ?? 18
        s.novelMode = d.string(forKey: "jm.novelMode") ?? "scroll"
        s.manualAPIHost = LineStore.shared.manualAPIHost
        s.manualIMGHost = LineStore.shared.manualIMGHost

        var b = UserBackupFile()
        b.owner = Profile.current
        if let user = Keychain.get("username") {
            b.deleted = d.dictionary(forKey:"jm.deletedFolders.v2." + user) as? [String:Double]
        }
        b.appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            + " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")"
        b.createdAt = Date().timeIntervalSince1970
        b.favorites = library.favorites
        b.favDates = library.favDates
        b.progress = library.progress
        b.journal = library.journal
        b.searchHistory = history.items
        b.blockedTags = blockStore.blockedTags
        b.blockedAuthors = blockStore.blockedAuthors
        b.readingStats = readingStats.backupSnapshot()
        b.localBookProgress = localBooks.progress
        b.settings = s
        return b
    }

    static func encode(_ backup: UserBackupFile) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(backup)
    }

    static func decode(_ data: Data) throws -> UserBackupFile {
        guard data.count <= BackupInput.limit else { throw BackupError.tooLarge }
        if let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any], obj["format"] == nil {
            guard (obj["favorites"] as? [Any] ?? []).count <= 250_000,
                  (obj["history"] as? [Any] ?? []).count <= 250_000 else { throw BackupError.badFile }
            return try BackupService.viewer(obj)
        }
        func validPoint(_ point: ReadingPoint) -> Bool {
            (0...10_000_000).contains(point.page) && abs(point.fraction) <= 100 && abs(point.viewport) <= 100
        }
        guard let b = try? JSONDecoder().decode(UserBackupFile.self, from: data),
              (b.format == 1 && b.app == nil || (1...2).contains(b.format) && b.app == "JMReader Plus"),
              (0...253402300799).contains(b.createdAt),
              b.favorites.count <= 250_000, b.progress.count <= 250_000,
              b.localBookProgress.count <= 250_000, b.searchHistory.count <= 100_000,
              b.searchHistory.allSatisfy({ $0.utf8.count <= 65_536 }),
              b.readingStats.pages >= 0, b.readingStats.pages <= Int.max / 2,
              (0...(Int.max / 2)).contains(b.readingStats.seconds),
              b.readingStats.episodePages.values.allSatisfy({ (0...10_000_000).contains($0) }),
              (b.journal?.marks.count ?? 0) <= 250_000,
              b.journal?.marks.allSatisfy({ validPoint($0.point) && $0.note.utf8.count <= 1_048_576 }) != false,
              b.journal?.activity.values.allSatisfy({ (0...(Int.max / 2)).contains($0.seconds) }) != false,
              b.settings.novelFontSize > 0, b.settings.novelFontSize <= 128,
              b.progress.values.allSatisfy({ (0...10_000_000).contains($0.page) && (0...253402300799).contains($0.updatedAt)
                  && $0.point.map(validPoint) != false }),
              b.localBookProgress.values.allSatisfy({ entry in
                  ["page", "chapter", "npage"].allSatisfy { (0...10_000_000).contains(entry[$0] ?? 0) }
                      && (entry["ts"] ?? 0) >= 0
              }) else {
            throw BackupError.badFile
        }
        return b
    }

    /// Restore semantics: favorites union (newer date wins), progress
    /// keeps the newer entry per album, local-book positions merge by
    /// timestamp; search history, blocklists, reading stats and settings
    /// are overwritten.
    static func apply(_ b: UserBackupFile, library: LibraryStore, history: SearchHistory,
                      blockStore: BlockTagStore,
                      readingStats: ReadingStatsStore, localBooks: LocalBookStore,
                      appState: AppState) throws {
        let profile = library.activeProfile
        guard Profile.readable, Profile.current == profile, history.belongs(to: profile),
              localBooks.storageIssue == nil else { throw BackupError.badFile }
        if b.app == "JmViewer" {
            try library.restoreFromBackup(favorites:b.favorites, favDates:b.favDates, progress:b.progress)
            return
        }
        var j = library.journal
        if let incoming = b.journal {
            var seen = Set(j.marks.map(\.id))
            j.marks += incoming.marks.filter { seen.insert($0.id).inserted }
            j.read.formUnion(incoming.read)
            j.rejected.formUnion(incoming.rejected)
            j.activity.merge(incoming.activity) { $0.last >= $1.last ? $0 : $1 }
        }
        var positions = localBooks.progress
        for (id, entry) in b.localBookProgress {
            if let cur = positions[id], (entry["ts"] ?? 0) < (cur["ts"] ?? 0) { continue }
            positions[id] = entry
        }

        // Validate every fallible encoding before publishing any changes to the UI.
        let defaults = UserDefaults.standard
        let journalKey = "jm.journal." + profile
        func validateStored<T:Decodable>(_ type:T.Type, key:String) throws {
            guard let value = defaults.object(forKey:key) else { return }
            guard let data = value as? Data else { throw BackupError.badFile }
            _ = try JSONDecoder().decode(type, from:data)
        }
        try validateStored(ReaderJournal.self, key:journalKey)
        try validateStored(ReadingStatsStore.BackupSnapshot.self, key:"jm.readStats.v2")
        try validateStored([String:[String:Int]].self, key:"jm.localProgress.v1")
        var writes: [String: Any] = [
            journalKey: try JSONEncoder().encode(j),
            "jm.localProgress.v1": try JSONEncoder().encode(positions),
            "jm.readStats.v2": try JSONEncoder().encode(b.readingStats),
            "jm.searchHistory.v1." + profile: Array(b.searchHistory.prefix(100)),
            "jm.blockedTags.v1": b.blockedTags, "jm.blockedAuthors.v1": b.blockedAuthors
        ]
        if b.owner == profile, let user = try Keychain.readValue("username"), let deleted = b.deleted {
            let key = "jm.deletedFolders.v2." + user
            var old = defaults.dictionary(forKey:key) as? [String:Double] ?? [:]
            old.merge(deleted, uniquingKeysWith:max)
            writes[key] = old
        }
        let previous = writes.keys.map { ($0, defaults.object(forKey: $0)) }
        do {
            for (key, value) in writes {
                defaults.set(value, forKey: key)
                guard let stored = defaults.object(forKey: key) as? NSObject,
                      stored.isEqual(value) else { throw BackupError.badFile }
            }
            try library.restoreFromBackup(favorites: b.favorites, favDates: b.favDates, progress: b.progress)
        } catch {
            for (key, value) in previous { defaults.set(value, forKey: key) }
            throw error
        }
        library.acceptRestoredJournal(j)
        history.restore(b.searchHistory)
        blockStore.restoreBlocked(tags: b.blockedTags, authors: b.blockedAuthors)
        readingStats.restoreFromBackup(b.readingStats)
        localBooks.acceptRestoredProgress(positions)

        let d = UserDefaults.standard
        let s = b.settings
        if [2, 3, 4].contains(s.gridColumns) { appState.gridColumns = s.gridColumns }
        d.set(s.autoCheckIn, forKey: "settings.autoCheckIn")
        d.set(s.recommendMode, forKey: "jm.recommendMode")
        d.set(s.favSortNewest, forKey: "jm.favSortNewest")
        if ["auto","scroll","page"].contains(s.readerMode), s.plus != nil || d.object(forKey:"plus.mode") == nil {
            d.set(s.readerMode,forKey:"plus.mode")
        }
        for (key,value) in s.plus ?? [:] {
            if let limit = UserBackupSettings.limits[key], limit.contains(value) {
                if key == "width" || key == "gap" { d.set(value,forKey:"plus."+key) }
                else { d.set(Int(value),forKey:"plus."+key) }
            } else if UserBackupSettings.toggles.contains(key) { d.set(value != 0,forKey:"plus."+key) }
        }
        d.set(s.readerRTL, forKey: "reader.rtl")
        d.set(s.novelFontSize, forKey: "jm.novelFontSize")
        d.set(s.novelMode, forKey: "jm.novelMode")
        LineStore.shared.manualAPIHost = s.manualAPIHost.flatMap { LineStore.shared.apiHosts().contains($0) ? $0 : nil }
        LineStore.shared.manualIMGHost = s.manualIMGHost.flatMap { LineStore.shared.imgHosts().contains($0) ? $0 : nil }
    }

    /// File name for an exported backup, stamped with the local date.
    static func exportFileName() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "JM+-backup-\(f.string(from: Date())).json"
    }
}

// MARK: - WebDAV

/// The user's own WebDAV server. Address and account live in
/// UserDefaults; the password lives in the Keychain only — never in
/// UserDefaults and never inside a backup file.
enum WebDAVConfig {
    static let fileName = "JMReader-backup.json"
    private static let urlKey = "webdav.url"
    private static let userKey = "webdav.username"
    private static let passKey = "webdav.password"

    static var baseURLString: String {
        get { UserDefaults.standard.string(forKey: urlKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: urlKey) }
    }
    static var username: String {
        get { UserDefaults.standard.string(forKey: userKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: userKey) }
    }
    static var password: String { Keychain.get(passKey) ?? "" }
    static func savePassword(_ value: String) -> Bool {
        guard let old = try? passwordOrEmpty() else { return false }
        if old == value { return true }
        return value.isEmpty ? Keychain.remove(passKey) : Keychain.set(passKey, value)
    }
    static func passwordOrEmpty() throws -> String { try Keychain.readValue(passKey) ?? "" }

    /// The backup file's URL: the entered address is the server (or a
    /// folder on it); a pasted full file URL ending in .json is used
    /// as-is.
    static func endpoint(_ address: String, user: String) throws -> URL {
        let base = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !user.isEmpty, !user.contains(":") else { throw BackupError.webdavNotConfigured }
        guard let url = URL(string: base), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.fragment == nil else { throw BackupError.webdavBadURL }
        return url.pathExtension.lowercased() == "json" ? url : url.appendingPathComponent(fileName)
    }

    // Never infer a trusted LAN from an arbitrary hostname or a redirect.
    static func localHTTP(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let host = url.host?.lowercased() else { return false }
        if host.hasSuffix(".local") && host.count > 6 { return true }
        let parts = host.components(separatedBy: ".")
        let octets = parts.compactMap { UInt8($0) }
        guard octets.count == 4, octets.map({ String($0) }) == parts else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }
}

private final class DAVRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let origin = task.originalRequest?.url, let next = request.url,
              origin.scheme?.lowercased() == next.scheme?.lowercased(),
              origin.host?.lowercased() == next.host?.lowercased(),
              origin.port == next.port, next.user == nil, next.password == nil,
              request.httpMethod == task.originalRequest?.httpMethod
        else { completionHandler(nil); return }
        completionHandler(request)
    }
}
enum WebDAVClient {
    private static func request(method: String, allowHTTP: URL?) throws -> URLRequest {
        let url = try WebDAVConfig.endpoint(WebDAVConfig.baseURLString, user: WebDAVConfig.username)
        guard url.scheme?.lowercased() == "https" ||
                (WebDAVConfig.localHTTP(url) && allowHTTP == url) else { throw BackupError.insecureTransport }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        let password = try WebDAVConfig.passwordOrEmpty()
        let creds = "\(WebDAVConfig.username):\(password)"
        let b64 = Data(creds.utf8).base64EncodedString()
        req.setValue("Basic \(b64)", forHTTPHeaderField: "Authorization")
        return req
    }

    @MainActor static func upload(data: Data, allowHTTP: URL? = nil) async throws {
        guard data.count <= BackupInput.limit else { throw BackupError.tooLarge }
        var req = try request(method: "PUT", allowHTTP: allowHTTP)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        let (_, resp) = try await send(req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200, 201, 204: return
        case 401, 403: throw BackupError.webdavAuth
        default: throw BackupError.webdavHTTP(code)
        }
    }

    @MainActor static func download(allowHTTP: URL? = nil) async throws -> Data {
        let req = try request(method: "GET", allowHTTP: allowHTTP)
        let (data, resp) = try await send(req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return data
        case 401, 403: throw BackupError.webdavAuth
        case 404: throw BackupError.webdavNotFound
        default: throw BackupError.webdavHTTP(code)
        }
    }

    private static func send(_ req: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: req, delegate: DAVRedirect())
            guard req.httpMethod == "GET", (response as? HTTPURLResponse)?.statusCode == 200 else {
                return (Data(), response)
            }
            guard response.expectedContentLength <= Int64(BackupInput.limit) else { throw BackupError.tooLarge }
            var data = Data()
            for try await byte in bytes {
                guard data.count < BackupInput.limit else { throw BackupError.tooLarge }
                data.append(byte)
            }
            return (data, response)
        } catch let error as BackupError { throw error }
        catch { throw BackupError.network("连接失败，请检查网络、证书和服务器设置") }
    }
}
