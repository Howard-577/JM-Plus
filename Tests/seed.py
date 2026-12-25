# Only run in the temporary 126 or 127 fixture checkout.
from pathlib import Path
import sys
root = Path(sys.argv[1])
def inject(path, key, replacement):
    s = path.read_text(encoding="utf-8")
    assert s.count(key) == 1, key
    path.write_text(s.replace(key, replacement),encoding="utf-8")
inject(root/'JMReaderApp.swift', 'point:point,offline:true)', 'point:point,note:"fixture-note",offline:true)')
inject(root/'JMReaderApp.swift','author:"Example")','author:"Example",categoryTitle:"fixture-category")')
inject(root/'JMReaderApp.swift','if library.journal.marks.isEmpty {','''if library.journal.marks.isEmpty {
                OfflineLibrary.shared.seedUpgrade()''')
inject(root/'Features/Downloads/OfflineLibrary.swift','    static func test117(','''    func seedUpgrade() {
        let row = OfflineChapter(album:"90011",title:"Fixture",id:"90011",name:"Offline",sort:1,pages:["a.png"],state:"暂停")
        precondition(save(row))
    }
    static func test117(''')
