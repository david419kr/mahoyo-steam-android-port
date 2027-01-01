import Foundation
import Security
import Engine

enum CloudSession {
    static var enabled:Bool { prefs.bool(forKey:"steamCloudEnabled") }
    static var owner:UInt64 { UInt64(prefs.string(forKey:"steamOwner") ?? "") ?? 0 }
    static var clientID:UInt64 {
        if let saved = UInt64(prefs.string(forKey:"steamClientID") ?? ""), saved > 0 { return saved }
        let value = UInt64.random(in:1...UInt64.max)
        prefs.set(String(value),forKey:"steamClientID")
        return value
    }
    private static var key:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"org.mahoyo.port.unofficial.ios.cloud",
         kSecAttrAccount as String:"steam-2052410"]
    }
    static func read() -> Data? {
        guard enabled else { return nil }
        var query = key
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var data:CFTypeRef?
        let rc = SecItemCopyMatching(query as CFDictionary,&data)
        if rc != errSecSuccess {
            prefs.set(Int(rc),forKey:"cloudKeychainStatus")
            return nil
        }
        prefs.removeObject(forKey:"cloudKeychainStatus")
        return data as? Data
    }
    static func persist(_ token:Data,account:UInt64) -> Bool {
        guard account>0, (owner==0 || owner==account) else { return false }
        let data:[String:Any] = [kSecValueData as String:token,
                                  kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var rc = SecItemUpdate(key as CFDictionary,data as CFDictionary)
        if rc == errSecItemNotFound {
            rc = SecItemAdd(key.merging(data) { _,new in new } as CFDictionary,nil)
        }
        guard rc == errSecSuccess else { return false }
        prefs.set(String(account),forKey:"steamOwner")
        prefs.removeObject(forKey:"cloudLoginNeeded")
        prefs.set(true,forKey:"steamCloudEnabled")
        return true
    }
    @discardableResult static func disable() -> Bool {
        prefs.set(false,forKey:"steamCloudEnabled")
        let result = SecItemDelete(key as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}

func storeCloudCredential(_ account:UInt64,_ ptr:UnsafePointer<UInt8>?,_ length:Int) -> Int32 {
    guard let ptr, (1...65536).contains(length) else { return 0 }
    return CloudSession.persist(Data(bytes:ptr,count:length),account:account) ? 1:0
}
