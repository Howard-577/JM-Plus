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
    struct Profile {
        var tagWeights: [String: Int] = [:]
        var authorWeights: [String: Int] = [:]
        var topTags: [String] { tagWeights.sorted { $0.value > $1.value }.prefix(6).map(\.key) }
        var topAuthors: [String] { authorWeights.sorted { $0.value > $1.value }.prefix(4).map(\.key) }
    }

    static func buildProfile(favorites: [Comic], blocks: BlockTagStore) async -> Profile {
        var profile = Profile()
        for fav in favorites {
            for name in fav.author.split(separator: " ").map(String.init) where !name.isEmpty {
                profile.authorWeights[name, default: 0] += 2
            }
            if let tags = blocks.tagCache[fav.id] {
                for t in tags { profile.tagWeights[t, default: 0] += 1 }
            }
            if let authors = blocks.authorCache[fav.id] {
                for a in authors { profile.authorWeights[a, default: 0] += 1 }
            }
        }
        // Sample favorites whose tags are unknown yet and learn them.
        let unknown = favorites.filter { blocks.tagCache[$0.id] == nil }.shuffled()
        for fav in unknown.prefix(20) {
            if Task.isCancelled { break }
            if let detail = try? await JMClient.shared.album(id: fav.id) {
                blocks.remember(albumId: fav.id, tags: detail.tags, authors: detail.authors)
                for t in detail.tags { profile.tagWeights[t, default: 0] += 1 }
                for a in detail.authors { profile.authorWeights[a, default: 0] += 1 }
            }
        }
        return profile
    }

    static func candidates(profile: Profile, favorites: [Comic], shift: Int) async -> [Comic] {
        let favIds = Set(favorites.map(\.id))
        var scores: [String: Double] = [:]
        var comics: [String: Comic] = [:]
        func absorb(_ list: [Comic], weight: Double) {
            for c in list where !favIds.contains(c.id) {
                scores[c.id, default: 0] += weight
                if comics[c.id] == nil { comics[c.id] = c }
            }
        }
        for tag in profile.topTags {
            if Task.isCancelled { return [] }
            let page = 1 + (shift % 2)
            if let res = try? await JMClient.shared.search(query: tag, page: page) {
                absorb(res.items, weight: Double(profile.tagWeights[tag] ?? 1))
            }
        }
        for author in profile.topAuthors {
            if Task.isCancelled { return [] }
            if let res = try? await JMClient.shared.search(query: author, page: 1, mainTag: 2) {
                absorb(res.items, weight: Double(profile.authorWeights[author] ?? 2) * 1.5)
            }
        }
        // Score order with a little jitter so re-rolls feel fresh, then cap.
        let jittered = scores.mapValues { $0 + Double.random(in:0..<1.2) }
        let ranked = comics.values.sorted { jittered[$0.id,default:0] > jittered[$1.id,default:0] }
        return Array(ranked.prefix(36))
    }

    /// Fallback pool (same construction as RecommendView's randoms) for
    /// accounts with too few favorites to build a profile from.
    static func latestPool() async -> [Comic] {
        let start = Int.random(in: 1...24)
        var pool: [Comic] = []
        var seen = Set<String>()
        for page in start..<(start + 3) {
            var items: [Comic] = []
            for _ in 0..<2 where items.isEmpty {
                if let got = try? await JMClient.shared.latest(page: page) { items = got }
            }
            for c in items where seen.insert(c.id).inserted { pool.append(c) }
        }
        return Array(pool.shuffled().prefix(36))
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
    @State private var partial = false
    @State private var cachedCloud:[Comic]?
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var items: [Comic] = []
    @State private var loading = false
    @State private var shift = 0
    @State private var thinProfile = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("猜你喜欢").font(.headline)
                    Spacer()
                    Button {
                        shift += 1
                    } label: {
                        if loading {
                            ProgressView()
                        } else {
                            Text("换一批").font(.subheadline).foregroundColor(accentPink)
                        }
                    }
                    .disabled(loading)
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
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
                    ComicGrid(items: items, columnsOverride: 4, applyBlockFilter: true)
                }
            }
            .padding(.bottom, 12)
        }
        .tabMinimizeOnScroll()
        .refreshable { await load() }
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
        let pool:[Comic]
        if seeds.useRandom {
            pool = await TasteEngine.latestPool()
        } else {
            let profile = await TasteEngine.buildProfile(favorites:blockStore.visible(seeds.items),blocks:blockStore)
            pool = await TasteEngine.candidates(profile:profile,favorites:seeds.items,shift:shift)
        }
        guard !Task.isCancelled, account.username == owner, library.activeProfile == identity else { return }
        let visible = await blockStore.gatedVisible(seeds.excludingFavorites(pool))
        guard !Task.isCancelled, account.username == owner, library.activeProfile == identity else { return }
        let latest = RecommendationSeeds(local:library.favorites,cloud:account.currentRecommendationCloud(cachedCloud ?? []))
        items = latest.excludingFavorites(visible)
    }
}
