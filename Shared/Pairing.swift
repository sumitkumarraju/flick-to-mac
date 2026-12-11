import CryptoKit
import Foundation
import Network
import Security

struct Pairing: Sendable {
    static let service = "_flickfile._tcp"
    #if os(macOS)
    private static let keychainService = "local.flick.receiver.pairing"
    #else
    private static let keychainService = "local.flick.pairing"
    #endif
    let secret: Data

    init(code: String) throws {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard text.count == 22, let bytes = Data(base64Encoded: text + "=="),
              bytes.count == 16 else { throw FlickError.invalidCode }
        secret = bytes
    }

    private init(secret: Data) { self.secret = secret }

    static func generate() throws -> Pairing {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw FlickError.keychain(status) }
        return Pairing(secret: Data(bytes))
    }

    var code: String {
        secret.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    var serviceName: String {
        let digest = SHA256.hash(data: Data("Flick discovery v1".utf8) + secret)
        return "Flick-" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func parameters(peerToPeer: Bool = true) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: secret),
            info: Data("Flick file transfer v1".utf8),
            outputByteCount: 32
        )
        let keyBytes = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("Flick/1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, keyBytes as __DispatchData, identity as __DispatchData)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = peerToPeer
        return parameters
    }

    func connect() -> NWConnection {
        NWConnection(
            to: .service(name: serviceName, type: Self.service, domain: "local.", interface: nil),
            using: parameters()
        )
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "paired-device"]
    }

    static func load() throws -> Pairing? {
        var query = query
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data, bytes.count == 16 else {
            throw FlickError.keychain(status)
        }
        return Pairing(secret: bytes)
    }

    func save() throws {
        let values = [kSecValueData as String: secret]
        var status = SecItemUpdate(Self.query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            let item = Self.query.merging(values) { _, value in value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw FlickError.keychain(status) }
    }

    static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw FlickError.keychain(status)
        }
    }
}

enum FlickError: LocalizedError, Equatable {
    case invalidCode, keychain(OSStatus), invalidFile, unavailable, disconnected, invalidMessage, saveFailed

    var errorDescription: String? {
        switch self {
        case .invalidCode: "Paste the pairing key shown in Flick on your Mac."
        case .keychain(let status): "Flick couldn’t access the pairing key in Keychain (\(status))."
        case .invalidFile: "Choose a regular file of up to 5 GB."
        case .unavailable: "The paired Mac didn’t respond. Keep Flick open on the Mac and allow Local Network access."
        case .disconnected: "The connection closed before the transfer finished."
        case .invalidMessage: "The paired app sent an unexpected response."
        case .saveFailed: "The Mac couldn’t save the file."
        }
    }
}
