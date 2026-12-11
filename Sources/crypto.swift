import Foundation
#if canImport(CryptoKit)
import CryptoKit
import CommonCrypto
#else
import Crypto
import _CryptoExtras
#endif

enum vault_error: Error, LocalizedError {
    case bad_password
    case bad_vault(String)
    case bad_data(String)
    case store(String)
    case name(String)

    var errorDescription: String? {
        switch self {
        case .bad_password: return "wrong password"
        case .bad_vault(let text): return "vault: " + text
        case .bad_data(let text): return "data: " + text
        case .store(let text): return "storage: " + text
        case .name(let text): return "name: " + text
        }
    }
}

func _01000_random(_ count: Int) -> [UInt8] {
    var generator = SystemRandomNumberGenerator()
    return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
}

final class aes_block: @unchecked Sendable {
    #if canImport(CommonCrypto)
    private var enc_ref: CCCryptorRef?
    private var dec_ref: CCCryptorRef?
    private let lock = NSLock()

    init(key: [UInt8]) {
        CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                        key, key.count, nil, &enc_ref)
        CCCryptorCreate(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                        key, key.count, nil, &dec_ref)
    }

    deinit {
        CCCryptorRelease(enc_ref)
        CCCryptorRelease(dec_ref)
    }

    func _01001_encrypt(_ block: [UInt8]) -> [UInt8] {
        lock.lock(); defer { lock.unlock() }
        var out = [UInt8](repeating: 0, count: 16)
        var moved = 0
        CCCryptorUpdate(enc_ref, block, 16, &out, 16, &moved)
        return out
    }

    func _01002_decrypt(_ block: [UInt8]) -> [UInt8] {
        lock.lock(); defer { lock.unlock() }
        var out = [UInt8](repeating: 0, count: 16)
        var moved = 0
        CCCryptorUpdate(dec_ref, block, 16, &out, 16, &moved)
        return out
    }
    #else
    private let key: SymmetricKey

    init(key: [UInt8]) { self.key = SymmetricKey(data: key) }

    func _01001_encrypt(_ block: [UInt8]) -> [UInt8] {
        var out = block
        try! AES.permute(&out, key: key)
        return out
    }

    func _01002_decrypt(_ block: [UInt8]) -> [UInt8] {
        var out = block
        try! AES.inversePermute(&out, key: key)
        return out
    }
    #endif
}

enum eme {
    static func _01010_double(_ b: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        out[0] = b[0] &<< 1
        if b[15] >= 128 { out[0] ^= 135 }
        for j in 1..<16 {
            out[j] = b[j] &<< 1
            if b[j - 1] >= 128 { out[j] &+= 1 }
        }
        return out
    }

    static func _01011_xor(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        var out = a
        for i in 0..<16 { out[i] ^= b[i] }
        return out
    }

    static func _01012_transform(_ cipher: aes_block, tweak: [UInt8], _ input: [UInt8], encrypt: Bool) -> [UInt8] {
        let m = input.count / 16
        precondition(tweak.count == 16 && input.count % 16 == 0 && m > 0 && m <= 128)
        let step: ([UInt8]) -> [UInt8] = encrypt ? cipher._01001_encrypt : cipher._01002_decrypt
        var table: [[UInt8]] = []
        var l = cipher._01001_encrypt([UInt8](repeating: 0, count: 16))
        for _ in 0..<m {
            l = _01010_double(l)
            table.append(l)
        }
        var c: [[UInt8]] = (0..<m).map { j in
            step(_01011_xor(Array(input[(j * 16)..<(j * 16 + 16)]), table[j]))
        }
        var mp = _01011_xor(c[0], tweak)
        for j in 1..<m { mp = _01011_xor(mp, c[j]) }
        let mc = step(mp)
        var mix = _01011_xor(mp, mc)
        for j in 1..<m {
            mix = _01010_double(mix)
            c[j] = _01011_xor(c[j], mix)
        }
        var ccc1 = _01011_xor(mc, tweak)
        for j in 1..<m { ccc1 = _01011_xor(ccc1, c[j]) }
        c[0] = ccc1
        var out: [UInt8] = []
        for j in 0..<m { out += _01011_xor(step(c[j]), table[j]) }
        return out
    }
}

enum scrypt {
    static func _01020_pbkdf2(_ password: [UInt8], _ salt: [UInt8], _ length: Int) -> [UInt8] {
        let key = SymmetricKey(data: password)
        var out: [UInt8] = []
        var index: UInt32 = 1
        while out.count < length {
            var mac = HMAC<SHA256>(key: key)
            mac.update(data: salt)
            mac.update(data: codec._01034_be32(index))
            out += Array(mac.finalize())
            index += 1
        }
        return Array(out[0..<length])
    }

