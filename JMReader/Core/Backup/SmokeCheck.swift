#if DEBUG
import SwiftUI
enum SmokeCheck {
    @MainActor static func run() {
        do {
            for version in [1,2] {
                let sample:[String:Any] = [
                    "version":version, "app":"JmViewer",
                    "favorites":[["comicId":"42","name":"Sample"],["comicId":""]],
                    "history":[["comicId":"42","lastChapterId":"67","lastReadAt":"2026-12-17T00:00:00.000Z"]]
                ]
                let file = try UserDataBackup.decode(JSONSerialization.data(withJSONObject:sample))
                precondition(file.progress["42"]?.chapterId == "67" && file.progress["42"]?.page == 0)
                precondition(file.favorites.count == 1 && file.skipped == 1)
            }
            let tracks = try JMClient.serviceRows(["item":[["album_id":"123","name":"sample"]]],kind:"album_tracking")
            precondition(tracks.first?.id == "123")
            let mail = try JMClient.serviceRows(["data":[["notificationId":"7","is_read":1,"content":[["comicTitle":"sample","updateDate":"2026"]]]]],kind:"notifications")
            precondition(mail.first?.read == true && mail.first?.body.contains("sample") == true)
            let cloud = (1...5).map { Comic(id:String($0),name:"Sample",author:"A") }
            let cloudOnly = RecommendationSeeds(local:[],cloud:cloud)
            precondition(!cloudOnly.useRandom && cloudOnly.items.count == 5)
            let mixed = RecommendationSeeds(local:[cloud[0]],cloud:Array(cloud.prefix(4)))
            precondition(mixed.useRandom && mixed.items.count == 4)
            precondition(mixed.excludingFavorites(cloud).map(\.id) == ["5"])
            precondition(RecommendationSeeds(local:cloud,cloud:[]).ids == cloudOnly.ids)
            var legacy = UserBackupFile()
            legacy.format = 1
            legacy.app = nil
            let decoded = try UserDataBackup.decode(UserDataBackup.encode(legacy))
            precondition(decoded.format == 1)
            let current = try UserDataBackup.decode(UserDataBackup.encode(UserBackupFile()))
            precondition(current.format == 2)
            precondition(OfflineLibrary.shared.message.isEmpty)
            try Data("OK".utf8).write(to:FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("smoke-result"))
        } catch { fatalError("Backup fixture failed") }
    }
}
#endif
