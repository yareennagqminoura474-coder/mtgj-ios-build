/* 有觉物主图合成引擎（手机 WebView / 浏览器通用，纯 Canvas，无依赖）
 * 与电脑端 mtcore.frame_raw 完全同一套参数：
 *   FRAME_RECT (30,30,770,770)  FRAME_RADIUS 18  blur 版式 800x800 q90
 * 原则：商品等比 contain 居中，绝不裁切
 */
(function () {
  var OUT = 800;
  var RECT = [30, 30, 770, 770];
  var RADIUS = 18;

  /* 大图先降采样再用：手机内存小，6000px 竖长图直接塞进 800 画布容易 OOM */
  function loadImg(src, maxSide) {
    return new Promise(function (res, rej) {
      var im = new Image();
      im.onload = function () {
        try {
          var w = im.naturalWidth || im.width, h = im.naturalHeight || im.height;
          var M = maxSide || 1800;
          if (Math.max(w, h) > M) {
            var k = M / Math.max(w, h);
            var c = makeCanvas(Math.max(1, Math.round(w * k)), Math.max(1, Math.round(h * k)));
            var cx = c.getContext('2d');
            cx.imageSmoothingEnabled = true;
            cx.imageSmoothingQuality = 'high';
            cx.drawImage(im, 0, 0, c.width, c.height);
            im = null;
            res(c);
            return;
          }
          res(im);
        } catch (e) { res(im); }
      };
      im.onerror = function () { rej(new Error('图片读不了: ' + (src || '').slice(0, 40))); };
      im.src = src;
    });
  }

  function makeCanvas(w, h) {
    var c = document.createElement('canvas');
    c.width = w; c.height = h;
    return c;
  }

  function roundRectPath(ctx, x, y, w, h, r) {
    if (ctx.roundRect) {
      ctx.beginPath();
      ctx.roundRect(x, y, w, h, r);
      return;
    }
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.lineTo(x + w - r, y);
    ctx.quadraticCurveTo(x + w, y, x + w, y + r);
    ctx.lineTo(x + w, y + h - r);
    ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
    ctx.lineTo(x + r, y + h);
    ctx.quadraticCurveTo(x, y + h, x, y + h - r);
    ctx.lineTo(x, y + r);
    ctx.quadraticCurveTo(x, y, x + r, y);
    ctx.closePath();
  }

  /* 商品图 → 白底 800x800 → 柔焦满铺背景 + 圆角商品 + 叠边框 */
  function compose(img, frameImg, opt) {
    opt = opt || {};
    var size = opt.size || OUT;
    var rect = opt.rect || RECT;
    var radius = opt.radius == null ? RADIUS : opt.radius;
    var layout = opt.layout || 'blur';
    var k800 = size / 800;
    var x0 = Math.round(rect[0] * k800), y0 = Math.round(rect[1] * k800);
    var x1 = Math.round(rect[2] * k800), y1 = Math.round(rect[3] * k800);
    var bw = x1 - x0, bh = y1 - y0;

    var cv = makeCanvas(size, size);
    var ctx = cv.getContext('2d');
    ctx.fillStyle = '#ffffff';
    ctx.fillRect(0, 0, size, size);

    var w = img.naturalWidth || img.width, h = img.naturalHeight || img.height;
    if (!w || !h) return cv;

    // 背景：铺满（cover）+ 强模糊，边框内几乎不留白
    if (layout === 'blur') {
      var k = Math.max(bw / w, bh / h);
      var sw = bw / k, sh = bh / k;
      var sx = (w - sw) / 2, sy = (h - sh) / 2;
      var tmp = makeCanvas(bw, bh);
      var tctx = tmp.getContext('2d');
      tctx.imageSmoothingEnabled = true;
      tctx.imageSmoothingQuality = 'high';
      tctx.drawImage(img, sx, sy, sw, sh, 0, 0, bw, bh);
      // 先缩到 1/64 再放大，天然柔焦（和电脑端同一手法）
      var tiny = makeCanvas(Math.max(6, Math.round(bw / 64)), Math.max(6, Math.round(bh / 64)));
      tiny.getContext('2d').drawImage(tmp, 0, 0, tiny.width, tiny.height);
      ctx.save();
      ctx.imageSmoothingEnabled = true;
      ctx.imageSmoothingQuality = 'high';
      // 新内核支持 canvas filter 就再加一层高斯模糊，更接近电脑端
      var hasFilter = ('filter' in ctx);
      if (hasFilter) ctx.filter = 'blur(' + Math.max(8, Math.round(bw / 40)) + 'px)';
      ctx.drawImage(tiny, 0, 0, tiny.width, tiny.height, x0, y0, bw, bh);
      ctx.restore();
      if (hasFilter) ctx.filter = 'none';
    }

    // 商品：等比 contain 居中（不裁切，不拉伸）
    var kk = Math.min(bw / w, bh / h);
    var nw = Math.max(1, Math.round(w * kk)), nh = Math.max(1, Math.round(h * kk));
    var px = x0 + Math.round((bw - nw) / 2), py = y0 + Math.round((bh - nh) / 2);
    ctx.save();
    ctx.imageSmoothingEnabled = true;
    ctx.imageSmoothingQuality = 'high';
    if (layout !== 'white') {
      roundRectPath(ctx, px, py, nw, nh, Math.min(radius, Math.floor(nw / 2), Math.floor(nh / 2)));
      ctx.clip();
    }
    ctx.drawImage(img, 0, 0, w, h, px, py, nw, nh);
    ctx.restore();

    // 边框压在最上层
    if (frameImg) {
      ctx.drawImage(frameImg, 0, 0, size, size);
    }
    return cv;
  }

  function toJpeg(cv, q) {
    return cv.toDataURL('image/jpeg', q == null ? 0.9 : q);
  }

  window.MTCompose = {
    loadImg: loadImg,
    compose: compose,
    toJpeg: toJpeg,
    RECT: RECT,
    RADIUS: RADIUS
  };
})();