    @inline(__always)
    static func _01021_rotl(_ a: UInt32, _ b: UInt32) -> UInt32 { (a << b) | (a >> (32 - b)) }

    static func _01022_salsa8(_ s: UnsafeMutablePointer<UInt32>, _ w: UnsafeMutablePointer<UInt32>) {
        for i in 0..<16 { w[i] = s[i] }
        for _ in 0..<4 {
            w[4] ^= _01021_rotl(w[0] &+ w[12], 7); w[8] ^= _01021_rotl(w[4] &+ w[0], 9)
            w[12] ^= _01021_rotl(w[8] &+ w[4], 13); w[0] ^= _01021_rotl(w[12] &+ w[8], 18)
            w[9] ^= _01021_rotl(w[5] &+ w[1], 7); w[13] ^= _01021_rotl(w[9] &+ w[5], 9)
            w[1] ^= _01021_rotl(w[13] &+ w[9], 13); w[5] ^= _01021_rotl(w[1] &+ w[13], 18)
            w[14] ^= _01021_rotl(w[10] &+ w[6], 7); w[2] ^= _01021_rotl(w[14] &+ w[10], 9)
            w[6] ^= _01021_rotl(w[2] &+ w[14], 13); w[10] ^= _01021_rotl(w[6] &+ w[2], 18)
            w[3] ^= _01021_rotl(w[15] &+ w[11], 7); w[7] ^= _01021_rotl(w[3] &+ w[15], 9)
            w[11] ^= _01021_rotl(w[7] &+ w[3], 13); w[15] ^= _01021_rotl(w[11] &+ w[7], 18)
            w[1] ^= _01021_rotl(w[0] &+ w[3], 7); w[2] ^= _01021_rotl(w[1] &+ w[0], 9)
            w[3] ^= _01021_rotl(w[2] &+ w[1], 13); w[0] ^= _01021_rotl(w[3] &+ w[2], 18)
            w[6] ^= _01021_rotl(w[5] &+ w[4], 7); w[7] ^= _01021_rotl(w[6] &+ w[5], 9)
            w[4] ^= _01021_rotl(w[7] &+ w[6], 13); w[5] ^= _01021_rotl(w[4] &+ w[7], 18)
            w[11] ^= _01021_rotl(w[10] &+ w[9], 7); w[8] ^= _01021_rotl(w[11] &+ w[10], 9)
            w[9] ^= _01021_rotl(w[8] &+ w[11], 13); w[10] ^= _01021_rotl(w[9] &+ w[8], 18)
            w[12] ^= _01021_rotl(w[15] &+ w[14], 7); w[13] ^= _01021_rotl(w[12] &+ w[15], 9)
            w[14] ^= _01021_rotl(w[13] &+ w[12], 13); w[15] ^= _01021_rotl(w[14] &+ w[13], 18)
        }
        for i in 0..<16 { s[i] = s[i] &+ w[i] }
    }

    static func _01023_block_mix(_ b: UnsafeMutablePointer<UInt32>, _ y: UnsafeMutablePointer<UInt32>,
                                 _ x: UnsafeMutablePointer<UInt32>, _ w: UnsafeMutablePointer<UInt32>, _ r: Int) {
        x.update(from: b + (2 * r - 1) * 16, count: 16)
        for i in 0..<(2 * r) {
            for k in 0..<16 { x[k] ^= b[i * 16 + k] }
            _01022_salsa8(x, w)
            let dest = (i % 2 == 0) ? (i / 2) * 16 : (r + i / 2) * 16
            (y + dest).update(from: x, count: 16)
        }
    }

