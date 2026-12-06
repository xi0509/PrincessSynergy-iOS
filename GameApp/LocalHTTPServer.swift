//
//  LocalHTTPServer.swift
//  进程内只读 HTTP 服务（127.0.0.1），用于给 WKWebView 提供游戏资源。
//  - 只接受回环地址连接
//  - 支持 GET / HEAD（含 Range，音频拖动/预加载需要）
//  - 额外提供 /__save/<name> 的 GET/POST/HEAD/DELETE，用于存档镜像到文件（可选）
//

import Foundation
import Network

final class LocalHTTPServer {

    enum StartError: LocalizedError {
        case listenerFailed(String)
        case noPort
        var errorDescription: String? {
            switch self {
            case .listenerFailed(let msg): return "本机 HTTP 服务启动失败：\(msg)"
            case .noPort: return "本机 HTTP 服务未获得端口"
            }
        }
    }

    private let queue = DispatchQueue(label: "com.local.princesssynergy.http", qos: .userInitiated)
    private let root: URL
    private let saveRoot: URL
    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private(set) var isRunning = false
    private var startFailure: String?

    init(root: URL, saveRoot: URL) {
        self.root = root.standardizedFileURL
        self.saveRoot = saveRoot.standardizedFileURL
    }

    var baseURL: URL? {
        guard port > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/")
    }

    // MARK: - 启动 / 停止

    func start() throws {
        guard !isRunning else { return }
        try? FileManager.default.createDirectory(at: saveRoot, withIntermediateDirectories: true)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 30
        tcp.enableKeepalive = false

        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        params.includePeerToPeer = false

        let listener = try NWListener(using: params, on: .any)
        self.listener = listener

        let semaphore = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if let p = listener.port?.rawValue {
                    self?.port = p
                }
                semaphore.signal()
            case .failed(let error):
                self?.startFailure = error.localizedDescription
                semaphore.signal()
            case .cancelled:
                semaphore.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)

