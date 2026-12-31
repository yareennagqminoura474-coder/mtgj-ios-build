/* 美团商家后台接口层（跑在已经登录的 WebView 里，同源 fetch，自动带 cookie）
 * 接口与电脑端 mtcore.py 完全一致：
 *   列表 POST /reuse/health/product/retail/r/searchListPageV2
 *   详情 GET  /reuse/health/product/shangou/r/detailProductAndMedicine
 *   传图 POST /reuse/health/product/uploadPicContent/w/uploadImage
 *   保存 POST /reuse/health/product/retail/w/uniSave
 */
(function () {
  var API = 'https://yiyao.meituan.com';

  function enc(v) {
    if (v === null || v === undefined) return '';
    if (typeof v === 'boolean') return v ? 'true' : 'false';
    if (typeof v === 'object') return JSON.stringify(v);
    return String(v);
  }
  function qs(obj) {
    var p = new URLSearchParams();
    for (var k in obj) p.append(k, obj[k] === null || obj[k] === undefined ? '' : obj[k]);
    return p;
  }
  function uuid() {
    var s = 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) {
      var r = Math.random() * 16 | 0, v = c === 'x' ? r : (r & 0x3 | 0x8);
      return v.toString(16);
    });
    return s;
  }

  var SAVE_CONST = {
    auditScene: '0', auditSource: '1', checkActivitySkuModify: 'true',
    saveType: '1', skipAudit: 'false', useSuggestCategory: 'false',
    validType: '0', hsCodeId: ''
  };
  var SKU_KEYS = ['id', 'spec', 'price', 'unit', 'stock', 'weight', 'weightUnit', 'ladderPrice',
    'ladderNum', 'upcCode', 'upc', 'packageUpc', 'noAvailablePackageUpc', 'sourceFoodCode', 'skuCode', 'shelfNum',
    'minOrderCount', 'skuAttrs', 'oriPrice', 'skipUpcImg', 'commonProperty'];

  function buildSaveBody(d, poi) {
    var skus = [];
    (d.skus || []).forEach(function (s) {
      var o = {};
      SKU_KEYS.forEach(function (k) { if (k in s) o[k] = s[k]; });
      if (!('upc' in o)) o.upc = s.upcCode || '';
      if (!('skuAttrs' in o)) o.skuAttrs = [];
      if (!('commonProperty' in o)) o.commonProperty = null;
      skus.push(o);
    });
    var labels = (d.labels || []).map(function (x) {
      return { group_id: x.groupId, sub_attr: parseInt(x.subAttr || 0, 10) };
    });
    var tags = (d.tagList || []).map(function (x) {
      return { tagId: x.tagId, tagName: x.tagName };
    });
    var cat = d.category || {};
    var b = {
      spLabel: enc(!!d.spLabel),
      clueLabel: enc(!!d.clueLabel),
      id: enc(d.id || ''),
      spTitle: d.spTitle || '',
      productNameSupplement: d.productNameSupplement || '',
      description: d.description || '',
      picContent: d.picContent || '',
      spPicContent: d.spPicContent || '',
      spPicContentSwitch: enc(d.spPicContentSwitch || 0),
      shippingTimeX: d.shippingTimeX !== undefined && d.shippingTimeX !== null ? d.shippingTimeX : '-',
      skus: JSON.stringify(skus),
      attrList: JSON.stringify(d.attrList || []),
      picture: d.picture || '',
      labels: JSON.stringify(labels),
      isSp: enc(d.isSp !== undefined && d.isSp !== null ? d.isSp : 0),
      spId: enc(d.spId || ''),
      categoryId: enc(cat.categoryId || ''),
      categoryPath: enc(cat.categoryIdPath || ''),
      releaseType: enc(d.releaseType || 0),
      tagList: JSON.stringify(tags),
      limitSale: d.limitSale || '{"limitSale":false,"begin":"","end":"","type":1,"frequency":1,"count":0}',
      categoryAttrMap: JSON.stringify(d.categoryAttrMap || {}),
      auditStatus: enc(d.auditStatus || 0),
      sellStatus: enc(d.sellStatus || 0),
      missingRequiredInfo: enc(!!d.missingRequiredInfo),
      prescriptionRequired: enc(d.prescriptionRequired || 0),
      marketingPicList: d.marketingPicList ? JSON.stringify(d.marketingPicList) : '',
      marketingPicture: d.marketingPicture || '',
      industryPics: JSON.stringify(d.industryPics || []),
      spuSaleAttrMap: JSON.stringify(d.spuSaleAttrMap || {}),
      upcImage: d.upcImage || '',
      spVideoStatus: enc(d.spVideoStatus || 0),
      wmPoiId: enc(poi || ''),
      bizId: uuid()
    };
    for (var k in SAVE_CONST) b[k] = SAVE_CONST[k];
    return b;
  }

  async function call(path, method, body, isJson) {
    var opt = { method: method || 'GET', credentials: 'include' };
    if (body) {
      if (body instanceof URLSearchParams) {
        opt.headers = { 'content-type': 'application/x-www-form-urlencoded' };
        opt.body = body.toString();
      } else {
        opt.body = body;
      }
    }
    var r = await fetch(path, opt);
    var t = await r.text();
    if (t && t.charAt(0) === '<') throw new Error('登录已过期，点「登录后台」重新登录');
    if (isJson === false) return t;
    try { return JSON.parse(t); } catch (e) { throw new Error('返回看不懂: ' + t.slice(0, 80)); }
  }

  /* 列表项瘦身：桥上传输的字符串越小越稳（100 条原始数据能到几百 KB） */
  function trim(p) {
    var sku = (p.wmProductSkus || [])[0] || {};
    return {
      id: String(p.id || ''),
      name: p.name || p.spTitle || '',
      picture: p.picture || '',
      tagName: p.tagName || '',
      tagId: p.tagId || 0,
      sellStatus: p.sellStatus,
      isPlatformStopSell: p.isPlatformStopSell,
      upcCode: p.upcCode || '',
      sellCount: p.sellCount,
      wmProductSkus: [{
        id: sku.id, price: sku.price, stock: sku.stock, upcCode: sku.upcCode,
        shelfNum: sku.shelfNum, skuCode: sku.skuCode, spec: sku.spec, unit: sku.unit
      }]
    };
  }

  async function listPage(poi, page, size, kw, tagId, state) {
    var p = qs({
      wmPoiId: poi, pageNum: page || 1, pageSize: size || 100, needTag: 1,
      name: '', brandId: 0, tagId: tagId || 0, searchWord: kw || '', state: state || 0,
      sortType: '', sortKey: '', saleStatus: 0, limitSale: 0, needCombinationSpu: -1,
      noStockAutoClear: -1, problemType: 1, noSingleDeliveryType: 0
    });
    var d = await call(API + '/reuse/health/product/retail/r/searchListPageV2', 'POST', p);
    if (!d || d.code !== 0) throw new Error((d && d.msg) || '列表接口失败');
    var data = d.data || {};
    var raw = data.productList || [];
    return { list: raw.map(trim), total: data.totalCount || data.total || 0 };
  }

  async function allProducts(poi, maxPage) {
    var out = [], seen = {}, page = 1, guard = 0;
    maxPage = maxPage || 40;
    while (page <= maxPage && guard++ < 80) {
      var r = await listPage(poi, page, 100);
      if (!r.list.length) break;
      var fresh = 0;
      r.list.forEach(function (p) {
        if (!seen[p.id]) { seen[p.id] = 1; out.push(p); fresh++; }
      });
      if (!fresh) break;
      if (out.length >= (r.total || 0)) break;
      page++;
    }
    return out;
  }

  async function detail(spu, poi) {
    var u = API + '/reuse/health/product/shangou/r/detailProductAndMedicine?spuId=' +
      encodeURIComponent(spu) + '&wmPoiId=' + encodeURIComponent(poi);
    var d = await call(u, 'GET');
    if (!d || (d.code !== 0 && d.code !== null) && !d.data) throw new Error((d && d.msg) || '详情失败');
    return d.data || {};
  }

  async function save(d, poi, patch) {
    var body = buildSaveBody(d, poi);
    if (patch) for (var k in patch) body[k] = patch[k];
    var r = await call(API + '/reuse/health/product/retail/w/uniSave', 'POST', qs(body));
    if (r && r.code === 0) return { ok: true, data: r.data || {} };
    throw new Error((r && r.msg) || '保存失败');
  }

  async function upload(b64, name, mime) {
    var bin = atob(b64);
    var arr = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
    var blob = new Blob([arr], { type: mime || 'image/jpeg' });
    var fd = new FormData();
    fd.append('file', blob, name || 'a.jpg');
    var r = await fetch(API + '/reuse/health/product/uploadPicContent/w/uploadImage',
      { method: 'POST', credentials: 'include', body: fd });
    var t = await r.text();
    var d;
    try { d = JSON.parse(t); } catch (e) { throw new Error('图床返回看不懂: ' + t.slice(0, 80)); }
    if (d.code === 0 && d.data) return d.data;
    throw new Error(d.msg || '上传失败');
  }

  /* 把新图写到主图最前面
   * mode=append 追加（新图在前，原图往后排，超过 8 张截掉）
   * mode=top    新图在前；不足 8 张时保留原图最前面的 (8-N) 张 */
  async function setPictures(spu, poi, urls, mode) {
    var d = await detail(spu, poi);
    var old = (d.picture || '').split(',').filter(function (x) { return x; });
    var pics;
    if (mode === 'top') {
      var keep = Math.max(0, 8 - urls.length);
      pics = urls.concat(old.slice(0, keep));
    } else {
      pics = urls.concat(old);
    }
    pics = pics.slice(0, 8);
    await save(d, poi, { picture: pics.join(',') });
    return pics;
  }

  /* 压缩包套框：按位次一次写回多张主图
   * slots = {"0": "url0", "1": "url1", ...}：位次 i < 现有张数 → 替换该位；>= 现有张数 → 追加；最多 8 张 */
  async function applySlots(spu, poi, slots) {
    var d = await detail(spu, poi);
    var pics = (d.picture || '').split(',').filter(function (x) { return x; });
    var ks = [];
    for (var k in (slots || {})) if (Object.prototype.hasOwnProperty.call(slots, k)) ks.push(k);
    ks.sort(function (a, b) { return (parseInt(a, 10) || 0) - (parseInt(b, 10) || 0); });
    var hit = 0;
    for (var j = 0; j < ks.length; j++) {
      var i = parseInt(ks[j], 10);
      var u = slots[ks[j]];
      if (!u || isNaN(i) || i < 0 || i > 7) continue;
      if (i < pics.length) pics[i] = u; else pics.push(u);
      hit++;
    }
    if (!hit) throw new Error('没有可写入的主图位次');
    pics = pics.slice(0, 8);
    await save(d, poi, { picture: pics.join(',') });
    return pics;
  }

  /* ---------- 分类树 ---------- */
  async function tags(poi) {
    var p = qs({ wmPoiId: poi, needSmartSort: 'true' });
    var d = await call(API + '/reuse/health/product/retail/r/tagList', 'POST', p);
    if (!d || d.code !== 0) throw new Error((d && d.msg) || '分类拉取失败');
    return (d.data || {}).tagList || [];
  }

  /* ---------- 上下架 ---------- */
  async function setSell(spu, poi, on) {
    var d = await detail(spu, poi);
    await save(d, poi, { sellStatus: on ? '0' : '1' });
    return { ok: true, on: !!on };
  }

  /* ---------- 改资料：名称 / 补充语 / 价格 / 库存 / 条形码 / 店内码 ---------- */
  async function writeFields(spu, poi, f) {
    var d = await detail(spu, poi);
    var done = [];
    if (f.name != null && f.name !== '' && f.name !== d.spTitle) { d.spTitle = f.name; done.push('名称'); }
    if ('sub' in f && f.sub != null && f.sub !== (d.productNameSupplement || '')) {
      d.productNameSupplement = f.sub; done.push('补充语');
    }
    var skus = d.skus || [];
    for (var i = 0; i < skus.length; i++) {
      var s = skus[i];
      if (f.price !== '' && f.price != null) {
        var v = parseFloat(f.price);
        if (!isNaN(v) && Math.abs(v - parseFloat(s.price || 0)) > 1e-6) {
          s.price = v; s.oriPrice = v;
          if (done.indexOf('价格') < 0) done.push('价格');
        }
      }
      if (f.stock !== '' && f.stock != null) {
        var k = parseInt(f.stock, 10);
        if (!isNaN(k) && k !== parseInt(s.stock || 0, 10)) {
          s.stock = k;
          if (done.indexOf('库存') < 0) done.push('库存');
        }
      }
      if (f.upc !== '' && f.upc != null && f.upc !== (s.upcCode || '')) {
        s.upcCode = f.upc; s.packageUpc = f.upc;
        if (done.indexOf('条形码') < 0) done.push('条形码');
      }
      if (f.code !== '' && f.code != null && f.code !== (s.shelfNum || '')) {
        s.shelfNum = f.code;
        if (done.indexOf('店内码') < 0) done.push('店内码');
      }
    }
    if (!done.length) return { ok: true, done: [], msg: '没有改动' };
    await save(d, poi);
    return { ok: true, done: done };
  }

  /* ---------- 主图：换某一位 / 加一张 / 删一位 / 挪到第一位 ---------- */
  async function setMain(spu, poi, url, slot) {
    var d = await detail(spu, poi);
    var pics = (d.picture || '').split(',').filter(function (x) { return x; });
    var i = parseInt(slot, 10);
    if (isNaN(i) || i < 0) pics.push(url);
    else if (i < pics.length) pics[i] = url;
    else pics.push(url);
    await save(d, poi, { picture: pics.slice(0, 8).join(',') });
    return pics;
  }
  async function addMain(spu, poi, urls) {
    var d = await detail(spu, poi);
    var old = (d.picture || '').split(',').filter(function (x) { return x; });
    var pics = urls.concat(old).slice(0, 8);
    await save(d, poi, { picture: pics.join(',') });
    return pics;
  }
  async function delMain(spu, poi, slot) {
    var d = await detail(spu, poi);
    var pics = (d.picture || '').split(',').filter(function (x) { return x; });
    var i = parseInt(slot, 10);
    if (i >= 0 && i < pics.length) pics.splice(i, 1);
    await save(d, poi, { picture: pics.join(',') });
    return pics;
  }
  /* 一键清空这个商品的全部主图 / 全部详情图（只动这一个商品，不备份不还原） */
  async function clearMain(spu, poi) {
    var d = await detail(spu, poi);
    await save(d, poi, { picture: '' });
    return [];
  }
  async function clearDetail(spu, poi) {
    var d = await detail(spu, poi);
    await save(d, poi, { picContent: '' });
    return [];
  }
  async function moveMainFirst(spu, poi, slot) {
    var d = await detail(spu, poi);
    var pics = (d.picture || '').split(',').filter(function (x) { return x; });
    var i = parseInt(slot, 10);
    if (i > 0 && i < pics.length) { var x = pics.splice(i, 1)[0]; pics.unshift(x); }
    await save(d, poi, { picture: pics.join(',') });
    return pics;
  }

  /* 整组按给定顺序保存（拖动排序用） */
  async function setMainOrder(spu, poi, urls) {
    var d = await detail(spu, poi);
    var pics = (urls || []).filter(function (x) { return x; }).slice(0, 8);
    await save(d, poi, { picture: pics.join(',') });
    return pics;
  }
  async function setDetailOrder(spu, poi, urls) {
    var d = await detail(spu, poi);
    var pics = (urls || []).filter(function (x) { return x; }).slice(0, 30);
    await save(d, poi, { picContent: pics.join(',') });
    return pics;
  }

  /* ---------- 详情图：整组读 / 追加 / 删一位 ---------- */
  async function addDetail(spu, poi, urls) {
    var d = await detail(spu, poi);
    var old = (d.picContent || '').split(',').filter(function (x) { return x; });
    var pics = old.concat(urls).slice(0, 30);
    await save(d, poi, { picContent: pics.join(',') });
    return pics;
  }
  async function delDetail(spu, poi, idx) {
    var d = await detail(spu, poi);
    var pics = (d.picContent || '').split(',').filter(function (x) { return x; });
    var i = parseInt(idx, 10);
    if (i >= 0 && i < pics.length) pics.splice(i, 1);
    await save(d, poi, { picContent: pics.join(',') });
    return pics;
  }

  /* ---------- 读当前账号的店铺号（换账号后要用） ---------- */
  function scanPoi(s) {
    if (!s) return '';
    s = String(s);
    var m = s.match(/wmPoiId["']?\s*[:=]\s*["']?(\d{5,12})/i);
    if (m) return m[1];
    m = s.match(/poiId["']?\s*[:=]\s*["']?(\d{5,12})/i);
    if (m) return m[1];
    m = s.match(/[?&#]wmPoiId=(\d{5,12})/i);
    return m ? m[1] : '';
  }
  function wait(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
  function findPoiOnce() {
    var p = scanPoi(location.href); if (p) return p;
    try { p = scanPoi(window.name); if (p) return p; } catch (e) { }
    try { p = scanPoi(document.documentElement.outerHTML); if (p) return p; } catch (e) { }
    try {
      var ifs = document.querySelectorAll('iframe');
      for (var j = 0; j < ifs.length; j++) {
        p = scanPoi(ifs[j].getAttribute('src') || '');
        if (p) return p;
      }
    } catch (e) { }
    try {
      for (var i = 0; i < window.frames.length; i++) {
        var f = window.frames[i];
        try { p = scanPoi(f.location.href); if (p) return p; } catch (e) { }
        try { p = scanPoi(f.document.documentElement.outerHTML); if (p) return p; } catch (e) { }
      }
    } catch (e) { }
    try {
      if (window.performance && performance.getEntriesByType) {
        var es = performance.getEntriesByType('resource');
        for (var n = 0; n < es.length; n++) {
          p = scanPoi(es[n].name);
          if (p) return p;
        }
      }
    } catch (e) { }
    try {
      var arr = [localStorage, sessionStorage];
      for (var a = 0; a < arr.length; a++) {
        for (var k in arr[a]) {
          var v = arr[a].getItem(k);
          p = scanPoi(k + '=' + v);
          if (p) return p;
        }
      }
    } catch (e) { }
    try { p = scanPoi(document.cookie); if (p) return p; } catch (e) { }
    return '';
  }
  /* 页面可能还没渲染完：多试几次（默认 1 次，探活时给多次） */
  async function findPoiId(tries) {
    var n = tries || 1;
    for (var i = 0; i < n; i++) {
      var p = findPoiOnce();
      if (p) return p;
      if (i + 1 < n) await wait(400);
    }
    return '';
  }
  /* 页面上实在读不到：直接再拉一次后台壳页面，从返回的 HTML 里抠（换账号后常见） */
  async function fetchPagePoi() {
    var urls = [API + '/main/frame', API + '/main/product/list', API + '/main/home'];
    for (var i = 0; i < urls.length; i++) {
      try {
        var r = await fetch(urls[i], { credentials: 'include', headers: { 'Accept': 'text/html' } });
        var t = await r.text();
        var p = scanPoi(t);
        if (p) return p;
      } catch (e) { }
    }
    return '';
  }
  async function poi() {
    var p = await findPoiId(4);
    if (!p) { try { p = await fetchPagePoi(); } catch (e) { } }
    if (!p) throw new Error('没读到店铺号：在新账号后台点一次「商品列表」，再回来点「从后台读一次店铺号」');
    return p;
  }
  /* 登录探活：旧店铺号在新账号下没权限时，自动改用页面上读到的店铺号再试；
     页面还没渲染完的，等一会儿多试几轮，别一次判死（换账号卡“验证中”就是这里） */
  async function probe(poiId) {
    var err = null;
    try {
      var r = await listPage(poiId, 1, 1);
      return { total: r.total, poi: String(poiId) };
    } catch (e) { err = e; }
    for (var i = 0; i < 6; i++) {
      var p2 = '';
      try { p2 = await findPoiId(1); } catch (e2) { }
      if (p2 && String(p2) !== String(poiId)) {
        try {
          var r2 = await listPage(p2, 1, 1);
          return { total: r2.total, poi: String(p2) };
        } catch (e3) { err = e3; }
      }
      if (i === 2 || i === 5) {
        var pf = '';
        try { pf = await fetchPagePoi(); } catch (e4) { }
        if (pf && String(pf) !== String(poiId)) {
          try {
            var r3 = await listPage(pf, 1, 1);
            return { total: r3.total, poi: String(pf) };
          } catch (e5) { err = e5; }
        }
      }
      await wait(700);
    }
    throw err || new Error('探活失败：没读到店铺号，也没拉到商品');
  }

  window.__MT = {
    ready: true, host: API, uuid: uuid,
    list: listPage, all: allProducts, detail: detail, save: save,
    upload: upload, setPictures: setPictures, applySlots: applySlots, buildSaveBody: buildSaveBody,
    tags: tags, setSell: setSell, writeFields: writeFields,
    setMain: setMain, addMain: addMain, delMain: delMain, clearMain: clearMain, moveMainFirst: moveMainFirst,
    setMainOrder: setMainOrder, setDetailOrder: setDetailOrder,
    addDetail: addDetail, delDetail: delDetail, clearDetail: clearDetail,
    poi: poi, probe: probe,
    /* 给原生调用：执行一次调用并回报 */
    run: async function (rid, fn, args) {
      try {
        var r = await window.__MT[fn].apply(null, args || []);
        return { ok: true, data: r };
      } catch (e) {
        return { ok: false, msg: String((e && e.message) || e) };
      }
    }
  };
  return 'MT_OK';
})();