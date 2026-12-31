// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI

// MARK: - 猜你喜欢: personalized picks from the user's own favorites
//
// Merge only for recommendation. Do not write account items into local favorites.
struct RecommendationSeeds {
    let items:[Comic]
    let ids:Set<String>
    var useRandom:Bool { items.count < 5 }

    init(local:[Comic],cloud:[Comic]) {
        var merged = [Comic]()
        var positions = [String:Int]()
        for comic in cloud + local where !comic.id.isEmpty {
            if let i = positions[comic.id] {
                if merged[i].author.isEmpty { merged[i].author = comic.author }
            } else {
                positions[comic.id] = merged.count
                merged.append(comic)
            }
        }
        items = merged
        ids = Set(positions.keys)
    }
    func excludingFavorites(_ pool:[Comic]) -> [Comic] {
        pool.filter { !ids.contains($0.id) }
    }
}

@MainActor
enum TasteEngine {
    struct Model {
        var weights = Array(repeating:[String:Double](),count:5)
        var negative = Set<String>()
        var hints = [String:Set<String>]()
        var pool = [Comic]()
        var similar = Set<String>()
        var explore = Set<String>()
        var terms = [String]()
        static let mix = [0.35,0.25,0.15,0.15,0.10]
        mutating func add(_ names:Set<String>,_ lane:Int,_ value:Double) {
            guard value > 0 else { return }
            for key in names { weights[lane][key,default:0] += value / Double(names.count) }
        }
        func score(_ keys:Set<String>)->Double {
            var sum = 0.0, total = 0.0
            for i in weights.indices where !weights[i].isEmpty {
                let strongest = keys.map { weights[i][$0] ?? 0 }.max() ?? 0
                sum += strongest * Self.mix[i]
                total += Self.mix[i]
            }
            return sum / max(0.001,total) * (keys.isDisjoint(with:negative) ? 1 : 0.65)
        }
    }
    static func keys(_ c:Comic,_ blocks:BlockTagStore)->Set<String> {
        let names = blocks.authorCache[c.id] ?? [c.author]
        let authors = names.filter { !$0.isEmpty }.map { "a:"+$0 }
        let tags = (blocks.tagCache[c.id] ?? []).map { "t:"+$0 }
        return Set(authors+tags)
    }
    static func build(_ favorites:[Comic],_ blocks:BlockTagStore,_ journal:ReaderJournal,_ searches:[String]) async ->Model {
        var m = Model()
        let ids = Set(favorites.map(\.id))
        var basis = favorites
        for id in journal.activity.keys where !ids.contains(id) { basis.append(Comic(id:id,name:"",author:"")) }
        let context = ImagePipe.shared.privacyContext
        for c in basis.filter({blocks.tagCache[$0.id] == nil}).shuffled().prefix(20) {
            if Task.isCancelled { return m }
            if let d = try? await JMClient.shared.album(id:c.id) {
                guard context == ImagePipe.shared.privacyContext else { return m }
                blocks.remember(albumId:c.id,tags:d.tags,authors:d.authors)
            }
        }
        var counts = [String:Int]()
        for c in basis {
            let features = keys(c,blocks)
            for k in features { counts[k,default:0] += 1 }
            let authors = features.filter { $0.hasPrefix("a:") }
            let tags = features.subtracting(authors)
            for group in [authors,tags] {
                if ids.contains(c.id) { m.add(group,0,1) }
                if let a = journal.activity[c.id] {
                    m.add(group,1,log1p(Double(a.seconds)))
                    let volume = min(1,log1p(Double(a.pages.count))/log(101.0))
                    m.add(group,2,volume * 0.65 + (a.finished ? 0.35:0))
                    m.add(group,3,pow(0.5,max(0,-a.last.timeIntervalSinceNow)/1209600))
                }
            }
        }
        for (i,q) in searches.enumerated() { m.add(["a:"+q,"t:"+q],4,1/sqrt(Double(i+1))) }
        for i in m.weights.indices {
            for k in Array(m.weights[i].keys) where k.hasPrefix("t:") {
                m.weights[i][k,default:0] /= sqrt(Double(max(1,counts[k] ?? 1)))
            }
            let peak = m.weights[i].values.max() ?? 1
            m.weights[i] = m.weights[i].mapValues { $0 / max(peak,0.00001) }
        }
        for id in journal.rejected { m.negative.formUnion(keys(Comic(id:id,name:"",author:""),blocks)) }
        let sorted = Set(m.weights.flatMap { $0.keys }).sorted { m.score([$0]) > m.score([$1]) }
        let authors = sorted.filter { $0.hasPrefix("a:") }
        let tags = sorted.filter { $0.hasPrefix("t:") }
        for i in 0..<6 {
            if i < min(4,authors.count) { m.terms.append(authors[i]) }
            if i < tags.count { m.terms.append(tags[i]) }
        }
        return m
    }
    static func fill(_ initial:Model,round:Int,exclude:Set<String>) async -> Model {
        var m = initial
        var known = Set(m.pool.map(\.id)).union(exclude)
        let start = Int.random(in:1...22)
        for i in 0..<14 {
            if Task.isCancelled || m.pool.count >= 320 { break }
            let random = m.terms.isEmpty || i % 4 == 0
            let term = random ? "" : m.terms[(i-i/4-1+round)%m.terms.count]
            let results:[Comic]
            if random {
                results = (try? await JMClient.shared.latest(page:start+i)) ?? []
            } else {
                let name = String(term.dropFirst(2))
                let page = round + 1 + (i-i/4-1)/m.terms.count
                let order = i%3 == 0 ? "mv":"mr"
                results = (try? await JMClient.shared.search(query:name,page:page,order:order,mainTag:term.hasPrefix("a:") ? 2:3).items) ?? []
            }
            for c in results where !exclude.contains(c.id) {
                if !random { m.hints[c.id,default:[]].insert(term) }
                if random { m.explore.insert(c.id) }
                else if term.hasPrefix("t:") { m.similar.insert(c.id) }
                if known.insert(c.id).inserted && m.pool.count < 400 { m.pool.append(c) }
            }
            if m.pool.count >= 200 && (i >= 6 || m.terms.isEmpty) { break }
        }
        return m
    }
    static func batch(_ m:Model,_ visible:[Comic],_ blocks:BlockTagStore,_ history:[Set<String>])->[Comic] {
        var used = Set<String>(), counts = [String:Int]()
        var result = [Comic]()
        let ranked = visible.map { c -> (Comic,Double) in
            let features = keys(c,blocks).union(m.hints[c.id] ?? [])
            return (c,m.score(features)+Double.random(in:0..<0.045))
        }.sorted { $0.1 > $1.1 }.map { $0.0 }
        func take(_ list:[Comic],_ limit:Int,_ cap:Int,_ avoid:Set<String>) {
            for c in list {
                if result.count >= limit { break }
                if used.contains(c.id) || avoid.contains(c.id) { continue }
                let authors = keys(c,blocks).union(m.hints[c.id] ?? []).filter { $0.hasPrefix("a:") }
                if authors.contains(where:{ counts[$0,default:0] >= cap }) { continue }
                for key in authors { counts[key,default:0] += 1 }
                result.append(c)
                used.insert(c.id)
            }
        }
        let avoid = history.reduce(Set<String>()) { $0.union($1) }
        take(ranked.filter { !m.explore.contains($0.id) },25,3,avoid)
        take(ranked.filter { m.similar.contains($0.id) },result.count+7,3,avoid)
        take(ranked.filter { m.explore.contains($0.id) }.shuffled(),result.count+4,3,avoid)
        take(ranked,36,3,avoid)
        take(ranked,36,36,avoid)
        take(ranked,36,36,history.last ?? [])
        take(ranked,36,36,[])
        return result
    }
}

