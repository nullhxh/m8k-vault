import Foundation

struct store_item: Sendable {
    let name: String
    let is_dir: Bool
    let size: Int64
}

protocol vault_store: Sendable {
    func _03001_list(_ path: String) async throws -> [store_item]
    func _03002_read(_ path: String) async throws -> Data
    func _03003_write(_ path: String, _ data: Data) async throws
    func _03004_fetch(_ path: String, to local: URL) async throws
    func _03005_put(_ path: String, from local: URL) async throws
    func _03006_make_dir(_ path: String) async throws
    func _03007_remove(_ path: String, is_dir: Bool) async throws
    func _03008_move(_ from: String, _ to: String, is_dir: Bool) async throws
    func _03009_exists(_ path: String) async throws -> Bool
}

func _02000_join(_ dir: String, _ name: String) -> String {
    dir.isEmpty ? name : dir + "/" + name
}

struct vault_entry: Identifiable, Hashable, Sendable {
    var id: String { node }
    let name: String
    let is_dir: Bool
    let size: Int64
    let node: String
    let long: Bool
}

final class vault_session: @unchecked Sendable {
    let store: vault_store
    let keys: vault_keys
    private var iv_cache: [String: [UInt8]] = [:]
    private let lock = NSLock()

    static let config_name = "gocryptfs.conf"
    static let iv_name = "gocryptfs.diriv"

    init(store: vault_store, keys: vault_keys) {
        self.store = store
        self.keys = keys
    }

    static func _02001_create(store: vault_store, password: String) async throws -> vault_session {
        if try await store._03009_exists(config_name) {
            throw vault_error.bad_vault("there is already a gocryptfs vault here")
        }
        let made = try vault_keys._01054_create(password: password)
        try await store._03006_make_dir("")
        try await store._03003_write(iv_name, Data(_01000_random(16)))
        try await store._03003_write(config_name, Data(made.config.utf8))
        return vault_session(store: store, keys: made.keys)
    }

    static func _02002_unlock(store: vault_store, password: String) async throws -> vault_session {
        let config: Data
        do {
            config = try await store._03002_read(config_name)
        } catch {
            throw vault_error.bad_vault("no gocryptfs.conf here, is this the vault folder? (\(error.localizedDescription))")
        }
        let keys = try await Task.detached(priority: .userInitiated) {
            try vault_keys._01055_unlock(config: config, password: password)
        }.value
        return vault_session(store: store, keys: keys)
    }

    func _02010_iv(_ dir: String) async throws -> [UInt8] {
        lock.lock()
        let cached = iv_cache[dir]
        lock.unlock()
        if let cached { return cached }
        let data = try await store._03002_read(_02000_join(dir, vault_session.iv_name))
        guard data.count == 16 else { throw vault_error.bad_vault("damaged gocryptfs.diriv in this folder") }
        let iv = Array(data)
        lock.lock()
        iv_cache[dir] = iv
        lock.unlock()
        return iv
    }

