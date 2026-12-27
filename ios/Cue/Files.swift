import Foundation
import Security

/// What is kept on the phone.
enum Files {
    private static let folder: URL = {
        let url = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        (try? Data(contentsOf: folder.appending(path: name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// Readable while the phone is locked after its first unlock, as a run in a pocket needs.
    static func write(_ value: some Encodable, _ name: String) {
        try? JSONEncoder().encode(value).write(to: folder.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: folder.appending(path: name))
    }
}

/// Pages that open with what they last showed, until the server has answered or when it can't.
enum Kept: String, CaseIterable {
    case runs, lifts, workouts, sleep, cycle, history
    var file: String { self == .runs ? "running.json" : "\(rawValue).json" }
    func read<T: Decodable>() -> T? { Files.read(T.self, file) }
}

/// The key to the server.
enum Keychain {
    private static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "cue", kSecAttrAccount: "token"] }

    static var token: String? {
        get {
            var out: CFTypeRef?
            let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
            return status == errSecSuccess ? (out as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
        }
        set {
            SecItemDelete(query as CFDictionary)
            guard let newValue else { return }
            let item: [CFString: Any] = [kSecValueData: Data(newValue.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
            SecItemAdd(query.merging(item) { $1 } as CFDictionary, nil)
        }
    }
}
