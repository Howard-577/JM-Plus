// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var blockStore: BlockTagStore

    @AppStorage("settings.autoCheckIn") private var autoCheckIn = true
    @State private var storageBytes: Int64?
    @State private var apiModeText = "自动"

    var body: some View {
        DockScroll {
            VStack(spacing: 14) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar.badge.checkmark")
                            .foregroundColor(appAccent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动签到").foregroundColor(.primary)
                            Text("每天第一次打开 App 时自动签到")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $autoCheckIn)
                            .labelsHidden()
                            .tint(appAccent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    Divider().padding(.leading, 52)
                    navRow(icon: "network", title: "线路设置", value: apiModeText) {
                        LineSettingsView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon: "internaldrive", title: "存储空间",
                           value: storageBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }) {
                        StorageView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon: "eye.slash", title: "屏蔽标签与作者",
                           value: (blockStore.blockedTags.count + blockStore.blockedAuthors.count) == 0
                               ? nil : "\(blockStore.blockedTags.count + blockStore.blockedAuthors.count) 项") {
                        BlockedTagsView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon:"book", title:"漫画阅读", value:nil) { ReaderPreferences() }
                    navRow(icon: "externaldrive", title: "备份与恢复", value: nil) {
                        BackupRestoreView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon: "slider.horizontal.3", title: "外观、网络与隐私", value: nil) {
                        PlusSettings()
                    }
                    Text(AppBrand.version)
                        .font(.caption).foregroundStyle(.secondary).padding()
                }
                .padding(.vertical, 6)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))



                Text("线路名单来自 JM 官方域名分发，只包含官方域名，不使用任何第三方镜像。")
                    .font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let manual = LineStore.shared.manualAPIHost,
               let line = LineStore.shared.apiLines().first(where: { $0.host == manual }) {
                apiModeText = line.name.isEmpty ? manual : line.name
            } else {
                apiModeText = "自动"
            }
            storageBytes = await Task.detached {
                ImagePipe.shared.diskCacheUsage().bytes + DownloadedStore.diskUsage().bytes
            }.value
        }
    }

    private func navRow<Dest: View>(icon: String, title: String, value: String?,
                                    @ViewBuilder dest: () -> Dest) -> some View {
        NavigationLink {
            dest()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundColor(appAccent)
                    .frame(width: 24)
                Text(title).foregroundColor(.primary)
                Spacer()
                if let value {
                    Text(value).font(.subheadline).foregroundColor(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - line (domain) settings

struct LineSettingsView: View {
    @State private var apiLines: [APILine] = []
    @State private var imgHosts: [String] = []
    @State private var manualAPI: String?
    @State private var manualIMG: String?
    @State private var apiMs: [String: Int] = [:]
    @State private var imgMs: [String: Int] = [:]
    @State private var apiFailed: Set<String> = []
    @State private var imgFailed: Set<String> = []
    @State private var testing = false
    @State private var refreshing = false
    @State private var refreshedText = ""

    var body: some View {
        DockScroll {
            VStack(spacing: 14) {
                sectionCard(
                    title: "API 线路",
                    subtitle: "接口域名，决定搜索、详情、收藏等请求走哪条线"
                ) {
                    autoRow(isManual: manualAPI == nil) {
                        LineStore.shared.manualAPIHost = nil
                        manualAPI = nil
                    }
                    ForEach(apiLines, id: \.host) { line in
                        Divider().padding(.leading, 52)
                        lineRow(
                            title: line.name.isEmpty ? line.host : line.name,
                            sub: line.name.isEmpty ? nil : line.host,
                            ms: apiMs[line.host],
                            failed: apiFailed.contains(line.host),
                            selected: manualAPI == line.host,
                            fastest: apiMs.values.min() == apiMs[line.host] && apiMs[line.host] != nil
                        ) {
                            LineStore.shared.manualAPIHost = line.host
                            manualAPI = line.host
                        }
                    }
                }

                sectionCard(
                    title: "图片线路",
                    subtitle: "封面与漫画页的图片 CDN，决定图片加载速度"
                ) {
                    autoRow(isManual: manualIMG == nil) {
                        LineStore.shared.manualIMGHost = nil
                        manualIMG = nil
                    }
                    ForEach(imgHosts, id: \.self) { host in
                        Divider().padding(.leading, 52)
                        lineRow(
                            title: host,
                            sub: nil,
                            ms: imgMs[host],
                            failed: imgFailed.contains(host),
                            selected: manualIMG == host,
                            fastest: imgMs.values.min() == imgMs[host] && imgMs[host] != nil
                        ) {
                            LineStore.shared.manualIMGHost = host
                            manualIMG = host
                        }
                    }
                }

                Button {
                    Task { await testAll() }
                } label: {
                    HStack {
                        Spacer()
                        if testing { ProgressView() }
                        else { Text("全部测速") }
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(appAccent)
                }
                .disabled(testing)
                .padding(.vertical, 13)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))

                HStack(spacing: 8) {
                    Text(refreshedText)
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button {
                        Task { await refreshList() }
                    } label: {
                        if refreshing { ProgressView() }
                        else { Text("刷新线路名单").font(.caption.weight(.semibold)) }
                    }
                    .disabled(refreshing)
                    .tint(appAccent)
                }
                .padding(.horizontal, 4)

                Text("自动模式下所有线路同时竞速，用最快的那条；手动指定后优先走选中的线路，挂了会自动回退到其他线路。测速结果只用来参考，延迟低不等于一定更稳。")
                    .font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .navigationTitle("线路设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            reload()
            await LineStore.shared.refreshIfStale()
            reload()
        }
    }

    private func sectionCard<Content: View>(title: String, subtitle: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) { content() }
                .padding(.vertical, 6)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func autoRow(isManual: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill")
                    .foregroundColor(appAccent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动").foregroundColor(.primary)
                    Text("全部线路竞速，用最快的")
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if isManual {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(appAccent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func lineRow(title: String, sub: String?, ms: Int?, failed: Bool,
                         selected: Bool, fastest: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundColor(.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundColor(.primary)
                        .lineLimit(1)
                    if let sub {
                        Text(sub).font(.caption).foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if testing && ms == nil && !failed {
                    ProgressView()
                } else if let ms {
                    Text("\(ms) ms")
                        .font(.subheadline.weight(fastest ? .bold : .regular))
                        .foregroundColor(fastest ? appAccent : .secondary)
                } else if failed {
                    Text("超时").font(.subheadline).foregroundColor(.red)
                } else {
                    Text("未测").font(.subheadline).foregroundColor(.secondary)
                }
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(appAccent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func reload() {
        apiLines = LineStore.shared.apiLines()
        imgHosts = LineStore.shared.imgHosts()
        manualAPI = LineStore.shared.manualAPIHost
        manualIMG = LineStore.shared.manualIMGHost
        if let date = LineStore.shared.refreshedAt() {
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm"
            refreshedText = "名单更新于 \(f.string(from: date))"
        } else {
            refreshedText = "名单尚未联网更新（使用内置官方域名）"
        }
    }

    private func refreshList() async {
        refreshing = true
        defer { refreshing = false }
        await LineStore.shared.refreshIfStale(force: true)
        reload()
    }

    private func testAll() async {
        testing = true
        defer { testing = false }
        apiMs = [:]; imgMs = [:]; apiFailed = []; imgFailed = []
        let lines = apiLines
        let hosts = imgHosts
        await withTaskGroup(of: Void.self) { group in
            for line in lines {
                group.addTask {
                    let ms = await LineStore.measureAPI(host: line.host)
                    LineManager.shared.note(line.host,ms)
                    await MainActor.run {
                        if let ms { apiMs[line.host] = ms } else { apiFailed.insert(line.host) }
                    }
                }
            }
            for host in hosts {
                group.addTask {
                    let ms = await LineStore.measureIMG(host: host)
                    LineManager.shared.note(host,ms)
                    await MainActor.run {
                        if let ms { imgMs[host] = ms } else { imgFailed.insert(host) }
                    }
                }
            }
        }
    }
}

// MARK: - auto daily check-in

