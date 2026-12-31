// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

enum Profile {
    static var readable: Bool {
        do { _ = try Keychain.readValue("username"); return true }
        catch { return false }
    }
    static var current:String {
        if let user = Keychain.get("username") { return JMCrypto.md5Hex("user:"+user) }
        return JMCrypto.md5Hex("local:"+(UserDefaults.standard.string(forKey:"plus.profile") ?? "本地"))
    }
}

enum BackupService {
    static func viewer(_ json:[String:Any]) throws -> UserBackupFile {
        guard let v = json["version"] as? Int,[1,2].contains(v),
              json["app"] == nil || json["app"] as? String == "JmViewer",
              json["favorites"] is [[String:Any]] || json["history"] is [[String:Any]] else { throw BackupError.badFile }
        var b = UserBackupFile()
        b.app = "JmViewer"
        var skipped = 0
        func date(_ value:Any?) -> Double {
            let s = anyString(value)
            let format = ISO8601DateFormatter()
            if let time = format.date(from:s) { return time.timeIntervalSince1970 }
            format.formatOptions.insert(.withFractionalSeconds)
            return format.date(from:s)?.timeIntervalSince1970 ?? 0
        }
        b.createdAt = date(json["exportedAt"])
        for entry in json["favorites"] as? [[String:Any]] ?? [] {
            let id = anyString(entry["comicId"] ?? entry["id"])
            guard Int(id) != nil else { skipped += 1; continue }
            b.favorites.append(Comic(id:id,name:anyString(entry["name"]),author:anyString(entry["author"])))
            b.favDates[id] = date(entry["addedAt"])
        }
        for entry in json["history"] as? [[String:Any]] ?? [] {
            let id = anyString(entry["comicId"] ?? entry["id"])
            let chapter = anyString(entry["lastChapterId"] ?? entry["chapterId"] ?? entry["currentAlbumId"] ?? entry["comicId"] ?? entry["id"])
            let time = date(entry["lastReadAt"])
            guard Int(id) != nil, Int(chapter) != nil, time >= (b.progress[id]?.updatedAt ?? -1) else { skipped += 1; continue }
            b.progress[id] = .init(chapterId:chapter,chapterName:anyString(entry["lastChapterName"] ?? entry["chapterName"]),page:0,updatedAt:time,albumName:anyString(entry["name"]))
        }
        b.skipped = skipped
        return b
    }
}
