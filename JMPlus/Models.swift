// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

// The JM API mixes JSON strings and numbers for the same fields; these helpers tame that.
func anyString(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}
func anyInt(_ v: Any?) -> Int {
    if let n = v as? NSNumber { return n.intValue }
    if let s = v as? String { return Int(s) ?? 0 }
    return 0
}
func anyStringList(_ v: Any?) -> [String] {
    if let a = v as? [Any] { return a.map { anyString($0) }.filter { !$0.isEmpty } }
    if let s = v as? String { return s.split(separator: " ").map(String.init) }
    return []
}

struct Comic: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var author: String
    var categoryTitle: String

    static func fillingCategories(_ items:[Comic],from sources:[Comic])->[Comic] {
        var labels=[String:String]()
        for item in sources where !item.id.isEmpty && !item.categoryTitle.isEmpty {
            labels[item.id]=item.categoryTitle
        }
        var result=items
        for i in items.indices where items[i].categoryTitle.isEmpty {
            if let title=labels[items[i].id] { result[i].categoryTitle=title }
        }
        return result
    }
    var updateStamp:Double? = nil

    init(id: String, name: String, author: String, categoryTitle: String = "") {
        self.id = id; self.name = name; self.author = author; self.categoryTitle = categoryTitle
    }

    init(dict d: [String: Any]) {
        id = anyString(d["id"])
        name = anyString(d["name"])
        author = anyString(d["author"])
        for key in ["update_date","updated_at","update_time","updateDate","last_update"] {
            let value = anyString(d[key])
            if value.isEmpty { continue }
            if let n=Double(value),n.isFinite {
                let seconds=n>=1e12 ? n/1000:n
                guard seconds>=946684800,seconds<=Date().timeIntervalSince1970+86400 else { continue }
                updateStamp=seconds; break
            }
            if let date = ISO8601DateFormatter().date(from:value) { updateStamp = date.timeIntervalSince1970; break }
            let iso=ISO8601DateFormatter()
            iso.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
            if let date=iso.date(from:value) { updateStamp=date.timeIntervalSince1970; break }
            let f = DateFormatter()
            f.timeZone=TimeZone(secondsFromGMT:0)
            f.locale = Locale(identifier:"en_US_POSIX")
            f.dateFormat = value.count == 10 ? "yyyy-MM-dd":"yyyy-MM-dd HH:mm:ss"
            if let date = f.date(from:value) { updateStamp = date.timeIntervalSince1970; break }
        }
        if let c = d["category"] as? [String: Any] { categoryTitle = anyString(c["title"]) }
        else { categoryTitle = "" }
    }

    var coverURLString: String { ImagePipe.coverURLString(albumId: id) }
}

/// One curated shelf from the `promote` endpoint (used by the Recommend channel).
struct PromoSection: Identifiable {
    var id: String
    var title: String
    var items: [Comic]

    init?(dict d: [String: Any]) {
        let type = anyString(d["type"])
        if type == "novels" { return nil }
        let raw = (d["content"] as? [Any]) ?? []
        let items = raw.compactMap { ($0 as? [String: Any]).map(Comic.init(dict:)) }
            .filter { !$0.id.isEmpty && !$0.name.isEmpty }
        guard items.count >= 4 else { return nil }
        id = anyString(d["id"]) + "-" + anyString(d["title"])
        title = anyString(d["title"])
        self.items = items
    }
}

/// One cloud favorites folder (`folder_list` entry in the favorite response).
struct FavFolder: Identifiable, Codable, Hashable {
    var id: String   // FID; "0" is the default folder
    var name: String
}

struct JMCategory: Identifiable, Hashable {
    var id: String
    var name: String
    var slug: String
    var totalAlbums: String

    init(dict d: [String: Any]) {
        id = anyString(d["id"])
        name = anyString(d["name"])
        slug = anyString(d["slug"])
        totalAlbums = anyString(d["total_albums"])
    }
}

struct ChapterRef: Identifiable, Hashable {
    var id: String      // photo/chapter id
    var name: String
    var sort: Int

    /// The series payload often carries "" or a bare episode number ("9")
    /// instead of a real label — build the display label the same way the
    /// Android client does (fixed there 2026-11-04) instead of showing the
    /// raw value; iOS showed blank rows for the empty ones.
    static func displayName(raw: String, sort: Int) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "第\(sort)话" }
        if t.allSatisfy({ $0.isNumber }) { return "第\(t)话" }
        return t
    }
}

struct AlbumDetail {
    var single:Bool?
    var updateStamp:Double?
    var id: String
    var name: String
    var categoryTitle: String
    var authors: [String]
    var tags: [String]
    var works: [String]
    var actors: [String]
    var description: String
    var totalViews: String
    var likes: String
    var totalPhotos: Int
    var isFavorite: Bool
    var chapters: [ChapterRef]   // empty for one-shots

