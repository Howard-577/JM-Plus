// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import CryptoKit
import Foundation

enum JMCrypto {
    private static let digits = Array("0123456789abcdef".utf8)

    static func md5Hex(_ value: String) -> String {
        let hash = Insecure.MD5.hash(data: Data(value.utf8))
        var hex = [UInt8]()
        hex.reserveCapacity(32)
        for byte in hash {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 15)])
        }
        return String(decoding: hex, as: UTF8.self)
    }

    // Compatibility with the existing service only. Local data does not use this codec.
    static func aesECBDecrypt(base64: String, keyString: String) -> Data? {
        let secret = Data(keyString.utf8)
        guard secret.count == Int(kCCKeySizeAES256),
              let input = Data(base64Encoded: base64),
              input.count.isMultiple(of: Int(kCCBlockSizeAES128)) else { return nil }
        if input.isEmpty { return Data() }
        var result = Data(count: input.count)
        var written = 0
        let status = result.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
            secret.withUnsafeBytes { (key: UnsafeRawBufferPointer) in
                input.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                    CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionECBMode), key.baseAddress, key.count, nil,
                            bytes.baseAddress, bytes.count, output.baseAddress, output.count, &written)
                }
            }
        }
        guard status == kCCSuccess, written == input.count else { return nil }
        // Preserve the previous wire format, including unpadded replies.
        if let tail = result.last, (1...Int(kCCBlockSizeAES128)).contains(Int(tail)) {
            result.removeLast(Int(tail))
        }
        return result
    }
}
