// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import LocalAuthentication

struct PlusSettings: View {
    @EnvironmentObject private var blockStore: BlockTagStore
    @AppStorage("plus.appearance") var appearance = -1
    @AppStorage("plus.blur") var blur = false
    @AppStorage("plus.autoGrid") var grid = true
    @AppStorage("plus.lock") var lock = false
    @AppStorage("plus.delay") var delay = 0
    @AppStorage("plus.private") var incognito = false
    @AppStorage("plus.shield") var shield = true
    @AppStorage("plus.disk") var disk = 1024
    @AppStorage("plus.wifi") var wifi = true
    @State private var checking = false
    @State private var failure = ""
    @Environment(\.scenePhase) private var phase
    @State private var challenge:LAContext?
    private func changeLock(_ enabled:Bool) {
        guard !checking else { return }
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:nil) else {
            failure = "请先检查系统设备密码和生物识别设置"
            return
        }
        checking = true
        failure = ""
        challenge = context
        Task { @MainActor in
            defer { checking = false; challenge = nil }
            do {
                let success = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: enabled ? "启用阅读器应用锁" : "关闭阅读器应用锁")
                guard success,challenge === context else { return }
                if enabled { shield = true }
                lock = enabled
                if enabled { NotificationCenter.default.post(name:PrivacyManager.now,object:nil) }
            } catch { failure = "验证未完成，保留原设置" }
        }
    }
    var body: some View {
        Form {
            Section("外观") {
                Picker("明暗模式",selection:$appearance) {
                    Text("跟随系统").tag(-1)
                    Text("浅色").tag(0)
                    Text("深色").tag(1)
                }
                Toggle("自动调整封面列数",isOn:$grid)

            }
            Section("隐私") {
                Toggle("后台遮挡",isOn:$shield).disabled(lock)
                if shield || lock {
                    Picker("遮挡样式",selection:$blur) {
                        Text("纯黑").tag(false)
                        Text("高斯模糊").tag(true)
                    }
                }
                Toggle("设备密码或生物识别解锁",isOn:Binding(get:{ lock },set:changeLock))
                    .disabled(checking)
                    .onChange(of:phase) { state in
                        if state == .background { challenge?.invalidate(); challenge = nil }
                    }
                if !failure.isEmpty { Text(failure).foregroundStyle(.secondary) }
                if lock {
                    Button("立即锁定") { NotificationCenter.default.post(name:PrivacyManager.now,object:nil) }
                        .disabled(checking)
                    Picker("离开后锁定",selection:$delay) {
                        ForEach([0,60,300,900],id:\.self) { v in Text(v == 0 ? "立即" : "\(v/60) 分钟").tag(v) }
                    }
                }
                Toggle("无痕阅读",isOn:Binding(get:{ incognito },set:{ value in
                    blockStore.discardPrivateFilters()
                    incognito = value
                    ImagePipe.shared.resetPrivacyContext()
                }))
                Text("无痕时暂停新增本地历史、进度、统计和阅读图片磁盘缓存。手动下载与收藏仍会保存，源站仍可能记录访问。").font(.footnote)
            }
            Section("网络与缓存") {
                Toggle("批量下载仅使用 Wi-Fi",isOn:$wifi)
                Stepper("缓存上限 \(disk) MB",value:$disk,in:256...4096,step:256)
                Button("清除图片缓存") { ImagePipe.shared.clearDiskCache() }
                ShareLink(item:LineManager.shared.report()) { Text("分享脱敏线路诊断") }
                Text("自动测速与手动线路选择位于上一级设置。").font(.footnote)
            }
        }.modifier(DockListMargin()).navigationTitle("外观、网络与隐私")
    }
}

struct ReaderPreferences: View {
    @AppStorage("plus.mode") var mode = "scroll"
    @AppStorage("reader.rtl") var rtl = false
    @AppStorage("plus.double") var spread = false
    @AppStorage("plus.cover") var cover = true
    @AppStorage("plus.offset") var offset = false
    @AppStorage("plus.width") var width = 100.0
    @AppStorage("plus.gap") var gap = 0.0
    @AppStorage("plus.next") var next = 6
    @AppStorage("plus.ahead") var ahead = 3
    @AppStorage("plus.pull") var pull = true
    @AppStorage("plus.zoom") var zoom = true
    @AppStorage("plus.bg") var bg = 0
    var body: some View {
        Form {
            Section("翻页") {
                Picker("模式",selection:$mode) {

                    Text("卷轴").tag("scroll")
                    Text("翻页").tag("page")
                }.pickerStyle(.segmented)
                Toggle("从右向左翻页",isOn:$rtl)
                Toggle("横屏双页",isOn:$spread)
                if spread {
                    Toggle("封面单独显示",isOn:$cover)
                    Toggle("错开一页配对",isOn:$offset)
                }
                Toggle("卷轴连续切章",isOn:$pull)
                Toggle("双指与双击缩放",isOn:$zoom)
            }
            Section("画面") {
                Picker("背景",selection:$bg) {
                    Text("纯黑").tag(0)
                    Text("深灰").tag(1)
                    Text("米白").tag(2)
                }
                Stepper("宽度 \(Int(width))%",value:$width,in:50...100,step:5)
                Stepper("间距 \(Int(gap)) pt",value:$gap,in:0...24,step:2)
            }
            Section("预加载") {
                Stepper("当前章节 \(ahead) 页",value:$ahead,in:0...12)
                Stepper("下一章 \(next) 页",value:$next,in:0...12)
            }
        }.modifier(DockListMargin()).onAppear { if mode == "auto" { mode = "scroll" } }.navigationTitle("阅读设置").navigationBarTitleDisplayMode(.inline)
    }
}
