import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

struct local_store: vault_store {
    let base: URL

    func _03100_url(_ path: String) -> URL {
        path.isEmpty ? base : base.appendingPathComponent(path)
    }

    func _03101_reading<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        #if os(iOS)
        var failure: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &failure) { real in
            result = Result { try body(real) }
        }
        if let failure { throw failure }
        guard let result else { throw vault_error.store("could not read \(url.lastPathComponent)") }
        return try result.get()
        #else
        return try body(url)
        #endif
    }

    func _03102_writing(_ url: URL, _ body: (URL) throws -> Void) throws {
        #if os(iOS)
        var failure: NSError?
        var inner: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { real in
            do { try body(real) } catch { inner = error }
        }
        if let failure { throw failure }
        if let inner { throw inner }
        #else
        try body(url)
        #endif
    }

    func _03001_list(_ path: String) async throws -> [store_item] {
        let dir = _03100_url(path)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)
        var out: [store_item] = []
        for url in urls {
            var name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(".icloud".count))
                #if os(iOS)
                try? FileManager.default.startDownloadingUbiquitousItem(at: dir.appendingPathComponent(name))
                #endif
                out.append(store_item(name: name, is_dir: false, size: 0))
                continue
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            out.append(store_item(name: name, is_dir: values?.isDirectory ?? false, size: Int64(values?.fileSize ?? 0)))
        }
        return out
    }

    func _03002_read(_ path: String) async throws -> Data {
        try _03101_reading(_03100_url(path)) { try Data(contentsOf: $0) }
    }

    func _03003_write(_ path: String, _ data: Data) async throws {
        try _03102_writing(_03100_url(path)) { try data.write(to: $0, options: .atomic) }
    }

    func _03004_fetch(_ path: String, to local: URL) async throws {
        try _03101_reading(_03100_url(path)) { try FileManager.default.copyItem(at: $0, to: local) }
    }

    func _03005_put(_ path: String, from local: URL) async throws {
        try _03102_writing(_03100_url(path)) { real in
            if FileManager.default.fileExists(atPath: real.path) {
                _ = try FileManager.default.replaceItemAt(real, withItemAt: local)
            } else {
                try FileManager.default.copyItem(at: local, to: real)
            }
        }
    }

    func _03006_make_dir(_ path: String) async throws {
        try FileManager.default.createDirectory(at: _03100_url(path), withIntermediateDirectories: true)
    }

    func _03007_remove(_ path: String, is_dir: Bool) async throws {
        try _03102_writing(_03100_url(path)) { try FileManager.default.removeItem(at: $0) }
    }

    func _03008_move(_ from: String, _ to: String, is_dir: Bool) async throws {
        try FileManager.default.moveItem(at: _03100_url(from), to: _03100_url(to))
    }

    func _03009_exists(_ path: String) async throws -> Bool {
        let url = _03100_url(path)
        if FileManager.default.fileExists(atPath: url.path) { return true }
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        return FileManager.default.fileExists(atPath: placeholder.path)
    }
}

struct webdav_store: vault_store {
    let base: URL
    let user: String
    let password: String

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func _03200_url(_ path: String, dir: Bool = false) -> URL {
        var url = base
        for part in path.split(separator: "/") { url.appendPathComponent(String(part)) }
        if dir {
            var text = url.absoluteString
            if !text.hasSuffix("/") { text += "/" }
            return URL(string: text) ?? url
        }
        return url
    }