struct ForYouView: View {
    @EnvironmentObject private var library:LibraryStore
    @EnvironmentObject private var account:AccountStore
    var body:some View {
        ForYouContent().id([account.username ?? "",library.activeProfile])
    }
}

private struct ForYouContent:View {
    @EnvironmentObject private var account:AccountStore
    @EnvironmentObject var searches:SearchHistory
    @State private var model = TasteEngine.Model()
    @State private var prepared = [Comic]()
    @State private var seen = Set<String>()
    @State private var batches = [Set<String>]()
    @State private var partial = false
    @State private var cachedCloud:[Comic]?
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var items: [Comic] = []
    @State private var loading = false
    @State private var shift = 0
    @State private var thinProfile = false

    var body: some View {
        DockScroll {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("猜你喜欢").font(.headline)
                    Spacer()
                    Button {
                        batches = Array((batches+[seen]).suffix(2))
                        seen.removeAll()
                        shift += 1
                    } label: {
                        if loading {
                            ProgressView()
                        } else {
                            Text("换一批").font(.subheadline).foregroundColor(appAccent)
                        }
                    }
                    .disabled(loading)
                }
                .padding(.horizontal,CoverLayout.margin).padding(.bottom,CoverLayout.gutter)
                if partial {
                    Text("云端收藏未完整同步，暂按可用收藏推荐。下拉可重试。")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                } else if thinProfile {
                    Text("收藏多一点之后，这里会按你的口味推荐；现在先随机推一些。")
                        .font(.caption).foregroundColor(.secondary)
                        .padding(.horizontal, 16).padding(.bottom, 4)
                }
                if items.isEmpty && loading {
                    ProgressView("正在按你的口味挑…")
                        .frame(maxWidth: .infinity).padding(.top, 60)
                } else if items.isEmpty {
                    Text("暂时没挑到合适的，点「换一批」再试")
                        .foregroundColor(.secondary).padding(30)
                } else {
                    ComicGrid(items:items,columnsOverride:4,applyBlockFilter:true,exposed:{ id in
                        if !PrivateMode.enabled { seen.insert(id) }
                    },reject:{ comic in
                        if !PrivateMode.enabled {
                            library.updateJournal { $0.rejected.insert(comic.id) }
                            prepared.removeAll()
                            model.negative.formUnion(TasteEngine.keys(comic,blockStore).union(model.hints[comic.id] ?? []))
                        }
                        items.removeAll { $0.id == comic.id }
                    })
                }
            }
            .padding(.bottom, 12)
        }
        .tabMinimizeOnScroll()
        .refreshable { await load() }
        .task(id:items.map(\.id),priority:.background) {
            guard !items.isEmpty else { return }
            try? await Task.sleep(nanoseconds:400_000_000)
            guard !Task.isCancelled else { return }
            let source = RecommendationSeeds(local:library.favorites,cloud:account.currentRecommendationCloud(cachedCloud ?? []))
            let j = library.journal
            let hidden = source.ids.union(j.rejected).union(j.activity.filter { $0.value.finished }.keys)
            let pool = blockStore.visible(model.pool.filter { !hidden.contains($0.id) })
            let current = Set(items.map(\.id))
            let candidates = TasteEngine.batch(model,pool,blockStore,Array(batches.suffix(1))+[current])
            if !Task.isCancelled && candidates.allSatisfy({ !current.contains($0.id) }) { prepared = candidates }
        }
        .task(id:shift) {
            if shift == 0 && !items.isEmpty { return }
            await load(reroll:shift > 0 && !items.isEmpty)
        }
    }

    private func load(reroll: Bool = false) async {
        if loading { return }
        loading = true
        defer { loading = false }
        let owner = account.username
        let identity = library.activeProfile
        guard identity == Profile.current else { return }
        if !reroll || cachedCloud == nil || partial {
            let cloud = await account.recommendationCloud()
            guard !Task.isCancelled, account.username == owner, library.activeProfile == identity else { return }
            cachedCloud = cloud.items
            partial = cloud.partial
        }
        let seeds = RecommendationSeeds(local:library.favorites,cloud:account.currentRecommendationCloud(cachedCloud ?? []))
        thinProfile = seeds.useRandom
        let journal = library.journal
        let excluded = seeds.ids.union(journal.rejected).union(journal.activity.filter { $0.value.finished }.keys)
        if reroll && shift % 4 != 0 && !prepared.isEmpty {
            let allowed = blockStore.visible(prepared.filter { !excluded.contains($0.id) })
            if allowed.count == 36 {
                items = allowed
                prepared.removeAll()
                return
            }
        }
        prepared.removeAll()
        var next = model
        if !reroll || thinProfile != model.terms.isEmpty {
            if thinProfile { next = TasteEngine.Model() }
            else { next = await TasteEngine.build(blockStore.visible(seeds.items),blockStore,journal,searches.signals) }
        }
        if next.pool.count < 108 || shift % 4 == 0 {
            if reroll && next.pool.count > 100 {
                let recent = Set(batches.flatMap { $0 })
                next.pool = Array(next.pool.filter { !recent.contains($0.id) }.prefix(80))
            }
            next = await TasteEngine.fill(next,round:shift/4,exclude:excluded)
        }
        guard !Task.isCancelled,account.username == owner,library.activeProfile == identity else { return }
        let visible = await blockStore.gatedVisible(next.pool.filter { !excluded.contains($0.id) })
        guard !Task.isCancelled,account.username == owner,library.activeProfile == identity else { return }
        let latest = RecommendationSeeds(local:library.favorites,cloud:account.currentRecommendationCloud(cachedCloud ?? []))
        model = next
        items = TasteEngine.batch(next,latest.excludingFavorites(visible),blockStore,batches)
    }
}
