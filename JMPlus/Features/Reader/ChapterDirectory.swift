// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

struct ChapterDirectory:View {
    @EnvironmentObject private var history:LibraryStore
    let chapters:[ChapterRef]
    let current:String?
    var single:Bool? = nil
    var selected:Set<String>? = nil
    var picks:Binding<Set<String>>? = nil
    var blocked:Set<String> = []
    private var dragIDs:[String] {
        guard picks != nil else { return [] }
        let visible = chapters.indices.filter { chapters.count <= 10 || opened.contains($0/10*10) }.map { chapters[$0].id }
        return (descending ? Array(visible.reversed()):visible).filter { !blocked.contains($0) }
    }
    let choose:(ChapterRef)->Void
    @ObservedObject private var library = OfflineLibrary.shared
    @State private var opened = Set<Int>()
    @State private var descending = false
    @State private var number = ""
    private var jumpIndex:Int { max(0,Int(number) ?? 0) - 1 }
    private var starts:[Int] {
        let positions = ReaderLayout.chapterStarts(chapters.count)
        return descending ? Array(positions.reversed()) : positions
    }
    private func locate(_ index:Int, _ proxy:ScrollViewProxy) {
        guard chapters.indices.contains(index) else { return }
        opened.insert(index/10*10)
        let id = index/10*10
        DispatchQueue.main.async { proxy.scrollTo(id,anchor:.center) }
    }
    private func group(_ start:Int) -> some View {
        let end = min(start+10,chapters.count)
        let indices = Array(start..<end)
        return VStack(alignment:.leading,spacing:8) {
            if chapters.count > 10 {
                Button {
                    if !opened.insert(start).inserted { opened.remove(start) }
                } label: {
                    HStack {
                        Text("第 \(start+1)–\(end) 话").bold()
                        Text("已读 \(indices.filter { history.journal.read.contains(chapters[$0].id) }.count)/\(indices.count)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName:opened.contains(start) ? "chevron.up":"chevron.down")
                    }.frame(minHeight:44).contentShape(Rectangle())
                }
            }
            if let picks, opened.contains(start) {
                let keys = Set(indices.map { chapters[$0].id }).subtracting(blocked)
                Button(keys.isSubset(of:picks.wrappedValue) ? "取消本组":"选择本组") {
                    picks.wrappedValue = keys.isSubset(of:picks.wrappedValue) ? picks.wrappedValue.subtracting(keys):picks.wrappedValue.union(keys)
                }.disabled(keys.isEmpty)
            }
            if opened.contains(start) || chapters.count <= 10 {
                ReaderCollection(items:descending ? Array(indices.reversed()):indices,key:{ chapters[$0].id },
                                 minimum:155,extra:52,ratio:0,picking:picks != nil,selected:selected ?? []) { i in
                    cell(chapters[i]).disabled(blocked.contains(chapters[i].id)).accessibilityIdentifier((picks == nil ? "directory-":"chapter-")+String(i))
                }
            }
        }
    }
    private func cell(_ ch:ChapterRef) -> some View {
        let seen = history.journal.read.contains(ch.id)
        let marked = selected?.contains(ch.id) ?? (ch.id == current)
        return Button { choose(ch) } label: {
            HStack {
                if selected != nil { Image(systemName:marked ? "checkmark.circle.fill":"circle") }
                Text(ch.name).multilineTextAlignment(.leading)
                Spacer()
                if current == ch.id { Image(systemName:"book.fill") }
                if library.rows.contains(where:{$0.id == ch.id && $0.state == "完成"}) {
                    Image(systemName:"arrow.down.circle.fill").foregroundStyle(.green)
                }
            }.padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:46,maxHeight:.infinity).contentShape(Rectangle())
            .foregroundStyle((selected == nil ? seen : marked) ? appAccent : Color.primary)
            .background(marked ? appAccent.opacity(0.15) : Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain)
        .contextMenu {
            if picks == nil { Button(seen ? "标为未读":"标为已读") {
                history.updateJournal { if seen { $0.read.remove(ch.id) } else { $0.read.insert(ch.id) } }
            } }
        }
    }
    var body:some View {
        ScrollViewReader { proxy in
            VStack {
                HStack {
                    Button(descending ? "倒序":"正序") { descending.toggle() }
                    if let i = chapters.firstIndex(where:{$0.id == current}) {
                        Button("定位当前") { locate(i,proxy) }
                    }
                    Spacer()
                    TextField("话数",text:$number).keyboardType(.numberPad).textFieldStyle(.roundedBorder).frame(width:66)
                    Button("跳转") { locate(jumpIndex,proxy) }
                        .disabled(!chapters.indices.contains(jumpIndex))
                }
                DockScroll {
                    VStack(spacing:6) {
                        if chapters.isEmpty { Text(single==true ? "单话作品，点击开始阅读":"暂无章节目录").foregroundStyle(.secondary) }
                        ForEach(starts,id:\.self) { start in
                            group(start).id(start)
                            Divider()
                        }
                    }
                }.sweep(dragIDs,picks ?? .constant([]))
            }.padding(.horizontal)
            .onAppear { locate(chapters.firstIndex(where:{$0.id == current}) ?? 0,proxy) }
            .onChange(of:current) { id in locate(chapters.firstIndex(where:{$0.id == id}) ?? 0,proxy) }
        }
    }
}

