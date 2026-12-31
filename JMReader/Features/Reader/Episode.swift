// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

struct Episode:Codable,Hashable {
    var number:Int?
    var count:Int?
    var single:Bool?
    var name:String?

    // A missing or malformed series is not an explicit empty series.
    static func singleFlag(_ payload:[String:Any])->Bool? {
        let id=anyString(payload["series_id"])
        if let value=Int(id),value>0 { return false }
        guard let series=payload["series"] as? [Any] else { return nil }
        if !series.isEmpty { return nil }
        guard id=="0",!anyString(payload["id"]).isEmpty else { return nil }
        return true
    }

    static func directory(_ list:[ChapterRef],id:String,flag:Bool?)->Episode {
        let ref=list.first { $0.id==id }
        if list.isEmpty {
            return Episode(count:flag==true ? 1:nil,single:flag)
        }
        return Episode(number:ref?.sort,count:list.count,single:false,name:ref?.name)
    }

    static func offline(_ row:OfflineChapter)->Episode {
        let multi=(row.total ?? 0)>1 || row.sort>1 || row.single==false
        return Episode(number:multi && row.sort>0 ? row.sort:nil,count:row.total,
                       single:multi ? false:row.single,name:row.name)
    }

    // Older evidence must belong to the very same chapter.
    func keeping(_ old:Episode)->Episode {
        if old.single==false && single==true { return old }
        if single==true { return self }
        var result=self
        result.single=single ?? old.single
        if result.single==true { return old }
        result.count=[count,old.count].compactMap { $0 }.max()
        result.number=number ?? old.number
        result.name=name ?? old.name
        return result
    }

    static func short(_ raw:String,_ album:String?)->String {
        let title=(album ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let trim=CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let base=title.trimmingCharacters(in:trim)
        var text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text != title else { return "" }
        if !base.isEmpty,text.hasPrefix(base) {
            text=String(text.dropFirst(base.count)).trimmingCharacters(in:trim)
        }
        guard !text.isEmpty else { return "" }
        var digits=text
        if digits.hasPrefix("第") { digits.removeFirst() }
        if digits.hasSuffix("话") || digits.hasSuffix("話") { digits.removeLast() }
        let parts=digits.components(separatedBy:CharacterSet(charactersIn:"-–—~～至")).map { $0.trimmingCharacters(in:.whitespaces) }
        if parts.count<=2 && parts.allSatisfy({ ($0.isEmpty ? 0:Int($0) ?? 0)>0 }) {
            return "第 \(parts.joined(separator:"-")) 话"
        }
        return text
    }

    func label(_ raw:String,_ title:String?)->String {
        if single==true { return "单话" }
        let actual=Self.short(raw,title)
        let directory=Self.short(name ?? "",title)
        let numbered=number.map { "第 \($0) 话" } ?? ""
        if !directory.isEmpty && directory != numbered { return directory }
        if !actual.isEmpty { return actual }
        return numbered
    }
}

extension LibraryStore.ProgressEntry {
    var episode:Episode {
        get { Episode(number:chapterNumber,count:chapterCount,single:isSingleChapter,name:directoryName) }
        set {
            chapterNumber=newValue.number
            chapterCount=newValue.count
            isSingleChapter=newValue.single
            directoryName=newValue.name
        }
    }
    var chapterLabel:String { episode.label(chapterName,albumName) }
    var progressLabel:String {
        let label=chapterLabel
        return (label.isEmpty ? "":label+" · ")+"第 \(page+1) 页"
    }
}

@MainActor final class EpisodeLookup {
    static let shared=EpisodeLookup()
    private var cache=[String:AlbumDetail]()
    private var retry=[String:Date]()
    private var waiting=Set<String>()
    private var busy=false

    func remember(_ detail:AlbumDetail,profile:String) {
        guard !PrivateMode.enabled,!detail.id.isEmpty else { return }
        if cache.count>=40,let first=cache.keys.first { cache[first]=nil }
        cache[profile+"/"+detail.id]=detail
    }

    func resolve(_ id:String,library:LibraryStore) async {
        guard !PrivateMode.enabled,let entry=library.progressFor(albumId:id),
              entry.isSingleChapter==nil || (entry.albumName ?? "").isEmpty ||
              (entry.isSingleChapter==false && entry.chapterNumber==nil) else { return }
        let profile=library.activeProfile
        let key=profile+"/"+id
        let chapter=entry.chapterId
        if let row=OfflineLibrary.shared.rows.first(where:{ $0.album==id && $0.id==chapter }) {
            library.enrich(id,chapter:chapter,profile:profile,title:row.title,episode:.offline(row))
            if row.single != nil || (row.total ?? 0)>1 || row.sort>1 { return }
        }
        guard waiting.insert(key).inserted else { return }
        defer { waiting.remove(key) }
        if cache[key]==nil {
            guard (entry.albumName ?? "").isEmpty || entry.chapterLabel.isEmpty,
                  (retry[key] ?? .distantPast)<Date() else { return }
            while busy && !Task.isCancelled { try? await Task.sleep(nanoseconds:250_000_000) }
            guard !Task.isCancelled,!PrivateMode.enabled,profile==library.activeProfile,
                  library.progressFor(albumId:id)?.chapterId==chapter else { return }
            if cache[key]==nil {
                busy=true
                defer { busy=false }
                retry[key]=Date().addingTimeInterval(600)
                guard let d=try? await JMClient.shared.album(id:id),d.id==id else { return }
                remember(d,profile:profile)
            }
        }
        if let d=cache[key],!Task.isCancelled {
            library.enrich(id,chapter:chapter,profile:profile,title:d.name,
                           episode:.directory(d.chapters,id:chapter,flag:d.single))
        }
    }
}