    static func _01024_derive(password: [UInt8], salt: [UInt8], n: Int, r: Int, p: Int, length: Int) throws -> [UInt8] {
        guard n > 1, n & (n - 1) == 0, r > 0, p > 0, n <= 1 << 20, r <= 32, p <= 16 else {
            throw vault_error.bad_vault("unsupported scrypt settings")
        }
        let words = 32 * r
        var b = _01020_pbkdf2(password, salt, p * 128 * r)
        let v = UnsafeMutablePointer<UInt32>.allocate(capacity: words * n)
        let x = UnsafeMutablePointer<UInt32>.allocate(capacity: words)
        let y = UnsafeMutablePointer<UInt32>.allocate(capacity: words)
        let t = UnsafeMutablePointer<UInt32>.allocate(capacity: 16)
        let w = UnsafeMutablePointer<UInt32>.allocate(capacity: 16)
        defer {
            v.update(repeating: 0, count: words * n)
            x.update(repeating: 0, count: words)
            y.update(repeating: 0, count: words)
            v.deallocate(); x.deallocate(); y.deallocate(); t.deallocate(); w.deallocate()
        }
        for block in 0..<p {
            let base = block * 128 * r
            for k in 0..<words {
                let o = base + k * 4
                x[k] = UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
            }
            for i in 0..<n {
                (v + i * words).update(from: x, count: words)
                _01023_block_mix(x, y, t, w, r)
                x.update(from: y, count: words)
            }
            for _ in 0..<n {
                let j = Int(x[(2 * r - 1) * 16] & UInt32(n - 1))
                let row = v + j * words
                for k in 0..<words { x[k] ^= row[k] }
                _01023_block_mix(x, y, t, w, r)
                x.update(from: y, count: words)
            }
            for k in 0..<words {
                let o = base + k * 4
                b[o] = UInt8(x[k] & 0xFF)
                b[o + 1] = UInt8((x[k] >> 8) & 0xFF)
                b[o + 2] = UInt8((x[k] >> 16) & 0xFF)
                b[o + 3] = UInt8(x[k] >> 24)
            }
        }
        return _01020_pbkdf2(password, b, length)
    }
}

enum codec {
    static func _01030_b64(_ bytes: [UInt8]) -> String { Data(bytes).base64EncodedString() }

    static func _01031_b64url(_ bytes: [UInt8], padded: Bool) -> String {
        var s = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        if !padded { s = s.replacingOccurrences(of: "=", with: "") }
        return s
    }

    static func _01032_unb64url(_ text: String, padded: Bool) -> [UInt8]? {
        if text.contains("+") || text.contains("/") { return nil }
        if !padded && text.contains("=") { return nil }
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        if !padded { while s.count % 4 != 0 { s += "=" } }
        guard let data = Data(base64Encoded: s) else { return nil }
        return Array(data)
    }

    static func _01033_unb64(_ text: String) -> [UInt8]? {
        Data(base64Encoded: text).map { Array($0) }
    }

    static func _01034_be32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    static func _01035_be64(_ value: UInt64) -> [UInt8] {
        (0..<8).map { UInt8((value >> UInt64(56 - $0 * 8)) & 0xFF) }
    }
}

struct gcm_blocks: Sendable {
    let key: SymmetricKey
    let nonce_size: Int

    static let clear_block = 4096

    var sealed_block: Int { gcm_blocks.clear_block + nonce_size + 16 }

    func _01040_seal(_ plain: Data, index: UInt64, file_id: [UInt8]) throws -> Data {
        let nonce = _01000_random(nonce_size)
        let box = try AES.GCM.seal(plain, using: key, nonce: AES.GCM.Nonce(data: nonce),
                                   authenticating: codec._01035_be64(index) + file_id)
        return Data(nonce) + box.ciphertext + box.tag
    }