        if semaphore.wait(timeout: .now() + 5) == .timedOut {
            listener.cancel()
            throw StartError.listenerFailed("等待端口超时")
        }
        if let failure = startFailure, port == 0 {
            listener.cancel()
            throw StartError.listenerFailed(failure)
        }
        guard port > 0 else {
            listener.cancel()
            throw StartError.noPort
        }
        isRunning = true
        NSLog("[PS] HTTP 服务已启动 http://127.0.0.1:\(port)  root=\(root.path)")
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        port = 0
    }

    // MARK: - 连接

    private func accept(_ connection: NWConnection) {
        guard isLoopback(connection.endpoint) else {
            NSLog("[PS] 拒绝非本机连接：\(connection.endpoint)")
            connection.cancel()
            return
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { connection.cancel(); return }
            if error != nil {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data = data, !data.isEmpty {
                accumulated.append(data)
            }
            if accumulated.count > 2 * 1024 * 1024 {
                connection.cancel()
                return
            }
            if let parsed = HTTPRequest.parse(accumulated) {
                let leftover = accumulated.subdata(in: parsed.consumed..<accumulated.count)
                let request = parsed.request
                let response = self.route(request)
                self.send(response, for: request, on: connection) {
                    if request.keepAlive {
                        self.receive(on: connection, buffer: leftover)
                    } else {
                        connection.cancel()
                    }
                }
            } else if isComplete {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: accumulated)
            }
        }
    }

    private func send(_ response: HTTPResponse, for request: HTTPRequest, on connection: NWConnection, completion: @escaping () -> Void) {
        let payload = response.serialized(close: !request.keepAlive, headOnly: request.method == "HEAD")
        // isComplete 必须为 false：true 会半关闭发送方向，keep-alive 复用的连接上第二次响应就发不出去
        connection.send(content: payload, contentContext: .defaultMessage, isComplete: false, completion: .contentProcessed { _ in
            completion()
        })
    }

    // MARK: - 路由

    private func route(_ request: HTTPRequest) -> HTTPResponse {
        let path = request.path

        if path == "/__ping" || path == "/__save/__ping" {
            return HTTPResponse(status: 200, body: Data("ok".utf8), contentType: "text/plain; charset=utf-8")
        }
        if path == "/__save/__list" {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: saveRoot.path)) ?? []
            let payload = (try? JSONSerialization.data(withJSONObject: names.sorted(), options: [])) ?? Data("[]".utf8)
            return HTTPResponse(status: 200, body: payload, contentType: "application/json; charset=utf-8")
        }
        if path.hasPrefix("/__save/") {
            return handleSave(request, name: String(path.dropFirst("/__save/".count)))
        }
        return handleStatic(request, path: path)
    }

    // MARK: 存档镜像

    private func handleSave(_ request: HTTPRequest, name: String) -> HTTPResponse {
        guard isValidSaveName(name) else {
            return HTTPResponse(status: 400, body: Data("bad name".utf8), contentType: "text/plain")
        }
        let fileURL = saveRoot.appendingPathComponent(name)
        switch request.method {
        case "GET":
            guard let data = try? Data(contentsOf: fileURL) else {
                return HTTPResponse(status: 404, body: Data(), contentType: "text/plain")
            }
            return HTTPResponse(status: 200, body: data, contentType: "text/plain; charset=utf-8")
        case "HEAD":
            let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            return HTTPResponse(status: size > 0 ? 200 : 404, body: Data(),
                                contentType: "text/plain", contentLength: size)
        case "POST", "PUT":
            do {
                try FileManager.default.createDirectory(at: saveRoot, withIntermediateDirectories: true)
                let tmp = saveRoot.appendingPathComponent(".tmp-\(UUID().uuidString)")
                try request.body.write(to: tmp, options: .atomic)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try? FileManager.default.removeItem(at: fileURL)
                }
                try FileManager.default.moveItem(at: tmp, to: fileURL)
                return HTTPResponse(status: 200, body: Data("ok".utf8), contentType: "text/plain")
            } catch {
                return HTTPResponse(status: 500, body: Data("\(error)".utf8), contentType: "text/plain")
            }
        case "DELETE":
            try? FileManager.default.removeItem(at: fileURL)
            return HTTPResponse(status: 200, body: Data("ok".utf8), contentType: "text/plain")
        default:
            return HTTPResponse(status: 405, body: Data(), contentType: "text/plain")
        }
    }

    private func isValidSaveName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128, name != "__list", name != "__ping" else { return false }
        guard !name.contains("/"), !name.contains("\\"), !name.contains("..") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // MARK: 静态资源

    private func handleStatic(_ request: HTTPRequest, path: String) -> HTTPResponse {
        guard request.method == "GET" || request.method == "HEAD" else {
            return HTTPResponse(status: 405, body: Data(), contentType: "text/plain")
        }
        var relative = path
        if relative.hasPrefix("/") { relative.removeFirst() }
        guard let decoded = HTTPResponse.safeRelativePath(relative) else {
            return HTTPResponse(status: 403, body: Data(), contentType: "text/plain")
        }
        var fileURL = decoded.isEmpty ? root.appendingPathComponent("index.html") : root.appendingPathComponent(decoded)

        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory) {
            // iOS 的 APFS 区分大小写。素材里若存在 "AI_talk.moc3" 这种与磁盘上 "Ai_talk.moc3"
            // 大小写不一致的引用，在 Windows 上正常、在真机上必然 404（Live2D 就会抛
            // "null is not an object (mocBytes.byteLength)"）。这里逐段做一次大小写无关回退。
            guard let resolved = Self.resolveCaseInsensitive(root: root, relative: decoded) else {
                return notFound(decoded)
            }
            fileURL = resolved
            _ = FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory)
        }
        if isDirectory.boolValue {
            let indexURL = fileURL.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: indexURL.path) {
                fileURL = indexURL
            } else if let resolved = Self.resolveCaseInsensitive(root: fileURL, relative: "index.html") {
                fileURL = resolved
            } else {
                return notFound(decoded)
            }
        }

        let ext = fileURL.pathExtension.lowercased()
        let contentType = HTTPResponse.mimeType(for: ext)
        var headers: [String: String] = [:]
        headers["Accept-Ranges"] = "bytes"
        headers["Access-Control-Allow-Origin"] = "*"
        if HTTPResponse.isImmutable(ext) {
            headers["Cache-Control"] = "public, max-age=31536000, immutable"
        } else {
            headers["Cache-Control"] = "no-cache"
        }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.intValue else {
            return notFound(decoded)
        }

        if let rangeHeader = request.headers["range"], let range = HTTPResponse.parseRange(rangeHeader, size: fileSize) {
            let length = range.upperBound - range.lowerBound
            var body = Data()
            if request.method == "GET" {
                body = (try? HTTPResponse.readRange(fileURL, range: range)) ?? Data()
            }
            headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(fileSize)"
            return HTTPResponse(status: 206, headers: headers, body: body, contentType: contentType,
                                contentLength: length, headOnly: request.method == "HEAD", contentLengthOverride: length)
        }

        var body = Data()
        if request.method == "GET" {
            body = (try? Data(contentsOf: fileURL, options: .mappedIfSafe)) ?? Data()
            if body.isEmpty && fileSize > 0 {
                // mmap 失败时退化为普通读取
                body = (try? Data(contentsOf: fileURL)) ?? Data()
            }
        }
        return HTTPResponse(status: 200, headers: headers, body: body, contentType: contentType,
                            contentLength: fileSize, headOnly: request.method == "HEAD")
    }

    private func notFound(_ path: String) -> HTTPResponse {
        let html = "<!doctype html><meta charset=\"utf-8\"><title>404</title><body style=\"background:#000;color:#f66;font:16px -apple-system\">404 \(path)</body>"
        return HTTPResponse(status: 404, body: Data(html.utf8), contentType: "text/html; charset=utf-8")
    }

    /// 逐段解析路径，允许与磁盘条目大小写不一致（iOS 文件系统区分大小写，素材里存在
    /// `AI_talk.moc3` 引用 `Ai_talk.moc3` 这类问题，PC 上不报错，真机上 404）。
    static func resolveCaseInsensitive(root: URL, relative: String) -> URL? {
        var current = root
        for component in relative.split(separator: "/", omittingEmptySubsequences: true) {
            let name = String(component)
            let direct = current.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: direct.path) {
                current = direct
                continue
            }
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: current.path),
                  let match = entries.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
                return nil
            }
            current = current.appendingPathComponent(match)
        }
        return FileManager.default.fileExists(atPath: current.path) ? current : nil
    }

    // MARK: - 工具

    private func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return true }
        switch host {
        case .ipv4(let address):
            let bytes = [UInt8](address.rawValue)
            return bytes.count == 4 && bytes[0] == 127
        case .ipv6(let address):
            let bytes = [UInt8](address.rawValue)
            if bytes.count == 16, bytes[0...14].allSatisfy({ $0 == 0 }), bytes[15] == 1 { return true }
            // ::ffff:127.0.0.1
            if bytes.count == 16, bytes[10] == 0xFF, bytes[11] == 0xFF, bytes[12] == 127 { return true }
            return false
        case .name:
            return true
        @unknown default:
            return true
        }
    }
}

