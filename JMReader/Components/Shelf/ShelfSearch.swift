// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI

struct ShelfSearch:View {
    @Binding var query:String
    var body:some View {
        HStack(spacing:6) {
            Image(systemName:"magnifyingglass").font(.caption).foregroundStyle(.secondary)
            TextField("搜索名称/作者/编号",text:$query)
                .font(.subheadline).autocorrectionDisabled().submitLabel(.search)
                .accessibilityIdentifier("shelf-search")
            if !query.isEmpty {
                Button { query="" } label:{
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width:44,height:44)
                }.accessibilityLabel("清空搜索")
            }
        }.padding(.leading,12).padding(.trailing,query.isEmpty ? 12:0)
            .frame(height:LayoutMetrics.button).glassSurface(Capsule(),interactive:true)
    }
}

struct ShelfEmptyState:View {
    var history=false
    static func noFavorites(local:Bool,cloud:Bool,loading:Bool)->Bool {
        !local && !cloud && !loading
    }
    var body:some View {
        VStack(spacing:LayoutMetrics.gap) {
            Image(systemName:history ? "clock.arrow.circlepath":"books.vertical")
                .font(.system(size:44)).frame(width:60,height:52).accessibilityHidden(true)
            Text("未找到作品").font(.headline)
        }
        .foregroundStyle(.secondary)
        .allowsHitTesting(false)
    }
}

struct ShelfPage<Content:View>:View {
    @Environment(\.dockSpace) private var dock
    @Binding var query:String
    var embeddedSearch=false
    var noResults=false
    var history=false
    @ViewBuilder let content:()->Content
    var body:some View {
        DockScroll {
            VStack(alignment:.leading,spacing:0) {
                if !embeddedSearch {
                    ShelfSearch(query:$query).padding(.horizontal,LayoutMetrics.margin).padding(.top,14)
                }
                content()
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .overlay {
            if noResults && !query.isEmpty {
                ShelfEmptyState(history:history)
                    .padding(.bottom,dock)
            }
        }
    }
}

struct ShelfTools<Leading:View>:ToolbarContent {
    @Binding var picking:Bool
    @Binding var selection:Set<String>
    var enabled=true
    @ViewBuilder let leading:()->Leading
    var body:some ToolbarContent {
        ToolbarItemGroup(placement:.topBarTrailing) {
            leading()
            PickButton(active:$picking,selection:$selection).disabled(!enabled && !picking)
        }
    }
}

enum ShelfMatch {
    private static let cache:NSCache<NSString,NSString> = {
        let value=NSCache<NSString,NSString>()
        value.countLimit=18000
        return value
    }()
    static func fold(_ raw:String)->String {
        if raw.isEmpty { return "" }
        if let hit=cache.object(forKey:raw as NSString) { return hit as String }
        let lower=raw.lowercased()
        let result=lower.utf8.allSatisfy { $0<128 } ? lower :
            (lower.applyingTransform(StringTransform(rawValue:"Traditional-Simplified"),reverse:false) ?? lower)
        cache.setObject(result as NSString,forKey:raw as NSString)
        return result
    }
    static func needle(_ text:String)->String {
        var value=fold(text.trimmingCharacters(in:.whitespacesAndNewlines))
        if value.hasPrefix("jm") {
            let suffix=value.dropFirst(2).trimmingCharacters(in:.whitespaces)
            if !suffix.isEmpty && suffix.allSatisfy(\.isNumber) { value=suffix }
        }
        return value
    }
    static func matches(_ query:String,_ title:String,_ id:String,_ author:String="")->Bool {
        if query.isEmpty { return true }
        let word=needle(query)
        return word.isEmpty || id.lowercased().contains(word) || fold(title).contains(word) || fold(author).contains(word)
    }
}

@MainActor final class ShelfAuthors:ObservableObject {
    static let shared=ShelfAuthors()
    @Published private(set) var names=[String:String]()
    private var scope=""
    private var busy=Set<String>()
    private var retry=[String:Date]()
    private var pending:Task<Void,Never>?
    private func activate(_ key:String) {
        guard key != scope else { return }
        if !scope.isEmpty { save() }
        scope=key
        names=UserDefaults.standard.dictionary(forKey:key) as? [String:String] ?? [:]
        retry.removeAll()
    }
    private func save() {
        if !PrivateMode.enabled { UserDefaults.standard.set(names,forKey:scope) }
    }
    func remember(_ id:String,_ author:String,profile:String) {
        guard !PrivateMode.enabled,!author.isEmpty,Profile.current==profile else { return }
        activate("jm.shelfAuthors."+profile)
        guard names[id] != author else { return }
        names[id]=author
        pending?.cancel()
        pending=Task {
            try? await Task.sleep(nanoseconds:500_000_000)
            if !Task.isCancelled { save() }
        }
    }
    func fill(_ ids:[String],query:String,known:[Comic]) async {
        let profile=Profile.current
        let key="jm.shelfAuthors."+profile
        activate(key)
        var added=[String:String]()
        for comic in known where !comic.author.isEmpty && names[comic.id]==nil { added[comic.id]=comic.author }
        if !added.isEmpty { names.merge(added) { old,_ in old } }
        let word=ShelfMatch.needle(query)
        guard !word.isEmpty,!word.allSatisfy(\.isNumber),!PrivateMode.enabled else { return }
        try? await Task.sleep(nanoseconds:450_000_000)
        for id in ids where !id.isEmpty && id.allSatisfy(\.isNumber) && names[id]==nil {
            guard !Task.isCancelled,scope==key,!PrivateMode.enabled,Profile.current==profile else { return }
            let token=key+"."+id
            guard (retry[id] ?? .distantPast)<Date(),busy.insert(token).inserted else { continue }
            defer { busy.remove(token) }
            if let detail=try? await JMClient.shared.album(id:id),!detail.authors.isEmpty {
                remember(id,detail.authors.joined(separator:" "),profile:profile)
            } else if !Task.isCancelled { retry[id]=Date().addingTimeInterval(600) }
            try? await Task.sleep(nanoseconds:350_000_000)
        }
    }
}

extension View {
    func shelfAuthors(_ ids:[String],_ query:String)->some View {
        modifier(AuthorLookup(ids:ids,query:query))
    }
}
private struct AuthorLookup:ViewModifier {
    @EnvironmentObject var library:LibraryStore
    @EnvironmentObject var account:AccountStore
    let ids:[String]
    let query:String
    func body(content:Content)->some View {
        content.task(id:[query,account.username ?? "",String(account.cloudFavorites.count),String(library.favorites.count)]+ids) {
            await ShelfAuthors.shared.fill(ids,query:query,known:library.favorites+account.cloudFavorites)
        }
    }
}
