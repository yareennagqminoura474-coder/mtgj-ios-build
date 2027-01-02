import UIKit
import WebKit
import Security
import CryptoKit
import Photos
import PhotosUI
import UniformTypeIdentifiers

class MainViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {

    static let VER = "iOS 2.3.13 · ① 商品页默认筛选改成「售卖中 + 主图未上传」；② 整套筛选条件（搜索/状态/分类/实库/主图状态/详情图状态）会按店铺记住：退出、切后台自动刷新或重开 App 后自动恢复，不用再重新选；③「一键还原筛选」回到默认 售卖中 + 主图未上传；④ 选图界面「范围选」所有入口默认关闭（要范围连选再手动点开）；⑤ 从详情页/单品进去选图也补回「取消选图」按钮（一键清掉当前已勾选的图，原来只有批量配图里有）；⑥ 从详情页/单品进去选图的「取消选图」挪到底部固定操作栏（撤销/重做旁边），往下滑选照片也一直看得见"
    static let DEFAULT_POI = "34939036"
    static let API_PAGE = "https://yiyao.meituan.com/main/frame"
    static let LOGIN_PAGE = "https://waimaie.meituan.com/new_fe/login_gw#/login"
    /* 淘宝闪购（原饿了么新零售）商家后台：搬运店铺用，藏在第三个 WKWebView 里跑官方 mtop SDK */
    static let ELE_HOME = "https://nr.ele.me/app/eleme-nr-bfe-newretail/common-next#/pc/storeCommodityManagementPc/"
    static let ELE_UPLOAD = "https://item.kunlun.alibaba-inc.com/pic/upload"
    static let UA_PC = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    // 2.2.0 拼多多网页版（内置浏览器）用 iPhone 的 Safari UA，拼多多才会给手机版网页
    static let UA_MOB = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    // 用户实测：iPad 上用 QQ 浏览器切「iPad UA」才能进商家后台；Android/桌面 UA 都会落到无权限页
    static let UA = "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    static let ACC_PUB_N = "AKlT8wl1lKFxjG99d0T7u3KNJxM9PVC6fOcsTuolRA/6L/LGg15/+23jAEIqNwo0hoKZRZNZGkULUG21RmaYm+U6HrpQh5fgKAXSWdUj3TXd8KAvqYiXkRmS8F2RL3o8qV9BXY7YZ5+SQHgTf2RQpxVqc0hOgi8drnBBhCX5RT8bd33pmbBHjOn8pBBum2dM/mJ3Dmzso02Pjby2KfQ5gn/jUFZY/apCjxkKAv3VqCydmV4xt4fphAwZ5G2eb6FBBqyzRytCjWVwU/hlqUnOdCKcoYHz3NXGN1CPaBaAxxmNZ85M4PetAh1o34HhCJRBhS28I8g46mwNb28OnzjDcLE="
    static let ACC_PUB_E = "AQAB"
    static let ACC_DEFAULT_SERVER = "https://124.221.18.143"

    static let supportJS = """
    window.MTGJ2 = { res: function (kind, a, ok, payload) {
        try { window.webkit.messageHandlers.mtgj2.postMessage({ kind: kind, ok: ok, payload: payload == null ? '' : String(payload) }); } catch (e) { }
    } };
    window.__iosRun = function (kind, fn, argsJson) {
        try {
            var args = JSON.parse(argsJson || '[]');
            Promise.resolve(window.__MT[fn].apply(null, args)).then(function (r) {
                MTGJ2.res(kind, '', '1', JSON.stringify(r === undefined ? null : r));
            }).catch(function (e) { MTGJ2.res(kind, '', '0', String((e && e.message) || e)); });
        } catch (e) { MTGJ2.res(kind, '', '0', String((e && e.message) || e)); }
    };
    """

    var wv1: WKWebView!
    var wv2: WKWebView!
    var wvE: WKWebView!
    var eleBar: UIView!
    var eleTitle: UILabel!
    var eleShowing = false
    var eleLastUrl = ""
    // ---- 2.2.0 拼多多网页版：内置浏览器 + 页面里浮「一键存主图+详情图」按钮 ----
    var wvP: WKWebView!
    var pddBar: UIView!
    var pddTitle: UILabel!
    var pddShowing = false
    var pddSavedTotal = 0
    var pddSavedMain = 0
    var pddSavedDetail = 0
    // ---- 2.2.2 自动抓图：剪贴板读到拼多多链接 → 自动开商品页 → 自动采图 → 存完自动回来 ----
    var pddAutoCrawl = false      // 这次打开是「自动抓」模式（抓完/失败自动关掉拼多多窗口回去）
    var pddAutoTries = 0          // 商品页还没出来时重试几次
    var pddAutoLoading = false    // 正在等页面出商品页/自动采图已启动（期间别重复触发）
    var loginBar: UIView!
    var loginTitle: UILabel!
    var toastLabel: UILabel?
    // ---- iOS 18.4+ 自绘选图（替代系统 WKFileUploadPanel：在「照片图库」里选完会卡住/丢图）----
    var pickCompletion: (([URL]?) -> Void)?
    var pickKindHint = "image"
    var pickReqId = ""   // 2.1.2 原生选图桥：JS 传来的请求号，选完原样带回
    var pickPhotoItems: [NSItemProvider] = []
    var pickDoneURLs: [URL] = []
    var pickTotal = 0
    var pickFailCount = 0
    var pickSeq = 0
    var pickTempDir: URL?

