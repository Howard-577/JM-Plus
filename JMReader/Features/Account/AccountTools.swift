import SwiftUI

struct AccountTools:View {
    @EnvironmentObject var account:AccountStore
    @EnvironmentObject var library:LibraryStore
    @AppStorage("plus.profile") var profile = "本地"
    @State var name = ""
    @State var email = ""
    @State var password = ""
    @State var confirm = ""
    @State var feedback = ""
    @State var busy = false
    @State var selected = Set<String>()
    var body:some View {
        Form {
            if account.isLoggedIn {
                NavigationLink("追踪列表") { CloudList(kind:"album_tracking",title:"追踪") }
                NavigationLink("站内信箱") { CloudList(kind:"notifications",title:"信箱") }
            } else {
                Section("本地身份 · \(profile)") {
                    TextField("输入名称切换或新建身份",text:$name)
                    Button("切换") { profile = name; name = "" }.disabled(name.trimmingCharacters(in:.whitespaces).isEmpty)
                    Button("返回默认身份") { profile = "本地" }
                }
                Section("云端注册与找回") {
                    TextField("用户名",text:$name).textInputAutocapitalization(.never)
                    TextField("邮箱",text:$email).textInputAutocapitalization(.never).keyboardType(.emailAddress)
                    SecureField("密码",text:$password)
                    SecureField("确认密码",text:$confirm)
                    Button("注册") { submit(false) }.disabled(busy || name.isEmpty || email.isEmpty || password.isEmpty || password != confirm)
                    Button("发送找回邮件") { submit(true) }.disabled(busy || email.isEmpty)
                    Text(feedback)
                }
            }
            Section("批量管理阅读历史") {
                ForEach(library.progress.keys.sorted(),id:\.self) { id in
                    Button { if !selected.insert(id).inserted { selected.remove(id) } } label: {
                        Label(library.progress[id]?.albumName ?? id,systemImage:selected.contains(id) ? "checkmark.circle.fill":"circle")
                    }
                }
                Button("删除所选 \(selected.count) 条记录",role:.destructive) {
                    for id in selected { library.removeProgress(albumId:id) }
                    selected.removeAll()
                }.disabled(selected.isEmpty)
            }
        }.navigationTitle("账号与历史")
    }
    func submit(_ forgot:Bool) {
        busy = true
        Task {
            defer { busy = false; password = ""; confirm = "" }
            do {
                try await JMClient.shared.plusWrite(forgot ? "forgot":"register",forgot ? ["email":email] :
                    ["username":name,"email":email,"password":password,"password_confirm":confirm,"gender":""])
                feedback = "请求已提交，请检查邮箱或尝试登录"
            } catch { feedback = "请求失败，请检查输入或稍后重试" }
        }
    }
}

struct CloudRow:Identifiable {
    var id:String
    var title:String
    var body:String
    var read:Bool
}

struct CloudList:View {
    let kind:String
    let title:String
    var section:String = ""
    var initial:[Comic] = []
    @State var items = [CloudRow]()
    @State var page = 1
    @State var busy = false
    @State var done = false
    @State var errorText = ""
    @EnvironmentObject var block:BlockTagStore
    var body:some View {
        List {
            ForEach(items) { row in
                if kind == "notifications" {
                    VStack(alignment:.leading) {
                        Text(row.title).bold()
                        Text(row.body)
                        Button(row.read ? "标记未读":"标记已读") {
                            Task {
                                do {
                                    try await JMClient.shared.plusWrite("notifications",["id":row.id,"read":row.read ? "0":"1"])
                                    if let i = items.firstIndex(where:{$0.id == row.id}) { items[i].read.toggle() }
                                } catch { errorText = "更新失败，请刷新后确认" }
                            }
                        }.buttonStyle(.borderless)
                    }
                } else {
                    NavigationLink { DetailView(albumId:row.id) } label: {
                        Text(row.title.isEmpty ? row.id : row.title)
                    }
                }
            }
            if busy { ProgressView() }
            if !errorText.isEmpty { Text(errorText) }
            if !done && !busy {
                Button("加载更多") { Task { await load() } }
                    .onAppear { if errorText.isEmpty { Task { await load() } } }
            } else if done && items.isEmpty { Text("暂无记录") }
        }.navigationTitle(title).task {
            if items.isEmpty {
                items = initial.map { CloudRow(id:$0.id,title:$0.name,body:"",read:false) }
                await load()
            }
        }
    }
    func load() async {
        guard !busy && !done else { return }
        busy = true
        errorText = ""
        defer { busy = false }
        do {
            let rows = try await JMClient.shared.plusRows(kind,page:page,id:section)
            let before = items.count
            for row in rows where !items.contains(where:{$0.id == row.id}) {
                if kind != "promote_list" || !block.visible([Comic(id:row.id,name:row.title,author:row.body)]).isEmpty {
                    items.append(row)
                }
            }
            done = rows.isEmpty || (page > 1 && items.count == before)
            page += 1
        } catch { errorText = "接口暂时不可用，请稍后重试" }
    }
}

struct TrackingButton:View {
    var id:String
    @State var busy = false
    @State private var title = "追踪状态待查"
    private func refresh() async {
        do {
            let rows = try await JMClient.shared.plusRows("album_tracking",page:1,id:"")
            title = rows.contains { $0.id == id } ? "已追踪" : "追踪状态未知"
        } catch { title = "追踪状态未知" }
    }
    var body:some View {
        Menu {
            Button("切换追踪状态") {
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        try await JMClient.shared.plusWrite("album_sertracking",["id":id])
                        await refresh()
                    } catch { title = "追踪状态未知" }
                }
            }
            NavigationLink("查看追踪列表") { CloudList(kind:"album_tracking",title:"追踪") }
        } label: { Label(title,systemImage:"bell") }
        .disabled(busy).task(id:id) { await refresh() }
    }
}
