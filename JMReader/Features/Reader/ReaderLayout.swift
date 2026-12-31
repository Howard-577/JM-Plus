// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
enum ReaderLayout {
    static func retainedRows(_ requested: ClosedRange<Int>, count: Int, zoomed: Bool) -> ClosedRange<Int> {
        guard zoomed else { return requested }
        return max(0, requested.lowerBound - 1)...min(count - 1, requested.upperBound + 1)
    }

    static func unzoom(offset: Double, scale: Double, viewport: Double, length: Double) -> Double {
        let center = (offset + viewport / 2) / max(1, scale)
        return min(max(0, length - viewport), max(0, center - viewport / 2))
    }

    static func chapterStarts(_ count:Int) -> [Int] {
        Array(stride(from:0,to:count,by:10))
    }

    static func bands(height:Int, count:Int) -> [(from:Int,to:Int,rows:Int)] {
        guard count > 0, height >= count else { return [] }
        let step = height / count, extra = height % count
        return (0..<count).map { i in
            ((count-1-i)*step, i == 0 ? 0 : i*step+extra, step + (i == 0 ? extra : 0))
        }
    }

    static func groups(count:Int, double:Bool, cover:Bool, offset:Bool, wide:Set<Int>, rtl:Bool) -> [[Int]] {
        var result = [[Int]]()
        var i = 0
        let start = (cover ? 1 : 0) + (offset ? 1 : 0)
        while i < count {
            if double && i >= start && i+1 < count && !wide.contains(i) && !wide.contains(i+1) {
                result.append(rtl ? [i+1,i] : [i,i+1])
                i += 2
            } else {
                result.append([i])
                i += 1
            }
        }
        return rtl ? Array(result.reversed()) : result
    }
}

/// Unscaled chapter coordinates, excluding chapter labels and adjacent chapters.
struct ReaderTrack {
    let start: Double
    let end: Double
    let viewport: Double
    var distance: Double { max(0, end - start - viewport) }
    var enabled: Bool { distance > 0 }
    func position(_ value: Double) -> Double {
        start + min(1, max(0, value)) * distance
    }
    func progress(_ y: Double) -> Double {
        enabled ? min(1, max(0, (y - start) / distance)) : 0
    }
    static func index(count: Int, y: Double, bottom: (Int) -> Double) -> Int {
        precondition(count > 0)
        var low = 0, high = count - 1
        while low < high {
            let mid = (low + high) / 2
            if bottom(mid) > y { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