    var apiReady = false
    var probeOk = false
    var probeTry = 0
    var loginShowing = false
    var poiFixTried = false
    var errorReloadCount = 0
    var errorReloadPending = false
    var lastCsv: URL?
    var statusTimer: Timer?
    var localPort: UInt16 = 0
    private var accURLSession: URLSession?
    private var accCloudURLSession: URLSession?

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.97, alpha: 1)
        localPort = LocalServer.shared.start()
        ensureBackupDirs()
        migrateBackups()
        buildWebViews()
        buildLoginBar()
        buildEleBar()
        buildPddBar()
        // 2.2.1 应用内相册网格：原生扫相册 → 把最近照片列表推给页面（window.__IOS_PH）
        PhotoLib.shared.port = localPort
        PhotoLib.shared.onPush = { [weak self] json, perm, limited in
            guard let s = self else { return }
            let js = "window.__IOS_PH=\(s.jsStr(json));window.__IOS_PH_PERM=\(perm);window.__IOS_PH_LIMITED=\(limited);" +
                "window.__phPerm&&window.__phPerm(1);window.__iosPhUi&&window.__iosPhUi();"
            s.js1(js)
        }
        if localPort > 0, let u = URL(string: "http://127.0.0.1:\(localPort)/app.html") {
            wv1.load(URLRequest(url: u))
        } else {
            toast("本地服务没起来：\(LocalServer.shared.lastError)")
        }
        wv2.load(URLRequest(url: URL(string: MainViewController.API_PAGE)!))
        if let eu = URL(string: MainViewController.ELE_HOME) { wvE.load(URLRequest(url: eu)) }
        NotificationCenter.default.addObserver(self, selector: #selector(onResume),
                                               name: Notification.Name("MTGJResume"), object: nil)
        statusTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.pushState()
        }
    }

    @objc func onResume() {
        wv1.evaluateJavaScript("window.__resume && window.__resume();", completionHandler: nil)
        PhotoLib.shared.ask(force: true)
        pushState()
        pushAccToJS()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        wv1.frame = view.bounds
        if loginShowing {
            wv2.frame = CGRect(x: 0, y: 52, width: view.bounds.width, height: view.bounds.height - 52)
        } else {
            wv2.frame = view.bounds
        }
        loginBar.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 52)
        eleBar.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 52)
        if eleShowing {
            wvE.frame = CGRect(x: 0, y: 52, width: view.bounds.width, height: view.bounds.height - 52)
        } else {
            wvE.frame = view.bounds
        }
        pddBar.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 52)
        if pddShowing {
            wvP.frame = CGRect(x: 0, y: 52, width: view.bounds.width, height: view.bounds.height - 52)
        } else {
            wvP.frame = view.bounds
        }
    }

    // MARK: - 界面

    func buildWebViews() {
        let c1 = WKWebViewConfiguration()
        let uc1 = WKUserContentController()
        uc1.add(self, name: "mtgj")
        uc1.addUserScript(WKUserScript(source: preludeJS(), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let ios = loadAsset("ios.js") {
            uc1.addUserScript(WKUserScript(source: ios, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        c1.userContentController = uc1
        wv1 = WKWebView(frame: view.bounds, configuration: c1)
        wv1.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv1.backgroundColor = UIColor(white: 0.97, alpha: 1)
        wv1.uiDelegate = self
        view.addSubview(wv1)

        let c2 = WKWebViewConfiguration()
        let uc2 = WKUserContentController()
        uc2.add(self, name: "mtgj2")
        let uaJS = """
        (function(){try{
        var ua = \(jsStr(MainViewController.UA));
        Object.defineProperty(navigator,'userAgent',{get:function(){return ua;},configurable:true});
        Object.defineProperty(navigator,'platform',{get:function(){return 'iPad';},configurable:true});
        Object.defineProperty(navigator,'vendor',{get:function(){return 'Apple Computer, Inc.';},configurable:true});
        }catch(e){}})();
        """
        uc2.addUserScript(WKUserScript(source: uaJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c2.userContentController = uc2
        c2.websiteDataStore = WKWebsiteDataStore.default()
        wv2 = WKWebView(frame: UIScreen.main.bounds, configuration: c2)
        wv2.customUserAgent = MainViewController.UA
        wv2.navigationDelegate = self
        wv2.alpha = 0
        view.addSubview(wv2)

        // 第三个 WKWebView：淘宝闪购后台（搬运店铺；平时 alpha=0 藏在 wv1 上面）
        let c3 = WKWebViewConfiguration()
        let uc3 = WKUserContentController()
        uc3.add(self, name: "elej")
        let uaJS3 = """
        (function(){try{
        var ua = \(jsStr(MainViewController.UA_PC));
        Object.defineProperty(navigator,'userAgent',{get:function(){return ua;},configurable:true});
        Object.defineProperty(navigator,'platform',{get:function(){return 'Win32';},configurable:true});
        Object.defineProperty(navigator,'vendor',{get:function(){return 'Google Inc.';},configurable:true});
        }catch(e){}})();
        """
        let elePrelude = """
        window.ELEJ = { res: function (id, ok, payload) {
            try { window.webkit.messageHandlers.elej.postMessage({ id: String(id), ok: String(ok), payload: payload == null ? '' : String(payload) }); } catch (e) { }
        } };
        """
        uc3.addUserScript(WKUserScript(source: uaJS3, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        uc3.addUserScript(WKUserScript(source: elePrelude, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        c3.userContentController = uc3
        c3.websiteDataStore = WKWebsiteDataStore.default()
        wvE = WKWebView(frame: view.bounds, configuration: c3)
        wvE.customUserAgent = MainViewController.UA_PC
        wvE.navigationDelegate = self
        wvE.alpha = 0
        view.insertSubview(wvE, at: 1)

        // 第四个 WKWebView：拼多多网页版（点「拼多多一键存图」时盖到最上面；平时 alpha=0 藏着）
        // 页面里注入 pdd.js：商品页右下角浮「一键存主图+详情图」，点了把图片清单 postMessage 给原生，原生存相册
        let c4 = WKWebViewConfiguration()
        let uc4 = WKUserContentController()
        uc4.add(self, name: "pddj")
        let uaJS4 = """
        (function(){try{
        var ua = \(jsStr(MainViewController.UA_MOB));
        Object.defineProperty(navigator,'userAgent',{get:function(){return ua;},configurable:true});
        }catch(e){}})();
        """
        let pddPrelude = """
        window.PDDJ = { post: function (o) { try { window.webkit.messageHandlers.pddj.postMessage(o); } catch (e) { } } };
        """
        uc4.addUserScript(WKUserScript(source: uaJS4, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        uc4.addUserScript(WKUserScript(source: pddPrelude, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let pj = loadAsset("pdd.js") {
            uc4.addUserScript(WKUserScript(source: pj, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        c4.userContentController = uc4
        c4.websiteDataStore = WKWebsiteDataStore.default()
        wvP = WKWebView(frame: view.bounds, configuration: c4)
        wvP.customUserAgent = MainViewController.UA_MOB
        wvP.navigationDelegate = self
        wvP.uiDelegate = self
        wvP.alpha = 0
        view.insertSubview(wvP, at: 2)
    }

    func buildLoginBar() {
        loginBar = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 52))
        loginBar.backgroundColor = .white
        loginBar.isHidden = true
        loginBar.autoresizingMask = [.flexibleWidth]

        let back = UIButton(type: .system)
        back.setTitle("‹ 返回", for: .normal)
        back.frame = CGRect(x: 10, y: 10, width: 80, height: 34)
        back.addTarget(self, action: #selector(tapBack), for: .touchUpInside)
        loginBar.addSubview(back)

        let ok = UIButton(type: .system)
        ok.setTitle("✓ 登好了", for: .normal)
        ok.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        ok.backgroundColor = UIColor(red: 1, green: 0.36, blue: 0.55, alpha: 1)
        ok.setTitleColor(.white, for: .normal)
        ok.layer.cornerRadius = 8
        ok.frame = CGRect(x: view.bounds.width - 132, y: 9, width: 122, height: 34)
        ok.autoresizingMask = [.flexibleLeftMargin]
        ok.addTarget(self, action: #selector(tapLoginDone), for: .touchUpInside)
        loginBar.addSubview(ok)

        loginTitle = UILabel(frame: CGRect(x: 96, y: 10, width: view.bounds.width - 236, height: 34))
        loginTitle.text = "登录美团商家后台（用你自己的账号）"
        loginTitle.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        loginTitle.textAlignment = .center
        loginTitle.autoresizingMask = [.flexibleWidth]
        loginBar.addSubview(loginTitle)

        view.addSubview(loginBar)
    }

    func buildEleBar() {
        eleBar = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 52))
        eleBar.backgroundColor = .white
        eleBar.isHidden = true
        eleBar.autoresizingMask = [.flexibleWidth]
        let back = UIButton(type: .system)
        back.setTitle("‹ 返回", for: .normal)
        back.frame = CGRect(x: 10, y: 10, width: 80, height: 34)
        back.addTarget(self, action: #selector(tapEleBack), for: .touchUpInside)
        eleBar.addSubview(back)
        let ok = UIButton(type: .system)
        ok.setTitle("✓ 登好了", for: .normal)
        ok.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        ok.backgroundColor = UIColor(red: 1, green: 0.36, blue: 0.55, alpha: 1)
        ok.setTitleColor(.white, for: .normal)
        ok.layer.cornerRadius = 8
        ok.frame = CGRect(x: view.bounds.width - 132, y: 9, width: 122, height: 34)
        ok.autoresizingMask = [.flexibleLeftMargin]
        ok.addTarget(self, action: #selector(tapEleDone), for: .touchUpInside)
        eleBar.addSubview(ok)
        eleTitle = UILabel(frame: CGRect(x: 96, y: 10, width: view.bounds.width - 236, height: 34))
        eleTitle.text = "淘宝闪购（手机号 + 验证码登录）"
        eleTitle.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        eleTitle.textAlignment = .center
        eleTitle.autoresizingMask = [.flexibleWidth]
        eleBar.addSubview(eleTitle)
        view.addSubview(eleBar)
    }

    @objc func tapEleBack() {
        hideEleFrame()
        toast("已回到 App")
    }

    @objc func tapEleDone() {
        hideEleFrame()
        toast("正在检查淘宝闪购登录…")
        js1("window.__eleLoginDone && window.__eleLoginDone()")
    }

    func showEleFrame() {
        eleShowing = true
        eleBar.isHidden = false
        wvE.alpha = 1
        wvE.frame = CGRect(x: 0, y: 52, width: view.bounds.width, height: view.bounds.height - 52)
        view.bringSubviewToFront(wvE)
        view.bringSubviewToFront(eleBar)
    }

    func hideEleFrame() {
        eleShowing = false
        eleBar.isHidden = true
        wvE.alpha = 0
        wvE.frame = view.bounds
    }

    /// 在淘宝闪购窗口里跑一段 JS 表达式，结果经 window.ELEJ.res 回到 wv1 的 window.__eleRes(id, ok, payload)
    func eleRun(id: String, expr: String) {
        let w = "(function(){try{Promise.resolve().then(function(){return (" + expr + ");})"
            + ".then(function(r){window.ELEJ.res(\(jsStr(id)),'1',JSON.stringify(r===undefined?null:r));}"
            + ",function(e){window.ELEJ.res(\(jsStr(id)),'0',JSON.stringify({__err:String(e&&e.message||e)}));});"
            + "}catch(e){window.ELEJ.res(\(jsStr(id)),'0',JSON.stringify({__err:String(e&&e.message||e)}));}})()"
        wvE.evaluateJavaScript(w, completionHandler: nil)
    }

    func eleReply(id: String, ok: String, payloadJson: String) {
        js1("window.__eleRes && window.__eleRes(\(jsStr(id)),\(jsStr(ok)),\(jsStr(payloadJson)))")
    }

    /// 下载一张美团图 → 传到淘宝闪购图床（kunlun，匿名可用），返回 cdn 链接（失败返回空串）；在后台线程调用
    func eleUploadOne(_ src: String) -> String {
        let u = src.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { return "" }
        var cand = [u]
        if u.hasPrefix("http://") { cand.insert("https://" + String(u.dropFirst(7)), at: 0) }
        var data: Data? = nil
        var ct = "image/jpeg"
        for c in cand {
            guard let url = URL(string: c) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 25)
            req.setValue(MainViewController.UA_PC, forHTTPHeaderField: "User-Agent")
            req.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            let sem = DispatchSemaphore(value: 0)
            var got: Data? = nil
            var gotCt = ""
            URLSession.shared.dataTask(with: req) { d, resp, _ in
                if let h = resp as? HTTPURLResponse, h.statusCode == 200, let d = d, !d.isEmpty {
                    got = d
                    gotCt = h.value(forHTTPHeaderField: "Content-Type") ?? ""
                }
                sem.signal()
            }.resume()
            _ = sem.wait(timeout: .now() + 35)
            if let g = got {
                data = g
                if gotCt.contains("image") {
                    var c0 = gotCt.components(separatedBy: ";")[0]
                    if c0.isEmpty { c0 = "image/jpeg" }
                    ct = c0
                }
                break
            }
        }
        guard let imgData = data else { return "" }
        let boundary = "----MTGJELE\(Int(Date().timeIntervalSince1970 * 1000))"
        var body = Data()
        let fname = ct.contains("png") ? "a.png" : "a.jpg"
        let hd = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fname)\"\r\nContent-Type: \(ct)\r\n\r\n"
        if let hdD = hd.data(using: .utf8) { body.append(hdD) }
        body.append(imgData)
        if let tailD = "\r\n--\(boundary)--\r\n".data(using: .utf8) { body.append(tailD) }
        guard let upUrl = URL(string: MainViewController.ELE_UPLOAD) else { return "" }
        var req = URLRequest(url: upUrl, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(MainViewController.UA_PC, forHTTPHeaderField: "User-Agent")
        req.httpBody = body
        let sem = DispatchSemaphore(value: 0)
        var out = ""
        URLSession.shared.dataTask(with: req) { d, _, _ in
            if let d = d, let str = String(data: d, encoding: .utf8),
               let jd = str.data(using: .utf8),
               let o = (try? JSONSerialization.jsonObject(with: jd)) as? [String: Any] {
                if (o["success"] as? Bool) == true, let dd = o["data"] as? String, !dd.isEmpty { out = dd }
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 60)
        return out
    }

    @objc func tapBack() {
        hideLogin()
        toast("已回到 App")
    }

    @objc func tapLoginDone() {
        apiReady = false
        poiFixTried = false
        errorReloadCount = 0
        errorReloadPending = false
        hideLogin()
        toast("正在验证登录…")
        js1("window.__switchStage && window.__switchStage('login','已提交登录，正在验证并读店铺号…')")
        syncAuthCookiesToYiyao { [weak self] in
            guard let s = self else { return }
            s.wv2.load(URLRequest(url: URL(string: MainViewController.API_PAGE)!))
        }
    }

    func syncAuthCookiesToYiyao(_ done: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let names: Set<String> = ["token", "acctId", "wmPoiId", "region_id", "region_version", "bsid", "isChain", "autoAcceptWmPoiList", "logonSuccess", "isFromLogon"]
            let src = cookies.filter { c in
                names.contains(c.name) && (c.domain == "waimaie.meituan.com" || c.domain == ".waimaie.meituan.com")
            }
            if !src.isEmpty {
                for c in src {
                    var p: [HTTPCookiePropertyKey: Any] = [
                        .name: c.name, .value: c.value, .path: "/",
                        .domain: "yiyao.meituan.com", .secure: "TRUE"
                    ]
                    if let e = c.expiresDate { p[.expires] = e }
                    if let nc = HTTPCookie(properties: p) {
                        store.setCookie(nc, completionHandler: nil)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { done() }
            } else {
                DispatchQueue.main.async { done() }
            }
        }
    }

    // MARK: - 登录 / 探活

    func showLogin(load: Bool) {
        loginShowing = true
        loginBar.isHidden = false
        wv2.alpha = 1
        wv2.frame = CGRect(x: 0, y: 52, width: view.bounds.width, height: view.bounds.height - 52)
        view.bringSubviewToFront(wv2)
        view.bringSubviewToFront(loginBar)
        if load { wv2.load(URLRequest(url: URL(string: MainViewController.LOGIN_PAGE)!)) }
    }

    func hideLogin() {
        loginShowing = false
        loginBar.isHidden = true
        wv2.alpha = 0
        wv2.frame = view.bounds
    }

    func probeLogin() {
        probeTry = 0
        doProbe()
    }

    func doProbe() {
        probeTry += 1
        let poi = UserDefaults.standard.string(forKey: "poi") ?? MainViewController.DEFAULT_POI
        runApi(kind: "probe:0", fn: "probe", argsJSON: "[\(jsStr(poi))]")
    }

    func onProbe(ok: Bool, payload: String) {
        probeOk = ok
        if ok {
            probeTry = 0
            errorReloadCount = 0
            errorReloadPending = false
            var poi = ""
            if let d = payload.data(using: .utf8),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                if let s = o["poi"] as? String { poi = s }
                else if let n = o["poi"] as? NSNumber { poi = n.stringValue }
            }
            if !poi.isEmpty {
                UserDefaults.standard.set(poi, forKey: "poi")
            } else {
                poi = UserDefaults.standard.string(forKey: "poi") ?? MainViewController.DEFAULT_POI
            }
            if loginShowing { hideLogin() }
            js1("window.__onLogin && window.__onLogin(1,\(jsStr(poi)))")
            pushState()
            return
        }
        if loginShowing {
            toast("还没验证通过：确认已登录，再点一次「我已完成登录」")
            js1("window.__switchStage && window.__switchStage('login','还没登录：请先在上面登录，再点「我已完成登录」')")
            return
        }
        if probeTry < 3 && apiReady {
            js1("window.__switchStage && window.__switchStage('retry','已登录，正在自动重试读店铺号（第 \(probeTry)/3 次）…')")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                guard let s = self else { return }
                if !s.loginShowing && !s.probeOk { s.doProbe() }
            }
            return
        }
        js1("window.__onLogin && window.__onLogin(0,'')")
        js1("window.__switchStage && window.__switchStage('fail','读不到店铺号：确认已登录后点「重试读店铺号」，或手动填店铺号')")
        toast("后台没连上：\(payload.isEmpty ? "点「重试读店铺号」或重新登录" : payload)")
    }

    func switchAccount() {
        apiReady = false
        probeOk = false
        probeTry = 0
        poiFixTried = false
        errorReloadCount = 0
        errorReloadPending = false
        js1("window.__onLogin && window.__onLogin(0,'')")
        js1("window.__switchStage && window.__switchStage('wait','换账号：正在清旧登录，清完会打开登录页')")
        wv2.evaluateJavaScript("try{localStorage.clear();sessionStorage.clear();}catch(e){}", completionHandler: nil)
        let store = WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { cookies in
            for c in cookies { store.httpCookieStore.delete(c, completionHandler: nil) }
        }
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                         modifiedSince: Date(timeIntervalSince1970: 0)) { [weak self] in
            DispatchQueue.main.async {
                self?.showLogin(load: true)
                self?.toast("已退出原账号，请登录要换的美团账号")
            }
        }
    }

    // MARK: - 2.2.0 拼多多网页版（内置浏览器 + 一键存主图/详情图）

    func buildPddBar() {
        pddBar = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 52))
        pddBar.backgroundColor = .white
        pddBar.isHidden = true
        pddBar.autoresizingMask = [.flexibleWidth]
        let back = UIButton(type: .system)
        back.setTitle("‹ 关闭", for: .normal)
        back.frame = CGRect(x: 10, y: 10, width: 80, height: 34)
        back.addTarget(self, action: #selector(tapPddClose), for: .touchUpInside)
        pddBar.addSubview(back)
        let paste = UIButton(type: .system)
        paste.setTitle("粘贴链接打开", for: .normal)
        paste.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        paste.setTitleColor(UIColor(red: 0.88, green: 0.18, blue: 0.14, alpha: 1), for: .normal)
        paste.backgroundColor = UIColor(red: 1, green: 0.94, blue: 0.93, alpha: 1)
        paste.layer.cornerRadius = 8
        paste.frame = CGRect(x: view.bounds.width - 124, y: 9, width: 114, height: 34)
        paste.autoresizingMask = [.flexibleLeftMargin]
        paste.addTarget(self, action: #selector(tapPddPaste), for: .touchUpInside)
        pddBar.addSubview(paste)
        pddTitle = UILabel(frame: CGRect(x: 96, y: 10, width: view.bounds.width - 236, height: 34))
        pddTitle.text = "拼多多（登录一次以后直接用）"
        pddTitle.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        pddTitle.textAlignment = .center
        pddTitle.autoresizingMask = [.flexibleWidth]
        pddBar.addSubview(pddTitle)
        view.addSubview(pddBar)
    }

    @objc func tapPddClose() { hidePddFrame() }

    @objc func tapPddPaste() {
        let s = UIPasteboard.general.string ?? ""
        let u = MainViewController.extractPddUrl(s)
        if !u.isEmpty, let url = URL(string: u) {
            pddTitle.text = "正在打开…"
            wvP.load(URLRequest(url: url))
        } else {
            toast("剪贴板里没看到拼多多链接（先把商品链接复制下来再点）")
        }
    }

    /// 从一段文字里挑出拼多多链接（yangkeduo / pinduoduo）
    static func extractPddUrl(_ s: String) -> String {
        guard !s.isEmpty, let re = try? NSRegularExpression(pattern: "https?://[^\\s\"'<>，。！？、；：）（【】]+", options: []) else { return "" }
        let ns = s as NSString
        for m in re.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) {
            let link = ns.substring(with: m.range)
            let low = link.lowercased()
            if low.contains("yangkeduo") || low.contains("pinduoduo") { return link }
        }
        return ""
    }

    /// 打开拼多多网页版：raw 是链接（可空）；空时自动读剪贴板里的拼多多链接，没有就开首页
    func openPddBrowser(_ raw: String) {
        var u = MainViewController.extractPddUrl(raw)
        if u.isEmpty, let s = UIPasteboard.general.string { u = MainViewController.extractPddUrl(s) }
        if u.isEmpty { u = "https://mobile.yangkeduo.com/" }
        pddAutoCrawl = false
        showPddFrame(u)
    }

    /// 2.2.2 自动抓图：页面（批量配图 / 加主图 / 加详情图）从剪贴板读到拼多多链接 → 自动开这个商品页 → 自动采图存相册 → 存完自动关窗回去
    func pddAutoStart(_ raw: String) {
        let u = MainViewController.extractPddUrl(raw)
        if u.isEmpty {
            toast("剪贴板里没看到拼多多链接（先复制拼多多商品链接再点）")
            return
        }
        pddAutoCrawl = true
        pddAutoTries = 0
        pddAutoLoading = false
        showPddFrame(u)
        pddTitle?.text = "自动抓拼多多图…（不用操作，抓完自动回去）"
    }

    func showPddFrame(_ u: String) {
        pddShowing = true
        pddSavedTotal = 0; pddSavedMain = 0; pddSavedDetail = 0
        pddBar.isHidden = false
        pddTitle.text = "拼多多（登录一次以后直接用）"
        wvP.alpha = 1
        wvP.frame = CGRect(x: 0, y: 52, width: view.bounds.width, height: view.bounds.height - 52)
        view.bringSubviewToFront(wvP)
        view.bringSubviewToFront(pddBar)
        // 2.2.1：在拼多多这边时先暂停后台上传（别抢 CPU，不然存一张图等半天）；关掉回来由 __pddBack → __resume 接着传
        js1("window.__focus && window.__focus(0)")
        if let url = URL(string: u) {
            wvP.load(URLRequest(url: url))
        } else if wvP.url == nil, let home = URL(string: "https://mobile.yangkeduo.com/") {
            wvP.load(URLRequest(url: home))
        }
    }

    func hidePddFrame() {
        pddShowing = false
        pddAutoCrawl = false
        pddAutoLoading = false
        pddAutoTries = 0
        pddBar.isHidden = true
        wvP.alpha = 0
        wvP.frame = view.bounds
        let n = pddSavedTotal, a = pddSavedMain, b = pddSavedDetail
        pddSavedTotal = 0; pddSavedMain = 0; pddSavedDetail = 0
        js1("window.__pddBack && window.__pddBack(\(n),\(a),\(b))")
    }

    /// 2.2.2 自动抓：页面加载后试探能否开始采图（商品页才会开始）；返回后没开始（还不是商品页）就隔 1.2 秒再试，最多 6 次
    func pddAutoKick() {
        guard pddAutoCrawl, pddShowing, !pddAutoLoading else { return }
        pddAutoLoading = true
        wvP.evaluateJavaScript("(typeof window.__pddAuto==='function') ? String(window.__pddAuto()) : '0'") { [weak self] res, _ in
            DispatchQueue.main.async {
                guard let s0 = self else { return }
                s0.pddAutoLoading = false
                guard s0.pddAutoCrawl, s0.pddShowing else { return }
                let v = (res as? String) ?? ((res as? NSNumber)?.stringValue ?? "0")
                if v == "1" {
                    s0.pddTitle?.text = "正在自动抓图（自动往下翻）…不用操作"
                    s0.toast("拼多多：正在自动抓主图+详情图（不用操作，抓完自动回来）")
                    return
                }
                s0.pddAutoTries += 1
                if s0.pddAutoTries >= 6 {
                    s0.pddAutoFail("自动抓取没成功：打开的不是拼多多商品页（可能要重新登录拼多多；点顶部「拼多多一键存图」进去登录一次，以后再复制链接点批量配图就行）")
                    return
                }
                s0.pddTitle?.text = "自动抓图：正在等商品页出来…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak s0] in s0?.pddAutoKick() }
            }
        }
    }

    /// 2.2.2 自动抓失败/没抓到：提示 + 自动关掉拼多多窗口回去（不会卡在拼多多页面）
    func pddAutoFail(_ msg: String) {
        guard pddAutoCrawl else { return }
        pddAutoCrawl = false
        pddAutoLoading = false
        toast(msg)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let s0 = self, s0.pddShowing else { return }
            s0.hidePddFrame()
        }
    }

    /// 2.2.2 自动抓存完：先让 PhotoLib 重扫相册（新图进列表 → 页面 window.__IOS_PH 更新），扫完再关窗回去，回去直接就能看到/勾上新图
    func pddAutoBackWhenListed() {
        let g0 = PhotoLib.shared.scanGen
        PhotoLib.shared.ask(force: true)
        pddPollListed(g0, 0)
    }
    func pddPollListed(_ g0: Int, _ n: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let s0 = self, s0.pddShowing else { return }
            if PhotoLib.shared.scanGen > g0, !PhotoLib.shared.busyScan {
                s0.hidePddFrame()
                return
            }
            if n >= 28 { s0.hidePddFrame(); return }     // 最多等 7 秒，等不到也照样回去（JS 那边还会重试刷新）
            s0.pddPollListed(g0, n + 1)
        }
    }

    /// 页面按了「一键存主图+详情图」：原生下载全部图片 → 按顺序一张张存相册（顺序＝主图在前、详情图在后）
    func pddSaveAll(_ json: String) {
        guard let d = json.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            pddMsg("没读到图片清单，再点一次", done: true)
            if pddAutoCrawl { pddAutoFail("自动抓取：没读到图片清单，再复制一次链接试试") }
            return
        }
        let mains = (o["mains"] as? [String]) ?? []
        let details = (o["details"] as? [String]) ?? []
        var urls: [String] = []
        var urlIsMain: [Bool] = []
        var seen = Set<String>()
        let nM0 = mains.count
        for (k, u) in (mains + details).enumerated() {
            var x = u.trimmingCharacters(in: .whitespacesAndNewlines)
            if x.isEmpty { continue }
            if x.hasPrefix("http://") { x = "https://" + x.dropFirst(7) }
            if seen.contains(x) { continue }
            seen.insert(x)
            urls.append(x)
            urlIsMain.append(k < nM0)   /* 2.2.6：去重后按「这张本来是不是主图」记；以前用下标 < mains.count 猜，有重复/空串会错位把主图张数算歪 */
        }
        if urls.isEmpty {
            pddMsg("没抓到图", done: true)
            if pddAutoCrawl { pddAutoFail("自动抓取：这个页面没抓到图（可能要重新登录拼多多，或这个链接不是商品页）") }
            else { toast("没抓到图：如果是登录页，先登录拼多多；如果是商品页，往下滑一下再点") }
            return
        }
        pddMsg("正在下载 \(urls.count) 张…", done: false)
        toast("拼多多：下载 \(urls.count) 张（主图 \(mains.count) + 详情图 \(details.count)）…")
        let lock = NSLock()
        let sem = DispatchSemaphore(value: 4)
        let group = DispatchGroup()
        var slots = [UIImage?](repeating: nil, count: urls.count)
        for (i, us) in urls.enumerated() {
            guard let u = URL(string: us) else { continue }
            sem.wait()
            group.enter()
            var req = URLRequest(url: u, timeoutInterval: 30)
            req.setValue(MainViewController.UA_MOB, forHTTPHeaderField: "User-Agent")
            req.setValue("https://mobile.yangkeduo.com/", forHTTPHeaderField: "Referer")
            req.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            URLSession.shared.dataTask(with: req) { data, _, _ in
                if let d0 = data, let im = UIImage(data: d0) {
                    lock.lock(); slots[i] = im; lock.unlock()
                }
                sem.signal()
                group.leave()
            }.resume()
        }
        group.notify(queue: .main) { [weak self] in
            guard let s2 = self else { return }
            var imgs: [UIImage] = []
            var keptMain = 0
            for (i, im) in slots.enumerated() {
                if let im = im {
                    imgs.append(im)
                    if i < urlIsMain.count && urlIsMain[i] { keptMain += 1 }
                }
            }
            if imgs.isEmpty {
                s2.pddMsg("图片都没下载下来，检查网络再点", done: true)
                if s2.pddAutoCrawl { s2.pddAutoFail("自动抓取：拼多多的图没下载下来（检查网络后再点一次）") }
                else { s2.toast("拼多多的图都没下载下来，检查网络后再点一次") }
                return
            }
            s2.pddMsg("正在存进相册（\(imgs.count) 张）…", done: false)
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
                guard st == .authorized || st == .limited else {
                    DispatchQueue.main.async {
                        s2.pddMsg("没给相册权限", done: true)
                        if s2.pddAutoCrawl { s2.pddAutoFail("没给相册权限：设置 → 隐私与安全性 → 照片 → 美团商品管家 → 允许添加照片") }
                        else { s2.toast("没给相册权限：设置 → 隐私与安全性 → 照片 → 允许添加照片") }
                    }
                    return
                }
                s2.pddSaveSeq(imgs: imgs, idx: 0, okCount: 0) { cnt in
                    DispatchQueue.main.async {
                        if cnt <= 0 {
                            s2.pddMsg("存相册失败", done: true)
                            if s2.pddAutoCrawl { s2.pddAutoFail("存相册失败：请到 设置 → 隐私与安全性 → 照片 里允许添加照片") }
                            else { s2.toast("存相册失败：请到 设置 → 隐私与安全性 → 照片 里允许添加照片") }
                            return
                        }
                        let nm = min(cnt, keptMain)
                        let nd = max(0, cnt - nm)
                        s2.pddSavedTotal += cnt
                        s2.pddSavedMain += nm
                        s2.pddSavedDetail += nd
                        let msg = "已存 \(cnt) 张（主图 \(nm) + 详情图 \(nd)）"
                        if s2.pddAutoCrawl {
                            // 2.2.2 自动抓：存完等相册列表刷新好 → 自动关窗回去（JS 那边自动勾图）
                            s2.pddAutoCrawl = false
                            s2.pddAutoLoading = false
                            s2.pddMsg(msg + " ✓ 正在回去…", done: true)
                            s2.toast(msg + "已自动存进相册，正在回到配图（新图会自动勾上）…")
                            s2.pddAutoBackWhenListed()
                            return
                        }
                        s2.pddMsg(msg + " ✓ 点左上「‹ 关闭」回去", done: true)
                        s2.toast(msg + "到相册，点左上「‹ 关闭」回流水线，新图会自动勾上")
                        // 2.2.1：存完马上重读相册列表，回去时窗格里的新图已经在最前面
                        PhotoLib.shared.ask(force: true)
                    }
                }
            }
        }
    }

    /// 一张一张存（保证相册里保存先后＝主图→详情图，流水线勾图顺序不乱）
    func pddSaveSeq(imgs: [UIImage], idx: Int, okCount: Int, done: @escaping (Int) -> Void) {
        if idx >= imgs.count { done(okCount); return }
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAsset(from: imgs[idx])
        }) { [weak self] ok, _ in
            self?.pddSaveSeq(imgs: imgs, idx: idx + 1, okCount: okCount + (ok ? 1 : 0), done: done)
        }
    }

    func pddMsg(_ s: String, done: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let s0 = self else { return }
            s0.wvP.evaluateJavaScript("window.__pddMsg && window.__pddMsg(\(s0.jsStr(s)), \(done ? "true" : "false"))", completionHandler: nil)
        }
    }

    // MARK: - 网页回调

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === wv1 {
            // 2.2.1：页面加载完就先把相册列表准备好（已授权直接扫；没问过就弹一次「读取照片」授权）
            PhotoLib.shared.ask(force: false)
            return
        }
        if webView == wvE { eleLastUrl = webView.url?.absoluteString ?? ""; return }
        if webView == wvP {
            if let t = webView.title, !t.isEmpty {
                pddTitle?.text = t.count > 16 ? String(t.prefix(16)) + "…" : t
            }
            // 2.2.2 自动抓：页面加载完 1 秒后试着开始采图（商品页才会开始；不是就隔 1.2 秒再试）
            if pddAutoCrawl {
                pddTitle?.text = "自动抓图：正在打开商品页…"
                pddAutoTries = 0
                pddAutoLoading = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.pddAutoKick() }
            }
            return
        }
        guard webView == wv2 else { return }
        let u = webView.url?.absoluteString ?? ""
        if u.contains("login") {
            if !loginShowing { showLogin(load: false) }
            return
        }
        if u.contains("yiyao.meituan.com") {
            scheduleErrorReloadIfNeeded(u)
            if u.contains("/error") { return }
            ensurePoiCookieThenInject()
        }
        pushState()
    }

    /// 拼多多网页版：拦掉 pinduoduo:// 这类「唤起App」的跳转；target=_blank 的链接就在本页打开
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if webView === wvP, let u = navigationAction.request.url {
            let sc = (u.scheme ?? "").lowercased()
            if !sc.isEmpty && sc != "http" && sc != "https" && sc != "about" && sc != "data" && sc != "blob" {
                decisionHandler(.cancel)
                if sc == "pinduoduo" || sc == "pdd" { toast("这是「打开拼多多App」的按钮，在网页里不用点它") }
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if webView === wvP, let u = navigationAction.request.url { webView.load(URLRequest(url: u)) }
        return nil
    }

    func scheduleErrorReloadIfNeeded(_ u: String) {
        guard u.contains("yiyao.meituan.com"), u.contains("/error") else { return }
        guard errorReloadCount < 2, !errorReloadPending else { return }
        errorReloadPending = true
        errorReloadCount += 1
        let url = URL(string: MainViewController.API_PAGE + "?t=\(Int(Date().timeIntervalSince1970))")!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let s = self else { return }
            s.errorReloadPending = false
            s.wv2.load(URLRequest(url: url))
        }
    }

    func ensurePoiCookieThenInject() {
        let poi = UserDefaults.standard.string(forKey: "poi") ?? MainViewController.DEFAULT_POI
        let readJS = "(function(){try{var n='wmPoiId=',c=document.cookie.split(';');for(var i=0;i<c.length;i++){var v=c[i].replace(/^\\s+/,'');if(v.indexOf(n)===0)return v.substring(n.length);}return '';}catch(e){return '';}})()"
        wv2.evaluateJavaScript(readJS) { [weak self] res, _ in
            guard let s = self else { return }
            let cur = (res as? String) ?? ""
            if cur == poi || s.poiFixTried {
                s.injectMt()
                return
            }
            s.poiFixTried = true
            let js = "document.cookie='wmPoiId=\(poi); path=/; max-age=2592000';"
            s.wv2.evaluateJavaScript(js) { _, _ in
                DispatchQueue.main.async {
                    s.wv2.load(URLRequest(url: URL(string: MainViewController.API_PAGE)!))
                }
            }
        }
    }

    func injectMt() {
        guard let js = loadAsset("mt.js") else { toast("缺少 mt.js"); return }
        wv2.evaluateJavaScript(js) { [weak self] _, err in
            guard let s = self else { return }
            if err != nil { s.toast("mt.js 注入失败：\(err!.localizedDescription)"); return }
            s.wv2.evaluateJavaScript(MainViewController.supportJS) { _, _ in
                s.apiReady = true
                s.probeLogin()
                s.pushState()
            }
        }
    }

    // MARK: - JS ↔ 原生

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "elej" {
            guard let d = message.body as? [String: Any] else { return }
            let id = (d["id"] as? String) ?? ""
            let ok = (d["ok"] as? String) ?? "0"
            let payload = (d["payload"] as? String) ?? ""
            DispatchQueue.main.async { self.js1("window.__eleRes && window.__eleRes(\(self.jsStr(id)),\(self.jsStr(ok)),\(self.jsStr(payload)))") }
            return
        }
        if message.name == "pddj" {
            guard let d = message.body as? [String: Any], let act = d["act"] as? String else { return }
            if act == "close" { DispatchQueue.main.async { self.hidePddFrame() }; return }
            if act == "toast" {
                let m = (d["msg"] as? String) ?? ""
                DispatchQueue.main.async {
                    self.toast(m)
                    // 2.2.2 自动抓：页面里没抓到图（只有 toast、不会发 save）→ 别卡在拼多多页面，提示后自动回来
                    if self.pddAutoCrawl && self.pddShowing {
                        self.pddAutoFail("自动抓取：" + m + "（可点顶部「拼多多一键存图」手动看一眼）")
                    }
                }
                return
            }
            if act == "save" {
                let payload = (d["payload"] as? String) ?? ""
                DispatchQueue.main.async { self.pddSaveAll(payload) }
                return
            }
            return
        }
        if message.name == "mtgj2" {
            guard let d = message.body as? [String: Any],
                  let kind = d["kind"] as? String else { return }
            let ok = (d["ok"] as? String) ?? "0"
            let payload = (d["payload"] as? String) ?? ""
            DispatchQueue.main.async {
                if kind == "probe:0" {
                    self.onProbe(ok: (ok == "1"), payload: payload)
                } else {
                    self.replyWv1(kind: kind, ok: ok, payload: payload)
                }
            }
            return
        }
        guard let d = message.body as? [String: Any], let fn = d["fn"] as? String else { return }
        let a = (d["a"] as? String) ?? ""
        let b = (d["b"] as? String) ?? ""
        if fn == "pickHint" {
            /* 同步记下这次要选图片还是 zip：紧接着 runOpenPanelWith 就进来了，走 async 会来不及 */
            pickKindHint = a.isEmpty ? "image" : a
            return
        }
        if fn == "pickImages" {
            /* 2.1.2：选图不再靠 WebKit 的 <input type=file>（iPadOS 18.x 上 WKUIDelegate 的 runOpenPanelWith 根本没被系统调，
               JS 点 fi.click() 一点反应都没有）。JS 直接叫 App：这里弹 App 自己的相册/文件选择器，选完通过 /pick/ 回给页面。
               didReceive 本来就在主线程，直接开弹。 */
            startNativePick(kind: a.isEmpty ? "photo" : a, reqId: b)
            return
        }
        DispatchQueue.main.async { self.handleJS(fn: fn, a: a, b: b) }
    }

    func handleJS(fn: String, a: String, b: String) {
        switch fn {
        case "setCfg":
            UserDefaults.standard.set(a, forKey: "cfg")
            if let d = a.data(using: .utf8),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
               let p = o["poi"] as? String, !p.isEmpty {
                UserDefaults.standard.set(p, forKey: "poi")
            }
            wv1.evaluateJavaScript("window.__IOS_CFG = \(jsStr(a));", completionHandler: nil)
        case "toast":
            toast(a)
        case "copyText":
            UIPasteboard.general.string = a
        case "login":
            showLogin(load: true)
        case "logout":
            apiReady = false
            probeOk = false
            switchAccount()
        case "switchAcc":
            switchAccount()
        case "reconnect":
            apiReady = false
            probeOk = false
            poiFixTried = false
            errorReloadCount = 0
            errorReloadPending = false
            toast("正在重连后台…")
            syncAuthCookiesToYiyao { [weak self] in
                self?.wv2.load(URLRequest(url: URL(string: MainViewController.API_PAGE)!))
            }
        case "diag":
            runDiag()
        case "reloadUi":
            if localPort > 0, let u = URL(string: "http://127.0.0.1:\(localPort)/app.html") { wv1.load(URLRequest(url: u)) }
        case "saveCsv":
            saveCsv(name: a, text: b, share: true)
        case "saveCsvDownload":
            saveCsv(name: a, text: b, share: false)
        case "shareLast":
            if let u = lastCsv { share(u) } else { toast("还没有导出文件") }
        case "openPdd":
            openPdd(kw: a)
        case "pddImg":
            shareImageURL(a)
        case "pddFile":
            identifyFile(a)
        case "identSaveBatch":
            saveIdentBatch(a)
        case "pddOpen":
            openPddBrowser(a)

        // ---- 2.2.2 自动读剪贴板拼多多链接 → 自动抓图 ----
        case "pddClip":
            let cps = UIPasteboard.general.string ?? ""
            let cup = MainViewController.extractPddUrl(cps)
            js1("window.__pddClip && window.__pddClip(\(jsStr(cup)))")
        case "pddAuto":
            pddAutoStart(a)

        // ---- 2.2.1 应用内相册网格（PhotoLib）----
        case "phAsk":
            PhotoLib.shared.ask(force: a == "1")
        case "phLimited":
            PhotoLib.shared.presentLimited(from: topPresenter())

        // ---- 搬运店铺：淘宝闪购窗口 ----
        case "eleShow":
            showEleFrame()
        case "eleHide":
            hideEleFrame()
        case "eleReload":
            if let eu = URL(string: MainViewController.ELE_HOME) { wvE.load(URLRequest(url: eu)) }
        case "eleEval":
            eleRun(id: a, expr: b)
        case "eleUp":
            let rid = a
            let url = b
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let s0 = self else { return }
                let out = s0.eleUploadOne(url)
                DispatchQueue.main.async {
                    if out.isEmpty {
                        s0.eleReply(id: rid, ok: "0", payloadJson: "{\"__err\":\"这张图传淘宝闪购图床失败\"}")
                    } else {
                        let esc = out.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                        s0.eleReply(id: rid, ok: "1", payloadJson: "\"\(esc)\"")
                    }
                }
            }
        case "api":
            guard accValidNow() else {
                let m = accLockMessage()
                if let d = a.data(using: .utf8),
                   let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                   let rid = o["id"] as? Int {
                    replyWv1(kind: "api:\(rid)", ok: "0", payload: "账号授权失效：\(m)")
                }
                js1("window.__accLocked && window.__accLocked(\(jsStr(m)))")
                return
            }
            guard let d = a.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
            let rid = intVal(o["id"])
            let name = (o["fn"] as? String) ?? ""
            let args = (o["args"] as? String) ?? "[]"
            runApi(kind: "api:\(rid)", fn: name, argsJSON: args)
        case "upload":
            guard accValidNow() else {
                let m = accLockMessage()
                if let d = a.data(using: .utf8),
                   let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                    replyWv1(kind: "up:\(intVal(o["id"]))", ok: "0", payload: "账号授权失效：\(m)")
                }
                js1("window.__accLocked && window.__accLocked(\(jsStr(m)))")
                return
            }
            guard let d = a.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
            let rid = intVal(o["id"])
            let b64 = (o["b64"] as? String) ?? ""
            let name = (o["name"] as? String) ?? "a.jpg"
            var argsJSON = "[]"
            if let ad = try? JSONSerialization.data(withJSONObject: [b64, name, "image/jpeg"], options: []),
               let s = String(data: ad, encoding: .utf8) { argsJSON = s }
            runApi(kind: "up:\(rid)", fn: "upload", argsJSON: argsJSON)

        // ---- 账号授权 ----
        case "accSetServer":
            var v = a.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty {
                if !v.lowercased().hasPrefix("http://") && !v.lowercased().hasPrefix("https://") { v = "http://" + v }
                while v.hasSuffix("/") { v.removeLast() }
                UserDefaults.standard.set(v, forKey: "acc_server")
            }
            pushAccToJS()
        case "accLogout":
            accClearToken()
            pushAccToJS()
        case "accAsync":
            handleAccAsync(reqJson: a, id: b)
        case "accOpenAdmin":
            if let u = URL(string: accServer() + "/admin") { UIApplication.shared.open(u, options: [:], completionHandler: nil) }
        case "accOpenUrl":
            var raw = a.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { return }
            if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
                if raw.hasPrefix("/") { raw = accServer() + raw }
                else { raw = "https://" + raw }
            }
            if let u = URL(string: raw) { UIApplication.shared.open(u, options: [:], completionHandler: nil) }
            else { toast("打不开这个链接：\(raw)") }

        // ---- 本地备份 / 商品库 ----
        case "saveRaw":
            guard let d = a.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
            saveRawFile(code: strVal(o["code"]), name: strVal(o["name"]), b64: strVal(o["b64"]), sub: strVal(o["sub"]))
        case "backupDel":
            deleteBackup(code: a, kind: b)
        case "failSave":
            handleFailSave(a)
        case "failTxt":
            handleFailTxt(a)
        default:
            break
        }
    }

    func runApi(kind: String, fn: String, argsJSON: String) {
        guard apiReady else {
            replyWv1(kind: kind, ok: "0", payload: "还没连上美团后台（点「重连后台」）")
            return
        }
        let js = "window.__iosRun(\(jsStr(kind)),\(jsStr(fn)),\(jsStr(argsJSON)));"
        wv2.evaluateJavaScript(js, completionHandler: nil)
    }

    func replyWv1(kind: String, ok: String, payload: String) {
        var call = ""
        if kind.hasPrefix("api:") {
            let id = String(kind.dropFirst(4))
            call = "window.__api && window.__api(\(id),\(jsStr(ok)),\(jsStr(payload)));"
        } else if kind.hasPrefix("up:") {
            let id = String(kind.dropFirst(3))
            call = "window.__up && window.__up(\(id),\(jsStr(ok)),\(jsStr(payload)));"
        } else if kind == "diag:0" {
            call = "window.__diag && window.__diag(\(jsStr(payload)));"
        }
        if !call.isEmpty { wv1.evaluateJavaScript(call, completionHandler: nil) }
    }

    func runDiag() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            guard let s = self else { return }
            let list = cookies.filter { $0.domain.contains("meituan") }
                .map { "\($0.domain)=\($0.name)" }.sorted().joined(separator: ",")
            let js = """
            (function(){try{
            var base = \(s.jsStr("cookies=[" + list + "]")) + ' ; url=' + location.href + ' ; ua=' + ((navigator.userAgent||'').indexOf('Android')>=0?'Android':'other') + ' ; win=' + window.innerWidth + 'x' + window.innerHeight;
            var ks=[]; try{document.cookie.split(';').forEach(function(x){var k=x.split('=')[0].trim();if(k)ks.push(k);});}catch(e){}
            var wm=''; try{document.cookie.split(';').forEach(function(x){var v=x.trim();if(v.indexOf('wmPoiId=')===0)wm=v.substring(8);});}catch(e){}
            base += ' ; jsck=' + ks.join(',') + ' ; wm=' + wm + ' ; mt=' + (!!window.__MT) + ' ; txt=' + ((document.body&&document.body.innerText||'').replace(/\\s+/g,' ').substring(0,80));
            var fin=false; function done(extra){ if(fin)return; fin=true; MTGJ2.res('diag:0','','1',base + ' ; ' + extra); }
            setTimeout(function(){done('menu=timeout');},4000);
            fetch('/queryMenu',{credentials:'include'}).then(function(r){return r.text().then(function(t){var x='menu['+r.status+']';try{var j=JSON.parse(t);var d=j.data||j;var m=(d&&d.menus)||j.menus||[];x+=' code='+j.code+' n='+m.length;}catch(e){x+=' html='+t.replace(/\\s+/g,' ').substring(0,100);}done(x);});}).catch(function(e){done('menuERR='+e);});
            }catch(e){ MTGJ2.res('diag:0','','1',base+' ; ERR '+e); }})();
            """
            s.wv2.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    // MARK: - WKUIDelegate
    // WKWebView 默认不弹 JS 的 alert/confirm/prompt（confirm 直接当 false、prompt 当 null），
    // 详情页「删 / 删详情图」等全靠 confirm 放行，不接住就点了没反应。

    private func topPresenter() -> UIViewController {
        var vc: UIViewController = self
        while let p = vc.presentedViewController, !p.isBeingDismissed { vc = p }
        return vc
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let ac = UIAlertController(title: "美团商品管家", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "知道了", style: .default) { _ in completionHandler() })
        let host = topPresenter()
        if host is UIAlertController { completionHandler(); return }
        host.present(ac, animated: true, completion: nil)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let ac = UIAlertController(title: "请确认", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        ac.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        let host = topPresenter()
        if host is UIAlertController { completionHandler(false); return }
        host.present(ac, animated: true, completion: nil)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let ac = UIAlertController(title: "请输入", message: prompt, preferredStyle: .alert)
        ac.addTextField { tf in
            tf.text = defaultText ?? ""
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.clearButtonMode = .whileEditing
        }
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        ac.addAction(UIAlertAction(title: "确定", style: .default) { [weak ac] _ in
            completionHandler(ac?.textFields?.first?.text ?? "")
        })
        let host = topPresenter()
        if host is UIAlertController { completionHandler(nil); return }
        host.present(ac, animated: true, completion: nil)
    }

    // MARK: - 自绘选图（iOS 18.4+）
    // 系统 WKFileUploadPanel 在 iPad 上从「照片图库」选完会卡在加载圈、页面收不到 change（WebKit bug 325067）。
    // 这里换成 App 自己的 PHPickerViewController：选完立刻关，逐张读成 JPEG 存临时目录，再把 URL 回给 <input type=file>。
    // iOS < 18.4 没有这个 delegate 方法，自动退回系统默认面板。

    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard webView === wv1 else { completionHandler(nil); return }
        let kind = pickKindHint
        pickKindHint = "image"
        let multi = parameters.allowsMultipleSelection ? 1 : 0
        js1("window.__pickLogAdd && window.__pickLogAdd('openPanel kind=\(kind) multi=\(multi)');")
        if pickCompletion != nil {
            js1("window.__pickLogAdd && window.__pickLogAdd('openPanel busy 上一次还没完');")
            completionHandler(nil)
            return
        }
        if kind == "zip" { presentPickZip(multi: multi == 1, done: completionHandler) }
        else { presentPickPhotos(multi: multi == 1, done: completionHandler) }
    }

    private func presentPickPhotos(multi: Bool, done: @escaping ([URL]?) -> Void) {
        pickCompletion = done
        pickPhotoItems = []
        pickDoneURLs = []
        pickFailCount = 0
        pickTotal = 0
        cleanOldPickFiles()
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = multi ? 0 : 1
        cfg.preferredAssetRepresentationMode = .compatible
        let pk = PHPickerViewController(configuration: cfg)
        pk.delegate = self
        pk.modalPresentationStyle = .fullScreen
        topPresenter().present(pk, animated: true, completion: nil)
    }

    /// 2.1.2 原生选图桥：JS 调 MTGJ.pickImages(kind, id) 进来。
    /// kind: photo=相册多选 / photo1=相册单选（本店边框）/ zip=选压缩包（文件 App）
    func startNativePick(kind: String, reqId: String) {
        js1("window.__pickLogAdd && window.__pickLogAdd('nativePick kind=\(kind)');")
        if pickCompletion != nil {
            js1("window.__pickLogAdd && window.__pickLogAdd('nativePick busy 上一次还没关');")
            return
        }
        pickReqId = reqId
        let rid = reqId
        let deliver: ([URL]?) -> Void = { [weak self] urls in
            guard let s = self else { return }
            let names: [String] = (urls ?? []).map { $0.lastPathComponent }
            var json = "[]"
            if let d = try? JSONSerialization.data(withJSONObject: names, options: []),
               let j = String(data: d, encoding: .utf8) { json = j }
            s.pickReqId = ""
            s.js1("window.__iosPickResult && window.__iosPickResult(\(s.jsStr(rid)), \(s.jsStr(kind)), \(json));")
        }
        if kind == "zip" { presentPickZip(multi: true, done: deliver) }
        else { presentPickPhotos(multi: kind != "photo1", done: deliver) }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self else { return }
            let providers = results.map { $0.itemProvider }
            if providers.isEmpty {
                self.js1("window.__pickLogAdd && window.__pickLogAdd('picker.cancel');")
                self.finishPick(nil)
                return
            }
            self.js1("window.__pickLogAdd && window.__pickLogAdd('picker.picked n=\(providers.count)');")
            self.pickPhotoItems = providers
            self.pickTotal = providers.count
            self.js1("window.__iosPickProg && window.__iosPickProg(0, \(providers.count));")
            self.loadNextPhotoItem()
        }
    }

    private func loadNextPhotoItem() {
        if pickPhotoItems.isEmpty {
            let n = pickDoneURLs.count
            let bad = pickFailCount
            js1("window.__pickLogAdd && window.__pickLogAdd('picker.done ok=\(n) bad=\(bad)');")
            js1("window.__iosPickProg && window.__iosPickProg(\(n), \(n));")
            if n == 0 && bad > 0 { toast("照片没读出来（\(bad) 张失败），再选一次试试") }
            finishPick(pickDoneURLs.isEmpty ? nil : pickDoneURLs)
            return
        }
        let provider = pickPhotoItems.removeFirst()
        let idx = pickDoneURLs.count + pickFailCount
        js1("window.__iosPickProg && window.__iosPickProg(\(idx), \(pickTotal));")
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            pickFailCount += 1
            js1("window.__pickLogAdd && window.__pickLogAdd('picker.read \(idx + 1)/\(pickTotal) 读不了');")
            loadNextPhotoItem()
            return
        }
        provider.loadObject(ofClass: UIImage.self) { [weak self] obj, _ in
            var data: Data? = nil
            if let img = obj as? UIImage { data = img.jpegData(compressionQuality: 0.9) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                var ok = false
                if let d = data {
                    let url = self.pickTempDirURL().appendingPathComponent("pick_\(Int(Date().timeIntervalSince1970 * 1000))_\(self.pickSeq).jpg")
                    self.pickSeq += 1
                    if (try? d.write(to: url)) != nil { self.pickDoneURLs.append(url); ok = true }
                }
                if !ok { self.pickFailCount += 1 }
                self.js1("window.__pickLogAdd && window.__pickLogAdd('picker.read \(idx + 1)/\(self.pickTotal) ok=\(ok ? 1 : 0)');")
                self.loadNextPhotoItem()
            }
        }
    }

    private func pickTempDirURL() -> URL {
        if let d = pickTempDir { return d }
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("iosPick", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        pickTempDir = d
        return d
    }

    private func cleanOldPickFiles() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("iosPick", isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-6 * 3600)
        for f in files {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if d < cutoff { try? fm.removeItem(at: f) }
        }
    }

    private func presentPickZip(multi: Bool, done: @escaping ([URL]?) -> Void) {
        pickCompletion = done
        let dp = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
        dp.allowsMultipleSelection = multi
        dp.delegate = self
        topPresenter().present(dp, animated: true, completion: nil)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        js1("window.__pickLogAdd && window.__pickLogAdd('docPicker.picked n=\(urls.count)');")
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("iosPickZip", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [URL] = []
        for (i, u) in urls.enumerated() {
            let dst = dir.appendingPathComponent("z_\(Int(Date().timeIntervalSince1970 * 1000))_\(i)_\(u.lastPathComponent)")
            if (try? fm.copyItem(at: u, to: dst)) != nil { out.append(dst) } else { out.append(u) }
        }
        finishPick(out.isEmpty ? nil : out)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        js1("window.__pickLogAdd && window.__pickLogAdd('docPicker.cancel');")
        finishPick(nil)
    }

    private func finishPick(_ urls: [URL]?) {
        let done = pickCompletion
        pickCompletion = nil
        pickPhotoItems = []
        pickDoneURLs = []
        pickFailCount = 0
        pickTotal = 0
        if urls == nil { js1("window.__iosPickProg && window.__iosPickProg(-1, 0);") }
        if let d = done { d(urls) } else { js1("window.__pickLogAdd && window.__pickLogAdd('finishPick 没有等待中的回调');") }
    }

    func pushState() {
        let url = (wv2.url?.absoluteString ?? "").replacingOccurrences(of: "\"", with: "")
        if !loginShowing { scheduleErrorReloadIfNeeded(url) }
        let login = (apiReady && probeOk) ? 1 : 0
        let st = "{\"ready\":\(apiReady),\"probe\":\(probeOk),\"login\":\(login),\"url\":\"\(url)\"}"
        wv1.evaluateJavaScript("window.__IOS_STATUS=\(jsStr(st));window.__IOS_LOGGED=\(jsStr(login == 1 ? "1" : "0"));",
                               completionHandler: nil)
        let eu = eleLastUrl.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        wv1.evaluateJavaScript("window.__IOS_ELE=\(jsStr("{\"url\":\"\(eu)\"}"));", completionHandler: nil)
    }

    func js1(_ code: String) {
        wv1.evaluateJavaScript(code, completionHandler: nil)
    }

    // MARK: - 本地备份 / 商品库

    var docsDir: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    var mgRoot: URL { docsDir.appendingPathComponent("美团商品管家", isDirectory: true) }
    var mainBackupDir: URL { mgRoot.appendingPathComponent("无框原图", isDirectory: true) }
    var detailBackupDir: URL { mgRoot.appendingPathComponent("无框详情图", isDirectory: true) }
    var fsBase: String { "http://127.0.0.1:\(localPort)/fs" }

    func ensureBackupDirs() {
        let fm = FileManager.default
        try? fm.createDirectory(at: mainBackupDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: detailBackupDir, withIntermediateDirectories: true)
    }

    func safeSeg(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|")
        var s = raw.components(separatedBy: bad).joined(separator: "_")
        s = s.replacingOccurrences(of: "..", with: "_")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }

    /// 旧版把 XD 详情图备份混在「无框原图」里：启动时自动挪到独立的「无框详情图」
    func migrateBackups() {
        let fm = FileManager.default
        guard let codeDirs = try? fm.contentsOfDirectory(at: mainBackupDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        for cd in codeDirs {
            guard (try? cd.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            guard let files = try? fm.contentsOfDirectory(at: cd, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            let code = cd.lastPathComponent
            let dstDir = detailBackupDir.appendingPathComponent(code, isDirectory: true)
            for f in files {
                let n = f.lastPathComponent
                if !n.uppercased().hasPrefix("XD") { continue }
                try? fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
                let dst = dstDir.appendingPathComponent(n)
                if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
                try? fm.moveItem(at: f, to: dst)
            }
        }
    }

    func fsURL(sub: String, code: String, file: String) -> String {
        let allowed = CharacterSet.urlPathAllowed
        let a = sub.addingPercentEncoding(withAllowedCharacters: allowed) ?? sub
        let b = code.addingPercentEncoding(withAllowedCharacters: allowed) ?? code
        let c = file.addingPercentEncoding(withAllowedCharacters: allowed) ?? file
        return fsBase + "/" + a + "/" + b + "/" + c
    }

    func scanBackups() -> (lib: String, backup: String, detFiles: String) {
        ensureBackupDirs()
        let fm = FileManager.default
        var libMap: [String: [[String: Any]]] = [:]
        var mainStats: [[String: Any]] = []
        var detStats: [[String: Any]] = []
        var detFilesMap: [String: [String]] = [:]

        if let codeDirs = try? fm.contentsOfDirectory(at: mainBackupDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for cd in codeDirs {
                guard (try? cd.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let code = cd.lastPathComponent
                guard !code.isEmpty else { continue }
                var items: [[String: Any]] = []
                if let files = try? fm.contentsOfDirectory(at: cd, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
                    for f in files {
                        let rv = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
                        guard rv?.isRegularFile == true else { continue }
                        let fn = f.lastPathComponent
                        if fn.hasPrefix(".") { continue }
                        let up = fn.uppercased()
                        guard up.hasPrefix("ZS") || fn.lowercased().hasSuffix(".jpg") || fn.lowercased().hasSuffix(".jpeg") || fn.lowercased().hasSuffix(".png") else { continue }
                        var pos = 0
                        if let r = fn.range(of: "^ZS(\\d+)", options: .regularExpression) {
                            let digits = fn[r].dropFirst(2)
                            pos = Int(digits) ?? 0
                        }
                        let ms = Int((rv?.contentModificationDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970) * 1000)
                        items.append([
                            "name": fn,
                            "file": fsURL(sub: "无框原图", code: code, file: fn),
                            "pos": pos,
                            "size": rv?.fileSize ?? 0,
                            "ms": ms
                        ])
                    }
                }
                items.sort { a, b in
                    let pa = intVal(a["pos"]), pb = intVal(b["pos"])
                    if pa != pb { return pa < pb }
                    return strVal(a["name"]) < strVal(b["name"])
                }
                if !items.isEmpty {
                    libMap[code] = items
                    mainStats.append(["code": code, "n": items.count])
                }
            }
        }

        if let codeDirs = try? fm.contentsOfDirectory(at: detailBackupDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for cd in codeDirs {
                guard (try? cd.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let code = cd.lastPathComponent
                guard !code.isEmpty else { continue }
                var names: [String] = []
                if let files = try? fm.contentsOfDirectory(at: cd, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                    for f in files {
                        let rv = try? f.resourceValues(forKeys: [.isRegularFileKey])
                        guard rv?.isRegularFile == true else { continue }
                        names.append(f.lastPathComponent)
                    }
                }
                if !names.isEmpty {
                    detStats.append(["code": code, "n": names.count])
                    detFilesMap[code] = names
                }
            }
        }
        func jsonStr(_ obj: Any) -> String {
            if let d = try? JSONSerialization.data(withJSONObject: obj, options: []),
               let s = String(data: d, encoding: .utf8) { return s }
            return "{}"
        }
        return (jsonStr(libMap),
                jsonStr(["main": mainStats, "detail": detStats]),
                jsonStr(detFilesMap))
    }

    func saveRawFile(code: String, name: String, b64: String, sub: String) {
        let cd = safeSeg(code)
        var nm = safeSeg(name)
        if nm.lowercased().hasSuffix(".jpg") { nm = String(nm.dropLast(4)) }
        guard !cd.isEmpty, !nm.isEmpty else { return }
        var raw = b64
        if let comma = raw.firstIndex(of: ","), raw.hasPrefix("data:") { raw = String(raw[raw.index(after: comma)...]) }
        guard let data = Data(base64Encoded: raw, options: .ignoreUnknownCharacters), !data.isEmpty else { return }
        let isDet = nm.uppercased().hasPrefix("XD") || sub == "无框详情图"
        let base = isDet ? detailBackupDir : mainBackupDir
        let dir = base.appendingPathComponent(cd, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent(nm + ".jpg"), options: .atomic)
        } catch {
            toast("备份存盘失败：\(error.localizedDescription)")
        }
    }

    func deleteBackup(code: String, kind: String) {
        let cd = safeSeg(code)
        guard !cd.isEmpty else { return }
        let base = (kind == "detail") ? detailBackupDir : mainBackupDir
        let dir = base.appendingPathComponent(cd, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    func handleFailSave(_ a: String) {
        guard let d = a.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        let kind = strVal(o["kind"])
        let key = safeSeg(strVal(o["key"]))
        let name = safeSeg(strVal(o["name"]))
        var b64 = strVal(o["b64"])
        if let comma = b64.firstIndex(of: ","), b64.hasPrefix("data:") { b64 = String(b64[b64.index(after: comma)...]) }
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !data.isEmpty else { return }
        let dir: URL
        var fn: String
        if kind == "zip" {
            dir = mgRoot.appendingPathComponent("压缩包套框失败", isDirectory: true).appendingPathComponent(key.isEmpty ? "run" : key, isDirectory: true)
            fn = name.isEmpty ? "img.jpg" : name
        } else {
            dir = mgRoot.appendingPathComponent("上传失败", isDirectory: true)
            fn = key.isEmpty ? "img.jpg" : key
        }
        if !fn.lowercased().hasSuffix(".jpg") { fn += ".jpg" }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent(fn), options: .atomic)
        } catch { }
    }

    func handleFailTxt(_ a: String) {
        guard let d = a.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        let kind = strVal(o["kind"])
        let key = safeSeg(strVal(o["key"]))
        let name = safeSeg(strVal(o["name"]))
        let text = strVal(o["text"])
        let dir: URL
        var fn: String
        if kind == "zip" {
            dir = mgRoot.appendingPathComponent("压缩包套框失败", isDirectory: true).appendingPathComponent(key.isEmpty ? "run" : key, isDirectory: true)
            fn = name.isEmpty ? "失败清单.txt" : name
        } else {
            dir = mgRoot.appendingPathComponent("上传失败", isDirectory: true)
            fn = key.isEmpty ? "失败.txt" : key
        }
        if !fn.lowercased().hasSuffix(".txt") { fn += ".txt" }
        let body = "\u{FEFF}" + text
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try body.data(using: .utf8)?.write(to: dir.appendingPathComponent(fn), options: .atomic)
        } catch { }
    }

    // MARK: - 账号授权（手机号登录 + RSA 令牌验签 + 联网心跳）

    func accServer() -> String {
        var s = (UserDefaults.standard.string(forKey: "acc_server") ?? MainViewController.ACC_DEFAULT_SERVER)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = MainViewController.ACC_DEFAULT_SERVER }
        while s.hasSuffix("/") { s.removeLast() }
        if s == "http://192.168.1.104:8787" || s == "http://124.221.18.143:8787" {
            s = MainViewController.ACC_DEFAULT_SERVER
            UserDefaults.standard.set(s, forKey: "acc_server")
        }
        return s
    }

    func accDeviceId() -> String {
        if let saved = UserDefaults.standard.string(forKey: "acc_device_id"), saved.count >= 16 { return saved }
        let id = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        let digest = SHA256.hash(data: Data(("mtgj-dev:" + id).utf8))
        let out = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(out, forKey: "acc_device_id")
        return out
    }

    func accDeviceName() -> String {
        if let saved = UserDefaults.standard.string(forKey: "acc_device_name"), !saved.isEmpty { return saved }
        let n = "\(UIDevice.current.model) \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        let out = n.trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty { UserDefaults.standard.set(out, forKey: "acc_device_name") }
        return out
    }

    func b64u(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t, options: .ignoreUnknownCharacters)
    }

    func derLen(_ n: Int) -> Data {
        if n < 128 { return Data([UInt8(n)]) }
        if n < 256 { return Data([0x81, UInt8(n)]) }
        return Data([0x82, UInt8((n >> 8) & 0xff), UInt8(n & 0xff)])
    }

    func derInt(_ bytes: Data) -> Data {
        var b = [UInt8](bytes)
        while b.count > 1 && b[0] == 0 { b.removeFirst() }
        if let f = b.first, (f & 0x80) != 0 { b.insert(0, at: 0) }
        var out = Data([0x02])
        out.append(derLen(b.count))
        out.append(contentsOf: b)
        return out
    }

    func accVerifyToken(_ tok: String) -> [String: Any]? {
        guard !tok.isEmpty, let dot = tok.firstIndex(of: "."), dot != tok.startIndex else { return nil }
        let rawS = String(tok[..<dot])
        let sigS = String(tok[tok.index(after: dot)...])
        guard let raw = b64u(rawS), let sig = b64u(sigS),
              let nD = b64u(MainViewController.ACC_PUB_N),
              let eD = b64u(MainViewController.ACC_PUB_E) else { return nil }
        var body = derInt(nD)
        body.append(contentsOf: derInt(eD))
        var der = Data([0x30])
        der.append(contentsOf: derLen(body.count))
        der.append(body)
        var err: Unmanaged<CFError>?
        let attrs: NSDictionary = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: 2048
        ]
        guard let secKey = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &err) else { return nil }
        let ok = SecKeyVerifySignature(secKey, .rsaSignatureMessagePKCS1v15SHA256, raw as CFData, sig as CFData, &err)
        guard ok else { return nil }
        guard let o = try? JSONSerialization.jsonObject(with: raw, options: []) as? [String: Any] else { return nil }
        return o
    }

    func accSaveSync(_ serverTime: Double) {
        let ud = UserDefaults.standard
        ud.set(serverTime, forKey: "acc_srv_time")
        ud.set(ProcessInfo.processInfo.systemUptime, forKey: "acc_elapsed")
        ud.set(Date().timeIntervalSince1970, forKey: "acc_wall")
        ud.set(0, forKey: "acc_deny")
        ud.set("", forKey: "acc_err")
        ud.set("", forKey: "acc_err_msg")
    }

    func accClearToken() {
        let ud = UserDefaults.standard
        ud.removeObject(forKey: "acc_token")
        ud.removeObject(forKey: "acc_phone")
        ud.removeObject(forKey: "acc_deny")
        ud.removeObject(forKey: "acc_err")
        ud.removeObject(forKey: "acc_err_msg")
    }

    func accStateDict() -> [String: Any] {
        var o: [String: Any] = [:]
        o["ok"] = true
        o["server"] = accServer()
        o["deviceId"] = accDeviceId()
        let ud = UserDefaults.standard
        guard let tok = ud.string(forKey: "acc_token"), !tok.isEmpty else {
            o["loggedIn"] = false; o["valid"] = false; o["status"] = "nologin"
            o["message"] = "请用手机号登录账号"
            return o
        }
        guard let p = accVerifyToken(tok) else {
            o["loggedIn"] = false; o["valid"] = false; o["status"] = "nologin"
            o["message"] = "登录凭证无效或已损坏，请重新登录"
            return o
        }
        var hb = intVal(p["hb"]); if hb < 30 { hb = 600 }
        var gr = intVal(p["gr"]); if gr < 1 { gr = 72 }
        let off = intVal(p["off"]) == 1
        let role = strVal(p["role"]).isEmpty ? "user" : strVal(p["role"])
        let exp = doubleVal(p["exp"])
        let did = strVal(p["did"])
        let feat = (p["feat"] as? [Any]) ?? []
        let srv = ud.double(forKey: "acc_srv_time")
        let elapsed = ud.double(forKey: "acc_elapsed")
        let wall = ud.double(forKey: "acc_wall")
        let elNow = ProcessInfo.processInfo.systemUptime
        var localNow = srv
        var clockBad = false
        if srv > 0 {
            if elNow >= elapsed && elapsed > 0 {
                localNow = srv + (elNow - elapsed)
            } else {
                let wNow = Date().timeIntervalSince1970
                if wall > 0 && wNow < wall - 300 { clockBad = true }
                localNow = srv + max(-86400, wNow - wall)
            }
        }
        let age = max(0, localNow - srv)
        let graceSec: Double = off ? Double(10 * 365 * 86400) : Double(gr) * 3600

        o["loggedIn"] = true
        o["phone"] = strVal(p["phone"])
        o["role"] = role
        o["plan"] = strVal(p["plan"])
        o["nickname"] = strVal(p["nick"])
        o["features"] = feat
        o["expiresAt"] = exp
        o["offline"] = off
        o["heartbeat"] = hb
        o["graceHours"] = gr
        o["lastSync"] = srv
        o["serverNow"] = localNow
        o["age"] = age
        o["online"] = age <= Double(max(120, hb * 2))
        o["sync"] = srv > 0 ? "1" : "0"

        var status = "active"
        var msg = ""
        let deny = ud.integer(forKey: "acc_deny")
        let errCode = ud.string(forKey: "acc_err") ?? ""
        let errMsg = ud.string(forKey: "acc_err_msg") ?? ""
        if accDeviceId() != did {
            status = "device_mismatch"; msg = "这台设备与登录时不一致，请重新登录或联系管理员"
        } else if deny != 0 {
            status = errCode.isEmpty ? "locked" : errCode
            msg = errMsg.isEmpty ? "账号授权未通过，请联系管理员" : errMsg
        } else if clockBad {
            status = "clock"; msg = "检测到系统时间异常，请联网刷新授权"
        } else if srv <= 0 {
            status = "need_online"; msg = "需要联网同步一次授权"
        } else if age > graceSec {
            status = "need_online"; msg = "已超过离线宽限（\(gr) 小时），请联网刷新授权"
        } else if exp > 0 && localNow >= exp {
            status = "expired"; msg = "账号已到期，请联系管理员续期"
        }
        let valid = (status == "active")
        o["status"] = status
        o["message"] = msg
        o["valid"] = valid
        return o
    }

    func accStateJson() -> String {
        let o = accStateDict()
        if let d = try? JSONSerialization.data(withJSONObject: o, options: []),
           let s = String(data: d, encoding: .utf8) { return s }
        return "{\"ok\":false,\"valid\":false,\"loggedIn\":false,\"status\":\"nologin\",\"message\":\"授权状态读取失败\"}"
    }

    func accValidNow() -> Bool {
        (accStateDict()["valid"] as? Bool) == true
    }

    func accLockMessage() -> String {
        let m = strVal(accStateDict()["message"])
        return m.isEmpty ? "账号授权失效，请重新登录" : m
    }

    func pushAccToJS() {
        let st = accStateJson()
        let srv = accServer()
        wv1.evaluateJavaScript("window.__IOS_ACC=\(jsStr(st));window.__IOS_ACC_SERVER=\(jsStr(srv));", completionHandler: nil)
    }

    func makeAccSession() -> URLSession {
        if let s = accURLSession { return s }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        let s = URLSession(configuration: cfg, delegate: InsecureAccDelegate(), delegateQueue: nil)
        accURLSession = s
        return s
    }

    func accHttpRequest(method: String, path: String, body: [String: Any]?) throws -> (Int, Data) {
        guard let url = URL(string: accServer() + path) else {
            throw NSError(domain: "mtgj", code: 1, userInfo: [NSLocalizedDescriptionKey: "授权服务器地址不对"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        var outData: Data?
        var outStatus = 0
        var outErr: Error?
        makeAccSession().dataTask(with: req) { d, r, e in
            outData = d
            outErr = e
            if let h = r as? HTTPURLResponse { outStatus = h.statusCode }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 14)
        if let e = outErr { throw e }
        if outStatus == 0 { throw NSError(domain: "mtgj", code: 2, userInfo: [NSLocalizedDescriptionKey: "请求超时"]) }
        return (outStatus, outData ?? Data())
    }

    func accHttpJSON(method: String, path: String, body: [String: Any]?) throws -> [String: Any] {
        let (code, data) = try accHttpRequest(method: method, path: path, body: body)
        if data.isEmpty {
            throw NSError(domain: "mtgj", code: 3, userInfo: [NSLocalizedDescriptionKey: "服务器没有返回内容（HTTP \(code)）"])
        }
        guard let o = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw NSError(domain: "mtgj", code: 4, userInfo: [NSLocalizedDescriptionKey: "服务器返回格式不对（HTTP \(code)，地址是否填错）"])
        }
        return o
    }

    /* 云端商品库 / 上传状态同步：图是 base64 进出的，请求要放宽超时（20s 连接 / 90s 总时长） */
    func makeAccCloudSession() -> URLSession {
        if let s = accCloudURLSession { return s }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 90
        let s = URLSession(configuration: cfg, delegate: InsecureAccDelegate(), delegateQueue: nil)
        accCloudURLSession = s
        return s
    }

    func accCloudPost(path: String, body: [String: Any]) throws -> [String: Any] {
        guard let url = URL(string: accServer() + path) else {
            throw NSError(domain: "mtgj", code: 1, userInfo: [NSLocalizedDescriptionKey: "授权服务器地址不对"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let sem = DispatchSemaphore(value: 0)
        var outData: Data?
        var outStatus = 0
        var outErr: Error?
        makeAccCloudSession().dataTask(with: req) { d, r, e in
            outData = d
            outErr = e
            if let h = r as? HTTPURLResponse { outStatus = h.statusCode }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 95)
        if let e = outErr { throw e }
        if outStatus == 0 { throw NSError(domain: "mtgj", code: 2, userInfo: [NSLocalizedDescriptionKey: "请求超时"]) }
        let data = outData ?? Data()
        if data.isEmpty {
            throw NSError(domain: "mtgj", code: 3, userInfo: [NSLocalizedDescriptionKey: "服务器没有返回内容（HTTP \(outStatus)）"])
        }
        guard let o = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw NSError(domain: "mtgj", code: 4, userInfo: [NSLocalizedDescriptionKey: "服务器返回格式不对（HTTP \(outStatus)）"])
        }
        return o
    }

    func accDoRequest(_ act: String, _ p: [String: Any]) -> [String: Any] {
        let ud = UserDefaults.standard
        do {
            var path = ""
            var body: [String: Any] = [:]
            let phone = strVal(p["phone"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if act == "login" {
                path = "/api/auth/login"; body["phone"] = phone; body["password"] = strVal(p["password"])
            } else if act == "register" {
                path = "/api/auth/register"; body["phone"] = phone; body["password"] = strVal(p["password"])
                body["invite"] = strVal(p["invite"]).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            } else if act == "heartbeat" || act == "redeem" || act == "password" {
                let tok = ud.string(forKey: "acc_token") ?? ""
                if tok.isEmpty {
                    return ["ok": false, "error": "nologin", "message": act == "heartbeat" ? "还没有登录账号" : "还没有登录账号，请先登录"]
                }
                if act == "heartbeat" {
                    path = "/api/auth/heartbeat"; body["token"] = tok
                } else if act == "redeem" {
                    path = "/api/auth/redeem"; body["token"] = tok
                    body["code"] = strVal(p["code"]).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                } else {
                    path = "/api/auth/password"; body["token"] = tok
                    body["oldPassword"] = strVal(p["oldPassword"]); body["newPassword"] = strVal(p["newPassword"])
                }
            } else if act == "cloud" {
                /* 账号级云端：商品库（/api/lib/…）+ 上传状态同步（/api/sync/…），令牌只在原生这边加，不下发到页面 */
                let cp = strVal(p["path"])
                if !(cp.hasPrefix("/api/lib/") || cp.hasPrefix("/api/sync/")) {
                    return ["ok": false, "error": "bad_path", "message": "未知接口"]
                }
                let ctok = ud.string(forKey: "acc_token") ?? ""
                if ctok.isEmpty {
                    return ["ok": false, "error": "nologin", "message": "还没有登录账号，请先登录"]
                }
                var cb: [String: Any] = (p["body"] as? [String: Any]) ?? [:]
                cb["token"] = ctok
                return try accCloudPost(path: cp, body: cb)
            } else {
                return ["ok": false, "error": "bad_action", "message": "未知操作"]
            }
            body["deviceId"] = accDeviceId()
            body["deviceName"] = accDeviceName()
            body["appVersion"] = "5.77"
            let r = try accHttpJSON(method: "POST", path: path, body: body)
            if boolVal(r["ok"]) {
                if let tok = r["token"] as? String, !tok.isEmpty {
                    ud.set(tok, forKey: "acc_token")
                    var ph = phone
                    if let u = r["user"] as? [String: Any], !strVal(u["phone"]).isEmpty { ph = strVal(u["phone"]) }
                    ud.set(ph, forKey: "acc_phone")
                }
                let st = doubleVal(r["serverTime"]) > 0 ? doubleVal(r["serverTime"]) : Date().timeIntervalSince1970
                accSaveSync(st)
                var state = accStateDict()
                state["ok"] = true
                return state
            } else {
                let err = strVal(r["error"]).isEmpty ? "error" : strVal(r["error"])
                let msg = strVal(r["message"]).isEmpty ? "授权校验未通过" : strVal(r["message"])
                if act == "heartbeat" {
                    if err == "bad_token" || err == "no_user" { accClearToken() }
                    else {
                        ud.set(1, forKey: "acc_deny"); ud.set(err, forKey: "acc_err"); ud.set(msg, forKey: "acc_err_msg")
                    }
                }
                var out: [String: Any] = ["ok": false, "error": err, "message": msg]
                if r["expiresAt"] != nil { out["expiresAt"] = doubleVal(r["expiresAt"]) }
                return out
            }
        } catch {
            var em = error.localizedDescription
            if em.isEmpty { em = "请求异常" }
            return ["ok": false, "network": true, "error": "network",
                    "message": "连不上授权服务器（\(accServer())）：\(em)"]
        }
    }

    func handleAccAsync(reqJson: String, id: String) {
        let rid = Int(id.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let req = (try? JSONSerialization.jsonObject(with: Data(reqJson.utf8), options: []) as? [String: Any]) ?? [:]
        let act = strVal(req["a"])
        let p = (req["p"] as? [String: Any]) ?? [:]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let s = self else { return }
            var ok = false
            var out: [String: Any] = ["ok": false, "message": "请求异常"]
            if act == "health" {
                do {
                    let (code, _) = try s.accHttpRequest(method: "GET", path: "/api/health", body: nil)
                    out = ["ok": code == 200, "code": code, "message": code == 200 ? "授权服务器连接正常" : "服务器返回 HTTP \(code)"]
                    ok = (code == 200)
                } catch {
                    out = ["ok": false, "network": true, "message": "连不上授权服务器（\(s.accServer())）：\(error.localizedDescription)"]
                }
            } else if act == "update" {
                do {
                    let (code, data) = try s.accHttpRequest(method: "GET", path: "/api/app/version", body: nil)
                    if code == 200, let u = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                        out = u; ok = s.boolVal(u["ok"])
                    } else {
                        out = ["ok": false, "message": "检查更新失败（HTTP \(code)）"]
                    }
                } catch {
                    out = ["ok": false, "network": true, "message": "检查更新失败：\(error.localizedDescription)"]
                }
            } else {
                out = s.accDoRequest(act, p)
                ok = s.boolVal(out["ok"])
            }
            var outJson = "{}"
            if let d = try? JSONSerialization.data(withJSONObject: out, options: []),
               let t = String(data: d, encoding: .utf8) { outJson = t }
            let accJson = s.accStateJson()
            let okStr = ok ? "1" : "0"
            DispatchQueue.main.async {
                s.wv1.evaluateJavaScript("window.__IOS_ACC=\(s.jsStr(accJson));window.__accCb && window.__accCb(\(rid),\(s.jsStr(okStr)),\(s.jsStr(outJson)));",
                                         completionHandler: nil)
            }
        }
    }

    // MARK: - 导出 / 分享 / 跳转

    func saveCsv(name: String, text: String, share: Bool) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var safe = name.replacingOccurrences(of: "/", with: "_")
        if safe.isEmpty { safe = "清单.csv" }
        let url = dir.appendingPathComponent(safe)
        do {
            try text.data(using: .utf8)?.write(to: url)
            lastCsv = url
            if share { self.share(url) }
            else { toast("已保存到「文件 → 美团商品管家」") }
        } catch {
            toast("导出失败：\(error.localizedDescription)")
        }
    }

    func share(_ url: URL) {
        let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = ac.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(ac, animated: true, completion: nil)
    }

    func sharePath(_ p: String) {
        if p.hasPrefix("file://"), let u = URL(string: p) {
            share(u)
            return
        }
        if p.hasPrefix("data:"), let comma = p.firstIndex(of: ",") {
            let b64 = String(p[p.index(after: comma)...])
            if let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("share_\(Int(Date().timeIntervalSince1970)).jpg")
                try? d.write(to: f)
                share(f)
                return
            }
        }
        if FileManager.default.fileExists(atPath: p) { share(URL(fileURLWithPath: p)); return }
        toast("取不到这张原图")
    }

    func saveImageToAlbumAndOpenPdd(_ d: Data) {
        guard let img = UIImage(data: d) else { toast("图片解析失败"); return }
        let done: (Bool) -> Void = { [weak self] ok in
            DispatchQueue.main.async {
                if ok {
                    self?.toast("主图已存相册，正在打开拼多多…")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.openPddApp() }
                } else {
                    self?.toast("存相册失败：请到 设置 → 隐私与安全性 → 照片 里允许添加照片")
                }
            }
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
            guard st == .authorized || st == .limited else { done(false); return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: img)
            }) { ok, _ in done(ok) }
        }
    }

    func openPddApp() {
        for s in ["pinduoduo://com.xunmeng.pinduoduo/", "pinduoduo://"] {
            if let u = URL(string: s), UIApplication.shared.canOpenURL(u) {
                UIApplication.shared.open(u, options: [:], completionHandler: nil)
                return
            }
        }
        toast("没检测到拼多多 App，图片已保存在相册")
    }

    func identifyFile(_ p: String) {
        var path = p
        if path.hasPrefix("file://"), let u = URL(string: p) { path = u.path }
        if path.hasPrefix("data:"), let comma = path.firstIndex(of: ",") {
            let b64 = String(path[path.index(after: comma)...])
            if let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                saveImageToAlbumAndOpenPdd(d)
                return
            }
        }
        if let d = try? Data(contentsOf: URL(fileURLWithPath: path)), !d.isEmpty {
            saveImageToAlbumAndOpenPdd(d)
            return
        }
        toast("取不到这张原图")
    }

    /// 识图队列：一批主图一次全存相册，然后只打开一次拼多多（一个商品跳一次太频，容易被拼多多风控）
    func saveIdentBatch(_ json: String) {
        guard let d = json.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { toast("识图队列是空的"); return }
        var urls: [String] = []
        for o in arr {
            var u = strVal(o["u"])
            if u.isEmpty { continue }
            if u.hasPrefix("http://") { u = "https://" + u.dropFirst(7) }
            urls.append(u)
            if urls.count >= 30 { break }
        }
        if urls.isEmpty { toast("识图队列里没有可取的主图"); return }
        toast("正在把这 \(urls.count) 张主图存进相册…")
        let group = DispatchGroup()
        let lock = NSLock()
        var slots = [UIImage?](repeating: nil, count: urls.count)
        for (i, us) in urls.enumerated() {
            guard let u = URL(string: us) else { continue }
            group.enter()
            URLSession.shared.dataTask(with: u) { data, _, _ in
                if let d0 = data, let im = UIImage(data: d0) {
                    lock.lock(); slots[i] = im; lock.unlock()
                }
                group.leave()
            }.resume()
        }
        group.notify(queue: .main) { [weak self] in
            guard let s2 = self else { return }
            let imgs = slots.compactMap { $0 }
            if imgs.isEmpty { s2.toast("主图都没下载下来，检查网络后再试"); return }
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
                guard st == .authorized || st == .limited else {
                    DispatchQueue.main.async { s2.toast("没给相册权限：设置 → 隐私与安全性 → 照片 → 允许添加照片") }
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    for im in imgs { PHAssetChangeRequest.creationRequestForAsset(from: im) }
                }) { ok, _ in
                    DispatchQueue.main.async {
                        if ok {
                            s2.toast("已存 \(imgs.count) 张到相册 → 打开拼多多，搜索栏相机 → 相册 依次选")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { s2.openPddApp() }
                        } else {
                            s2.toast("存相册失败：请到 设置 → 隐私与安全性 → 照片 里允许添加照片")
                        }
                    }
                }
            }
        }
    }

    func shareImageURL(_ s: String) {
        var uu = s
        if uu.hasPrefix("http://") { uu = "https://" + uu.dropFirst(7) }
        guard let u = URL(string: uu) else { toast("图片地址不对"); return }
        toast("正在取主图…")
        URLSession.shared.dataTask(with: u) { [weak self] data, _, _ in
            guard let s2 = self else { return }
            guard let d = data, !d.isEmpty else {
                DispatchQueue.main.async { s2.toast("图片下载失败") }
                return
            }
            DispatchQueue.main.async { s2.saveImageToAlbumAndOpenPdd(d) }
        }.resume()
    }

    func openPdd(kw: String) {
        let enc = kw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let app = "pinduoduo://com.xunmeng.pinduoduo/search_result.html?search_key=\(enc)"
        if let u = URL(string: app), UIApplication.shared.canOpenURL(u) {
            UIApplication.shared.open(u, options: [:], completionHandler: nil)
            return
        }
        if let w = URL(string: "https://mobile.yangkeduo.com/search_result.html?search_key=\(enc)") {
            UIApplication.shared.open(w, options: [:], completionHandler: nil)
        }
    }

    // MARK: - 小工具

    func toast(_ m: String) {
        DispatchQueue.main.async {
            self.toastLabel?.removeFromSuperview()
            let lb = UILabel()
            lb.text = "  \(m)  "
            lb.numberOfLines = 0
            lb.font = UIFont.systemFont(ofSize: 14)
            lb.textColor = .white
            lb.backgroundColor = UIColor(white: 0, alpha: 0.78)
            lb.layer.cornerRadius = 10
            lb.clipsToBounds = true
            lb.textAlignment = .center
            let maxW = self.view.bounds.width - 80
            let sz = lb.sizeThatFits(CGSize(width: maxW, height: 400))
            lb.frame = CGRect(x: (self.view.bounds.width - min(sz.width + 24, maxW)) / 2,
                              y: self.view.bounds.height - 150,
                              width: min(sz.width + 24, maxW), height: min(max(sz.height + 18, 36), 260))
            lb.autoresizingMask = [.flexibleTopMargin]
            self.view.addSubview(lb)
            self.toastLabel = lb
            UIView.animate(withDuration: 0.25, delay: 2.4, options: [], animations: { lb.alpha = 0 }) { _ in lb.removeFromSuperview() }
        }
    }

    func preludeJS() -> String {
        var cfg = UserDefaults.standard.string(forKey: "cfg")
        if cfg == nil || (cfg ?? "").isEmpty {
            cfg = "{\"poi\":\"\(MainViewController.DEFAULT_POI)\",\"layout\":\"blur\",\"size\":\"800\",\"mode\":\"append\",\"batch\":\"0\",\"detailFrame\":\"0\",\"lastSpu\":\"\"}"
        }
        let scan = scanBackups()
        var s = "window.__IOS_CFG=\(jsStr(cfg!));"
        s += "window.__IOS_VER=\(jsStr(MainViewController.VER));"
        s += "window.__IOS_STATUS='{}';window.__IOS_LOGGED='0';"
        s += "window.__IOS_FS=\(jsStr(fsBase));"
        s += "window.__IOS_ACC_SERVER=\(jsStr(accServer()));"
        s += "window.__IOS_ACC=\(jsStr(accStateJson()));"
        s += "window.__IOS_LIB=\(jsStr(scan.lib));"
        s += "window.__IOS_BACKUP=\(jsStr(scan.backup));"
        s += "window.__IOS_DETFILES=\(jsStr(scan.detFiles));"
        return s
    }

    func loadAsset(_ name: String) -> String? {
        let ns = name as NSString
        guard let u = Bundle.main.url(forResource: ns.deletingPathExtension, withExtension: ns.pathExtension) else { return nil }
        return try? String(contentsOf: u, encoding: .utf8)
    }

    func jsStr(_ s: String) -> String {
        if let d = try? JSONSerialization.data(withJSONObject: [s], options: []),
           let arr = String(data: d, encoding: .utf8) {
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }

    func strVal(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    func intVal(_ any: Any?) -> Int {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) ?? 0 }
        return 0
    }

    func doubleVal(_ any: Any?) -> Double {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) ?? 0 }
        return 0
    }

    func boolVal(_ any: Any?) -> Bool {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        if let s = any as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }
}

final class InsecureAccDelegate: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}