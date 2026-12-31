// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Network
import UIKit

extension Notification.Name {
    static let plusFallback = Notification.Name("plus.fallback")
}
final class LineManager {
    static let shared = LineManager()
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var latency = [String:Double]()
    private var lastNotice = Date.distantPast
    func fallback() {
        lock.lock()
        defer { lock.unlock() }
        guard Date().timeIntervalSince(lastNotice) > 60 else { return }
        lastNotice = Date()
        DispatchQueue.main.async { NotificationCenter.default.post(name:.plusFallback,object:nil) }
    }
    func report() -> String {
        lock.lock()
        defer { lock.unlock() }
        let scores = latency.values.sorted().map { String(Int($0)) }.joined(separator:", ")
        return "线路样本数 \(latency.count) · 加权延时与失败惩罚 (ms) \(scores)"
    }
    var constrained:Bool { monitor.currentPath.isConstrained }
    var wifi:Bool { monitor.currentPath.usesInterfaceType(.wifi) }
    var limit:Int { wifi ? 4 : 2 }
    private init() {
        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            self.latency.removeAll()
            self.lock.unlock()
            if self.wifi { Task { @MainActor in OfflineLibrary.shared.onWifi() } }
            Task {
                await withTaskGroup(of:Void.self) { group in
                    for host in LineStore.shared.apiHosts() {
                        group.addTask { self.note(host,await LineStore.measureAPI(host:host)) }
                    }
                    for host in LineStore.shared.imgHosts() {
                        group.addTask { self.note(host,await LineStore.measureIMG(host:host)) }
                    }
                }
            }
        }
        monitor.start(queue:DispatchQueue(label:"plus.network"))
    }
    func note(_ host:String,_ ms:Int?) {
        lock.lock()
        defer { lock.unlock() }
        let sample = Double(ms ?? 30000)
        latency[host] = (latency[host] ?? sample) * 0.6 + sample * 0.4
    }
    func ranked(_ hosts:[String],pin:String?) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let sorted = hosts.sorted { (latency[$0] ?? 5000) < (latency[$1] ?? 5000) }
        if let pin, hosts.contains(pin) { return [pin] + sorted.filter { $0 != pin } }
        return sorted
    }
}

actor ImagePipeline {
    static let shared = ImagePipeline()
    private var jobs = [String:Task<UIImage?,Never>]()
    private var queue = [(String,Int,CheckedContinuation<Void,Never>)]()
    private var running = 0
    private func start(_ key:String,_ priority:Int) async {
        if running < LineManager.shared.limit { running += 1; return }
        await withCheckedContinuation { continuation in queue.append((key,priority,continuation)) }
    }
    private func finish() {
        running -= 1
        if running < LineManager.shared.limit,
           let index = queue.indices.min(by:{queue[$0].1 < queue[$1].1}) {
            running += 1
            queue.remove(at:index).2.resume()
        }
    }
    func load(_ key:String,priority:Int,work:@escaping @Sendable () async -> UIImage?) async -> UIImage? {
        if let job = jobs[key] {
            if let index = queue.firstIndex(where:{$0.0 == key}) { queue[index].1 = min(queue[index].1,priority) }
            return await job.value
        }
        let job = Task<UIImage?,Never> {
            await start(key,priority)
            defer { finish() }
            return await work()
        }
        jobs[key] = job
        let result = await job.value
        jobs[key] = nil
        return result
    }
}

enum DiskBudget {
    private static let queue = DispatchQueue(label:"plus.eviction",qos:.utility)
    static func trim(_ directory:URL) {
        queue.async {
            let fm = FileManager.default
            let keys:Set<URLResourceKey> = [.contentModificationDateKey,.fileSizeKey]
            let files = (try? fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:Array(keys))) ?? []
            var bytes = 0
            let entries = files.map { url -> (URL,Date,Int) in
                let values = try? url.resourceValues(forKeys:keys)
                let size = values?.fileSize ?? 0
                bytes += size
                return (url,values?.contentModificationDate ?? .distantPast,size)
            }
            let limit = (UserDefaults.standard.object(forKey:"plus.disk") as? Int ?? 1024)*1048576
            guard bytes > limit else { return }
            for entry in entries.sorted(by:{$0.1 < $1.1}) {
                if bytes <= limit { break }
                do { try fm.removeItem(at:entry.0); bytes -= entry.2 } catch { continue }
            }
        }
    }
}
