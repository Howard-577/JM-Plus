// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

enum CBZ {
    private static let table:[UInt32] = (0..<256).map { i in
        var x = UInt32(i)
        for _ in 0..<8 { x = (x >> 1) ^ (x & 1 == 1 ? 0xedb88320 : 0) }
        return x
    }
    static func checksum(_ data: Data) throws -> UInt32 {
        var crc = UInt32.max
        for (index, byte) in data.enumerated() {
            if index & 65535 == 0 { try Task.checkCancellation() }
            crc = table[Int((crc ^ UInt32(byte)) & 255)] ^ (crc >> 8)
        }
        return ~crc
    }
    static func write(_ files:[URL],to url:URL) throws {
        guard !files.isEmpty, files.count < 65535 else { throw CocoaError(.fileWriteOutOfSpace) }
        let tmp = url.appendingPathExtension("partial")
        let fm = FileManager.default
        defer { try? fm.removeItem(at:tmp) }
        try Data().write(to:tmp, options: .completeFileProtectionUnlessOpen)
        let handle = try FileHandle(forWritingTo:tmp)
        defer { try? handle.close() }
        var index = Data()
        var position = 0
        for (i,file) in files.enumerated() {
            let data = try Data(contentsOf:file)
            let name = Data((String(format:"%06d",i+1) + "." + (file.pathExtension == "png" ? "png" : "jpg")).utf8)
            guard position + data.count + 30 + name.count < Int(UInt32.max) else { throw CocoaError(.fileWriteOutOfSpace) }
            let crc = try checksum(data)
            var fields = Data()
            for v in [20,0,0,0,33] { fields.le(UInt16(v)) }
            fields.le(crc)
            fields.le(UInt32(data.count))
            fields.le(UInt32(data.count))
            fields.le(UInt16(name.count))
            fields.le(UInt16(0))
            var h = Data([80,75,3,4])
            h.append(fields)
            h.append(name)
            try handle.write(contentsOf:h)
            try handle.write(contentsOf:data)
            index.append(contentsOf:[80,75,1,2,20,0])
            index.append(fields)
            index.append(Data(count:10))
            index.le(UInt32(position))
            index.append(name)
            position += h.count + data.count
        }
        guard position + index.count + 22 < Int(UInt32.max) else { throw CocoaError(.fileWriteOutOfSpace) }
        var tail = Data([80,75,5,6,0,0,0,0])
        tail.le(UInt16(files.count))
        tail.le(UInt16(files.count))
        tail.le(UInt32(index.count))
        tail.le(UInt32(position))
        tail.le(UInt16(0))
        try handle.write(contentsOf:index)
        try handle.write(contentsOf:tail)
        try handle.close()
        try fm.moveItem(at:tmp,to:url)
    }
}
private extension Data {
    mutating func le<T:FixedWidthInteger>(_ value:T) {
        Swift.withUnsafeBytes(of:value.littleEndian) { append(contentsOf:$0) }
    }
}
