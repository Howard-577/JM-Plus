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
                Text(account.username ?? "已登录")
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
        }.modifier(DockListMargin()).navigationTitle("账号信息")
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
    struct Target {
        let name:String
        let album:String
    }
    var links:[Target] = []
}

private struct MailContent:View {
    let row:CloudRow
    @State private var album:String?
    private var message:AttributedString {
        var result = AttributedString()
        var tail = row.body[...]
        for link in row.links {
            guard let range = tail.range(of:link.name) else { continue }
            result.append(AttributedString(String(tail[..<range.lowerBound])))
            var name = AttributedString(link.name)
            name.link = URL(string:"jmreader://album/"+link.album)
            name.foregroundColor = Color.blue
            result.append(name)
            tail = tail[range.upperBound...]
        }
        result.append(AttributedString(String(tail)))
        return result
    }
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(row.title).bold()
            Text(message).font(.subheadline).textSelection(.enabled)
                .environment(\.openURL,OpenURLAction { url in
                    guard url.scheme == "jmreader",url.host == "album" else { return .discarded }
                    album = url.lastPathComponent
                    return .handled
                })
        }.frame(maxWidth:.infinity,alignment:.leading)
        .background {
            NavigationLink(isActive:Binding(get:{ album != nil },set:{ if !$0 { album = nil } })) {
                if let album { DetailView(albumId:album) }
            } label: { EmptyView() }.hidden()
        }
    }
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
                    MailContent(row:row)
                } else {
                    NavigationLink { DetailView(albumId:row.id) } label: {
                        HStack(spacing:12) {
                            if kind == "album_tracking" {
                                RemoteImage(path:ImagePipe.coverPath(albumId:row.id),targetWidth:240)
                                    .frame(width:60,height:80).clipped().cornerRadius(8)
                            }
                            VStack(alignment:.leading,spacing:5) {
                                Text(row.title.isEmpty ? row.id : row.title).font(.headline).lineLimit(2)
                                if kind == "album_tracking" {
                                    Text(row.body.isEmpty ? "JM "+row.id:row.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }.swipeActions(allowsFullSwipe:false) {
                        if kind == "album_tracking" {
                            Button("取消追踪",role:.destructive) {
                                Task {
                                    do {
                                        if try await JMClient.shared.trackingStatus(row.id) {
                                            try await JMClient.shared.plusWrite("album_sertracking",["id":row.id])
                                        }
                                        if try await JMClient.shared.trackingStatus(row.id) == false { items.removeAll { $0.id == row.id } }
                                    } catch { errorText = "无法确认追踪状态" }
                                }
                            }
                        }
                    }
                }
            }
            if busy { ProgressView() }
            if !errorText.isEmpty { Text(errorText) }
            if !done && !busy {
                Button("加载更多") { Task { await load() } }
                    .onAppear { if errorText.isEmpty { Task { await load() } } }
            } else if done && items.isEmpty { Text("暂无记录") }
        }.modifier(DockListMargin()).navigationTitle(title).task {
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
            title = try await JMClient.shared.trackingStatus(id) ? "已追踪":"未追踪"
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

struct ServiceTabs:View {
    @State private var active = ""
    @State private var lists:[String:[CloudRow]] = [:]
    @State private var dots = Set<String>()
    @State private var errors = [String:String]()
    @State private var marking = false
    @Namespace private var selection
    private let mail = "notifications"
    private let track = "album_tracking"
    private let owner = Profile.current
    private func key(_ kind:String)->String { "service.seen."+owner+"."+kind }
    private func stamp(_ r:CloudRow)->String { JMCrypto.md5Hex(r.id+"|"+r.body) }
    private func seen(_ kind:String,_ rows:[CloudRow]) {
        UserDefaults.standard.set(rows.map(stamp),forKey:key(kind))
        dots.remove(kind)
    }
    private func refresh(_ kind:String) async {
        do {
            let rows = try await JMClient.shared.plusRows(kind,page:1,id:"")
            guard owner == Profile.current else { return }
            errors[kind] = nil
            lists[kind] = rows
            let old = UserDefaults.standard.stringArray(forKey:key(kind))
            if kind == track && old == nil { seen(kind,rows) }
            else if rows.contains(where:{ (kind != mail || !$0.read) && !(old ?? []).contains(stamp($0)) }) {
                dots.insert(kind)
            } else { dots.remove(kind) }
        } catch { errors[kind] = "加载失败，点此重试" }
    }
    private func readAll() async {
        defer { marking = false }
        var ids = Set<String>()
        var unread = [String]()
        var page = 1
        do {
            while owner == Profile.current {
                let rows = try await JMClient.shared.plusRows(mail,page:page,id:"")
                guard owner == Profile.current else { return }
                if page == 1 { lists[mail] = rows; seen(mail,rows); errors[mail] = nil }
                let new = rows.filter { ids.insert($0.id).inserted }
                if new.isEmpty { break }
                unread += new.filter { !$0.read }.map(\.id)
                page += 1
            }
            for id in unread {
                guard owner == Profile.current else { return }
                try await JMClient.shared.plusWrite(mail,["id":id,"read":"1"])
            }
        } catch { errors[mail] = "信件已读同步未完成，点此重试" }
    }
    private func open(_ kind:String) {
        withAnimation(.spring(response:0.32,dampingFraction:0.82)) { active = active == kind ? "" : kind }
        dots.remove(kind)
        if let rows = lists[kind] { seen(kind,rows) }
        if kind == mail && !marking {
            marking = true
            Task { await readAll() }
        } else if kind == track {
            Task { await refresh(track); if let rows = lists[track] { seen(track,rows) } }
        }
    }
    private func tab(_ kind:String,_ title:String,_ icon:String)->some View {
        Button { open(kind) } label: {
            Label(title,systemImage:icon).font(.headline)
                .overlay(alignment:.topTrailing) {
                    if dots.contains(kind) { Circle().fill(.red).frame(width:8,height:8).offset(x:9,y:-3) }
                }
                .frame(maxWidth:.infinity,minHeight:48)
                .background {
                    if active == kind {
                        Capsule().fill(Color.blue.opacity(0.18)).matchedGeometryEffect(id:"pill",in:selection)
                    }
                }.contentShape(Capsule())
        }.buttonStyle(.plain).foregroundStyle(active == kind ? Color.blue : Color.primary)
    }
    var body:some View {
        VStack(spacing:CoverLayout.gutter) {
            HStack { tab(track,"我的追踪","bell"); tab(mail,"站内信箱","envelope") }
                .padding(5).glassSurface(Capsule(),interactive:true)
            if !active.isEmpty {
                if let error = errors[active] {
                    Button(error) { let kind = active; active = ""; open(kind) }
                } else if let rows = lists[active] {
                    if rows.isEmpty { Text("暂无记录").foregroundStyle(.secondary) }
                    ForEach(rows.prefix(5)) { row in
                        if active == mail {
                            MailContent(row:row)
                        } else {
                            NavigationLink { DetailView(albumId:row.id) } label: {
                                HStack {
                                    RemoteImage(path:ImagePipe.coverPath(albumId:row.id),targetWidth:160)
                                        .frame(width:48,height:64).clipped().cornerRadius(6)
                                    HStack(spacing:12) {
                            if kind == "album_tracking" {
                                RemoteImage(path:ImagePipe.coverPath(albumId:row.id),targetWidth:240)
                                    .frame(width:60,height:80).clipped().cornerRadius(8)
                            }
                            VStack(alignment:.leading,spacing:5) {
                                Text(row.title.isEmpty ? row.id : row.title).font(.headline).lineLimit(2)
                                if kind == "album_tracking" {
                                    Text(row.body.isEmpty ? "JM "+row.id:row.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }.swipeActions(allowsFullSwipe:false) {
                        if kind == "album_tracking" {
                            Button("取消追踪",role:.destructive) {
                                Task {
                                    do {
                                        if try await JMClient.shared.trackingStatus(row.id) {
                                            try await JMClient.shared.plusWrite("album_sertracking",["id":row.id])
                                        }
                                        if try await JMClient.shared.trackingStatus(row.id) == false { items.removeAll { $0.id == row.id } }
                                    } catch { errorText = "无法确认追踪状态" }
                                }
                            }
                        }
                                    Spacer()
                                    Text(row.body).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Divider()
                    }
                    NavigationLink { CloudList(kind:active,title:active == mail ? "站内信箱":"我的追踪") } label: {
                        Text("查看全部").frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
                    }
                } else { ProgressView() }
            }
        }.padding(.horizontal,16).task {
            await refresh(track)
            if !marking { await refresh(mail) }
        }
    }
}