    func _01041_open(_ sealed: Data, index: UInt64, file_id: [UInt8]) throws -> Data {
        guard sealed.count >= nonce_size + 16 else { throw vault_error.bad_data("block \(index) cut short") }
        if sealed.allSatisfy({ $0 == 0 }) {
            return Data(count: sealed.count - nonce_size - 16)
        }
        let bytes = Data(sealed)
        let nonce = bytes.prefix(nonce_size)
        let tag = bytes.suffix(16)
        let body = bytes.subdata(in: nonce_size..<(bytes.count - 16))
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: body, tag: tag)
            return try AES.GCM.open(box, using: key, authenticating: codec._01035_be64(index) + file_id)
        } catch {
            throw vault_error.bad_data("block \(index) is damaged or from another vault")
        }
    }

    func _01042_clear_size(_ sealed: Int64) -> Int64 {
        let body = sealed - 18
        guard body > 0 else { return 0 }
        let full = body / Int64(sealed_block)
        let rest = body % Int64(sealed_block)
        return full * Int64(gcm_blocks.clear_block) + max(0, rest - Int64(nonce_size + 16))
    }

    func _01043_encrypt(read: (Int) throws -> Data, write: (Data) throws -> Void) throws {
        var index: UInt64 = 0
        var file_id: [UInt8] = []
        while true {
            let chunk = try read(gcm_blocks.clear_block)
            if chunk.isEmpty { break }
            if index == 0 {
                file_id = _01000_random(16)
                try write(Data([0, 2] + file_id))
            }
            try write(try _01040_seal(chunk, index: index, file_id: file_id))
            index += 1
            if chunk.count < gcm_blocks.clear_block { break }
        }
    }

    func _01044_decrypt(read: (Int) throws -> Data, write: (Data) throws -> Void) throws {
        let header = try read(18)
        if header.isEmpty { return }
        guard header.count == 18 else { throw vault_error.bad_data("file header cut short") }
        let bytes = Array(header)
        guard bytes[0] == 0, bytes[1] == 2 else { throw vault_error.bad_data("unknown file header version") }
        let file_id = Array(bytes[2..<18])
        var index: UInt64 = 0
        while true {
            let chunk = try read(sealed_block)
            if chunk.isEmpty { break }
            try write(try _01041_open(chunk, index: index, file_id: file_id))
            index += 1
            if chunk.count < sealed_block { break }
        }
    }

    static func _01045_reader(_ data: Data) -> (Int) throws -> Data {
        var offset = 0
        return { count in
            let end = min(data.count, offset + count)
            let part = data.subdata(in: (data.startIndex + offset)..<(data.startIndex + end))
            offset = end
            return part
        }
    }

    static func _01046_reader(_ handle: FileHandle) -> (Int) throws -> Data {
        return { count in
            var out = Data()
            while out.count < count {
                guard let part = try handle.read(upToCount: count - out.count), !part.isEmpty else { break }
                out.append(part)
            }
            return out
        }
    }

    func _01047_encrypt_data(_ data: Data) throws -> Data {
        var out = Data()
        try _01043_encrypt(read: gcm_blocks._01045_reader(data), write: { out.append($0) })
        return out
    }

    func _01048_decrypt_data(_ data: Data) throws -> Data {
        var out = Data()
        try _01044_decrypt(read: gcm_blocks._01045_reader(data), write: { out.append($0) })
        return out
    }

    func _01049_file(from src: URL, to dst: URL, encrypt: Bool) throws {
        let input = try FileHandle(forReadingFrom: src)
        defer { try? input.close() }
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let output = try FileHandle(forWritingTo: dst)
        defer { try? output.close() }
        let read = gcm_blocks._01046_reader(input)
        let write: (Data) throws -> Void = { try output.write(contentsOf: $0) }
        if encrypt {
            try _01043_encrypt(read: read, write: write)
        } else {
            try _01044_decrypt(read: read, write: write)
        }
    }
}

struct vault_keys: Sendable {
    let content: gcm_blocks
    let names: aes_block
    let raw64: Bool
    let long_names: Bool
    let long_name_max: Int

    static let flags_default = ["HKDF", "GCMIV128", "DirIV", "EMENames", "LongNames", "Raw64"]
    static let flags_known: Set<String> = ["HKDF", "GCMIV128", "DirIV", "EMENames", "LongNames", "Raw64", "PlaintextNames", "AESSIV", "FIDO2", "XChaCha20Poly1305"]

