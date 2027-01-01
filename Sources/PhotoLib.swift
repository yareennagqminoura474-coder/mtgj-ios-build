import Foundation
import Photos
import UIKit
import CryptoKit

/// iOS 2.2.1：应用内相册网格的数据源（跟安卓的 phList / phFull 对齐）。
/// 之前 iOS 没有「相册列表」桥，批量配图只能弹系统选图器（PHPicker）：
/// 看不到「第几个商品」，也不是应用内那个相册网格，按钮点了流程跟安卓完全不一样。
/// 这里用 Photos 框架读最近照片 → 推一份 [{id, ms, name, t, full}] 给页面；
/// 缩略图 / 原图走本机 LocalServer 的 /ph/t/<id>、/ph/f/<id>，按需生成并缓存在 Caches/phCache。
final class PhotoLib {
    static let shared = PhotoLib()

    private let lock = NSLock()
    private var items: [[String: Any]] = []       // 最新在前
    private var itemsJson = "[]"
    private var perm = 0                          // 1 = 还没给「读取照片」权限 / 被拒绝
    private var limited = 0                       // 1 = 只允许了部分照片（Limited Access）
    private var lastScan: TimeInterval = 0
    private var lastAsk: TimeInterval = 0
    private var scanning = false
    private var scanAgain = false
    private var asking = false
    private var pushedSig = ""
    // 2.2.2：扫完一次相册 +1（自动抓图存完：等它涨了说明新图已经进列表，再关拼多多窗口回去）；busyScan＝正在扫
    private var scanGenCount = 0
    var scanGen: Int {
        lock.lock(); defer { lock.unlock() }
        return scanGenCount
    }
    var busyScan: Bool {
        lock.lock(); defer { lock.unlock() }
        return scanning
    }

    var port: UInt16 = 0
    /// 原生把最新列表推给页面：json（__IOS_PH）、perm（1=要授权）、limited（1=部分授权）
    var onPush: ((String, Int, Int) -> Void)?

    private let thumbSize: CGFloat = 340
    private let fullSize: CGFloat = 1600

    private var cacheDir: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("phCache", isDirectory: true)
        if !fm.fileExists(atPath: d.path) { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
        return d
    }

    private func keyOf(_ id: String) -> String {
        let h = SHA256.hash(data: Data(id.utf8))
        return h.map { String(format: "%02x", $0) }.joined()
    }

    private func urlFor(kind: String, id: String, ms: Double) -> String {
        let allow = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let enc = id.addingPercentEncoding(withAllowedCharacters: allow) ?? id
        return "http://127.0.0.1:\(port)/ph/\(kind)/\(enc)?v=\(Int(ms))"
    }