// MARK: - 请求 / 响应

struct HTTPRequest {
    let method: String
    let target: String
    let version: String
    let headers: [String: String]
    let body: Data

    var path: String {
        if let index = target.firstIndex(of: "?") { return String(target[target.startIndex..<index]) }
        return target
    }

    var keepAlive: Bool {
        if let connection = headers["connection"]?.lowercased() {
            return connection.contains("keep-alive")
        }
        return version == "HTTP/1.1"
    }

    static func parse(_ data: Data) -> (request: HTTPRequest, consumed: Int)? {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = data.subdata(in: 0..<separator.lowerBound)
        guard let headerText = String(data: headerData, encoding: .isoLatin1) else { return nil }
        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        let version = parts.count >= 3 ? String(parts[2]) : "HTTP/1.1"

        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = separator.upperBound
        guard data.count - bodyStart >= contentLength else { return nil }
        let body = contentLength > 0 ? data.subdata(in: bodyStart..<(bodyStart + contentLength)) : Data()
        let request = HTTPRequest(method: method, target: target, version: version, headers: headers, body: body)
        return (request, bodyStart + contentLength)
    }
}

struct HTTPResponse {
    var status: Int
    var headers: [String: String] = [:]
    var body: Data = Data()
    var contentType: String = "application/octet-stream"
    var contentLength: Int = 0
    var headOnly: Bool = false
    var contentLengthOverride: Int? = nil