    func _02011_list(_ dir: String) async throws -> [vault_entry] {
        let iv = try await _02010_iv(dir)
        let items = try await store._03001_list(dir)
        var out: [vault_entry] = []
        for item in items {
            let raw = item.name
            if raw == vault_session.iv_name || (dir.isEmpty && raw == vault_session.config_name) { continue }
            if raw.hasPrefix("gocryptfs.longname.") {
                if raw.hasSuffix(".name") { continue }
                guard let full = try? await store._03002_read(_02000_join(dir, raw + ".name")),
                      let encrypted = String(data: full, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let name = keys._01057_decrypt_name(encrypted, iv: iv) else { continue }
                out.append(vault_entry(name: name, is_dir: item.is_dir, size: item.is_dir ? 0 : keys.content._01042_clear_size(item.size),
                                       node: _02000_join(dir, raw), long: true))
                continue
            }
            if raw.hasPrefix("gocryptfs.") || raw.hasPrefix(".") { continue }
            guard let name = keys._01057_decrypt_name(raw, iv: iv) else { continue }
            out.append(vault_entry(name: name, is_dir: item.is_dir, size: item.is_dir ? 0 : keys.content._01042_clear_size(item.size),
                                   node: _02000_join(dir, raw), long: false))
        }
        return out.sorted {
            if $0.is_dir != $1.is_dir { return $0.is_dir }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func _02012_node(_ name: String, in dir: String) async throws -> (node: String, long_body: String?) {
        let clean = name.precomposedStringWithCanonicalMapping
        let encrypted = try keys._01056_encrypt_name(clean, iv: try await _02010_iv(dir))
        if encrypted.utf8.count > keys.long_name_max {
            guard keys.long_names else { throw vault_error.name("name too long for this vault") }
            return (_02000_join(dir, keys._01058_long_name(encrypted)), encrypted)
        }
        return (_02000_join(dir, encrypted), nil)
    }

    func _02013_exists(_ name: String, in dir: String) async throws -> Bool {
        try await store._03009_exists(try await _02012_node(name, in: dir).node)
    }

    func _02014_unique(_ name: String, in dir: String) async throws -> String {
        if !(try await _02013_exists(name, in: dir)) { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        for i in 1..<1000 {
            let candidate = ext.isEmpty ? "\(stem) \(i)" : "\(stem) \(i).\(ext)"
            if !(try await _02013_exists(candidate, in: dir)) { return candidate }
        }
        throw vault_error.name("too many files named \(name)")
    }

    func _02020_make_dir(_ name: String, in dir: String) async throws {
        let target = try await _02012_node(name, in: dir)
        if try await store._03009_exists(target.node) { throw vault_error.name("\(name) already exists") }
        if let body = target.long_body {
            try await store._03003_write(target.node + ".name", Data(body.utf8))
        }
        try await store._03006_make_dir(target.node)
        try await store._03003_write(_02000_join(target.node, vault_session.iv_name), Data(_01000_random(16)))
    }

    func _02021_import(_ local: URL, name: String, in dir: String) async throws -> String {
        let final_name = try await _02014_unique(name, in: dir)
        let target = try await _02012_node(final_name, in: dir)
        let sealed = FileManager.default.temporaryDirectory.appendingPathComponent("seal-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sealed) }
        let content = keys.content
        try await Task.detached(priority: .userInitiated) {
            try content._01049_file(from: local, to: sealed, encrypt: true)
        }.value
        if let body = target.long_body {
            try await store._03003_write(target.node + ".name", Data(body.utf8))
        }
        try await store._03005_put(target.node, from: sealed)
        return final_name
    }

    func _02022_export(_ entry: vault_entry, into folder: URL) async throws -> URL {
        let sealed = folder.appendingPathComponent("sealed-" + UUID().uuidString)
        let clear_dir = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: clear_dir, withIntermediateDirectories: true)
        let clear = clear_dir.appendingPathComponent(entry.name)
        defer { try? FileManager.default.removeItem(at: sealed) }
        try await store._03004_fetch(entry.node, to: sealed)
        let content = keys.content
        try await Task.detached(priority: .userInitiated) {
            try content._01049_file(from: sealed, to: clear, encrypt: false)
        }.value
        return clear
    }

    func _02023_delete(_ entry: vault_entry) async throws {
        try await store._03007_remove(entry.node, is_dir: entry.is_dir)
        if entry.long {
            try? await store._03007_remove(entry.node + ".name", is_dir: false)
        }
        lock.lock()
        iv_cache = iv_cache.filter { !($0.key == entry.node || $0.key.hasPrefix(entry.node + "/")) }
        lock.unlock()
    }

    func _02024_rename(_ entry: vault_entry, to name: String, in dir: String) async throws {
        if name == entry.name { return }
        let target = try await _02012_node(name, in: dir)
        if try await store._03009_exists(target.node) { throw vault_error.name("\(name) already exists") }
        if let body = target.long_body {
            try await store._03003_write(target.node + ".name", Data(body.utf8))
        }
        try await store._03008_move(entry.node, target.node, is_dir: entry.is_dir)
        if entry.long {
            try? await store._03007_remove(entry.node + ".name", is_dir: false)
        }
        lock.lock()
        iv_cache = iv_cache.filter { !($0.key == entry.node || $0.key.hasPrefix(entry.node + "/")) }
        lock.unlock()
    }
}
