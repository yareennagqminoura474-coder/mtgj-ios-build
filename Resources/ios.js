(function () {
  if (window.__IOS_READY) return;
  window.__IOS_READY = 1;
  function post(fn, a, b) {
    try {
      window.webkit.messageHandlers.mtgj.postMessage({ fn: fn, a: a == null ? '' : String(a), b: b == null ? '' : String(b) });
    } catch (e) { }
  }
  function jparse(s, d) {
    try { var o = JSON.parse(s || ''); return (o && typeof o === 'object') ? o : d; } catch (e) { return d; }
  }
  var FS = window.__IOS_FS || '';
  var LIB = jparse(window.__IOS_LIB, {});
  var BACK = jparse(window.__IOS_BACKUP, { main: [], detail: [] });
  if (!BACK.main) BACK.main = [];
  if (!BACK.detail) BACK.detail = [];
  function bkCounts(arr) {
    var m = {};
    (arr || []).forEach(function (x) { if (x) m[String(x.code)] = parseInt(x.n, 10) || 0; });
    return m;
  }
  var BKM = bkCounts(BACK.main), BKD = bkCounts(BACK.detail);
  var DETFILES = jparse(window.__IOS_DETFILES, {});
  function mkBk(m) {
    return Object.keys(m).map(function (k) { return { code: k, n: m[k] }; }).filter(function (x) { return x.n > 0; })
      .sort(function (a, b) { return a.code < b.code ? -1 : 1; });
  }
  function fsUrl(sub, code, fn) {
    return FS + '/' + encodeURIComponent(sub) + '/' + encodeURIComponent(code) + '/' + encodeURIComponent(fn);
  }
  function posOf(name, prefix) {
    var m = String(name || '').match(new RegExp('^' + prefix + '(\\d+)', 'i'));
    return m ? parseInt(m[1], 10) : 0;
  }
  function libList(code) {
    code = String(code || '');
    var a = LIB[code];
    if (!a || !a.length) return [];
    return a.slice().sort(function (x, y) { return (x.pos || 0) - (y.pos || 0); });
  }

  /* ---------- 压缩包：纯 JS 解压（iOS 没有安卓的 zip 解压桥） ---------- */
  function u8decodeName(bytes, utf8Flag) {
    if (utf8Flag) { try { return new TextDecoder('utf-8').decode(bytes); } catch (e) { } }
    try { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); } catch (e) { }
    try { return new TextDecoder('gb18030').decode(bytes); } catch (e2) { }
    try { return new TextDecoder('gbk').decode(bytes); } catch (e3) { }
    var s = ''; for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]); return s;
  }
  function inflateRaw(u8) {
    if (typeof DecompressionStream === 'undefined') return Promise.reject(new Error('系统版本太旧，不支持在 iPad 上解压（需要 iOS 16.4+）'));
    try {
      var ds = new DecompressionStream('deflate-raw');
      var stream = new Blob([u8]).stream().pipeThrough(ds);
      return new Response(stream).arrayBuffer().then(function (ab) { return new Uint8Array(ab); });
    } catch (e) { return Promise.reject(new Error('系统不支持解压 deflate：' + (e.message || e))); }
  }
  function dosMs(dt, dd) {
    try {
      if (!dt && !dd) return Date.now();
      var sec = (dt & 31) * 2, min = (dt >> 5) & 63, hour = (dt >> 11) & 31;
      var day = dd & 31, mon = ((dd >> 5) & 15) - 1, year = ((dd >> 9) & 127) + 1980;
      var t = new Date(year, mon, day, hour, min, sec).getTime();
      return (isNaN(t) || t <= 0) ? Date.now() : t;
    } catch (e) { return Date.now(); }
  }
  async function unzipOne(file, idx, room, out) {
    var buf = await file.arrayBuffer();
    var u8 = new Uint8Array(buf), dv = new DataView(buf);
    var eocd = -1, minI = Math.max(0, u8.length - 65557);
    for (var i = u8.length - 22; i >= minI; i--) {
      if (dv.getUint32(i, true) === 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) throw new Error('打不开压缩包（不是 zip 或文件坏了）');
    var total = dv.getUint16(eocd + 10, true);
    var p = dv.getUint32(eocd + 16, true);
    var got = 0;
    for (var n = 0; n < total && got < room; n++) {
      if (p + 46 > u8.length || dv.getUint32(p, true) !== 0x02014b50) break;
      var flags = dv.getUint16(p + 8, true);
      var method = dv.getUint16(p + 10, true);
      var dt = dv.getUint16(p + 12, true), dd = dv.getUint16(p + 14, true);
      var compSize = dv.getUint32(p + 20, true), uncomp = dv.getUint32(p + 24, true);
      var nl = dv.getUint16(p + 28, true), el = dv.getUint16(p + 30, true), cl = dv.getUint16(p + 32, true);
      var lo = dv.getUint32(p + 42, true);
      var nmBytes = u8.subarray(p + 46, p + 46 + nl);
      p = p + 46 + nl + el + cl;
      var nm = u8decodeName(nmBytes, !!(flags & 0x800)).replace(/\\/g, '/');
      if (!nm || nm.charAt(nm.length - 1) === '/') continue;
      var low = nm.toLowerCase();
      if (low.indexOf('__macosx/') === 0 || low.indexOf('/__macosx/') >= 0) continue;
      var base0 = nm.substring(nm.lastIndexOf('/') + 1);
      if (!base0 || base0.charAt(0) === '.' || base0.charAt(0) === '~') continue;
      var dot = base0.lastIndexOf('.');
      var ext = dot >= 0 ? base0.substring(dot + 1).toLowerCase() : '';
      if (!(ext === 'jpg' || ext === 'jpeg' || ext === 'png')) continue;
      if (compSize === 0xffffffff || uncomp === 0xffffffff) continue;
      if (lo + 30 > u8.length || dv.getUint32(lo, true) !== 0x04034b50) continue;
      var lnl = dv.getUint16(lo + 26, true), lel = dv.getUint16(lo + 28, true);
      var ds = lo + 30 + lnl + lel;
      if (ds + compSize > u8.length) continue;
      var comp = u8.subarray(ds, ds + compSize), raw = null;
      if (method === 0) raw = comp;
      else if (method === 8) raw = await inflateRaw(comp);
      else continue;
      var mime = ext === 'png' ? 'image/png' : 'image/jpeg';
      var blob = new Blob([raw], { type: mime });
      out.push({ name: base0, file: URL.createObjectURL(blob), ms: dosMs(dt, dd), size: raw.length, _zip: idx });
      got++;
    }
    if (got === 0) {
      /* 可能是空包或者只有非图片文件，不算错误，交给上层判断 */
    }
    return got;
  }
  /* ---------- 原生选图桥（2.1.2）：不再靠 <input type=file> 弹 WebKit 系统面板 ----------
     iPadOS 18.x 上 WKUIDelegate 的 runOpenPanelWith 没被系统调，点了没反应；
     改成 JS 直接叫 App：Swift 弹自己的 PHPicker / UIDocumentPicker，选完写到 tmp，
     页面用同源 /pick/<文件名> 读回来变成 File 对象交给原来的逻辑。 */
  var NP = null, NPSEQ = 0;
  window.__iosNativePick = function (kind, cb) {
    var id = ++NPSEQ;
    NP = { id: String(id), cb: cb, kind: kind };
    try { window.__pickLogAdd && window.__pickLogAdd('nativePick ' + kind); } catch (e0) { }
    post('pickImages', kind, String(id));
  };
  window.__iosPickResult = async function (id, kind, names) {
    var cur = NP; if (!cur || String(cur.id) !== String(id)) return;
    NP = null;
    var files = [], bad = 0;
    if (names && names.length) {
      for (var i = 0; i < names.length; i++) {
        try {
          var r = await fetch('/pick/' + encodeURIComponent(names[i]), { cache: 'no-store' });
          if (!r.ok) { bad++; continue; }
          var b = await r.blob();
          var nm = kind === 'zip' ? names[i] : ('ios_' + (i + 1) + '.jpg');
          var ty = kind === 'zip' ? 'application/zip' : 'image/jpeg';
          files.push(new File([b], nm, { type: ty }));
        } catch (e) { bad++; }
      }
    }
    try { window.__pickLogAdd && window.__pickLogAdd('nativePick got ' + files.length + (bad ? (' bad' + bad) : '')); } catch (e1) { }
    try { cur.cb(files.length ? files : null); } catch (e2) { }
  };
  function pickZipJS(tok) {
    var done = false;
    function finish(ok, payload) {
      if (done) return; done = true;
      try { window.__zipPicked && window.__zipPicked(tok, ok, payload); } catch (e) { }
    }
    window.__iosNativePick('zip', async function (fs) {
      if (!fs || !fs.length) { finish(0, ''); return; }
      var items = [], zips = [], errs = [];
      var ZIPMAX = 8000;   /* 以前写死 400 张，全店 500 多个品只能读进来 400 张；和安卓一致放到 8000 */
      for (var i = 0; i < fs.length; i++) {
        if (items.length >= ZIPMAX) break;
        try {
          await unzipOne(fs[i], i, ZIPMAX - items.length, items);
          zips.push(fs[i].name || ('压缩包' + (i + 1)));
        } catch (e) {
          errs.push((fs[i].name || ('压缩包' + (i + 1))) + '：' + String((e && e.message) || e));
        }
      }
      var root = { zip: zips.length ? zips[0] : '', zips: zips, items: items, n: items.length, errs: errs };
      finish(1, JSON.stringify(root));
    });
  }

  /* ---------- 应用内相册网格（2.2.1）----------
     2.1.x/2.2.0 的时候 iOS 没有相册列表桥，openPh 被劫持成系统选图器（PHPicker）：
     点「批量配图」不排队、不显示第几个商品，直接弹相册选照片。
     现在原生 PhotoLib 把最近照片列表推过来（window.__IOS_PH），phList/phFull 用真数据，
     openPh 不再劫持 —— 跟安卓一样走 App 内相册网格。 */
  var PH_ASK_T = 0;
  function phAsk(force) {
    var now = Date.now();
    if (!force && now - PH_ASK_T < 1200) return;
    PH_ASK_T = now;
    post('phAsk', force ? '1' : '', '');
  }
  var _phRaw = null, _phArr = null;
  function phItems() {
    var raw = (typeof window.__IOS_PH === 'string') ? window.__IOS_PH : '';
    if (raw !== _phRaw) {
      _phRaw = raw;
      try { _phArr = JSON.parse(raw || '[]') || []; } catch (e) { _phArr = []; }
    }
    return _phArr || [];
  }
  function iosPhUi() {
    try {
      var tip = document.getElementById('phTip');
      if (!tip || !tip.parentNode) return;
      var btn = document.getElementById('iosPhMore');
      if (!btn) {
        btn = document.createElement('button');
        btn.id = 'iosPhMore';
        btn.className = 'mini';
        btn.textContent = '＋ 添加可读照片';
        btn.style.cssText = 'display:none;margin:0 0 8px 6px;color:#1b4f8a;font-weight:700';
        btn.onclick = function () { post('phLimited', '', ''); toast('在弹出的界面里把相册照片都勾上 → 完成，回来自动刷新'); };
        tip.parentNode.insertBefore(btn, tip.nextSibling);
      }
      btn.style.display = (window.__IOS_PH_LIMITED === 1 || window.__IOS_PH_LIMITED === '1') ? '' : 'none';
      if (window.__IOS_PH_PERM === 1 && tip.textContent && tip.textContent.indexOf('读取照片') >= 0) {
        tip.textContent = '还没给「读取相册」权限：弹窗里点「允许完全访问」；之前点过拒绝的，去 iPad「设置 → 隐私与安全性 → 照片 → 美团商品管家 → 所有照片」，回来点「刷新相册」';
      }
    } catch (e) { }
  }
  window.__iosPhUi = iosPhUi;
  setInterval(iosPhUi, 1200);
  /* iOS 没有安卓那种“把主图直接扔给拼多多识图”的系统通道（一调就会下载图片并弹分享面板、切走 App）。
     iOS 端配下一个商品用内置拼多多网页版「一键存图」或相册里已存好的图，这里不自动跳。 */
  /* 安卓专属能力在 iOS 上直接不展示/明确提示，避免点了没反应或误报 */
  function iosHideAndroidOnly() {
    try {
      var cards = document.querySelectorAll('#p4 .card');
      for (var i = 0; i < cards.length; i++) {
        var hs = cards[i].querySelectorAll('h3');
        for (var j = 0; j < hs.length; j++) {
          if ((hs[j].textContent || '').indexOf('上传后删相册原图') >= 0) cards[i].style.display = 'none';
        }
      }
      var btns = document.querySelectorAll('button[onclick="repairScan()"]');
      for (var k = 0; k < btns.length; k++) btns[k].style.display = 'none';
    } catch (e) { }
    if (!window.__IOS_NO_AUTODEL) {
      window.__IOS_NO_AUTODEL = 1;
      window.autoDelOn = function () { return false; };
      window.bulkMaybeDelete = function () { };
      window.repairScan = function () {
        if (typeof toast === 'function') toast('iOS 不支持扫描补缺：直接点那一组的「重选」重新挑图');
      };
    }
  }
  function patchPipeJump() {
    if (typeof window.pipeJump === 'function' && !window.__IOS_PIPEJUMP) {
      window.__IOS_PIPEJUMP = 1;
      window.__IOS_NO_PIPEJUMP = 1;
      window.pipeJump = function () { };
    }
    if (!window.__IOS_PIPEJUMP) setTimeout(patchPipeJump, 250);
  }
  if (document.readyState !== 'loading') setTimeout(patchPipeJump, 0);
  else document.addEventListener('DOMContentLoaded', function () { setTimeout(patchPipeJump, 0); });
  if (document.readyState !== 'loading') setTimeout(iosHideAndroidOnly, 0);
  else document.addEventListener('DOMContentLoaded', function () { setTimeout(iosHideAndroidOnly, 0); });

  window.MTGJ = {
    platform: 'ios',
    cfg: function () { return window.__IOS_CFG || '{}'; },
    ver: function () { return window.__IOS_VER || 'iOS 版'; },
    verCode: function () { return '999999'; },
    status: function () { return window.__IOS_STATUS || '{"ready":false,"probe":false,"login":0,"url":""}'; },
    logged: function () { return window.__IOS_LOGGED || '0'; },
    setCfg: function (j) { post('setCfg', j, ''); },
    toast: function (m) { post('toast', m, ''); },
    copyText: function (t) { post('copyText', t, ''); return '1'; },
    login: function () { post('login', '', ''); },
    logout: function () { post('logout', '', ''); },
    switchAcc: function () { post('switchAcc', '', ''); },
    reconnect: function () { post('reconnect', '', ''); },
    diag: function () { post('diag', '', ''); },
    reloadUi: function () { post('reloadUi', '', ''); return '1'; },
    diagExtra: function () { return window.__IOS_DIAG_EXTRA || ''; },
    api: function (id, fn, args) { post('api', JSON.stringify({ id: id, fn: fn, args: args || '[]' }), ''); },
    upload: function (id, b64, name) { post('upload', JSON.stringify({ id: id, b64: b64, name: name || 'a.jpg' }), ''); },
    framePath: function () { return 'frame.png'; },
    saveCsv: function (name, text) { post('saveCsv', name, text); return '分享已弹出'; },
    saveCsvDownload: function (name, text) { post('saveCsvDownload', name, text); return '已存到「文件」'; },
    shareLast: function () { post('shareLast', '', ''); },
    openPdd: function (kw) { post('openPdd', kw, ''); return '1'; },
    pddOpen: function (u) { post('pddOpen', u || '', ''); return '1'; },
    /* 2.2.2：自动读剪贴板里的拼多多链接（原生回 window.__pddClip(url)）；pddAuto=自动开商品页抓图 */
    pddClip: function () { post('pddClip', '', ''); return '1'; },
    pddAuto: function (u) { post('pddAuto', u || '', ''); return '1'; },
    pddImg: function (url, id) { post('pddImg', url, id || ''); },
    pddFile: function (p, id) { post('pddFile', p, id || ''); },
    identSaveBatch: function (j, b) { post('identSaveBatch', j || '[]', ''); return '1'; },
    eleShow: function (a, b) { post('eleShow', a || '1', ''); },
    eleHide: function (a, b) { post('eleHide', a || '1', ''); },
    eleReload: function (a, b) { post('eleReload', a || '1', ''); },
    eleState: function (a, b) { return window.__IOS_ELE || '{}'; },
    eleEval: function (id, code) { post('eleEval', String(id), String(code)); },
    eleUp: function (id, url) { post('eleUp', String(id), String(url)); },
    pickHint: function (k) { post('pickHint', k || 'image', ''); return '1'; },
    pickImages: function (kind, id) { post('pickImages', kind || 'photo', id == null ? '' : String(id)); return '1'; },

    /* ---------- 账号授权桥 ---------- */
    accState: function () { return window.__IOS_ACC || '{"ok":false,"valid":false,"loggedIn":false,"status":"nologin","message":"授权状态读取失败"}'; },
    accServer: function () { return window.__IOS_ACC_SERVER || 'https://124.221.18.143'; },
    accSetServer: function (s) {
      var v = String(s == null ? '' : s).trim();
      if (v.length > 0) {
        if (!/^https?:\/\//i.test(v)) v = 'http://' + v;
        while (v.length && v.charAt(v.length - 1) === '/') v = v.slice(0, -1);
        window.__IOS_ACC_SERVER = v;
        post('accSetServer', v, '');
      }
      return window.__IOS_ACC_SERVER || 'https://124.221.18.143';
    },
    accLogout: function () {
      post('accLogout', '', '');
      window.__IOS_ACC = '{"ok":true,"valid":false,"loggedIn":false,"status":"nologin","message":"请用手机号登录账号"}';
      return '1';
    },
    accAsync: function (reqJson, id) { post('accAsync', reqJson || '{}', String(id == null ? '0' : id)); },
    accOpenAdmin: function () { post('accOpenAdmin', '', ''); return '1'; },
    accOpenUrl: function (u) { post('accOpenUrl', u, ''); return '1'; },

    /* ---------- 备份 / 商品库 ---------- */
    saveRaw: function (code, name, b64, extra) {
      code = String(code || '').replace(/[^0-9A-Za-z_-]/g, '').slice(0, 48) || 'UNKNOWN';
      name = String(name || 'img').replace(/[\\\/:*?"<>|]/g, '_');
      var isDet = /^XD/i.test(name);
      var sub = isDet ? '无框详情图' : '无框原图';
      var fn = name + '.jpg';
      var u = fsUrl(sub, code, fn);
      if (isDet) {
        var dset = DETFILES[code] || (DETFILES[code] = {});
        if (!dset[fn]) { dset[fn] = 1; if (!BKD[code]) BKD[code] = 0; BKD[code]++; }
        else if (!BKD[code]) { BKD[code] = Object.keys(dset).length; }
      } else {
        var arr = LIB[code] || (LIB[code] = []);
        var pos = posOf(name, 'ZS');
        var ex = null; for (var i = 0; i < arr.length; i++) if (arr[i].name === fn) { ex = arr[i]; break; }
        if (ex) { ex.file = u; ex.pos = pos; ex.size = Math.round(String(b64 || '').length * 0.75); }
        else {
          arr.push({ name: fn, file: u, pos: pos, size: Math.round(String(b64 || '').length * 0.75), ms: Date.now() });
          if (!BKM[code]) BKM[code] = 0;
          BKM[code]++;
        }
        if (!arr.length) { /* 空数组时上面的 if 不会进，但保险 */ if (!BKM[code]) BKM[code] = 0; BKM[code]++; }
        arr.sort(function (a, b) { return (a.pos || 0) - (b.pos || 0); });
      }
      post('saveRaw', JSON.stringify({ code: code, name: name, b64: b64, sub: sub }), '');
      return '下载/美团商品管家/' + sub + '/' + code + '/' + fn;
    },
    libPhotos: function (code) {
      var items = libList(code);
      return JSON.stringify({ ok: items.length ? 1 : 0, items: items });
    },
    libThumbs: function (code) {
      var items = libList(code);
      return JSON.stringify({ ok: items.length ? 1 : 0, items: items });
    },
    libCount: function (code) { return JSON.stringify({ n: libList(code).length }); },
    libAll: function () {
      var mp = {};
      Object.keys(LIB).forEach(function (code) {
        var n = 0; (LIB[code] || []).forEach(function (x) { if (x && x.file) n++; });
        if (n) { if (!mp[code]) mp[code] = { code: code, m: 0, d: 0 }; mp[code].m = n; }
      });
      Object.keys(DETFILES).forEach(function (code) {
        var v = DETFILES[code], n = 0;
        if (v && v.length) n = v.length; else if (v) n = Object.keys(v).length;
        if (n) { if (!mp[code]) mp[code] = { code: code, m: 0, d: 0 }; mp[code].d = n; }
      });
      var codes = Object.keys(mp).sort().map(function (k) { return mp[k]; });
      var tm = 0, td = 0; codes.forEach(function (x) { tm += x.m; td += x.d; });
      return JSON.stringify({ ok: 1, codes: codes, tm: tm, td: td });
    },
    libDetailPhotos: function (code) {
      code = String(code || '');
      var v = DETFILES[code], items = [];
      if (v && v.length) {
        v.forEach(function (x) { items.push({ name: x.name || '', file: x.file || '', pos: (x.pos != null ? x.pos : posOf(x.name || '', 'XD')) }); });
      } else if (v) {
        Object.keys(v).forEach(function (fn) {
          items.push({ name: fn, file: fsUrl('无框详情图', code, fn), pos: posOf(fn, 'XD') });
        });
      }
      items = items.filter(function (x) { return !!x.file; }).sort(function (a, b) { return (a.pos || 0) - (b.pos || 0); });
      return JSON.stringify({ ok: items.length ? 1 : 0, items: items });
    },
    backupStats: function () { return JSON.stringify({ main: mkBk(BKM), detail: mkBk(BKD) }); },
    backupDel: function (code, kind) {
      code = String(code || '');
      var isDet = kind === 'detail';
      var m = isDet ? BKD : BKM;
      var n = m[code] || 0;
      if (m[code]) { delete m[code]; }
      if (!isDet) { delete LIB[code]; } else { delete DETFILES[code]; }
      post('backupDel', code, isDet ? 'detail' : 'main');
      return String(n);
    },
    migrateDetail: function () { return '0'; },

    /* ---------- 失败清单 / 压缩包失败存档 ---------- */
    bulkFailSave: function (fn, b64) {
      post('failSave', JSON.stringify({ kind: 'bulk', key: String(fn || 'img.jpg'), b64: b64 }), '');
      return String(fn || 'img.jpg');
    },
    bulkFailTxt: function (fn, txt) {
      post('failTxt', JSON.stringify({ kind: 'bulk', key: String(fn || '失败.txt'), text: String(txt || '') }), '');
      return '1';
    },
    zbFailSave: function (runTag, fn, b64) {
      post('failSave', JSON.stringify({ kind: 'zip', key: String(runTag || 'run'), name: String(fn || 'img.jpg'), b64: b64 }), '');
      return String(fn || 'img.jpg');
    },
    zbFailTxt: function (runTag, fn, txt) {
      post('failTxt', JSON.stringify({ kind: 'zip', key: String(runTag || 'run'), name: String(fn || '失败清单.txt'), text: String(txt || '') }), '');
      return '1';
    },

    /* ---------- 压缩包 ---------- */
    pickZip: function (token) { try { pickZipJS(String(token || '')); } catch (e) { try { window.__zipPicked && window.__zipPicked(token, 0, String((e && e.message) || e)); } catch (e2) { } } },

    /* ---------- 相册 / 系统能力（2.2.1：相册列表走原生 PhotoLib，真数据） ---------- */
    phList: function (n, sort) {
      if (window.__IOS_PH_PERM === 1 || typeof window.__IOS_PH !== 'string') { phAsk(false); return '{"perm":1,"more":false,"items":[]}'; }
      var all = phItems();
      var want = Math.max(1, Math.min(2000, parseInt(n, 10) || 300));
      var top = all.slice(0, want);            /* 原生的列表是最新在前 */
      var more = all.length > want;
      if (sort === 'asc') top = top.slice().reverse();   /* 跟安卓一样：升序＝这一档里最旧的排前、最新的排后 */
      return JSON.stringify({ perm: 0, more: more, items: top });
    },
    phFull: function (id) {
      id = String(id == null ? '' : id);
      if (!id || id.indexOf('ios:') === 0) return '';
      return location.origin + '/ph/f/' + encodeURIComponent(id);
    },
    phHashes: function () { return '{}'; },
    prefetch: function () { return ''; },
    split: function () { return '0'; },
    getJump: function () { return '0'; },
    setJump: function () { return '0'; },
    canAllFiles: function () { return '1'; },
    openAllFiles: function () { return '0'; },
    deletePaths: function () { return '0'; }
  };
})();