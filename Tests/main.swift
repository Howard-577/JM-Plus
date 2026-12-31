// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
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

// 127: actual content heights, zoom and short chapters.
for height in [250.0, 800, 10000, 200000] {
    for zoom in [1.0, 2, 5] {
        let track = ReaderTrack(start: 44, end: 44 + height, viewport: 800 / zoom)
        for step in 0...100 {
            let value = Double(step) / 100
            let y = track.position(value)
            let expected = 44 + value * max(0, height - 800 / zoom)
            precondition(abs(expected - y) < 0.00001)
            precondition(abs(track.progress(y) - (track.enabled ? value : 0)) < 0.00001)
        }
        precondition(track.progress(-1) == 0)
        precondition(track.progress(999999) == (track.enabled ? 1 : 0))
    }
}
let ends = [1000.0, 3000, 8000, 10000]
for y in stride(from: -2.0, through: 10002, by: 1) {
    let i = ReaderTrack.index(count: ends.count, y: y) { ends[$0] }
    precondition(i == (ends.firstIndex(where: { $0 > y }) ?? ends.count - 1))
}
print("127 continuous progress and binary search OK")

// A 600pt viewport centered on the same content at 2x and 1x.
precondition(ReaderLayout.unzoom(offset:3000, scale:2, viewport:600, length:5000) == 1350)
precondition(ReaderLayout.unzoom(offset:0, scale:2, viewport:600, length:5000) == 0)
precondition(ReaderLayout.unzoom(offset:9400, scale:2, viewport:600, length:5000) == 4400)
precondition(ReaderLayout.unzoom(offset:50, scale:5, viewport:600, length:300) == 0)

// Crossing a seam can temporarily move the fetch window down by one row.
precondition(ReaderLayout.retainedRows(1...2,count:4,zoomed:true) == 0...3)
precondition(ReaderLayout.retainedRows(1...2,count:4,zoomed:false) == 1...2)
precondition(ReaderLayout.retainedRows(0...0,count:1,zoomed:true) == 0...0)
