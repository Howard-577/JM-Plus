# JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
# exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
# Only run in a temporary legacy fixture checkout.
from pathlib import Path
import sys
root = Path(sys.argv[1])
def inject(path, key, replacement):
    s = path.read_text(encoding="utf-8")
    assert s.count(key) == 1, key
    path.write_text(s.replace(key, replacement),encoding="utf-8")
ready = 'if !library.isFavorite(id) { library.toggleFavorite(c) }'
inject(root/'JMReaderApp.swift', ready,ready+"""
                if i == 24 {
                    _ = UserDefaults.standard.synchronize()
                    let flag = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("seed-ready")
                    try! Data("OK".utf8).write(to:flag)
                }""")
if sys.argv[2] == '125':
    sys.exit(0)
inject(root/'JMReaderApp.swift', 'point:point,offline:true)', 'point:point,note:"fixture-note",offline:true)')
inject(root/'JMReaderApp.swift','author:"Example")','author:"Example",categoryTitle:"fixture-category")')
inject(root/'JMReaderApp.swift','if library.journal.marks.isEmpty {','''if library.journal.marks.isEmpty {
                OfflineLibrary.shared.seedUpgrade()''')
inject(root/'Features/Downloads/OfflineLibrary.swift','    static func test117(','''    func seedUpgrade() {
        let row = OfflineChapter(album:"90011",title:"Fixture",id:"90011",name:"Offline",sort:1,pages:["a.png"],state:"暂停")
        precondition(save(row))
    }
    static func test117(''')