    func _03201_request(_ url: URL, _ method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if !user.isEmpty || !password.isEmpty {
            let token = Data((user + ":" + password).utf8).base64EncodedString()
            request.setValue("Basic " + token, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    func _03202_check(_ response: URLResponse, _ what: String, allow: Set<Int> = []) throws -> Int {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(code) || allow.contains(code) { return code }
        switch code {
        case 401: throw vault_error.store("server says wrong user or password")
        case 403: throw vault_error.store("server refused \(what)")
        case 404: throw vault_error.store("not found on server: \(what)")
        default: throw vault_error.store("server answered \(code) for \(what)")
        }
    }

    func _03203_send(_ request: URLRequest, body: Data? = nil) async throws -> (Data, URLResponse) {
        if let body {
            return try await webdav_store.session.upload(for: request, from: body)
        }
        return try await webdav_store.session.data(for: request)
    }

    func _03001_list(_ path: String) async throws -> [store_item] {
        let url = _03200_url(path, dir: true)
        var request = _03201_request(url, "PROPFIND")
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let body = Data(#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>"#.utf8)
        let (data, response) = try await _03203_send(request, body: body)
        _ = try _03202_check(response, "folder listing")
        let parser = propfind_parser()
        let xml = XMLParser(data: data)
        xml.shouldProcessNamespaces = true
        xml.delegate = parser
        guard xml.parse() else { throw vault_error.store("could not read the folder listing") }
        let own = url.path.removingPercentEncoding.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 } ?? url.path
        var out: [store_item] = []
        for item in parser.items {
            let raw = item.href.hasPrefix("http") ? (URL(string: item.href)?.path ?? item.href) : item.href
            var decoded = raw.removingPercentEncoding ?? raw
            if decoded.hasSuffix("/") { decoded.removeLast() }
            if decoded == own || decoded.isEmpty { continue }
            let name = (decoded as NSString).lastPathComponent
            if name.isEmpty { continue }
            out.append(store_item(name: name, is_dir: item.collection, size: item.size))
        }
        return out
    }

    func _03002_read(_ path: String) async throws -> Data {
        let (data, response) = try await _03203_send(_03201_request(_03200_url(path), "GET"))
        _ = try _03202_check(response, path)
        return data
    }

    func _03003_write(_ path: String, _ data: Data) async throws {
        let (_, response) = try await _03203_send(_03201_request(_03200_url(path), "PUT"), body: data)
        _ = try _03202_check(response, "upload")
    }

    func _03004_fetch(_ path: String, to local: URL) async throws {
        let (temp, response) = try await webdav_store.session.download(for: _03201_request(_03200_url(path), "GET"))
        _ = try _03202_check(response, path)
        try FileManager.default.moveItem(at: temp, to: local)
    }

    func _03005_put(_ path: String, from local: URL) async throws {
        let (_, response) = try await webdav_store.session.upload(for: _03201_request(_03200_url(path), "PUT"), fromFile: local)
        _ = try _03202_check(response, "upload")
    }

    func _03006_make_dir(_ path: String) async throws {
        var current = ""
        let parts = path.split(separator: "/").map(String.init)
        if parts.isEmpty {
            let (_, response) = try await _03203_send(_03201_request(_03200_url("", dir: true), "MKCOL"))
            _ = try _03202_check(response, "new folder", allow: [301, 405])
            return
        }
        for part in parts {
            current = _02000_join(current, part)
            let (_, response) = try await _03203_send(_03201_request(_03200_url(current, dir: true), "MKCOL"))
            _ = try _03202_check(response, "new folder", allow: [301, 405])
        }
    }

    func _03007_remove(_ path: String, is_dir: Bool) async throws {
        let (_, response) = try await _03203_send(_03201_request(_03200_url(path, dir: is_dir), "DELETE"))
        _ = try _03202_check(response, "delete", allow: [404])
    }

    func _03008_move(_ from: String, _ to: String, is_dir: Bool) async throws {
        var request = _03201_request(_03200_url(from, dir: is_dir), "MOVE")
        request.setValue(_03200_url(to, dir: is_dir).absoluteString, forHTTPHeaderField: "Destination")
        request.setValue("F", forHTTPHeaderField: "Overwrite")
        let (_, response) = try await _03203_send(request)
        _ = try _03202_check(response, "rename")
    }

    func _03009_exists(_ path: String) async throws -> Bool {
        var request = _03201_request(_03200_url(path), "PROPFIND")
        request.setValue("0", forHTTPHeaderField: "Depth")
        let (_, response) = try await _03203_send(request)
        let code = try _03202_check(response, path, allow: [404])
        return code != 404
    }
}

final class propfind_parser: NSObject, XMLParserDelegate {
    struct item {
        var href = ""
        var collection = false
        var size: Int64 = 0
    }

    var items: [item] = []
    private var current: item?
    private var text = ""
    private var in_type = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        switch name {
        case "response": current = item()
        case "resourcetype": in_type = true
        case "collection": if in_type { current?.collection = true }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href": if current?.href.isEmpty == true { current?.href = value }
        case "getcontentlength": current?.size = Int64(value) ?? 0
        case "resourcetype": in_type = false
        case "response":
            if let current { items.append(current) }
            current = nil
        default: break
        }
        text = ""
    }
}
