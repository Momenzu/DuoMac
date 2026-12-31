import Foundation
import CryptoKit
import Network
import Security

/// A random 256-bit secret shared by one Mac and one phone, plus where to find the Mac.
struct Pairing: Codable, Equatable {
    var secret: Data
    var hosts: [String]
    var name: String

    static func newSecret() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    var link: String {
        var c = URLComponents()
        c.scheme = "duomac"
        c.host = "pair"
        c.queryItems = [
            URLQueryItem(name: "k", value: secret.map { String(format: "%02x", $0) }.joined()),
            URLQueryItem(name: "h", value: hosts.joined(separator: ",")),
            URLQueryItem(name: "n", value: name)
        ]
        return c.string ?? ""
    }

    init(secret: Data, hosts: [String], name: String) {
        self.secret = secret
        self.hosts = hosts
        self.name = name
    }

    init?(link: String) {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: trimmed), c.scheme == "duomac", c.host == "pair" else { return nil }
        func value(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        guard let hex = value("k"), hex.count == 64 else { return nil }
        var bytes = Data()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            bytes.append(b)
            i = j
        }
        let found = (value("h") ?? "").split(separator: ",").map(String.init)
        guard !found.isEmpty else { return nil }
        secret = bytes
        hosts = found
        name = value("n") ?? "Mac"
    }
}

enum SecureLink {
    /// TLS 1.2 with a pre-shared key. Without the paired secret, the handshake fails
    /// before any screen contents or keystrokes are exchanged.
    static func parameters(secret: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let sec = tls.securityProtocolOptions
        let mac = HMAC<SHA256>.authenticationCode(for: Data("DuoMac-v1".utf8), using: SymmetricKey(data: secret))
        let psk = Data(mac).withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("DuoMac".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(sec, psk as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(
            sec, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv12)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.connectionTimeout = 8
        let p = NWParameters(tls: tls, tcp: tcp)
        p.allowLocalEndpointReuse = true
        return p
    }
}

/// Small Keychain wrapper. The secret never goes in preferences or iCloud.
enum Vault {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "DuoMac",
         kSecAttrAccount as String: name]
    }

    static func load(_ name: String) -> Data? {
        var q = query(name)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func save(_ data: Data?, _ name: String) {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return }
        var q = query(name)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