    /// 页面来要相册（phList）时调：看权限 → 没问过就问 → 扫相册 → 有变化推给页面
    func ask(force: Bool) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        if !force && (now - lastAsk) < 1.2 { lock.unlock(); return }
        lastAsk = now
        lock.unlock()

        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if st == .notDetermined {
            lock.lock()
            if asking { lock.unlock(); return }
            asking = true
            lock.unlock()
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
                guard let s = self else { return }
                s.lock.lock()
                s.asking = false
                s.lock.unlock()
                s.scan(force: true, warm: true)
            }
            return
        }
        if st == .denied || st == .restricted {
            lock.lock()
            let changed = (perm != 1)
            perm = 1
            limited = 0
            lock.unlock()
            if changed || force { pushToJS() }
            return
        }
        scan(force: force, warm: true)
    }

    /// 读相册列表（后台线程），完了推给页面
    func scan(force: Bool, warm: Bool) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        if scanning { scanAgain = true; lock.unlock(); return }
        if !force && lastScan > 0 && (now - lastScan) < 2.0 { lock.unlock(); return }
        scanning = true
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let s = self else { return }
            let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if st == .denied || st == .restricted {
                s.lock.lock()
                s.perm = 1
                s.limited = 0
                s.items = []
                s.itemsJson = "[]"
                s.scanning = false
                s.lastScan = Date().timeIntervalSince1970
                s.scanGenCount += 1
                s.lock.unlock()
                s.pushToJS()
                return
            }
            let opts = PHFetchOptions()
            opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            opts.includeHiddenAssets = false
            opts.includeAllBurstAssets = false
            opts.fetchLimit = 2000
            let res = PHAsset.fetchAssets(with: .image, options: opts)
            var list: [[String: Any]] = []
            list.reserveCapacity(min(res.count, 2000))
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd_HHmmss"
            res.enumerateObjects { asset, idx, _ in
                if idx >= 2000 { return }
                let dt = asset.creationDate ?? asset.modificationDate ?? Date()
                let ms = ((asset.creationDate ?? asset.modificationDate ?? Date()).timeIntervalSince1970 * 1000).rounded()
                let id = asset.localIdentifier
                let nm = "IMG_" + df.string(from: dt) + "_\(idx).jpg"
                var o: [String: Any] = ["id": id, "ms": ms, "name": nm]
                o["t"] = s.urlFor(kind: "t", id: id, ms: ms)
                o["full"] = s.urlFor(kind: "f", id: id, ms: ms)
                list.append(o)
            }
            var json = "[]"
            if let d = try? JSONSerialization.data(withJSONObject: list, options: []), let j = String(data: d, encoding: .utf8) {
                json = j
            }
            var lim = 0
            if #available(iOS 14.0, *) { if st == .limited { lim = 1 } }
            s.lock.lock()
            s.perm = 0
            s.limited = lim
            s.items = list
            s.itemsJson = json
            s.scanning = false
            s.lastScan = Date().timeIntervalSince1970
            s.scanGenCount += 1
            let ag = s.scanAgain
            s.scanAgain = false
            s.lock.unlock()
            s.pushToJS()
            if warm { s.prefetchThumbs(90) }
            if ag { s.scan(force: true, warm: warm) }
        }
    }

    /// 只有内容真变了（或强制）才推 —— 不然会跟 loadPh 的自动重试死循环
    private func pushToJS(force: Bool = false) {
        lock.lock()
        let firstId = (items.first?["id"] as? String) ?? ""
        let firstMs = (items.first?["ms"] as? Double) ?? 0
        let sig = "\(perm)|\(limited)|\(items.count)|\(firstId)|\(Int(firstMs))"
        if sig == pushedSig && !force { lock.unlock(); return }
        pushedSig = sig
        let json = itemsJson
        let p = perm
        let l = limited
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onPush?(json, p, l)
        }
    }

    /// 后台先把最前面几张缩略图做好，网格一出来不用等
    func prefetchThumbs(_ n: Int) {
        lock.lock()
        let arr = Array(items.prefix(n))
        lock.unlock()
        if arr.isEmpty { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let s = self else { return }
            for o in arr {
                if let id = o["id"] as? String {
                    _ = s.imageData(id: id, full: false)
                }
            }
        }
    }

    /// 「部分照片」权限：弹系统「选择更多照片」界面；系统面板关掉没有回调，隔一会扫一次看有没有新增
    func presentLimited(from vc: UIViewController) {
        if #available(iOS 14.0, *) {
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: vc)
            var n = 0
            let t = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] tm in
                n += 1
                if n > 60 { tm.invalidate(); return }
                self?.scan(force: true, warm: true)
            }
            RunLoop.main.add(t, forMode: .common)
        }
    }

    /// 给 LocalServer 用：某张照片的缩略图（full=false，340px）或原图（full=true，≤1600px）
    /// 同步走 PHImageManager（isSynchronous），生成后写到 Caches/phCache/<sha256>.jpg
    func imageData(id: String, full: Bool) -> Data? {
        let pid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if pid.isEmpty { return nil }
        let fm = FileManager.default
        let f = cacheDir.appendingPathComponent((full ? "f_" : "t_") + keyOf(pid) + ".jpg")
        if let d = try? Data(contentsOf: f), d.count > 300, UIImage(data: d) != nil { return d }
        try? fm.removeItem(at: f)   /* 缓存坏了（写到一半/解不出图）：删掉，下面从相册重新解一张 */
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [pid], options: nil)
        guard let a = assets.firstObject else { return nil }
        let opt = PHImageRequestOptions()
        opt.isSynchronous = true
        opt.deliveryMode = .highQualityFormat
        opt.resizeMode = .fast
        opt.isNetworkAccessAllowed = false
        let side = full ? fullSize : thumbSize
        var got: UIImage?
        PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: opt) { img, _ in
            if let im = img { got = im }
        }
        guard let im = got else { return nil }
        guard let d = im.jpegData(compressionQuality: full ? 0.92 : 0.8) else { return nil }
        try? d.write(to: f, options: .atomic)
        return d
    }
}