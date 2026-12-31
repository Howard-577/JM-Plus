// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
#if DEBUG
import SwiftUI
enum SmokeCheck {
    @MainActor static func findScroll(_ view:UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for sub in view.subviews { if let child = findScroll(sub) { return child } }
        return nil
    }
    private static func log(_ message:String) {
        let url = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("smoke-progress")
        let prior = (try? String(contentsOf:url,encoding:.utf8)) ?? ""
        try? Data((prior + message + "\n").utf8).write(to:url)
    }
    @MainActor static func check122() {
        let suite="test122."+UUID().uuidString
        let db=UserDefaults(suiteName:suite)!
        defer { db.removePersistentDomain(forName:suite) }
        db.set("old",forKey:"wnacg.favorites")
        db.set(true,forKey:"jm.keep")
        db.set(Data(#"{"7":{"chapterId":"7"},"wn:7":{"chapterId":"wn:7"}}"#.utf8),forKey:"jm.progress.v1")
        db.set(Data(#"{"marks":[{"album":"7"},{"album":"7","secondary":{}}],"read":["7","wn:7"],"future":1}"#.utf8),forKey:"jm.journal.test")
        SourceMigration.run(db)
        SourceMigration.run(db)
        let journal=try! JSONSerialization.jsonObject(with:db.data(forKey:"jm.journal.test")!) as! [String:Any]
        precondition((journal["marks"] as? [[String:String]]) == [["album":"7"]])
        precondition(journal["future"] as? Int == 1 && journal["read"] as? [String] == ["7"])
        let progress=try! JSONDecoder().decode([String:[String:String]].self,from:db.data(forKey:"jm.progress.v1")!)
        precondition(progress==["7":["chapterId":"7"]] && db.bool(forKey:"jm.keep") && db.object(forKey:"wnacg.favorites")==nil)
        let (q,pos)=SearchEdit.insert("+",into:"🌙和星海",selection:NSRange(location:4,length:0))
        precondition(q=="🌙和星 +海" && pos==6)
        precondition(SearchEdit.insert("-",into:q,selection:NSRange(location:pos,length:0)).0=="🌙和星 -海")
        precondition(SearchEdit.insert("",into:"A +",selection:NSRange(location:3,length:0)).0=="A ")
        var parts=URLComponents()
        parts.queryItems=[URLQueryItem(name:"search_query",value:"A +B -C D")]
        let encoded=JMClient.searchEncoding(parts.percentEncodedQuery!)
        precondition(encoded=="search_query=A%20%2BB%20-C%20D")
        let cache=FeedCache()
        let page=cache.page(.category("doujin",.month))
        page.position.offset=137
        for _ in 0..<30 {
            precondition(cache.page(.latest) !== page)
            precondition(cache.page(.category("doujin",.month)).position.offset==137)
        }
        cache.trim(keeping:page.key)
        precondition(cache.page(page.key) === page)
        precondition(LayoutMetrics.comicRow==104 && LayoutMetrics.textRow==48 && LayoutMetrics.cover==CGSize(width:66,height:88))
        log("122 migration, search, cache and layout passed")
    }
    private static func check125() throws {
        let data=Data(#"{"chapterId":"42","chapterName":"示例","albumName":"示例","page":11,"updatedAt":12345}"#.utf8)
        var entry=try JSONDecoder().decode(LibraryStore.ProgressEntry.self,from:data)
        precondition(entry.chapterLabel.isEmpty && entry.progressLabel=="第 12 页")
        let series=[["id":"42","sort":"1","name":"示例"],["id":"90","sort":"2","name":"4-6"]]
        let album=AlbumDetail(dict:["id":"42","series_id":"42","series":series])
        let first=Episode.directory(album.chapters,id:"42",flag:album.single)
        entry.episode=first
        precondition(entry.chapterLabel=="第 1 话" && entry.chapterCount==2 && entry.isSingleChapter==false)
        let decoded=try JSONDecoder().decode(LibraryStore.ProgressEntry.self,from:JSONEncoder().encode(entry))
        precondition(decoded.updatedAt==12345 && decoded.page==11 && decoded.episode==first)
        let next=ChapterData(dict:["id":"90","series_id":"42","series":series])
        let second=Episode.directory(next.series,id:"90",flag:next.single)
        precondition(second.label("示例 4-6","示例")=="第 4-6 话")
        precondition(Episode.singleFlag(["id":"42","series_id":"0","series":[]])==true)
        precondition(Episode.singleFlag(["id":"42","series_id":0])==nil)
        precondition(Episode.singleFlag(["id":"42","series":[]])==nil)
        precondition(Episode.singleFlag(["id":"42","series_id":"42","series":[]])==false)
        precondition(Episode(single:true).label("示例","示例")=="单话")
        precondition(Episode(single:true).keeping(first).single==false)
        precondition(Episode(number:2,single:false).label("番外篇","示例")=="番外篇")
        for n in [1,30,50,80] {
            let row=OfflineChapter(album:"42",title:"示例",id:String(n),name:"示例",sort:n,total:100)
            precondition(Episode.offline(row).label("示例","示例")=="第 \(n) 话")
        }
        let partial=OfflineChapter(album:"42",title:"示例",id:"42",name:"示例",sort:1,total:1)
        precondition(Episode.offline(partial).single==nil)
        log("125 episode identity, merged chapters, offline subsets and legacy progress passed")
    }
    @MainActor private static func check126() {
        let cursor = ReadingCursor()
        let chapter = ChapterData(dict:["id":"126","images":["a","b","c"]])
        cursor.ratios = ["126/a":1, "126/b":0.25, "126/c":1]
        let strip = Strip(chapters:[chapter],width:100,gap:0,offline:true,zoom:true,
                          target:nil,token:1,cursor:cursor,edge:["",""],retry:{},tap:{},moved:{ _ in })
        let canvas = Strip.Canvas(frame:CGRect(x:0,y:0,width:400,height:600))
        canvas.configure(strip)
        log("step 1 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(canvas.maximumZoomScale == 5 && cursor.enabled)
        log("step 2 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        guard let target = canvas.scrub(0.5,chapter:"126") else { preconditionFailure() }
        // total 2400, offset 900 and sample line 150 into viewport
        log("step 4 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(target.page == 1 && abs(target.fraction - 650.0/1600) < 0.001)
        log("step 5 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(canvas.endScrub() == target)
        _ = canvas.scrub(0.5,chapter:"126")
        canvas.measured(0.125,key:"126/b")
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        log("step 10 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(abs(canvas.contentOffset.y - 1744) < 1)
        _ = canvas.endScrub()
        let before = canvas.contentOffset.y
        canvas.toggleZoom(at:CGPoint(x:190,y:before+240),animated:false)
        log("step 14 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(canvas.zoomScale == 2)
        canvas.measured(0.5,key:"126/a")
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        canvas.toggleZoom(at:.zero,animated:false)
        log("step 19 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(abs(canvas.contentOffset.y - before - 400) < 1)
        canvas.setZoomScale(2,animated:false)
        log("step 21 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(canvas.zoomScale == 2)
        _ = canvas.scrub(1,chapter:"126")
        log("step 23 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(canvas.endScrub()?.page == 2)
        log("step 24 offset=\(canvas.contentOffset) zoom=\(canvas.zoomScale) size=\(canvas.contentSize) point=\(String(describing:cursor.sample?(0.25)))")
        precondition(abs((cursor.sample?(1)?.fraction ?? 0) - 1) < 0.001)
        let cover = ReaderCanvas(frame:CGRect(x:0,y:0,width:400,height:600))
        cover.prepare(zoom:true,preview:true)
        cover.sizePaper(cover.bounds.size)
        precondition(cover.viewForZooming(in:cover) === cover.paper)
        cover.prepare(zoom:false)
        precondition(cover.maximumZoomScale == 1 && cover.pinchGestureRecognizer?.isEnabled != true)
        log("126 native canvas, variable heights, zoom and scrub checks passed")
    }

    @MainActor private static func check128() async {
        let cursor = ReadingCursor()
        let chapter = ChapterData(dict:["id":"128","images":["a","b","c"]])
        cursor.ratios = ["128/a":1,"128/b":0.002,"128/c":1]
        let canvas = Strip.Canvas(frame:CGRect(x:0,y:0,width:400,height:600))
        canvas.configure(Strip(chapters:[chapter],width:100,gap:8,offline:true,zoom:true,
            target:nil,token:1,cursor:cursor,edge:["",""],retry:{},tap:{},moved:{ _ in }))
        // At 2x the upper page is outside normal prefetch. Verify the existing
        // view survives, including every frame of the return trip.
        canvas.contentOffset.y = 380
        func sample(_ color: UIColor, height: CGFloat) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: height)).image { ctx in
                color.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 2, height: height))
            }
        }
        let red = sample(.red, height: 2)
        let blue = sample(.blue, height: 1000)
        canvas.trimOffscreenPages()
        canvas.seedRow(0, image: red)
        canvas.seedRow(1, image: blue)
        let upper = canvas.tileIdentity(0)
        precondition(upper != nil)
        canvas.toggleZoom(at:CGPoint(x:200,y:930),animated:false)
        precondition(canvas.tileIdentity(0) == upper)
        canvas.frameProbe = { [weak canvas] in
            precondition(canvas?.tileIdentity(0) == upper)
        }
        canvas.toggleZoom(at:.zero,animated:true)
        for _ in 0..<200 where canvas.zoomTransition { try? await Task.sleep(nanoseconds:10_000_000) }
        canvas.frameProbe = nil
        precondition(canvas.zoomScale == 1 && canvas.tileIdentity(0) == upper)
        for _ in 0..<2 {
            precondition(canvas.displays(0, key: "128/a", image: red))
            precondition(canvas.displays(1, key: "128/b", image: blue))
            precondition(abs(canvas.contentOffset.y - 380) < 1)
            await Task.yield()
            canvas.setNeedsLayout()
            canvas.layoutIfNeeded()
        }
        // Exercise the native end callback separately from display-link animation.
        canvas.zoomStarted()
        canvas.setZoomScale(1.5, animated: false)
        canvas.contentOffset.y = 570
        canvas.setZoomScale(1, animated: false)
        canvas.contentOffset.y = 380
        canvas.scrollViewDidEndZooming(canvas, with: canvas.paper, atScale: 1)
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        precondition(canvas.displays(0, key: "128/a", image: red))
        precondition(canvas.displays(1, key: "128/b", image: blue))
        canvas.contentOffset.y = 125000
        for pan in [false,true] {
            canvas.toggleZoom(at:CGPoint(x:200,y:125100),animated:false)
            if pan {
                canvas.scrollViewWillBeginDragging(canvas)
                canvas.contentOffset.y = 262100
            }
            let expected: CGFloat = pan ? 130900 : 125000
            var previous = (canvas.contentOffset.y+300)/canvas.zoomScale
            var count = 0
            canvas.frameProbe = { [weak canvas] in
                guard let canvas else { return }
                let center = (canvas.contentOffset.y+300)/canvas.zoomScale
                precondition(center >= previous-1 && center <= expected+301)
                previous = center
                count += 1
            }
            canvas.toggleZoom(at:.zero,animated:true)
            for _ in 0..<200 where canvas.zoomTransition { try? await Task.sleep(nanoseconds:10_000_000) }
            canvas.frameProbe = nil
            try? await Task.sleep(nanoseconds:300_000_000)
            log("128 pan=\(pan) frames=\(count) final=\(canvas.contentOffset.y) expected=\(expected)")
            precondition(count > 1 && canvas.zoomScale == 1 && abs(canvas.contentOffset.y-expected)<1)
        }
    }

    @MainActor private static func checkSourceReplacements() {
        let key = String(repeating: "0123456789abcdef", count: 2)
        precondition(JMCrypto.md5Hex("abc") == "900150983cd24fb0d6963f7d28e17f72")
        precondition(JMCrypto.aesECBDecrypt(base64: "D3ippLVT6ApnxwOpAOPIZw==", keyString: key) == Data("JM+ 129".utf8))
        precondition(JMCrypto.aesECBDecrypt(base64: "AQ==", keyString: key) == nil)
        precondition(JMCrypto.aesECBDecrypt(base64: "", keyString: key) == Data())
        let pages = NovelPager.buildAll(chapters: [
            NovelChapter(title: "甲", text: String(repeating: "正文📚\n", count: 60)),
            NovelChapter(title: "乙", blocks: [NovelBlock(kind: "text", text: "末页")])
        ], bookDir: FileManager.default.temporaryDirectory, fontSize: 18,
           pageSize: CGSize(width: 320, height: 420))
        let ranges = pages.layouts[0].ranges
        precondition(ranges.count > 1 && pages.chapterStarts == [0, ranges.count])
        var end = 0
        for span in ranges {
            precondition(span.location == end && span.length > 0)
            end = NSMaxRange(span)
        }
        precondition(end == 2 + 60 * "正文📚\n".utf16.count + 1)
        precondition(pages.pages.last?.chapter == 1)
        let meter = NovelScrollMetrics()
        meter.contentHeight = 901
        meter.offset = 451
        meter.update(viewport: 450)
        precondition(meter.page == 2 && meter.total == 3)
    }

    // In-memory fixtures only. Never apply synthetic data to a user's library.
    @MainActor private static func check129Compatibility() throws {
        let oldStats = Data(#"{"exp":7,"nextLevelExp":40,"level":1,"coin":2,"favoritesCount":8,"favoritesMax":20}"#.utf8)
        let member = try JSONDecoder().decode(AccountStore.MemberStats.self, from: oldStats)
        precondition(member.favoritesCount == 8 && member.portraitFile == nil && member.portraitOwner == nil)
        precondition(MemberPortrait.resource("avatar-7.jpg") == "/media/users/avatar-7.jpg")
        for file in ["", "null", "../7.jpg", "https://example.invalid/7.jpg"] {
            precondition(MemberPortrait.resource(file) == nil)
        }

        var example = UserBackupFile()
        example.owner = "fixture-a"
        example.favorites = [Comic(id: "42", name: "样本", author: "本地")]
        example.progress["42"] = .init(chapterId: "7", chapterName: "甲", page: 8, updatedAt: 100)
        example.localBookProgress["fiction"] = ["chapter": 4, "npage": 5, "ts": 120]
        example.settings.plus = ["zoom": 1, "width": 93]
        example.searchHistory = ["中文📚"]
        let encoded = try UserDataBackup.encode(example)
        let restored = try UserDataBackup.decode(encoded)
        let again = try UserDataBackup.decode(UserDataBackup.encode(restored))
        precondition(again.owner == "fixture-a" && again.favorites.map(\.id) == ["42"])
        precondition(again.progress["42"]?.page == 8 && again.localBookProgress == example.localBookProgress)
        precondition(again.settings.plus == example.settings.plus && again.searchHistory == example.searchHistory)

        guard var fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            preconditionFailure("Expected a JM+ backup object")
        }
        fields.removeValue(forKey: "format")
        let missing = try JSONSerialization.data(withJSONObject: fields)
        fields["format"] = 3
        let unknown = try JSONSerialization.data(withJSONObject: fields)
        for invalid in [missing, unknown, Data(encoded.dropLast())] {
            precondition((try? UserDataBackup.decode(invalid)) == nil)
        }
    }

    @MainActor static func run() async {
        check126()
        await check128()
        checkSourceReplacements()
        do { try check129Compatibility() }
        catch { fatalError("129 compatibility fixture: \(error)") }
        let unlabeled=Comic(id:"123",name:"Book",author:"Author")
        let labeled=Comic(id:"123",name:"Other",author:"",categoryTitle:"韩漫")
        let other=Comic(id:"124",name:"Book",author:"")
        var expected=unlabeled
        expected.categoryTitle="韩漫"
        precondition(Comic.fillingCategories([unlabeled,other],from:[labeled]) == [expected,other])
        precondition(Comic.fillingCategories([expected],from:[unlabeled]) == [expected])
        try! check125()
        for local in [false,true] {
            for cloud in [false,true] {
                precondition(!ShelfEmptyState.noFavorites(local:local,cloud:cloud,loading:true))
                precondition(ShelfEmptyState.noFavorites(local:local,cloud:cloud,loading:false) == !(cloud || local))
            }
        }
        log("124 favorite results and loading cases passed")
        check122()
        precondition(FeedOrder.allCases.map { $0.rawValue } == ["new","tf","mv","mv_m"])
        precondition(ShelfMatch.matches("jm 512","作品","15123"))
        precondition(ShelfMatch.matches("作者","名称","1","作者A"))
        precondition(ShelfMatch.matches("漫画","漫畫","1"))
        precondition(ShelfMatch.matches("Alice","title","","[ALICE]JM111.zip"))
        precondition(!ShelfMatch.matches("JM123","title","","ALICE"))
        precondition(HistoryCapacity.rows(height:480,count:10)==10)
        precondition(HistoryCapacity.rows(height:480,count:3000)==9)
        precondition(HistoryCapacity.rows(height:0,count:0)==0)
        precondition(HistoryCapacity.rows(height:240,count:3000)==4)
        log("123 shelf matching, history capacity and orders passed")
        let oldComic=try! JSONDecoder().decode(Comic.self,from:Data(#"{"id":"1","name":"old","author":"","categoryTitle":""}"#.utf8))
        precondition(oldComic.updateStamp==nil)
        let seconds=Comic(dict:["id":"2","updated_at":1700000000])
        let millis=Comic(dict:["id":"3","update_date":"1700000000000"])
        precondition(seconds.updateStamp==1700000000 && millis.updateStamp==seconds.updateStamp)
        precondition(Comic(dict:["last_update":"2023-11-14T22:13:20.000Z"]).updateStamp==seconds.updateStamp)
        precondition(Comic(dict:["update_time":"NaN"]).updateStamp==nil)
        for n in [1000,3000] {
            let data=(0..<n).map { Comic(id:String($0),name:"Sample",author:"") }
            let dates=Dictionary(uniqueKeysWithValues:(1..<n).map { (String($0),Double($0)) })
            let newest=Comic.byUpdate(data,dates:dates,descending:true)
            let oldest=Comic.byUpdate(data,dates:dates,descending:false)
            precondition(newest.first?.id==String(n-1) && oldest.first?.id=="1")
            precondition(newest.last?.id=="0" && oldest.last?.id=="0")
            let ids=data.map(\.id)
            precondition(SweepSelection.range(ids,[],ids[0],ids[99]).count==100)
        }
        precondition(ImagePipe.decodeWidth("/media/photos/101/01.jpg",0,320)==0)
        precondition(ImagePipe.decodeWidth("page",4,320)==0)
        precondition(AdaptiveCover.pixels(300,2)>=800)
        log("120 legacy Comic, ISO, epoch, sort 1000/3000, range 100 and cover scale OK")
        precondition(JMClient.favoriteParams(2,"27",.updated)==["page":"2","folder_id":"27","o":"mp"])
        precondition(JMClient.favoriteParams(1,"0",.added)["o"]=="mr")
        let result121=try! await FavoriteUpdateOrder.fetch(scope:["user","27"]) { page in
            page==1 ? (3,[millis,oldComic]):(3,[oldComic,seconds])
        }
        let unknown=Comic(id:"4",name:"new",author:"")
        let samples=[unknown,oldComic,seconds,millis]
        precondition(result121.ordered(samples,newest:true).map(\.id)==["3","1","2","4"])
        precondition(result121.ordered(samples,newest:false).map(\.id)==["2","1","3","4"])
        log("121 mp/mr, folder, duplicate page, missing ranks and reverse order OK")
        var writes = 0
        var state = false
        try! await FavoriteSync.set(true,read:{ state },toggle:{
            writes += 1; state = true; throw JMError.badResponse
        })
        try! await FavoriteSync.set(true,read:{ state },toggle:{ writes += 1; return false })
        precondition(writes == 1 && state)
        do {
            try await FavoriteSync.set(false,read:{ state },toggle:{ writes += 1; throw JMError.badResponse })
            fatalError("unconfirmed operation accepted")
        } catch { precondition(writes == 2 && state) }
        precondition(!FavoriteSync.target("0") && !FavoriteSync.target("pending-1") && FavoriteSync.target("22"))
        log("119 favorite sync OK: lost reply, duplicate, failed write, invalid folder")
        log("start")
        let old = Data(#"{"album":"007","title":"test","id":"008","name":"chapter","sort":1,"pages":["1.jpg"],"count":1,"state":"完成","bytes":12}"#.utf8)
        try! OfflineLibrary.test117(old)
        log("117 SQLite reopen, missing, paused and clear OK")
        var row117 = try! JSONDecoder().decode(OfflineChapter.self,from:old)
        let pdf117 = try! JSONDecoder().decode(DownloadedRecord.self,from:Data(#"{"albumId":"007","title":"test","chapters":2,"pages":1,"bytes":32,"fileName":"test.pdf","date":1}"#.utf8))
        let merged = OfflineBook.merge([row117],[pdf117])
        precondition(merged.count == 1 && merged.first?.bytes == 44 && row117.cleared == nil)
        row117.cleared = true
        precondition(OfflineBook.merge([row117],[]).count == 1)
        row117.state = "暂停"
        precondition(OfflineBook.merge([row117],[]).isEmpty && OfflineBook.merge([row117],[pdf117]).count == 1)
        let sequence = ["a","b","c","d"]
        precondition(SweepSelection.range(sequence,["a"],"d","b") == Set(sequence))
        precondition(SweepSelection.range(sequence,["a"],"d","c") == ["a","c","d"])
        precondition(SweepSelection.range(sequence,Set(sequence),"b","d") == ["a"])
        precondition(Episode.short("还有空房吗？ 29","还有空房吗") == "第 29 话")
        precondition(HistoryProgress.relative(Date().timeIntervalSince1970) == "刚刚")
        log("118 legacy PDF + chapter, cleared, paused, sweep and history checks OK")
        do {
            let unsupported = Data(#"{"version":2,"favorites":[],"history":[]}"#.utf8)
            precondition((try? UserDataBackup.decode(unsupported)) == nil)
            precondition((try? UserDataBackup.decode(Data([0xff]))) == nil)
            let tracks = try JMClient.serviceRows(["item":[["album_id":"123","name":"sample"]]],kind:"album_tracking")
            precondition(tracks.first?.id == "123")
            let mail = try JMClient.serviceRows(["data":[["notificationId":"7","is_read":1,"content":[["comicTitle":"sample","updateDate":"2026"]]]]],kind:"notifications")
            precondition(mail.first?.read == true && mail.first?.body.contains("sample") == true)
            let updates = try JMClient.serviceRows(["data":[["id":"98","content":[
                ["comicTitle":"first","comicId":123],["comicTitle":"second","url":"/album/456/name"],
                ["comicTitle":"third","id":789],["comicTitle":"plain 999"]]]]],kind:"notifications")
            precondition(updates.first?.links.map(\.album) == ["123","456"])
            precondition(mail.first?.links.isEmpty == true)
            precondition(PrivacyManager.shouldLock(elapsed:0,delay:0))
            precondition(!PrivacyManager.shouldLock(elapsed:59,delay:60))
            precondition(PrivacyManager.shouldLock(elapsed:60,delay:60))
            let now = Date(timeIntervalSince1970:1800000000)
            for (offset,unit) in [(3600,"小时"),(86400,"天")] {
                let label = HistoryProgress.relative(now.timeIntervalSince1970-Double(offset),now:now)
                log("relative \(label)")
                precondition(label.contains(unit) && label.contains("前"))
            }
            precondition(Episode.short("示例","示例").isEmpty)
            precondition(Episode.short("示例 84","示例") == "第 84 话")
            for width:CGFloat in [145,300,700] {
                let row = HistoryProgress(chapter:String(repeating:"长标题",count:60),page:127)
                let host = UIHostingController(rootView:row)
                let size = host.sizeThatFits(in:CGSize(width:width,height:300))
                log("page test \(size)")
                precondition(size.width <= width+1 && size.height > 0)
            }
            for size in [CGSize(width:1180,height:820),CGSize(width:820,height:1180)] {
                let bounds = CGRect(origin:.zero,size:size)
                for (y,width,height,expected) in [(size.height,size.width,CGFloat(0),false),
                    (size.height-310,size.width,310,true),(size.height-20,size.width,20,false),
                    (size.height,size.width,320,false),(size.height-245,300,245,false),
                    (size.height-400,size.width,220,false)] {
                    let frame = CGRect(x:0,y:y,width:width,height:height)
                    precondition(DockKeyboard.coversBottom(frame,in:bounds,safeBottom:20) == expected)
                }
            }
            log("keyboard frame checks 12")
            log("checking comment scope")
            let fixture:[String:Any] = ["list":[["AID":"42","CID":"77","content":"x"]],"total":1]
            let page42 = try JMCommentPage(dict:fixture,page:1,pageSizeHint:10,expectedID:"42")
            log("accepted matching AID")
            precondition(page42.comments.first?.cid == "77")
            precondition((try? JMCommentPage(dict:fixture,page:1,pageSizeHint:10,expectedID:"43")) == nil)
            log("rejected mismatched AID")
            precondition(CommentScope.targets("42",["42","43","44","43"]) == ["42","44","43"])
            log("checking blur")
            let source = UIView(frame:CGRect(x:0,y:0,width:360,height:720))
            source.backgroundColor = .red
            let patch = UIView(frame:CGRect(x:180,y:0,width:180,height:720))
            patch.backgroundColor = .blue
            source.addSubview(patch)
            guard let obscured = PrivacyManager.obscured(source)?.cgImage else { fatalError("Missing privacy image") }
            precondition(obscured.width <= 160 && obscured.height <= 160)
            var pixel = [UInt8](repeating:0,count:4)
            pixel.withUnsafeMutableBytes { bytes in
                let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.draw(obscured,in:CGRect(x:0,y:0,width:1,height:1))
            }
            log("blur sample \(pixel)")
            precondition(pixel[0] > 20 && pixel[2] > 20)
            for width:CGFloat in [390,820,1180] {
                let controls = UIHostingController(rootView:HomeControls {
                    Color.clear.frame(height:32)
                    Color.clear.frame(height:36)
                    Color.clear.frame(height:32)
                })
                let fitted = controls.sizeThatFits(in:CGSize(width:width,height:900))
                log("width \(width) controls \(fitted)")
                precondition(abs(fitted.height-124) < 1)
                guard let hostWindow = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.windows.first(where:{ $0.isKeyWindow }) else { fatalError("missing test window") }
                let history = UIHostingController(rootView:List {
                    ForEach(0..<24,id:\.self) { i in Text("Row \(i)").frame(height:52) }
                    DockListTail()
                }.listStyle(.plain).environment(\.dockSpace,84))
                hostWindow.addSubview(history.view)
                history.view.frame = CGRect(x:0,y:0,width:width,height:600)
                history.view.layoutIfNeeded()
                guard let list = findScroll(history.view) as? UICollectionView else { fatalError("history list") }
                let paths = (0..<list.numberOfSections).flatMap { section in
                    (0..<list.numberOfItems(inSection:section)).map { IndexPath(item:$0,section:section) }
                }
                log("history rows \(paths.count)")
                precondition(paths.count == 25)
                list.scrollToItem(at:paths[24],at:.bottom,animated:false)
                list.layoutIfNeeded()
                guard let last = list.layoutAttributesForItem(at:paths[23]) else { fatalError("last row") }
                let gap = list.bounds.maxY - last.frame.maxY
                log("history gap \(gap)")
                precondition(gap >= 83)
                history.view.removeFromSuperview()
                for length:CGFloat in [200,580,1400] {
                    let page = UIHostingController(rootView:DockScroll {
                        Color.clear.frame(height:length)
                    }.environment(\.dockSpace,84))
                    guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.windows.first(where:{ $0.isKeyWindow }) else { fatalError("missing test window") }
                    window.addSubview(page.view)
                    defer { page.view.removeFromSuperview() }
                    page.view.frame = CGRect(x:0,y:0,width:width,height:600)
                    page.view.layoutIfNeeded()
                    guard let scroll = findScroll(page.view) else { fatalError("no scroll") }
                    scroll.layoutIfNeeded()
                    let bottom = max(0,scroll.contentSize.height-scroll.bounds.height)
                    scroll.setContentOffset(CGPoint(x:0,y:bottom),animated:false)
                    log("height \(length) viewport \(scroll.bounds) content \(scroll.contentSize)")
                    precondition(scroll.bounds.height >= 599)
                    precondition(length-scroll.contentOffset.y <= 517)
                }
            }
            log("checking canvas")
            let canvas = Strip.Canvas(frame:CGRect(x:0,y:0,width:400,height:600))
            let chapterCursor = ReadingCursor()
            let parts = ["a","b"].map { ChapterData(dict:["id":$0,"images":["1","2"]]) }
            for part in parts {
                for file in part.images { chapterCursor.ratios[part.id+"/"+file] = 2.0/3.0 }
            }
            canvas.configure(Strip(chapters:parts,width:100,gap:0,offline:true,zoom:true,
                target:nil,token:1,cursor:chapterCursor,edge:["",""],retry:{},tap:{},moved:{ _ in }))
            let secondStart: CGFloat = 44 + 1200 + 44
            canvas.contentOffset.y = secondStart + 600
            for _ in 0..<2 {
                precondition(!canvas.scrollViewShouldScrollToTop(canvas))
                precondition(abs(canvas.contentOffset.y - secondStart) < 0.001)
            }
            let cloud = (1...5).map { Comic(id:String($0),name:"Sample",author:"A") }
            precondition(CoverLayout.distinct([cloud[0],cloud[0],cloud[1]]).map(\.id) == ["1","2"])
            let cloudOnly = RecommendationSeeds(local:[],cloud:cloud)
            precondition(!cloudOnly.useRandom && cloudOnly.items.count == 5)
            let mixed = RecommendationSeeds(local:[cloud[0]],cloud:Array(cloud.prefix(4)))
            precondition(mixed.useRandom && mixed.items.count == 4)
            precondition(mixed.excludingFavorites(cloud).map(\.id) == ["5"])
            precondition(RecommendationSeeds(local:cloud,cloud:[]).ids == cloudOnly.ids)
            let point = ReadingPoint(chapter:"22",page:14,file:"15.jpg",fraction:0.63)
            precondition(point.resolve(["15.jpg","16.jpg"]) == 0 && point.resolve(["a","b"]) == 1)
            let base = point.offset(y:2000,height:1000,screen:800,total:6000)
            precondition(base == 2430)
            precondition(point.offset(y:3500,height:1000,screen:800,total:7500) == base+1500)
            precondition(point.offset(y:1000,height:500,screen:1000,total:3000) == 1065)
            precondition(point.offset(y:0,height:100,screen:800,total:100) == 0)
            precondition(point.offset(y:5900,height:100,screen:800,total:6000) == 5200)
            for host in ["10.1.2.3","172.16.0.1","172.31.255.255","192.168.1.1","nas.local"] {
                let endpoint = try WebDAVConfig.endpoint("http://\(host)/dir", user:"test")
                precondition(WebDAVConfig.localHTTP(endpoint))
            }
            for host in ["172.15.0.1","172.32.0.1","192.169.0.1","nas.local.example","example.org"] {
                let endpoint = try WebDAVConfig.endpoint("http://\(host)/", user:"test")
                precondition(!WebDAVConfig.localHTTP(endpoint))
            }
            for invalidURL in ["file:///tmp/a","https://user@example.org","https://example.org/#fragment"] {
                precondition((try? WebDAVConfig.endpoint(invalidURL,user:"test")) == nil)
            }
            let storedBlock = Data([1,1,0,254,255,65])
            let plain = try Inflate.decompress(storedBlock,limit:1)
            let crc = try CBZ.checksum(plain)
            precondition(plain == Data([65]) && crc == 0xd3d99e8b)
            precondition((try? Inflate.decompress(storedBlock,limit:0)) == nil)
            // Generated from repeated ASCII A with raw DEFLATE. Exercise two full buffers and a tail.
            let emptyBlock = try Inflate.decompress(Data([3,0]),limit:0)
            let fixedBlock = try Inflate.decompress(Data([115,116,4,2,0]),limit:5)
            let dynamicBlock = Data(base64Encoded:"7cExAQAAAMKgbOtfyscYQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADcAA==")!
            let expanded = try Inflate.decompress(dynamicBlock,limit:131073)
            precondition(emptyBlock.isEmpty && fixedBlock == Data(repeating:65,count:5))
            precondition(expanded == Data(repeating:65,count:131073))
            precondition((try? Inflate.decompress(dynamicBlock,limit:131072)) == nil)
            precondition((try? Inflate.decompress(Data(dynamicBlock.dropLast()),limit:131073)) == nil)
            var damaged = UserBackupFile()
            damaged.readingStats.seconds = -1
            precondition((try? UserDataBackup.decode(UserDataBackup.encode(damaged))) == nil)
            var book = UserBackupFile()
            var j = ReaderJournal()
            j.read = ["22","24"]
            j.marks.append(PageMark(album:"42",title:"A",chapterName:"22",order:21,point:point))
            book.journal = j
            let copy = try UserDataBackup.decode(UserDataBackup.encode(book))
            precondition(copy.journal?.marks.first?.point == point && copy.journal?.read.contains("23") == false)
            let dates = ["2":200.0,"1":100.0]
            precondition(Comic.byUpdate(cloud,dates:dates,descending:true).map(\.id) == ["2","1","3","4","5"])
            precondition(Comic.byUpdate(cloud,dates:dates,descending:false).map(\.id) == ["1","2","3","4","5"])
            var model = TasteEngine.Model()
            model.add(["a:A"],0,1)
            precondition(model.score(["a:A"]) == 1)
            model.negative.insert("a:A")
            precondition(model.score(["a:A"]) < 1)
            let samples = (1...130).map { Comic(id:"test-\($0)",name:"Sample",author:"Author \($0%20)") }
            let blocks = BlockTagStore()
            let first = TasteEngine.batch(model,samples,blocks,[])
            let second = TasteEngine.batch(model,samples,blocks,[Set(first.map(\.id))])
            let third = TasteEngine.batch(model,samples,blocks,[Set(first.map(\.id)),Set(second.map(\.id))])
            precondition(Set((first+second+third).map(\.id)).count == 108)
            precondition(TasteEngine.batch(model,cloud,blocks,[]).count == 5)
            precondition(TasteEngine.batch(model,[],blocks,[]).isEmpty)
            var legacy = UserBackupFile()
            legacy.format = 1
            legacy.app = nil
            let decoded = try UserDataBackup.decode(UserDataBackup.encode(legacy))
            precondition(decoded.format == 1)
            let current = try UserDataBackup.decode(UserDataBackup.encode(UserBackupFile()))
            precondition(current.format == 2 && current.app=="JMReader Plus")
            var invalid=current
            invalid.app="unrelated"
            let bad=try UserDataBackup.encode(invalid)
            precondition((try? UserDataBackup.decode(bad))==nil)
            log("126 backup v1/v2 and invalid marker OK")
            precondition(OfflineLibrary.shared.message.isEmpty)
            log("completed")
            try Data("OK".utf8).write(to:FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("smoke-result"))
        } catch { fatalError("Backup fixture failed") }
    }
}
#endif
