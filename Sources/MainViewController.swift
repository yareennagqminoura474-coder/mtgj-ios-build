import UIKit
import WebKit

class MainViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {

    static let VER = "iOS 1.6.1 · iPad UA + 自动回正错误页"
    static let DEFAULT_POI = "34939036"
    static let API_PAGE = "https://yiyao.meituan.com/main/frame"
    static let LOGIN_PAGE = "https://waimaie.meituan.com/new_fe/login_gw#/login"
    // 用户实测：iPad 上用 QQ 浏览器切「iPad UA」才能进商家后台；Android/桌面 UA 都会落到无权限页
    static let UA = "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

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
    var loginBar: UIView!
    var loginTitle: UILabel!
    var toastLabel: UILabel?

    var apiReady = false
    var probeOk = false
    var probeTry = 0
    var loginShowing = false
    var poiFixTried = false
    var errorReloadCount = 0
    var errorReloadPending = false
    var lastCsv: URL?
    var statusTimer: Timer?

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.97, alpha: 1)
        buildWebViews()
        buildLoginBar()
        let p = LocalServer.shared.start()
        if p > 0, let u = URL(string: "http://127.0.0.1:\(p)/app.html") {
            wv1.load(URLRequest(url: u))
        } else {
            toast("本地服务没起来：\(LocalServer.shared.lastError)")
        }
        wv2.load(URLRequest(url: URL(string: MainViewController.API_PAGE)!))
        NotificationCenter.default.addObserver(self, selector: #selector(onResume),
                                               name: Notification.Name("MTGJResume"), object: nil)
        statusTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.pushState()
        }
    }

    @objc func onResume() {
        wv1.evaluateJavaScript("window.__resume && window.__resume();", completionHandler: nil)
        pushState()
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
    }

    func buildLoginBar() {
        loginBar = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 52))
        loginBar.backgroundColor = .white
        loginBar.isHidden = true
        loginBar.autoresizingMask = [.flexibleWidth]

        let back = UIButton(type: .system)
        back.setTitle("← 回 App", for: .normal)
        back.frame = CGRect(x: 10, y: 10, width: 90, height: 34)
        back.addTarget(self, action: #selector(tapBack), for: .touchUpInside)
        loginBar.addSubview(back)

        let ok = UIButton(type: .system)
        ok.setTitle("我已完成登录", for: .normal)
        ok.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        ok.backgroundColor = UIColor(red: 1, green: 0.36, blue: 0.55, alpha: 1)
        ok.setTitleColor(.white, for: .normal)
        ok.layer.cornerRadius = 8
        ok.frame = CGRect(x: view.bounds.width - 132, y: 9, width: 122, height: 34)
        ok.autoresizingMask = [.flexibleLeftMargin]
        ok.addTarget(self, action: #selector(tapLoginDone), for: .touchUpInside)
        loginBar.addSubview(ok)

        loginTitle = UILabel(frame: CGRect(x: 106, y: 10, width: view.bounds.width - 244, height: 34))
        loginTitle.text = "登录美团商家后台"
        loginTitle.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        loginTitle.textAlignment = .center
        loginTitle.autoresizingMask = [.flexibleWidth]
        loginBar.addSubview(loginTitle)

        view.addSubview(loginBar)
    }

    @objc func tapBack() {
        hideLogin()
        toast("已回到 App，登录完再点「登录美团商家后台」里的「我已完成登录」")
    }

    @objc func tapLoginDone() {
        apiReady = false
        poiFixTried = false
        errorReloadCount = 0
        errorReloadPending = false
        hideLogin()
        toast("正在验证登录…")
        js1("window.__switchStage && window.__switchStage('retry','已提交登录，正在验证并读店铺号…')")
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
            toast("还没验证通过：确认已登录，再点「我已完成登录」")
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
        let why = payload.isEmpty ? "确认已登录后点「重试读店铺号」，或手动填店铺号" : "后端返回：\(payload)"
        js1("window.__switchStage && window.__switchStage('fail',\(jsStr("读不到店铺号：\(why)")))")
        toast("后台没连上：\(payload.isEmpty ? "请重试读店铺号或重新登录" : payload)")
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

    // MARK: - 网页回调

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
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
        DispatchQueue.main.async { self.handleJS(fn: fn, a: a, b: b) }
    }

    func handleJS(fn: String, a: String, b: String) {
        switch fn {
        case "setCfg":
            UserDefaults.standard.set(a, forKey: "cfg")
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
            sharePath(a)
        case "api":
            guard let d = a.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
            let rid = (o["id"] as? Int) ?? 0
            let name = (o["fn"] as? String) ?? ""
            let args = (o["args"] as? String) ?? "[]"
            runApi(kind: "api:\(rid)", fn: name, argsJSON: args)
        case "upload":
            guard let d = a.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
            let rid = (o["id"] as? Int) ?? 0
            let b64 = (o["b64"] as? String) ?? ""
            let name = (o["name"] as? String) ?? "a.jpg"
            var argsJSON = "[]"
            if let ad = try? JSONSerialization.data(withJSONObject: [b64, name], options: []),
               let s = String(data: ad, encoding: .utf8) { argsJSON = s }
            runApi(kind: "up:\(rid)", fn: "upload", argsJSON: argsJSON)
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

    func pushState() {
        let url = (wv2.url?.absoluteString ?? "").replacingOccurrences(of: "\"", with: "")
        if !loginShowing { scheduleErrorReloadIfNeeded(url) }
        let login = (apiReady && probeOk) ? 1 : 0
        let st = "{\"ready\":\(apiReady),\"probe\":\(probeOk),\"login\":\(login),\"url\":\"\(url)\"}"
        wv1.evaluateJavaScript("window.__IOS_STATUS=\(jsStr(st));window.__IOS_LOGGED=\(jsStr(login == 1 ? "1" : "0"));",
                               completionHandler: nil)
    }

    func js1(_ code: String) {
        wv1.evaluateJavaScript(code, completionHandler: nil)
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

    func shareImageURL(_ s: String) {
        guard let u = URL(string: s) else { toast("图片地址不对"); return }
        toast("正在下载图片…")
        URLSession.shared.dataTask(with: u) { [weak self] data, _, _ in
            guard let s2 = self else { return }
            guard let d = data, !d.isEmpty else {
                DispatchQueue.main.async { s2.toast("图片下载失败") }
                return
            }
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("pdd_\(Int(Date().timeIntervalSince1970)).jpg")
            try? d.write(to: f)
            DispatchQueue.main.async { s2.share(f) }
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
                              width: min(sz.width + 24, maxW), height: max(sz.height + 18, 36))
            lb.autoresizingMask = [.flexibleTopMargin]
            self.view.addSubview(lb)
            self.toastLabel = lb
            UIView.animate(withDuration: 0.25, delay: 2.4, options: [], animations: { lb.alpha = 0 }) { _ in lb.removeFromSuperview() }
        }
    }

    func preludeJS() -> String {
        let cfg = UserDefaults.standard.string(forKey: "cfg")
            ?? "{\"poi\":\"\(MainViewController.DEFAULT_POI)\"}"
        return "window.__IOS_CFG=\(jsStr(cfg));window.__IOS_VER=\(jsStr(MainViewController.VER));window.__IOS_STATUS='{}';window.__IOS_LOGGED='0';"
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
}
