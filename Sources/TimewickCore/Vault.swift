import Foundation
import Security
import Darwin

public enum VaultError: LocalizedError {
    case unavailable, unreadable, counterLimit, missing
    public var errorDescription: String? {
        switch self {
        case .unavailable: return "Timewick 2FA couldn’t access your Keychain. Unlock it and try again."
        case .unreadable: return "Timewick 2FA couldn’t read the saved accounts. Your Keychain entry has been preserved."
        case .counterLimit: return "This account has reached its last counter value."
        case .missing: return "This account is no longer in your Keychain."
        }
    }
}

public struct Vault {
    private let service: String
    private let directory: URL
    private let keychain: SecKeychain?

    public init() {
        self.init(service: (Bundle.main.bundleIdentifier ?? "app.timewick.Timewick") + ".credentials",
                  directory: URL.applicationSupportDirectory.appendingPathComponent("Timewick"),
                  keychain: nil)
    }

    // Tests use a temporary, separate keychain and never change the user's search list.
    init(service: String, directory: URL, keychain: SecKeychain?) {
        self.service = service
        self.directory = directory
        self.keychain = keychain
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "accounts-v1"]
    }

    private var search: [String: Any] {
        var result = query
        if let keychain { result[kSecMatchSearchList as String] = [keychain] }
        return result
    }

    public func load() throws -> [Credential] {
        var request = search
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw VaultError.unavailable }
        guard let data = result as? Data,
              let records = try? JSONDecoder().decode([Credential].self, from: data),
              records.allSatisfy(\.isValid),
              Set(records.map(\.id)).count == records.count else { throw VaultError.unreadable }
        return records
    }

    // Each change re-reads under a process-wide file lock. Only the empty lock file
    // touches Application Support. A single Keychain update commits the entire selection.
    private func change(_ edit: (inout [Credential]) throws -> Void) throws -> [Credential] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.appendingPathComponent("vault.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw VaultError.unavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw VaultError.unavailable }
        let previous = try load()
        var records = previous
        try edit(&records)
        guard previous != records else { return records }
        guard records.allSatisfy(\.isValid) else { throw VaultError.unreadable }
        let data = try JSONEncoder().encode(records)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(search as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "Timewick 2FA accounts"
            if let keychain { item[kSecUseKeychain as String] = keychain }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VaultError.unavailable }
        return records
    }

    public func add(_ selection: [Credential]) throws -> [Credential] {
        try change { saved in
            for record in selection where !saved.contains(where: { $0.matches(record) }) {
                saved.append(record)
            }
        }
    }

    public func remove(_ id: UUID) throws -> [Credential] {
        try change { $0.removeAll { $0.id == id } }
    }

    /// Moves one account in front of `target`, or to the end when `target` is nil. The order is the
    /// order of the saved array, so it survives relaunch. Re-read under the lock, so a concurrent
    /// change elsewhere is kept; a missing account or target leaves everything as it was.
    public func move(_ id: UUID, before target: UUID?) throws -> [Credential] {
        try change { records in
            guard id != target else { return }
            guard let from = records.firstIndex(where: { $0.id == id }) else { throw VaultError.missing }
            if let target, !records.contains(where: { $0.id == target }) { throw VaultError.missing }
            let record = records.remove(at: from)
            let to = target.flatMap { target in records.firstIndex(where: { $0.id == target }) } ?? records.endIndex
            records.insert(record, at: to)
        }
    }

    public func advance(_ id: UUID, from displayedCounter: UInt64) throws -> [Credential] {
        try change { records in
            guard let i = records.firstIndex(where: { $0.id == id && $0.kind == .hotp }) else { throw VaultError.missing }
            guard records[i].counter == displayedCounter else { return }
            guard displayedCounter < .max else { throw VaultError.counterLimit }
            records[i].counter += 1
        }
    }
}
