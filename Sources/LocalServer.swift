import Foundation
import Darwin

/// 极小的本地 HTTP 服务：把 App 资源用 http://127.0.0.1:port 提供出来。
/// 为什么不直接 file:// —— WKWebView 里 file:// 页面画进 canvas 会被判“跨域污染”，
/// toDataURL 直接抛异常，套框（core.js）就废了。走 http 之后同源，一切正常。
/// 用 POSIX socket 绑 127.0.0.1，避免 Network.framework 在真机上监听 0.0.0.0 被系统拦掉。
final class LocalServer {
    static let shared = LocalServer()
    private var listenFD: Int32 = -1
    private var stopped = false
    private(set) var port: UInt16 = 0
    private(set) var lastError = ""

    func start() -> UInt16 {
        if listenFD >= 0 && port > 0 { return port }
        stopped = false
        lastError = ""

        /* 优先固定端口：WKWebView 的 localStorage 按“协议+主机+端口”隔离，
           端口每次启动都变会导致设置、边框、店铺档案全部丢失；固定端口才能跨启动保存。 */
        let wantPorts: [UInt16] = [39765, 0]
        for want in wantPorts {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd < 0 { lastError = "socket 失败 \(errno)"; continue }

            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = want.bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

            let bindRes = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if bindRes != 0 {
                lastError = "bind 失败 \(errno)"
                close(fd)
                continue
            }

            if listen(fd, 32) != 0 {
                lastError = "listen 失败 \(errno)"
                close(fd)
                continue
            }

            var actual = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let nameRes = withUnsafeMutablePointer(to: &actual) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(fd, $0, &len)
                }
            }
            if nameRes != 0 || actual.sin_port == 0 {
                lastError = "getsockname 失败 \(errno)"
                close(fd)
                continue
            }

            listenFD = fd
            port = UInt16(bigEndian: actual.sin_port)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.acceptLoop(fd)
            }
            return port
        }
        return 0
    }

    private func acceptLoop(_ fd: Int32) {
        while !stopped {
            var caddr = sockaddr_in()
            var clen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &caddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(fd, $0, &clen)
                }
            }
            if cfd < 0 {
                if errno == EINTR { continue }
                usleep(20000)
                continue
            }
            var one: Int32 = 1
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            /* 2.2.1：相册缩略图一张要几十毫秒，串行处理会让网格一片空白；每个连接丢到并发队列里各管各的 */
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handle(cfd)
            }
        }
    }

    private func handle(_ cfd: Int32) {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = buf.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return recv(cfd, base, raw.count - 1, 0)
        }
        guard n > 0 else { close(cfd); return }
        let req = String(decoding: buf[0..<n], as: UTF8.self)
        var path = "/"
        if let first = req.split(separator: "\r\n").first {
            let parts = first.split(separator: " ")
            if parts.count >= 2 { path = String(parts[1]) }
        }
        if let qi = path.firstIndex(of: "?") { path = String(path[..<qi]) }
        if path == "/" { path = "/app.html" }
        var body = Data("not found".utf8)
        var code = "404 Not Found"
        var ctype = "text/plain; charset=utf-8"
        if path.hasPrefix("/pick/") {
            /* 2.1.2 原生选图桥：App 把选好的照片/压缩包写到 tmp/iosPick（或 iosPickZip），页面用同源地址读回来 */
            let rawName = String(path.dropFirst(6))
            let name = rawName.removingPercentEncoding ?? rawName
            if !name.isEmpty, !name.contains("/"), !name.contains(".."), !name.contains("\\") {
                let fm = FileManager.default
                let d1 = fm.temporaryDirectory.appendingPathComponent("iosPick", isDirectory: true).appendingPathComponent(name)
                let d2 = fm.temporaryDirectory.appendingPathComponent("iosPickZip", isDirectory: true).appendingPathComponent(name)
                if let d = try? Data(contentsOf: d1) {
                    body = d; code = "200 OK"; ctype = LocalServer.mime(name)
                } else if let d = try? Data(contentsOf: d2) {
                    body = d; code = "200 OK"; ctype = LocalServer.mime(name)
                }
            }
        } else if path.hasPrefix("/ph/") {
            /* 2.2.1 应用内相册网格：/ph/t/<id> 缩略图（340px）、/ph/f/<id> 原图（≤1600px）
               id 是 PHAsset.localIdentifier（里面有 /），页面用 encodeURIComponent 编过，这里解回来 */
            let rest = String(path.dropFirst(4))
            if rest.hasPrefix("t/") || rest.hasPrefix("f/") {
                let full = rest.hasPrefix("f/")
                let rawId = String(rest.dropFirst(2))
                let pid = rawId.removingPercentEncoding ?? rawId
                if let d = PhotoLib.shared.imageData(id: pid, full: full) {
                    body = d
                    code = "200 OK"
                    ctype = "image/jpeg"
                }
            }
        } else if path.hasPrefix("/fs/") {
            /* 本地存档图：Documents 下的文件通过同源 http 给界面显示（Canvas 不跨域） */
            let rawRel = String(path.dropFirst(4))
            let rel = rawRel.removingPercentEncoding ?? rawRel
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL
            let full = docs.appendingPathComponent(rel).standardizedFileURL
            if full.path.hasPrefix(docs.path + "/"), let d = try? Data(contentsOf: full) {
                body = d
                code = "200 OK"
                ctype = LocalServer.mime(full.lastPathComponent)
            }
        } else {
            let name = path.hasPrefix("/") ? String(path.dropFirst()) : path
            let ns = name as NSString
            if let u = Bundle.main.url(forResource: ns.deletingPathExtension, withExtension: ns.pathExtension),
               let d = try? Data(contentsOf: u) {
                body = d
                code = "200 OK"
                ctype = LocalServer.mime(name)
            }
        }
        let head = "HTTP/1.1 \(code)\r\nContent-Type: \(ctype)\r\nContent-Length: \(body.count)\r\n" +
            "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        var resp = Data(head.utf8)
        resp.append(body)

        resp.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            while sent < resp.count {
                let r = send(cfd, base + sent, resp.count - sent, 0)
                if r <= 0 { break }
                sent += r
            }
        }
        close(cfd)
    }

    static func mime(_ n: String) -> String {
        let e = (n as NSString).pathExtension.lowercased()
        switch e {
        case "html": return "text/html; charset=utf-8"
        case "js": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "json": return "application/json; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}