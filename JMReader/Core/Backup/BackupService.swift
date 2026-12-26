import Foundation

enum Profile {
    static var current:String {
        if let user = Keychain.get("username") { return JMCrypto.md5Hex("user:"+user) }
        return JMCrypto.md5Hex("local:"+(UserDefaults.standard.string(forKey:"plus.profile") ?? "本地"))
    }
}
