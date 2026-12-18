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

for count in 2...20 {
    for h in count...(count*4+1) {
        let step = h/count
        let input = Array(0..<h)
        let extra = h%count
        var encoded = [Int]()
        for i in (0..<count).reversed() {
            let start = i == 0 ? 0 : extra+i*step
            encoded += input[start..<(extra+(i+1)*step)]
        }
        var output = Array(repeating:-1,count:h)
        for b in ReaderLayout.bands(height:h,count:count) {
            output.replaceSubrange(b.to..<(b.to+b.rows),with:encoded[b.from..<(b.from+b.rows)])
        }
        precondition(output == input)
    }
}
print("Row restoration OK")

let starts = ReaderLayout.chapterStarts(155)
precondition(starts.count == 16 && starts.last == 150)
precondition(starts[(133-1)/10] == 130)
precondition(ReaderLayout.chapterStarts(0).isEmpty)
precondition(ReaderLayout.chapterStarts(10) == [0])
print("Directory boundaries OK")