    init(status: Int, headers: [String: String] = [:], body: Data, contentType: String,
         contentLength: Int = 0, headOnly: Bool = false, contentLengthOverride: Int? = nil) {
        self.status = status
        self.headers = headers
        self.body = body
        self.contentType = contentType
        self.contentLength = contentLength
        self.headOnly = headOnly
        self.contentLengthOverride = contentLengthOverride
    }

    private var reason: String {
        switch status {
        case 200: return "OK"
        case 206: return "Partial Content"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 500: return "Internal Server Error"
        default: return "Unknown"
        }
    }

    func serialized(close: Bool, headOnly: Bool) -> Data {
        let length = contentLengthOverride ?? contentLength
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(max(length, body.count))\r\n"
        for (key, value) in headers {
            head += "\(key): \(value)\r\n"
        }
        head += "Connection: \(close ? "close" : "keep-alive")\r\n"
        head += "\r\n"
        var data = Data(head.utf8)
        if !headOnly {
            data.append(body)
        }
        return data
    }

    /// 容错百分号解码：只解 `%XX`，其余 `%` 原样保留。
    /// 游戏资源里有 `Player%(6).png` 这种名字，`removingPercentEncoding` 会整体返回 nil。
    static func percentDecode(_ string: String) -> String {
        let bytes = Array(string.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x25, index + 2 < bytes.count,
               let high = hexValue(bytes[index + 1]),
               let low = hexValue(bytes[index + 2]) {
                output.append(high << 4 | low)
                index += 3
                continue
            }
            output.append(byte)
            index += 1
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }

    /// 把 URL 路径变成安全的相对路径；含 `..` / `.` 分量或反斜杠时返回 nil。
    static func safeRelativePath(_ raw: String) -> String? {
        let decoded = percentDecode(raw)
        if decoded.contains("\\") || decoded.contains("\0") { return nil }
        var parts: [String] = []
        for part in decoded.split(separator: "/", omittingEmptySubsequences: true) {
            if part == ".." || part == "." { return nil }
            parts.append(String(part))
        }
        return parts.joined(separator: "/")
    }

    static func parseRange(_ header: String, size: Int) -> Range<Int>? {        guard size > 0 else { return nil }
        let trimmed = header.lowercased()
        guard trimmed.hasPrefix("bytes=") else { return nil }
        let spec = String(trimmed.dropFirst("bytes=".count)).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            // bytes=-500 尾部
            guard let suffix = Int(parts[1]), suffix > 0 else { return nil }
            let start = max(0, size - suffix)
            return start..<size
        }
        guard let start = Int(parts[0]), start < size else { return nil }
        let end: Int
        if parts[1].isEmpty {
            end = size
        } else {
            guard let value = Int(parts[1]) else { return nil }
            end = min(size, value + 1)
        }
        guard end > start else { return nil }
        return start..<end
    }

    static func readRange(_ url: URL, range: Range<Int>) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let data = try handle.read(upToCount: range.count) ?? Data()
        return data
    }

    /// 二进制资源在一次会话里不会变，放心长缓存；脚本/样式/JSON 保持 no-cache 便于改完热重载。
    static func isImmutable(_ ext: String) -> Bool {
        switch ext {
        case "html", "htm", "js", "mjs", "json", "css", "txt":
            return false
        default:
            return true
        }
    }

    static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "txt", "atlas", "fnt", "xml": return "text/plain; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "mp3": return "audio/mpeg"
        case "m4a", "aac": return "audio/mp4"
        case "mp4": return "video/mp4"
        case "ogg", "oga": return "audio/ogg"
        case "wav": return "audio/wav"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "ttc": return "font/collection"
        case "wasm": return "application/wasm"
        default: return "application/octet-stream"
        }
    }
}
