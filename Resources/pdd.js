/* 美团商品管家 iOS · 拼多多网页版「一键存主图+详情图」注入脚本（2.2.0）
   由原生 wvP 在 documentEnd 注入；页面右下角浮一个红色按钮，点了自动往下翻、收集 rawData/DOM 里的图，
   分好主图/详情图后 postMessage 给原生下载并存入相册（算法照电脑版 pddcore.py 移植）。 */
(function () {
  if (window.top !== window) return;
  if (window.__PDD_INSTALLED) return;
  window.__PDD_INSTALLED = 1;

  var MAIN_KEY = /(topgallery|gallery|swiper|slider|carousel|banner|thumb|mainimage|mainimg|viewimage|headimg|主图)/i;
  var DETAIL_KEY = /(detail|desc|content|richtext|longimage|decorate|图文|详情)/i;
  var GALLERY_CLS = /(swiper|slider|gallery|carousel|banner|slick)/i;
  var FEED_CLS = /(recommend|feed|similar|related|guess|hot-?list|goods-?list|list-?item|goodsitem|mall-?card|activity|coupon|rank|搜索|推荐|猜你喜欢)/i;
  var FEED_PATH = /(recommend|similar|guess|feeds?\b|feeds\[|related|hotlist|hot_?list|goodslist|goods_list)/i;
  var BAD_HOST = ["review-", "review.", "avatar", "commimg.pddpic.com/garner-api", "/review/", "mallchat", "promotion.pddpic.com"];

  function isImg(u) {
    if (typeof u !== "string" || u.length < 15) return false;
    if (!/^((https?:)?\/\/)/.test(u)) return false;
    var base = u.split("?")[0].toLowerCase();
    if (!/\.(jpg|jpeg|png|webp)/.test(base)) return false;
    if (/(logo|avatar|icon|qrcode|sprite|placeholder|watermark|loading|default)/.test(base)) return false;
    return true;
  }
  function norm(u) {
    if (!u) return "";
    u = String(u).trim();
    if (u.indexOf("//") === 0) u = "https:" + u;
    if (u.indexOf("pddpic.com") >= 0 || u.indexOf("yangkeduo") >= 0) u = u.split("?")[0];
    u = u.replace(/_(?:\d+x\d+|q\d+|sum|bg|b)\.(jpg|jpeg|png|webp)$/i, ".$1");
    return u;
  }
  function ikey(u) { return norm(u).split("?")[0].replace(/^https?:\/\//i, "").toLowerCase(); }
  function bad(u) {
    var s = (u || "").toLowerCase();
    for (var i = 0; i < BAD_HOST.length; i++) if (s.indexOf(BAD_HOST[i]) >= 0) return true;
    return false;
  }
  function dedupe(arr) {
    var seen = {}, out = [];
    for (var i = 0; i < arr.length; i++) {
      var k = ikey(arr[i]);
      if (!k || seen[k]) continue;
      seen[k] = 1;
      out.push(norm(arr[i]));
    }
    return out;
  }

  /* ---------- 从 window.rawData 等内嵌 JSON 里按路径找图片 ---------- */
  function walk(o, path, depth, out, seen, budget) {
    if (!o || depth > 9 || out.length > 1500 || budget.n > 90000) return;
    budget.n++;
    if (Object.prototype.toString.call(o) === "[object Array]") {
      for (var i = 0; i < o.length && i < 300; i++) walk(o[i], path + "[" + i + "]", depth + 1, out, seen, budget);
      return;
    }
    if (typeof o === "object") {
      for (var k in o) {
        if (budget.n > 90000) return;
        var v;
        try { v = o[k]; } catch (e) { continue; }
        if (typeof v === "string") {
          if (isImg(v) && !seen[v]) { seen[v] = 1; out.push({ path: path + "." + k, url: v }); }
        } else {
          walk(v, path + "." + k, depth + 1, out, seen, budget);
        }
      }
    }
  }

  /* ---------- 页面里已经渲染出来的 <img> ---------- */
  function domImgs() {
    var out = [];
    var list;
    try { list = document.querySelectorAll("img"); } catch (e) { return out; }
    for (var i = 0; i < list.length && i < 600; i++) {
      var e = list[i];
      var src = e.currentSrc || e.src || e.getAttribute("data-src") || e.getAttribute("data-original") || "";
      if (!isImg(src)) continue;
      var r;
      try { r = e.getBoundingClientRect(); } catch (e2) { r = { top: 0 }; }
      var pcls = "", p = e.parentElement;
      for (var j = 0; j < 4 && p; j++) { pcls += " " + ((p.className || "").toString()); p = p.parentElement; }
      out.push({
        src: src,
        w: e.naturalWidth || 0,
        h: e.naturalHeight || 0,
        cw: Math.round(r.width || 0),
        y: Math.round((r.top || 0) + (window.pageYOffset || 0)),
        cls: (e.className || "").toString(),
        pcls: pcls
      });
    }
    return out;
  }

  /* ---------- 主图 / 详情图切分（pddcore.split_main_detail 的 JS 版） ---------- */
  function splitPayload(payload) {
    var jsonMain = [], jsonDetail = [];
    var jis = payload.jsonImgs || [];
    for (var i = 0; i < jis.length; i++) {
      var path = jis[i].path || "", u = norm(jis[i].url);
      if (!u) continue;
      if (DETAIL_KEY.test(path)) jsonDetail.push(u);
      else if (MAIN_KEY.test(path)) jsonMain.push(u);
    }

    var domAll = payload.domImgs || [];
    var dom = [], domBig = [];
    for (var a = 0; a < domAll.length; a++) {
      var d = domAll[a];
      if (FEED_CLS.test((d.cls || "") + " " + (d.pcls || ""))) continue;
      dom.push(d);
      if ((d.w || 0) >= 350) domBig.push(d);
    }
    var domGallery = [];
    for (var b = 0; b < domBig.length; b++) {
      var dd = domBig[b];
      if (GALLERY_CLS.test((dd.cls || "") + " " + (dd.pcls || ""))) domGallery.push(dd);
    }
    if (!domGallery.length) {
      for (var c = 0; c < domBig.length; c++) if ((domBig[c].y || 0) < 900) domGallery.push(domBig[c]);
    }

    if (!jsonMain.length) {
      for (var m = 0; m < domGallery.length; m++) jsonMain.push(norm(domGallery[m].src));
    }

    if (!jsonDetail.length) {
      var mainBottom = 0;
      for (var n = 0; n < domGallery.length; n++) if ((domGallery[n].y || 0) > mainBottom) mainBottom = domGallery[n].y || 0;
      var det = [];
      for (var q = 0; q < domBig.length; q++) {
        var dd2 = domBig[q];
        if ((dd2.y || 0) <= mainBottom + 80) continue;
        var u2 = norm(dd2.src);
        if (!u2) continue;
        var h = dd2.h || 0, w = dd2.w || 0;
        var longStrip = h && w && (h / w) >= 1.3 && h >= 400;
        if (longStrip || w >= 600) det.push([dd2.y || 0, u2]);
      }
      det.sort(function (x, y) { return x[0] - y[0]; });
      for (var t = 0; t < det.length; t++) jsonDetail.push(det[t][1]);
    }

    if (!jsonMain.length && !jsonDetail.length) {
      var ordered = [];
      for (var z = 0; z < domBig.length; z++) {
        var uz = norm(domBig[z].src);
        if (uz) ordered.push([domBig[z].y || 0, uz]);
      }
      ordered.sort(function (x, y) { return x[0] - y[0]; });
      var urls = [];
      for (var w2 = 0; w2 < ordered.length; w2++) urls.push(ordered[w2][1]);
      jsonMain = urls.slice(0, 6);
      jsonDetail = urls.slice(6);
    }

    jsonMain = jsonMain.slice(0, 12);
    jsonDetail = jsonDetail.slice(0, 60);

    var cm = [], cd = [], ii;
    for (ii = 0; ii < jsonMain.length; ii++) if (!bad(jsonMain[ii])) cm.push(jsonMain[ii]);
    for (ii = 0; ii < jsonDetail.length; ii++) if (!bad(jsonDetail[ii])) cd.push(jsonDetail[ii]);
    if (cm.length) jsonMain = cm;
    if (cd.length) jsonDetail = cd;

    return { mains: dedupe(jsonMain), details: dedupe(jsonDetail) };
  }

  /* ---------- 商品名（只用来提示，取不到就算了） ---------- */
  function pickName(payload) {
    var nm = "";
    for (var i = 0; i < (payload.nameCands || []).length; i++) {
      var v = String(payload.nameCands[i] || "").trim();
      if (v.length >= 2 && !/登录|验证|拼多多/.test(v)) { nm = v; break; }
    }
    return nm || (payload.title || "").replace(/\s*[-_|－]\s*拼多多.*$/, "").trim();
  }
  function namesFromJson() {
    var out = [];
    function w2(o, depth, budget) {
      if (!o || depth > 8 || out.length > 8 || budget.n > 60000) return;
      budget.n++;
      if (Object.prototype.toString.call(o) === "[object Array]") { for (var i = 0; i < o.length && i < 50; i++) w2(o[i], depth + 1, budget); return; }
      if (typeof o === "object") {
        for (var k in o) {
          var v; try { v = o[k]; } catch (e) { continue; }
          if (typeof v === "string") {
            if (/(goods_?name|goods_?title|share_?subject)/i.test(k) && v.trim().length >= 2 && v.trim().length <= 100) out.push(v.trim());
          } else w2(v, depth + 1, budget);
        }
      }
    }
    ["rawData", "__NEXT_DATA__", "__INITIAL_STATE__"].forEach(function (k) {
      try { if (window[k]) w2(window[k], 0, { n: 0 }); } catch (e) { }
    });
    return out;
  }

  /* ---------- 页面加载过的图片请求（最后兜底） ---------- */
  function perfImgs() {
    var out = [];
    try {
      var es = performance.getEntriesByType("resource");
      for (var i = 0; i < es.length; i++) {
        var n = es[i].name || "";
        if (!/pddpic\.com/i.test(n)) continue;
        if (/imageView2\/2\/w\/(?:[1-9]\d?|1\d\d)\//.test(n)) continue;   /* 缩略图不要 */
        if (isImg(n)) out.push(n);
      }
    } catch (e) { }
    return out;
  }

  function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

  var btn = null, busy = false;

  function isGoodsPage() {
    try {
      var h = location.href || "";
      return /goods\.html|goods_id=|goods_detail/i.test(h);
    } catch (e) { return false; }
  }

  function ensureUI() {
    if (btn && document.body && document.body.contains(btn)) return true;
    if (!document.body) return false;
    btn = document.createElement("div");
    btn.id = "pddSaveAllBtn";
    btn.textContent = "一键存主图+详情图";
    btn.style.cssText = "position:fixed;right:12px;bottom:calc(88px + env(safe-area-inset-bottom,0px));z-index:2147483647;" +
      "background:#e02e24;color:#fff;font-size:15px;font-weight:700;padding:11px 16px;border-radius:24px;" +
      "box-shadow:0 4px 16px rgba(0,0,0,.38);border:2px solid #fff;display:none;max-width:78vw;" +
      "text-align:center;line-height:1.25;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;";
    btn.addEventListener("click", onSave, false);
    document.body.appendChild(btn);
    return true;
  }

  function tick() {
    try {
      if (!ensureUI()) return;
      if (busy) { btn.style.display = "block"; return; }
      btn.style.display = isGoodsPage() ? "block" : "none";
    } catch (e) { }
  }

  /* 2.2.2：原生自动模式（剪贴板读到拼多多链接 → 自动开商品页）调这个：商品页就直接开始采图，返回 "1"；不是商品页返回 "0" */
  window.__pddAuto = function () {
    try {
      if (busy) return "1";
      if (!ensureUI()) return "0";
      if (!isGoodsPage()) return "0";
      onSave();
      return "1";
    } catch (e) { return "0"; }
  };

  /* 原生回话：更新按钮文字；done=true 时解锁 */
  window.__pddMsg = function (s, done) {
    try {
      if (!ensureUI()) return;
      if (s) btn.textContent = String(s);
      if (done) { busy = false; btn.textContent = "一键存主图+详情图"; }
    } catch (e) { }
  };

  function post(o) {
    try { window.PDDJ.post(o); return true; } catch (e) { return false; }
  }

  async function onSave() {
    if (busy) return;
    busy = true;
    var oldTxt = btn.textContent;
    try {
      btn.textContent = "采集中…（自动往下翻，先别动）";
      await sleep(60);
      var lastH = -1, stale = 0;
      for (var i = 0; i < 40; i++) {
        var h = document.documentElement.scrollHeight || document.body.scrollHeight || 0;
        window.scrollBy(0, Math.max(500, Math.round(window.innerHeight * 0.85)));
        await sleep(300);
        if (i % 2 === 1) {
          if (h === lastH) { stale++; if (stale >= 2) break; } else { stale = 0; }
          lastH = h;
        }
      }
      window.scrollTo(0, 0);
      await sleep(250);

      btn.textContent = "正在整理图片…";
      await sleep(30);

      var payload = { url: location.href, title: document.title || "", jsonImgs: [], domImgs: domImgs(), nameCands: namesFromJson() };
      var seen = {};
      var budget = { n: 0 };
      ["rawData", "__NEXT_DATA__", "__INITIAL_STATE__", "__INITIAL_DATA__"].forEach(function (k) {
        try {
          if (window[k]) {
            var tmp = [];
            walk(window[k], k, 0, tmp, seen, budget);
            for (var j = 0; j < tmp.length; j++) if (!FEED_PATH.test(tmp[j].path)) payload.jsonImgs.push(tmp[j]);
          }
        } catch (e) { }
      });

      var sp = splitPayload(payload);
      var mains = sp.mains, details = sp.details;
      var mk = {};
      for (var m = 0; m < mains.length; m++) mk[ikey(mains[m])] = 1;
      details = details.filter(function (u) { return !mk[ikey(u)]; });

      if (!mains.length && !details.length) {
        var pf = perfImgs();
        if (pf.length) {
          var pfm = pf.slice(0, 6), pfd = pf.slice(6);
          mains = dedupe(pfm); details = dedupe(pfd);
        }
      }

      if (!mains.length && !details.length) {
        busy = false; btn.textContent = oldTxt || "一键存主图+详情图";
        post({ act: "toast", msg: "没抓到图：如果是登录页，先登录拼多多；如果是商品页，往下滑一下再点。" });
        return;
      }

      btn.textContent = "已抓到 主图" + mains.length + " + 详情图" + details.length + "，正在发给 App 保存…";
      post({ act: "save", payload: JSON.stringify({ name: pickName(payload), mains: mains, details: details, url: location.href }) });
      /* 等原生回 __pddMsg(..., true) 再解锁 */
    } catch (e) {
      busy = false;
      try { btn.textContent = oldTxt || "一键存主图+详情图"; } catch (e2) { }
      post({ act: "toast", msg: "采集出错：" + String((e && e.message) || e) });
    }
  }

  setInterval(tick, 800);
  tick();
})();