import Foundation

var runs = 0
for count in 0...100 {
    for options in 0..<16 {
        let rtl = options & 1 != 0
        let double = options & 2 != 0
        let cover = options & 4 != 0
        let offset = options & 8 != 0
        let wide:Set<Int> = [3,6,7,14,23]
        let groups = ReaderLayout.groups(count:count,double:double,cover:cover,offset:offset,wide:wide,rtl:rtl)
        let flat = groups.flatMap { $0 }
        precondition(flat == (rtl ? Array((0..<count).reversed()) : Array(0..<count)))
        for group in groups {
            precondition(group.count == 1 || (double && group.count == 2))
            if group.contains(where:wide.contains) || (cover && group.contains(0)) { precondition(group.count == 1) }
        }
        runs += 1
    }
}
print("Layout cases",runs)
let dir = URL(fileURLWithPath:CommandLine.arguments[1])
let files = try (0..<3).map { i -> URL in
    let file = dir.appendingPathComponent("\(i).jpg")
    try Data("page \(i)".utf8).write(to:file)
    return file
}
try CBZ.write(files,to:dir.appendingPathComponent("test.cbz"))
