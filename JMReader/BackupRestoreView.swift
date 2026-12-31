// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings page for the user backup (see UserDataBackup): export /
/// import a JSON file, or push / pull the same file on the user's own
/// WebDAV server. Export goes through UIActivityViewController and the
/// import picker is a UIKit document picker with asCopy — the SwiftUI
/// fileExporter/fileImporter pair silently never fires on self-signed
/// installs (standing lesson, same as the bookshelf import).
struct BackupRestoreView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var history: SearchHistory
    @EnvironmentObject var blockStore: BlockTagStore
    @EnvironmentObject var readingStats: ReadingStatsStore
    @EnvironmentObject var localBooks: LocalBookStore

    @State private var status: String?
    @State private var statusIsError = false
    @State private var busy = false
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var showPicker = false
    @EnvironmentObject var account: AccountStore
    @State private var targetProfile = ""
    @State private var targetSession: UUID?
    private func captureTarget() {
        targetProfile = Profile.current
        targetSession = account.sessionID
    }
    private var targetValid: Bool {
        Profile.readable && targetProfile == Profile.current && targetProfile == library.activeProfile && targetSession == account.sessionID
    }
    @State private var pendingRestore: UserBackupFile?
    @State private var showRestoreConfirm = false

    @State private var davURL: String = WebDAVConfig.baseURLString
    @State private var davUser: String = WebDAVConfig.username
    @State private var davPass: String = WebDAVConfig.password
    @State private var credentialReadable = (try? WebDAVConfig.passwordOrEmpty()) != nil

    @State private var approvedHTTP: URL?
    @State private var passwordEdited = false
    private var endpoint: URL? { try? WebDAVConfig.endpoint(davURL, user: davUser) }

    private func clearOldCredential() {
        approvedHTTP = nil
        passwordEdited = false
        davPass = davURL == WebDAVConfig.baseURLString && davUser == WebDAVConfig.username
            ? WebDAVConfig.password : ""
    }

    private func discardExport() {
        if let url = shareURL {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        shareURL = nil
    }

    var body: some View {
        DockScroll {
            VStack(spacing: 14) {
                localCard
                Button("合并导入前的快照") { loadSnapshot() }
                webdavCard
                if let status {
                    Text(status)
                        .font(.subheadline)
                        .foregroundColor(statusIsError ? .red : appAccent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                Text("JSON 备份未加密，请妥善保管。备份包含本地收藏、阅读进度、观看历史、搜索历史、屏蔽名单、阅读统计、设置与线路、本地书籍的阅读位置。不包含账号登录信息、书籍文件和已下载的图片。")
                    .font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .navigationTitle("备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showShare, onDismiss: discardExport) {
            if let shareURL { BackupShareSheet(url: shareURL) }
        }
        .sheet(isPresented: $showPicker) {
            BackupDocumentPicker { url in
                showPicker = false
                if let url { loadPickedFile(url) }
            }
        }
        .alert("恢复这份备份？", isPresented: $showRestoreConfirm) {
            Button("取消", role: .cancel) { pendingRestore = nil }
            Button(pendingRestore?.owner == targetProfile ? "恢复" : "确认合并到当前身份") {
                if let b = pendingRestore { applyBackup(b) }
                pendingRestore = nil
            }
        } message: {
            Text(pendingRestore.map(restoreSummary) ?? "")
        }
    }

    // MARK: - cards

    private var localCard: some View {
        VStack(spacing: 0) {
            actionRow(icon: "square.and.arrow.up", title: "导出备份文件",
                      subtitle: "生成 JSON 备份，经分享存到「文件」或其它 App") {
                exportToFile()
            }
            Divider().padding(.leading, 52)
            actionRow(icon: "square.and.arrow.down", title: "导入备份文件",
                      subtitle: "选择之前导出的备份文件并恢复") {
            captureTarget()
                showPicker = true
            }
        }
        .padding(.vertical, 6)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var webdavCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "server.rack")
                    .foregroundColor(appAccent)
                    .frame(width: 24)
                Text("WebDAV").font(.headline)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
            VStack(spacing: 10) {
                TextField("服务器地址，如 https://dav.example.com/jm", text: $davURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                TextField("账号", text: $davUser)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                SecureField("密码（只存本机钥匙串）", text: Binding(
                    get: { davPass }, set: { davPass = $0; passwordEdited = true }))
                    .textFieldStyle(.roundedBorder)
                if !passwordEdited && (davURL != WebDAVConfig.baseURLString || davUser != WebDAVConfig.username) {
                    Text("更改地址或账号后，请重新输入密码。").font(.caption)
                }
                if let url = endpoint, WebDAVConfig.localHTTP(url) {
                    Toggle("允许本页向该局域网地址发送明文凭据和备份", isOn: Binding(
                        get: { approvedHTTP == url }, set: { approvedHTTP = $0 ? url : nil }))
                    Text("仅在可信网络使用。建议改用 HTTPS，系统仍可能阻止 HTTP。").font(.caption)
                }
                Button {
                    saveWebDAVSettings()
                } label: {
                    HStack {
                        Spacer()
                        Text("保存 WebDAV 设置").font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                }
                .buttonStyle(.bordered)
                .tint(appAccent)
            }
            .disabled(busy)
            .onChange(of: davURL) { _ in clearOldCredential() }
            .onChange(of: davUser) { _ in clearOldCredential() }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider().padding(.leading, 52)
            actionRow(icon: "arrow.up.to.line", title: "备份到 WebDAV",
                      subtitle: "上传为 \(WebDAVConfig.fileName)") {
                Task { await uploadToWebDAV() }
            }
            Divider().padding(.leading, 52)
            actionRow(icon: "arrow.down.to.line", title: "从 WebDAV 恢复",
                      subtitle: "下载 \(WebDAVConfig.fileName) 并恢复") {
                Task { await downloadFromWebDAV() }
            }
        }
        .padding(.bottom, 6)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func actionRow(icon: String, title: String, subtitle: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundColor(appAccent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundColor(.primary)
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if busy { ProgressView() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: - local file export / import

    private func exportToFile() {
        guard Profile.readable, library.favoritesReadable, library.activeProfile == Profile.current,
              history.belongs(to: library.activeProfile), localBooks.storageIssue == nil else {
            setError("身份尚未就绪或收藏、书架不可读，已停止备份"); return
        }
        do {
            let backup = UserDataBackup.collect(library: library, history: history,
                                                 blockStore: blockStore,
                                                 readingStats: readingStats, localBooks: localBooks,
                                                 appState: appState)
            let data = try UserDataBackup.encode(backup)
            _ = try UserDataBackup.decode(data)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("JMExport-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            let url = dir.appendingPathComponent(UserDataBackup.exportFileName())
            do { try data.write(to: url, options: [.atomic, .completeFileProtection]) }
            catch { try? FileManager.default.removeItem(at: dir); throw error }
            shareURL = url
            showShare = true
            setStatus("备份已生成，选择要保存到的位置")
        } catch {
            setError("导出失败，请检查文件或存储权限")
        }
    }

    private func loadPickedFile(_ url: URL) {
        do {
            let data = try BackupInput.read(url)
            let backup = try UserDataBackup.decode(data)
            guard targetValid else { setError("身份已变化，请重新选择"); return }
            pendingRestore = backup
            showRestoreConfirm = true
        } catch let e as BackupError {
            setError(e.localizedDescription)
        } catch {
            setError("读取备份文件失败，请检查文件或存储权限")
        }
    }

    // MARK: - WebDAV

    @discardableResult private func saveWebDAVSettings() -> Bool {
        guard let url = endpoint else { setError("请检查 WebDAV 地址与账号"); return false }
        guard url.scheme?.lowercased() == "https" ||
                (WebDAVConfig.localHTTP(url) && approvedHTTP == url) else {
            setError("请使用 HTTPS，局域网 HTTP 需先确认风险"); return false
        }
        let changed = davURL != WebDAVConfig.baseURLString || davUser != WebDAVConfig.username
        guard !changed || passwordEdited else { setError("请重新输入 WebDAV 密码"); return false }
        guard credentialReadable, passwordEdited || davPass == WebDAVConfig.password,
              WebDAVConfig.savePassword(davPass) else { setError("钥匙串不可用，请重新打开备份页面"); return false }
        WebDAVConfig.baseURLString = davURL
        WebDAVConfig.username = davUser
        passwordEdited = false
        setStatus("WebDAV 设置已保存")
        return true
    }

    private func uploadToWebDAV() async {
        guard Profile.readable, library.favoritesReadable, library.activeProfile == Profile.current,
              history.belongs(to: library.activeProfile), localBooks.storageIssue == nil else {
            setError("身份尚未就绪或收藏、书架不可读，已停止备份"); return
        }
        guard saveWebDAVSettings() else { return }
        busy = true
        defer { busy = false }
        do {
            let backup = UserDataBackup.collect(library: library, history: history,
                                                 blockStore: blockStore,
                                                 readingStats: readingStats, localBooks: localBooks,
                                                 appState: appState)
            let data = try UserDataBackup.encode(backup)
            _ = try UserDataBackup.decode(data)
            try await WebDAVClient.upload(data: data, allowHTTP: approvedHTTP)
            setStatus("已备份到 WebDAV")
        } catch let e as BackupError {
            setError(e.localizedDescription)
        } catch {
            setError("备份失败，请检查文件或存储权限")
        }
    }

    private func downloadFromWebDAV() async {
        guard saveWebDAVSettings() else { return }
        captureTarget()
        let epoch = account.sessionID
        busy = true
        defer { busy = false }
        do {
            let data = try await WebDAVClient.download(allowHTTP: approvedHTTP)
            let backup = try UserDataBackup.decode(data)
            guard targetValid, epoch == account.sessionID else { setError("身份已变化，请重新下载"); return }
            pendingRestore = backup
            showRestoreConfirm = true
        } catch let e as BackupError {
            setError(e.localizedDescription)
        } catch {
            setError("恢复失败，请检查文件或存储权限")
        }
    }

    // MARK: - restore

    private func loadSnapshot() {
        captureTarget()
        guard targetValid else { setError("身份尚未就绪，已停止读取快照"); return }
        let file = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Snapshots").appendingPathComponent(targetProfile + ".json")
        for candidate in [file, file.appendingPathExtension("previous")] {
            guard let snapshot = try? UserDataBackup.decode(BackupInput.read(candidate)),
                  snapshot.owner == nil || snapshot.owner == targetProfile else { continue }
            if candidate != file { setStatus("最近的快照不可用，已读取上一次快照，请核对时间") }
            pendingRestore = snapshot
            showRestoreConfirm = true
            return
        }
        setError("当前身份没有可用快照")
    }

    private func applyBackup(_ b: UserBackupFile) {
        guard targetValid, library.favoritesReadable, history.belongs(to: library.activeProfile), localBooks.storageIssue == nil else {
            setError("身份已变化或收藏、书架不可读，已停止导入"); return
        }
        do {
            let dir = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Snapshots")
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            let snapshot = UserDataBackup.collect(library:library,history:history,blockStore:blockStore,readingStats:readingStats,localBooks:localBooks,appState:appState)
            let file = dir.appendingPathComponent(Profile.current + ".json")
            let data = try UserDataBackup.encode(snapshot)
            _ = try UserDataBackup.decode(data)
            if FileManager.default.fileExists(atPath: file.path) {
                let old = try BackupInput.read(file)
                if let prior = try? UserDataBackup.decode(old), prior.owner == nil || prior.owner == targetProfile {
                    try old.write(to: file.appendingPathExtension("previous"), options: [.atomic, .completeFileProtection])
                } else {
                    // Preserve an unrecognized original without replacing a usable fallback.
                    let saved = dir.appendingPathComponent(UUID().uuidString + ".unreadable")
                    try old.write(to: saved, options: [.withoutOverwriting, .completeFileProtection])
                }
            }
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            guard try BackupInput.read(file) == data else { throw BackupError.badFile }
        } catch { setStatus("无法保存恢复快照，已停止导入"); return }
        let before = library.favorites.count
        let old = library.progress
        do {
            try UserDataBackup.apply(b, library: library, history: history,
                             blockStore: blockStore,
                             readingStats: readingStats, localBooks: localBooks,
                                    appState: appState)
        } catch BackupError.rollbackFailed {
            setError("恢复中断，无法确认回滚结果。请保留快照并检查存储空间。"); return
        } catch { setError("未能完成合并，请检查身份、存储空间和原记录"); return }
        let added = library.favorites.count - before
        let changed = b.progress.filter { (old[$0.key]?.updatedAt ?? -1) < $0.value.updatedAt }.count
        setStatus("新增收藏 \(added)，更新进度 \(changed)，重复或较旧 \(b.favorites.count + b.progress.count - added - changed)，无效 \(b.skipped ?? 0)")
    }

    private func restoreSummary(_ b: UserBackupFile) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        let when = b.createdAt > 0 ? f.string(from: Date(timeIntervalSince1970: b.createdAt)) : "未知时间"
        if b.app == "JmViewer" {
            return "JmViewer 备份 · \(when)\n收藏 \(b.favorites.count) 本 · 阅读进度 \(b.progress.count) 条\n仅合并收藏和历史到当前身份，保留较新的进度。"
        }
        let identity = b.owner.map { $0 == Profile.current ? "来源与当前身份相同" : "来源与当前身份不同，将合并到当前身份" } ?? "旧备份未标明来源身份"
        return "\(identity)\n备份时间：\(when)\n收藏 \(b.favorites.count) 本 · 阅读进度 \(b.progress.count) 条\n收藏合并，阅读进度保留较新记录。设置、搜索历史、屏蔽与统计会被覆盖。快照只能合并恢复，无法完全撤销。"
    }

    private func setStatus(_ s: String) {
        status = s
        statusIsError = false
    }

    private func setError(_ s: String) {
        status = s
        statusIsError = true
    }
}

// MARK: - share sheet (export)

private struct BackupShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - document picker (import)

/// UIKit picker, asCopy: true — the same construction as the bookshelf
/// import. asCopy: false (in-place) silently never calls back on
/// self-signed installs, and the SwiftUI fileImporter never fires.
private struct BackupDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.data], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL?) -> Void
        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick(nil)
        }
    }
}
