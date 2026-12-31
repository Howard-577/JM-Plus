// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

enum SourceMigration {
    // Preserve unknown keys and decode no legacy models. Never use a bare numeric ID.
    static func clean(_ data:Data,journal:Bool)->Data? {
        guard var object=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { return nil }
        var changed=false
        if journal {
            if let marks=object["marks"] as? [[String:Any]] {
                let keep=marks.filter { mark in
                    let chapter=(mark["point"] as? [String:Any])?["chapter"] as? String
                    return !(mark["secondary"] is [String:Any]) && (mark["album"] as? String)?.hasPrefix("wn:") != true && chapter?.hasPrefix("wn:") != true
                }
                if keep.count != marks.count { object["marks"]=keep; changed=true }
            }
            for key in ["read","rejected"] {
                if let values=object[key] as? [String] {
                    let keep=values.filter { !$0.hasPrefix("wn:") }
                    if keep.count != values.count { object[key]=keep; changed=true }
                }
            }
            if let map=object["activity"] as? [String:Any] {
                let keep=map.filter { !$0.key.hasPrefix("wn:") }
                if keep.count != map.count { object["activity"]=keep; changed=true }
            }
        } else {
            let keep=object.filter { key,value in
                !key.hasPrefix("wn:") && ((value as? [String:Any])?["chapterId"] as? String)?.hasPrefix("wn:") != true
            }
            if keep.count != object.count { changed=true; object=keep }
        }
        guard changed else { return nil }
        return try? JSONSerialization.data(withJSONObject:object)
    }
    static func run(_ defaults:UserDefaults = .standard) {
        let marker="jm.migrated.122"
        guard !defaults.bool(forKey:marker) else { return }
        for key in defaults.dictionaryRepresentation().keys {
            if key=="home.source" || key.hasPrefix("wnacg.") {
                defaults.removeObject(forKey:key)
            } else if key.hasPrefix("jm.journal.") || key.hasPrefix("jm.progress.v1.") || key=="jm.progress.v1" {
                if let raw=defaults.data(forKey:key),let result=clean(raw,journal:key.hasPrefix("jm.journal.")) {
                    defaults.set(result,forKey:key)
                }
            }
        }
        defaults.set(true,forKey:marker)
    }
}
