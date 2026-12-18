import SwiftUI
import LocalAuthentication

struct PlusSettings: View {
    @AppStorage("plus.appearance") var appearance = -1
    static let colors: [Color] = [.accentColor,.pink,.blue,.green,.purple,.gray,.orange,.indigo]
    @AppStorage("plus.theme") var theme = 0
    @AppStorage("plus.carousel") var carousel = false
    @AppStorage("plus.autoGrid") var grid = true
    @AppStorage("plus.lock") var lock = false
    @AppStorage("plus.delay") var delay = 0
    @AppStorage("plus.private") var incognito = false
    @AppStorage("plus.shield") var shield = true
    @AppStorage("plus.disk") var disk = 1024
    @AppStorage("plus.wifi") var wifi = true
    @State var unavailable = false
    var body: some View {
        Form {
            Section("外观") {
                Picker("明暗模式",selection:$appearance) {
                    Text("跟随系统").tag(-1)
                    Text("浅色").tag(0)
                    Text("深色").tag(1)
                }
                Picker("主题",selection:$theme) {
                    ForEach(0..<8,id:\.self) { i in Text(["系统默认","樱花粉","海洋蓝","森林绿","薰衣草紫","石墨灰","暖橙色","深靛蓝（默认深色）"][i]).tag(i) }
                }
                Toggle("首页推荐轮播",isOn:$carousel)
                Toggle("自动调整封面列数",isOn:$grid)
                NavigationLink("漫画阅读器") { ReaderPreferences() }
            }
            Section("隐私") {
                Toggle("后台遮挡",isOn:$shield).disabled(lock)
                Toggle("设备密码或生物识别解锁",isOn:$lock)
                    .onChange(of:lock) { on in
                        if on && !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication,error:nil) {
                            lock = false
                            unavailable = true
                        } else if on { shield = true }
                    }
                if unavailable { Text("请先设置设备密码").foregroundStyle(.secondary) }
                if lock {
                    Picker("离开后锁定",selection:$delay) {
                        ForEach([0,60,300,900],id:\.self) { v in Text(v == 0 ? "立即" : "\(v/60) 分钟").tag(v) }
                    }
                }
                Toggle("无痕阅读",isOn:$incognito)
                Text("无痕时暂停新增本地历史、进度、统计和阅读图片磁盘缓存。手动下载与收藏仍会保存，源站仍可能记录访问。").font(.footnote)
            }
            Section("网络与缓存") {
                Toggle("批量下载仅使用 Wi-Fi",isOn:$wifi)
                Stepper("缓存上限 \(disk) MB",value:$disk,in:256...4096,step:256)
                Button("清除图片缓存") { ImagePipe.shared.clearDiskCache() }
                ShareLink(item:LineManager.shared.report()) { Text("分享脱敏线路诊断") }
                Text("自动测速与手动线路选择位于上一级设置。").font(.footnote)
            }
        }.navigationTitle("Plus 设置")
    }
}

struct ReaderPreferences: View {
    @AppStorage("plus.mode") var mode = "auto"
    @AppStorage("reader.rtl") var rtl = false
    @AppStorage("plus.double") var spread = false
    @AppStorage("plus.cover") var cover = true
    @AppStorage("plus.offset") var offset = false
    @AppStorage("plus.width") var width = 100.0
    @AppStorage("plus.gap") var gap = 0.0
    @AppStorage("plus.next") var next = 6
    @AppStorage("plus.ahead") var ahead = 3
    @AppStorage("plus.hide") var hide = true
    @AppStorage("plus.pull") var pull = true
    @AppStorage("plus.zoom") var zoom = true
    @AppStorage("plus.bg") var bg = 0
    var body: some View {
        Form {
            Section("翻页") {
                Picker("模式",selection:$mode) {
                    Text("自动").tag("auto")
                    Text("卷轴").tag("scroll")
                    Text("翻页").tag("page")
                }.pickerStyle(.segmented)
                Toggle("从右向左翻页",isOn:$rtl)
                Toggle("横屏双页",isOn:$spread)
                if spread {
                    Toggle("封面单独显示",isOn:$cover)
                    Toggle("错开一页配对",isOn:$offset)
                }
                Toggle("下拉切章",isOn:$pull)
                Toggle("双击缩放",isOn:$zoom)
                Toggle("3 秒后隐藏工具栏",isOn:$hide)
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
        }.navigationTitle("阅读设置").navigationBarTitleDisplayMode(.inline)
    }
}