    init(dict d: [String: Any]) {
        single=Episode.singleFlag(d)
        id = anyString(d["id"])
        name = anyString(d["name"])
        if let c = d["category"] as? [String: Any] { categoryTitle = anyString(c["title"]) }
        else { categoryTitle = "" }
        updateStamp = Comic(dict:d).updateStamp
        authors = anyStringList(d["author"])
        tags = anyStringList(d["tags"])
        works = anyStringList(d["works"])
        actors = anyStringList(d["actors"])
        description = anyString(d["description"])
        totalViews = anyString(d["total_views"])
        likes = anyString(d["likes"])
        totalPhotos = anyInt(d["total_photos"])
        isFavorite = anyInt(d["is_favorite"]) != 0
        var chs: [ChapterRef] = []
        if let series = d["series"] as? [Any] {
            for (i, item) in series.enumerated() {
                guard let s = item as? [String: Any] else { continue }
                let rawSort = anyInt(s["sort"])
                let sort = rawSort > 0 ? rawSort : i + 1
                chs.append(ChapterRef(id: anyString(s["id"]),
                                      name: ChapterRef.displayName(raw: anyString(s["name"]), sort: sort),
                                      sort: sort))
            }
        }
        chapters = chs.sorted { $0.sort < $1.sort }
    }

    /// Chapter id to open when the user taps "start reading" with no progress.
    var firstChapterId: String { chapters.first?.id ?? id }
}

struct ChapterData {
    var single:Bool?
    var id: String
    var name: String
    var images: [String]   // file names like "00001.webp"
    var series: [ChapterRef]

    init(dict d: [String: Any]) {
        single=Episode.singleFlag(d)
        id = anyString(d["id"])
        name = anyString(d["name"])
        images = anyStringList(d["images"])
        var chs: [ChapterRef] = []
        if let series = d["series"] as? [Any] {
            for (i, item) in series.enumerated() {
                guard let s = item as? [String: Any] else { continue }
                let rawSort = anyInt(s["sort"])
                let sort = rawSort > 0 ? rawSort : i + 1
                chs.append(ChapterRef(id: anyString(s["id"]),
                                      name: ChapterRef.displayName(raw: anyString(s["name"]), sort: sort),
                                      sort: sort))
            }
        }
        series = chs.sorted { $0.sort < $1.sort }
    }
}

// MARK: - daily check-in

struct DailyDay: Identifiable {
    let date: String
    let signed: Bool?
    let bonus: Bool
    var id: String { date }
}

struct DailyInfo {
    let dailyId: Int
    let eventName: String
    let progress: String
    let threeCoin: String
    let sevenCoin: String
    let makeupUsed: Int
    let makeupLimit: Int
    let weeks: [[DailyDay]]

    init(dict: [String: Any]) {
        dailyId = (dict["daily_id"] as? NSNumber)?.intValue ?? 0
        eventName = dict["event_name"] as? String ?? "每日签到"
        progress = dict["currentProgress"] as? String ?? ""
        threeCoin = dict["three_days_coin"] as? String ?? "30"
        sevenCoin = dict["seven_days_coin"] as? String ?? "500"
        makeupUsed = (dict["makeup_used"] as? NSNumber)?.intValue ?? 0
        makeupLimit = (dict["makeup_limit"] as? NSNumber)?.intValue ?? 0
        var parsed: [[DailyDay]] = []
        if let record = dict["record"] as? [[Any]] {
            for week in record {
                var days: [DailyDay] = []
                for raw in week {
                    guard let d = raw as? [String: Any] else { continue }
                    let signed: Bool?
                    if d["signed"] is NSNull { signed = nil }
                    else if let b = d["signed"] as? Bool { signed = b }
                    else { signed = nil }
                    days.append(DailyDay(date: d["date"] as? String ?? "",
                                         signed: signed,
                                         bonus: d["bonus"] as? Bool ?? false))
                }
                if !days.isEmpty { parsed.append(days) }
            }
        }
        weeks = parsed
    }

    var todayString: String {
        let f = DateFormatter()
        f.dateFormat = "dd"
        return f.string(from: Date())
    }
    var todaySigned: Bool {
        weeks.flatMap { $0 }.first { $0.date == todayString }?.signed == true
    }
    var signedCount: Int {
        weeks.flatMap { $0 }.filter { $0.signed == true }.count
    }
}

extension Comic {
    static func byUpdate(_ list:[Comic],dates:[String:Double],descending:Bool)->[Comic] {
        list.sorted { a,b in
            guard let lhs = a.updateStamp ?? dates[a.id] else { return false }
            guard let rhs = b.updateStamp ?? dates[b.id] else { return true }
            return descending ? lhs > rhs : lhs < rhs
        }
    }
}
