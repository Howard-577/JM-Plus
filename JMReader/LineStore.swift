// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

struct APILine: Equatable, Codable {
    var host: String
    var name: String
}

final class LineStore {
    static let shared = LineStore()
    static let builtinAPI = named(["www.cdnhjk.net", "www.cdnutc.cc", "www.cdngwc.net", "www.cdngwc.club", "www.cdnutc.me"])
    static let builtinIMG = ["cdn-msp2.jmapiproxy1.cc", "cdn-msp3.jmapiproxy1.cc", "cdn-msp3.jmapiproxy3.cc", "cdn-msp.jmapiproxy1.cc", "cdn-msp.jmapiproxy2.cc", "cdn-msp2.jmapiproxy2.cc", "cdn-msp3.jmapiproxy2.cc", "cdn-msp.jmapinodeudzn.net", "cdn-msp3.jmapinodeudzn.net"]
    private static let sources = ["https://rup4a04-c01.tos-ap-southeast-1.bytepluses.com/newsvr-2025.txt", "https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt", "https://rup4a04-c03.tos-cn-beijing.bytepluses.com.cn/newsvr-2025.txt"]
    private static let probes = session(seconds: 10)

    private static func named(_ hosts: [String]) -> [APILine] {
        hosts.indices.map { APILine(host: hosts[$0], name: "线路\($0 + 1)") }
    }

    private struct Snapshot {
        var lines = LineStore.builtinAPI
        var images = LineStore.builtinIMG
        var refreshed: Date?
    }

    private let cache = UserDefaults.standard
    private let queue = DispatchQueue(label: "JMPlus.lines")
    private var state = Snapshot()

    private init() {
        state.refreshed = cache.object(forKey: "line.lastRefresh.v1") as? Date
        if let hosts = cache.stringArray(forKey: "line.imgPool.v1"), hosts.count > 0 {
            state.images = hosts
        }
        if let bytes = cache.data(forKey: "line.apiPool.v1"),
           let items = try? JSONDecoder().decode([APILine].self, from: bytes), items.count > 0 {
            state.lines = items
        }
    }

    func apiLines() -> [APILine] { queue.sync { state.lines } }
    func apiHosts() -> [String] { apiLines().map { $0.host } }
    func imgHosts() -> [String] { queue.sync { state.images } }
    func refreshedAt() -> Date? { queue.sync { state.refreshed } }

    private func choice(_ key: String) -> String? {
        cache.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 }
    }

    var manualAPIHost: String? {
        get { choice("line.apiManual.v1") }
        set { cache.set(newValue ?? "", forKey: "line.apiManual.v1") }
    }

    var manualIMGHost: String? {
        get { choice("line.imgManual.v1") }
        set { cache.set(newValue ?? "", forKey: "line.imgManual.v1") }
    }

    private static func session(seconds: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = seconds
        return URLSession(configuration: configuration)
    }

    func refreshIfStale(force: Bool = false) async {
        if !force, let previous = refreshedAt(), previous.timeIntervalSinceNow > -21600 { return }
        let client = Self.session(seconds: 12)
        defer { client.finishTasksAndInvalidate() }
        for endpoint in Self.sources {
            guard let route = URL(string: endpoint),
                  let response = try? await client.data(from: route),
                  let string = String(data: response.0, encoding: .utf8),
                  let fresh = Self.decryptDomainFile(string), fresh.count > 0 else { continue }
            record(fresh)
            return
        }
        record(nil)
    }

    private func record(_ changed: [APILine]?) {
        queue.sync {
            if let changed {
                state.lines = changed
                if let encoded = try? JSONEncoder().encode(changed) {
                    cache.set(encoded, forKey: "line.apiPool.v1")
                }
            }
            state.refreshed = Date()
            cache.set(state.refreshed, forKey: "line.lastRefresh.v1")
        }
    }

    static func decryptDomainFile(_ raw: String) -> [APILine]? {
        let payload = raw.filter { !$0.isWhitespace && $0.isASCII }
        guard let bytes = JMCrypto.aesECBDecrypt(base64: payload, keyString: JMCrypto.md5Hex("diosfjckwpqpdfjkvnqQjsik")),
              let json = try? JSONSerialization.jsonObject(with: bytes),
              let fields = json as? [String: Any] else { return nil }
        var result: [APILine] = []
        for row in fields["jm3_Server"] as? [[String]] ?? [] where row.count > 1 && row[0] != "" {
            result.append(.init(host: row[0], name: row[1]))
        }
        if !result.isEmpty { return result }
        return (fields["Server"] as? [String]).map { named($0) }
    }

    private static func latency(_ host: String, image: Bool) async -> Int? {
        let resource = image ? "/media/albums/310311_3x4.jpg" : "/setting?app_img_shunt=1&lang=TW"
        guard let url = URL(string: "https://" + host + resource) else { return nil }
        let start = ProcessInfo.processInfo.systemUptime
        guard let (body, response) = try? await probes.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              !image || !body.isEmpty else { return nil }
        return Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
    }

    static func measureAPI(host: String) async -> Int? { await latency(host, image: false) }
    static func measureIMG(host: String) async -> Int? { await latency(host, image: true) }
}
