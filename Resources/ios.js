(function () {
  if (window.__IOS_READY) return;
  window.__IOS_READY = 1;
  function post(fn, a, b) {
    try {
      window.webkit.messageHandlers.mtgj.postMessage({ fn: fn, a: a == null ? '' : String(a), b: b == null ? '' : String(b) });
    } catch (e) { }
  }
  window.MTGJ = {
    platform: 'ios',
    cfg: function () { return window.__IOS_CFG || '{}'; },
    ver: function () { return window.__IOS_VER || 'iOS 版'; },
    status: function () { return window.__IOS_STATUS || '{}'; },
    logged: function () { return window.__IOS_LOGGED || '0'; },
    setCfg: function (j) { post('setCfg', j, ''); },
    toast: function (m) { post('toast', m, ''); },
    copyText: function (t) { post('copyText', t, ''); return '1'; },
    login: function () { post('login', '', ''); },
    logout: function () { post('logout', '', ''); },
    switchAcc: function () { post('switchAcc', '', ''); },
    reconnect: function () { post('reconnect', '', ''); },
    diag: function () { post('diag', '', ''); },
    api: function (id, fn, args) { post('api', JSON.stringify({ id: id, fn: fn, args: args || '[]' }), ''); },
    upload: function (id, b64, name) { post('upload', JSON.stringify({ id: id, b64: b64, name: name || 'a.jpg' }), ''); },
    framePath: function () { return 'frame.png'; },
    saveCsv: function (name, text) { post('saveCsv', name, text); return '分享已弹出'; },
    saveCsvDownload: function (name, text) { post('saveCsvDownload', name, text); return '已存到「文件」'; },
    shareLast: function () { post('shareLast', '', ''); },
    openPdd: function (kw) { post('openPdd', kw, ''); return '1'; },
    pddImg: function (url, id) { post('pddImg', url, id || ''); },
    pddFile: function (p, id) { post('pddFile', p, id || ''); },
    phList: function () { return '{"items":[]}'; },
    phFull: function () { return ''; }
  };
  /* iPad 版：把「最近照片」直接换成系统相册多选（选完照样按点选顺序套框上传） */
  function patch() {
    if (typeof window.openPh === 'function' && !window.__IOS_PH) {
      window.__IOS_PH = 1;
      window.openPh = function (kind) { try { pickFor(kind || 'single'); } catch (e) { } };
    }
    if (!window.__IOS_PH) setTimeout(patch, 300);
  }
  document.addEventListener('DOMContentLoaded', function () { setTimeout(patch, 0); });
  if (document.readyState !== 'loading') setTimeout(patch, 0);
})();
