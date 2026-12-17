enum ReaderLayout {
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
