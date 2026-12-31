// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation

enum Profile {
    static var readable: Bool {
        do { _ = try Keychain.readValue("username"); return true }
        catch { return false }
    }
    static var current:String {
        if let user = Keychain.get("username") { return JMCrypto.md5Hex("user:"+user) }
        return JMCrypto.md5Hex("local:"+(UserDefaults.standard.string(forKey:"plus.profile") ?? "本地"))
    }
}
