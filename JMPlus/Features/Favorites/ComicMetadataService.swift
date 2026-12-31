// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

actor ComicMetadataService {
    static let shared=ComicMetadataService()
    struct Entry:Codable { let value:Double?; let checked:Date }
    struct Result {
        var dates=[String:Double]()
        var done=0
        var total=0
        var failures=0
    }
    private var pending=[String:Task<Entry?,Never>]()
    private func fetch(_ id:String,scope:String) async ->Entry? {
        let key=scope+"/"+id
        if let job=pending[key] { return await job.value }
        let job=Task<Entry?,Never> {
            do {
                let detail=try await JMClient.shared.album(id:id)
                guard detail.id==id else { return nil }
                return Entry(value:detail.updateStamp,checked:Date())
            } catch { return nil }
        }
        pending[key]=job
        let entry=await job.value
        pending[key]=nil
        return entry
    }
    func resolve(_ ids:[String],scope:String,disk:Bool,progress:@MainActor (Result)->Void) async {
        let url=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("update-"+scope+".json")
        var cache=[String:Entry]()
        if disk,let data=try? Data(contentsOf:url),let saved=try? JSONDecoder().decode([String:Entry].self,from:data) { cache=saved }
        var state=Result()
        state.total=ids.count
        var missing=[String]()
        for id in ids {
            if let entry=cache[id] {
                state.dates[id]=entry.value
                if Date().timeIntervalSince(entry.checked)<(entry.value==nil ? 21600:3600) {
                    state.done+=1; continue
                }
            }
            missing.append(id)
        }
        await progress(state)
        for i in stride(from:0,to:missing.count,by:3) {
            guard !Task.isCancelled else { return }
            await withTaskGroup(of:(String,Entry?).self) { group in
                for id in missing[i..<min(i+3,missing.count)] {
                    group.addTask { (id,await self.fetch(id,scope:scope)) }
                }
                for await (id,entry) in group {
                    if let entry {
                        cache[id]=entry
                        state.dates[id]=entry.value
                    } else { state.failures+=1 }
                    state.done+=1
                }
            }
            guard !Task.isCancelled else { return }
            if disk && !PrivateMode.enabled && (i%60==0 || state.done==state.total) {
                try? JSONEncoder().encode(cache).write(to:url,options:.atomic)
            }
            if i%12==0 || state.done==state.total { await progress(state) }
        }
    }
}

// Retain only ordering information. AccountStore remains the sole owner of
// folder membership and its normal pagination / on-disk snapshot.
struct FavoriteUpdateOrder {
    var scope=[String]()
    var ranks=[String:Int]()
    var failed=false
    var loading=false
    static func fetch(scope:[String],page:(Int) async throws -> (Int,[Comic])) async throws -> Self {
        var result=Self(scope:scope)
        var number=1
        while true {
            try Task.checkCancellation()
            let (total,items)=try await page(number)
            let before=result.ranks.count
            for item in items where result.ranks[item.id]==nil {
                result.ranks[item.id]=result.ranks.count
            }
            if total>0 && result.ranks.count>=total { return result }
            if items.isEmpty && total==0 { return result }
            guard result.ranks.count>before,number<1000 else { throw JMError.badResponse }
            number+=1
        }
    }
    func ordered(_ items:[Comic],newest:Bool)->[Comic] {
        items.sorted {
            guard let a=ranks[$0.id] else { return false }
            guard let b=ranks[$1.id] else { return true }
            return newest ? a<b:a>b
        }
    }
}