    static func _01050_hkdf(_ key: [UInt8], _ info: String) -> [UInt8] {
        let out = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: Data(),
                                         info: Data(info.utf8), outputByteCount: 32)
        return out.withUnsafeBytes { Array($0) }
    }

    static func _01051_password(_ password: String) -> [UInt8] {
        Array(password.utf8)
    }

    static func _01052_make(master: [UInt8], flags: Set<String>, long_name_max: Int) -> vault_keys {
        let hkdf = flags.contains("HKDF")
        let content_key = hkdf ? _01050_hkdf(master, "AES-GCM file content encryption") : master
        let name_key = hkdf ? _01050_hkdf(master, "EME filename encryption") : master
        return vault_keys(content: gcm_blocks(key: SymmetricKey(data: content_key), nonce_size: flags.contains("GCMIV128") ? 16 : 12),
                          names: aes_block(key: name_key),
                          raw64: flags.contains("Raw64"),
                          long_names: flags.contains("LongNames"),
                          long_name_max: long_name_max)
    }

    static func _01053_key_box(_ kek: [UInt8], hkdf: Bool, iv128: Bool) -> gcm_blocks {
        let key = hkdf ? _01050_hkdf(kek, "AES-GCM file content encryption") : kek
        return gcm_blocks(key: SymmetricKey(data: key), nonce_size: iv128 ? 16 : 12)
    }

    static func _01054_create(password: String) throws -> (config: String, keys: vault_keys) {
        let master = _01000_random(32)
        let salt = _01000_random(32)
        let kek = try scrypt._01024_derive(password: _01051_password(password), salt: salt, n: 65536, r: 8, p: 1, length: 32)
        let sealed = try _01053_key_box(kek, hkdf: true, iv128: true)._01040_seal(Data(master), index: 0, file_id: [])
        let flags = flags_default.map { "\t\t\"\($0)\"" }.joined(separator: ",\n")
        let config = """
        {
        \t"Creator": "m8k-vault 1.0",
        \t"EncryptedKey": "\(codec._01030_b64(Array(sealed)))",
        \t"ScryptObject": {
        \t\t"Salt": "\(codec._01030_b64(salt))",
        \t\t"N": 65536,
        \t\t"R": 8,
        \t\t"P": 1,
        \t\t"KeyLen": 32
        \t},
        \t"Version": 2,
        \t"FeatureFlags": [
        \(flags)
        \t]
        }

        """
        return (config, _01052_make(master: master, flags: Set(flags_default), long_name_max: 255))
    }

    static func _01055_unlock(config: Data, password: String) throws -> vault_keys {
        guard let root = try? JSONSerialization.jsonObject(with: config) as? [String: Any],
              let encrypted = (root["EncryptedKey"] as? String).flatMap(codec._01033_unb64),
              let scrypt_object = root["ScryptObject"] as? [String: Any],
              let salt = (scrypt_object["Salt"] as? String).flatMap(codec._01033_unb64),
              let n = scrypt_object["N"] as? Int,
              let r = scrypt_object["R"] as? Int,
              let p = scrypt_object["P"] as? Int,
              let key_length = scrypt_object["KeyLen"] as? Int
        else { throw vault_error.bad_vault("gocryptfs.conf is not readable") }
        guard (root["Version"] as? Int) == 2 else { throw vault_error.bad_vault("only gocryptfs config version 2 is supported") }
        let flags = Set(root["FeatureFlags"] as? [String] ?? [])
        if let unknown = flags.subtracting(flags_known).first { throw vault_error.bad_vault("unknown feature \(unknown)") }
        for missing in ["DirIV", "EMENames"] where !flags.contains(missing) {
            throw vault_error.bad_vault("vaults without \(missing) are not supported")
        }
        for unsupported in ["PlaintextNames", "AESSIV", "FIDO2", "XChaCha20Poly1305"] where flags.contains(unsupported) {
            throw vault_error.bad_vault("\(unsupported) vaults are not supported")
        }
        guard key_length == 32 else { throw vault_error.bad_vault("unsupported key length") }
        let kek = try scrypt._01024_derive(password: _01051_password(password), salt: salt, n: n, r: r, p: p, length: 32)
        let box = _01053_key_box(kek, hkdf: flags.contains("HKDF"), iv128: flags.contains("GCMIV128"))
        let master: Data
        do {
            master = try box._01041_open(Data(encrypted), index: 0, file_id: [])
        } catch {
            throw vault_error.bad_password
        }
        guard master.count == 32 else { throw vault_error.bad_vault("bad master key") }
        let long_max = root["LongNameMax"] as? Int ?? 255
        return _01052_make(master: Array(master), flags: flags, long_name_max: long_max > 0 ? long_max : 255)
    }

    func _01056_encrypt_name(_ name: String, iv: [UInt8]) throws -> String {
        let bytes = Array(name.utf8)
        guard !bytes.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw vault_error.name("\"\(name)\" is not a valid name")
        }
        let pad = 16 - bytes.count % 16
        let padded = bytes + [UInt8](repeating: UInt8(pad), count: pad)
        guard padded.count <= 2048 else { throw vault_error.name("name too long") }
        let sealed = eme._01012_transform(names, tweak: iv, padded, encrypt: true)
        return codec._01031_b64url(sealed, padded: !raw64)
    }

    func _01057_decrypt_name(_ encrypted: String, iv: [UInt8]) -> String? {
        guard let bytes = codec._01032_unb64url(encrypted, padded: !raw64), !bytes.isEmpty, bytes.count % 16 == 0,
              bytes.count <= 2048 else { return nil }
        let plain = eme._01012_transform(names, tweak: iv, bytes, encrypt: false)
        guard let pad = plain.last, pad >= 1, pad <= 16, Int(pad) <= plain.count,
              plain.suffix(Int(pad)).allSatisfy({ $0 == pad }) else { return nil }
        let name = String(decoding: plain.dropLast(Int(pad)), as: UTF8.self)
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return nil }
        return name
    }

    func _01058_long_name(_ encrypted: String) -> String {
        let hash = Array(SHA256.hash(data: Array(encrypted.utf8)))
        return "gocryptfs.longname." + codec._01031_b64url(hash, padded: !raw64)
    }
}
