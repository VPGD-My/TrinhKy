/*!
 * access-stats.js — Thống kê truy cập (gói dùng lại)
 * Không phụ thuộc thư viện nào. CSS tự chèn vào trang. Biểu đồ vẽ bằng SVG.
 *
 *   AccessStats.log(sb)                         // gọi 1 lần sau khi đăng nhập thành công
 *   AccessStats.mount(element, {                // vẽ trang thống kê (chỉ quản trị)
 *     sb,                                       // Supabase client (hoặc truyền fetchStats)
 *     fetchStats: async () => data,             // tùy chọn: tự lấy dữ liệu thay cho sb.rpc
 *     users:  [{ id, name, group, status }],    // danh sách người dùng của app (id khớp acc_me())
 *     groups: { KD: "Kinh doanh", RD: "R&D" },  // tùy chọn: tên nhóm; bỏ trống thì ẩn card "Theo nhóm"
 *     groupTitle: "Theo phòng ban",             // tùy chọn
 *     inactiveDays: 14,                         // tùy chọn: ngưỡng "Lâu không vào"
 *     color: "#2E7D22"                          // tùy chọn: màu chính
 *   })
 * status: "active" | "invited" (chưa kích hoạt) – người "removed" thì đừng truyền vào.
 */
(function (global) {
  "use strict";
  var WD = ["T2", "T3", "T4", "T5", "T6", "T7", "CN"],
      WDF = ["Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy", "Chủ nhật"];
  var esc = function (s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); };
  var wdi = function (d) { return (d.getDay() + 6) % 7; };
  var pad = function (n) { return String(n).padStart(2, "0"); };
  var dkey = function (d) { return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()); };
  var sod = function (d) { var x = new Date(d); x.setHours(0, 0, 0, 0); return x; };
  var fmtD = function (d) { d = new Date(d); return pad(d.getDate()) + "/" + pad(d.getMonth() + 1) + "/" + d.getFullYear(); };

  var CSS = '\
.acs{--acs-c:#2E7D22;--acs-text:#1F2A1D;--acs-muted:#6B7A68;--acs-line:rgba(0,0,0,.09);--acs-card:rgba(255,255,255,.72);--acs-soft:#F1F3F0;--acs-tint:#E6F4E4;--acs-warn-bg:#FFF2CC;--acs-warn:#8A5A00;\
font:14px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;color:var(--acs-text)}\
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]) .acs{--acs-c:#5FBF4A;--acs-text:#E7EFE5;--acs-muted:#9AAE96;--acs-line:rgba(255,255,255,.1);--acs-card:rgba(20,34,19,.7);--acs-soft:#22301F;--acs-tint:#22361F;--acs-warn-bg:#3A3115;--acs-warn:#E8C46B}}\
:root[data-theme="dark"] .acs{--acs-c:#5FBF4A;--acs-text:#E7EFE5;--acs-muted:#9AAE96;--acs-line:rgba(255,255,255,.1);--acs-card:rgba(20,34,19,.7);--acs-soft:#22301F;--acs-tint:#22361F;--acs-warn-bg:#3A3115;--acs-warn:#E8C46B}\
.acs *{box-sizing:border-box}\
.acs-head{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-bottom:10px}.acs-small{font-size:12px;color:var(--acs-muted)}\
.acs button{font:inherit;cursor:pointer;color:var(--acs-text)}\
.acs-btn{border:1px solid var(--acs-line);background:var(--acs-card);border-radius:8px;padding:4px 12px;font-size:12px}\
.acs-kpi{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px;margin-bottom:12px}\
.acs-kpi>div{border:1px solid var(--acs-line);border-radius:12px;padding:10px 14px;background:var(--acs-card);display:flex;flex-direction:column}\
.acs-kpi span{font-size:12px;color:var(--acs-muted)}.acs-kpi b{font-size:26px;line-height:1.2;color:var(--acs-c)}.acs-kpi i{font-style:normal;font-size:12px;color:var(--acs-muted)}\
.acs-card{border:1px solid var(--acs-line);border-radius:14px;padding:12px 16px;background:var(--acs-card);margin-bottom:12px;min-width:0}\
.acs-ch{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-bottom:6px}\
.acs-ch h3{margin:0;font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:var(--acs-muted);font-weight:700}.acs-ch h3 span{text-transform:none;letter-spacing:0;font-weight:500}\
.acs-seg{display:flex;gap:4px}.acs-seg button{border:1px solid var(--acs-line);background:transparent;border-radius:999px;padding:2px 11px;font-size:12px}\
.acs-seg button.on{border-color:var(--acs-c);color:var(--acs-c);font-weight:700;background:var(--acs-tint)}\
.acs-svg{width:100%;height:auto;display:block}.acs-svg .b{fill:var(--acs-c)}.acs-svg .g{stroke:var(--acs-line)}.acs-svg .l{fill:var(--acs-muted);font-size:10px}\
.acs-cap{font-size:12px;color:var(--acs-muted);margin:4px 0 0}\
.acs-2{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}\
.acs-cal{display:grid;grid-template-columns:24px repeat(53,minmax(0,1fr));grid-template-rows:14px repeat(7,auto);gap:3px;width:100%}\
.acs-cal .m{grid-row:1;font-size:10px;color:var(--acs-muted);white-space:nowrap}.acs-cal .d{grid-column:1;font-size:10px;color:var(--acs-muted);align-self:center;line-height:1}\
.acs-c{aspect-ratio:1/1;border-radius:3px;background:var(--acs-soft);min-width:0}\
.acs-c.l1{background:#B7E4A8}.acs-c.l2{background:#6CC458}.acs-c.l3{background:#2E9A1F}.acs-c.l4{background:#0C6602}\
.acs-leg{display:flex;justify-content:flex-end;align-items:center;gap:4px;font-size:11px;color:var(--acs-muted);margin-top:8px}.acs-leg .acs-c{width:11px;height:11px;display:inline-block}\
.acs-gp{padding:7px 0;border-bottom:1px solid var(--acs-line)}.acs-gp:last-child{border-bottom:0}\
.acs-gl{display:flex;align-items:baseline;gap:8px}.acs-gl b{font-size:13px}.acs-gl span{flex:1;font-size:11px;color:var(--acs-muted)}.acs-gl em{font-style:normal;font-weight:700}.acs-gl small{font-weight:500;color:var(--acs-muted)}\
.acs-bar{height:6px;border-radius:3px;background:var(--acs-soft);margin-top:5px;overflow:hidden}.acs-bar i{display:block;height:100%;background:var(--acs-c);border-radius:3px}\
.acs-tw{overflow-x:auto}.acs table{width:100%;border-collapse:collapse;font-size:13px}\
.acs th{font-weight:600;color:var(--acs-muted);text-align:left;padding:7px 8px;border-bottom:1px solid var(--acs-line);font-size:12px}.acs td{padding:7px 8px;border-bottom:1px solid var(--acs-line)}\
.acs-old{font-size:10px;font-weight:700;padding:0 6px;border-radius:5px;background:var(--acs-warn-bg);color:var(--acs-warn);white-space:nowrap}\
.acs-err{color:#B42318}\
@media (max-width:900px){.acs-2,.acs-kpi{grid-template-columns:1fr}}';

  function injectCss() { if (document.getElementById("acs-css")) return; var st = document.createElement("style"); st.id = "acs-css"; st.textContent = CSS; document.head.appendChild(st); }
  function niceMax(m) { if (m <= 5) return 5; var p = Math.pow(10, Math.floor(Math.log10(m))), f = m / p; return (f <= 2 ? 2 : f <= 5 ? 5 : 10) * p; }
  function bars(labels, vals, o) {
    o = o || {}; var W = o.w || 480, H = o.h || 160, pl = 26, pb = 20, pt = 8, n = vals.length, mx = niceMax(Math.max.apply(null, [1].concat(vals)));
    var cw = (W - pl - 4) / n, bw = Math.max(2, cw * (o.bw || .62)), ev = o.every || Math.ceil(n / 12);
    var y = function (v) { return pt + (H - pt - pb) * (1 - v / mx); };
    var g = [0, mx / 2, mx].map(function (t) { return '<line x1="' + pl + '" x2="' + W + '" y1="' + y(t) + '" y2="' + y(t) + '" class="g"/><text x="' + (pl - 5) + '" y="' + (y(t) + 3) + '" class="l" text-anchor="end">' + Math.round(t * 10) / 10 + '</text>'; }).join("");
    g += vals.map(function (v, i) { var x = pl + i * cw + (cw - bw) / 2, h = (H - pt - pb) * (v / mx);
      return (v > 0 ? '<rect x="' + x.toFixed(1) + '" y="' + y(v).toFixed(1) + '" width="' + bw.toFixed(1) + '" height="' + h.toFixed(1) + '" rx="2" class="b"><title>' + esc(labels[i]) + ': ' + Math.round(v * 10) / 10 + '</title></rect>' : "") +
        (i % ev === 0 ? '<text x="' + (pl + i * cw + cw / 2).toFixed(1) + '" y="' + (H - 5) + '" class="l" text-anchor="middle">' + esc(labels[i]) + '</text>' : ""); }).join("");
    return '<svg viewBox="0 0 ' + W + ' ' + H + '" class="acs-svg" role="img" aria-label="' + esc(o.aria || "Biểu đồ") + '">' + g + '</svg>';
  }

  function Stats(el, opt) {
    this.el = el; this.o = Object.assign({ inactiveDays: 14, groupTitle: "Theo nhóm" }, opt || {});
    this.mode = "d"; this.filter = "all"; this.data = null; this.err = ""; this.loading = false;
    el.classList.add("acs"); if (this.o.color) el.style.setProperty("--acs-c", this.o.color);
    var self = this;
    el.addEventListener("click", function (e) {
      var b = e.target.closest("[data-acs]"); if (!b) return; var a = b.getAttribute("data-acs"), v = b.getAttribute("data-v");
      if (a === "mode") { self.mode = v; self.render(); } else if (a === "filter") { self.filter = v; self.render(); } else if (a === "reload") self.load();
    });
    this.load();
  }
  Stats.prototype.load = async function () {
    this.loading = true; this.err = ""; this.render();
    try {
      if (this.o.fetchStats) this.data = await this.o.fetchStats();
      else { var r = await this.o.sb.rpc("fn_access_stats", { p_days: 400 }); if (r.error) throw r.error; this.data = r.data; }
      this.at = new Date();
    } catch (e) { this.err = (e && (e.message || e.error_description)) || String(e); }
    this.loading = false; this.render();
  };
  Stats.prototype.setUsers = function (users) { this.o.users = users; this.render(); };
  Stats.prototype.render = function () {
    var o = this.o, A = this.data, el = this.el;
    var head = '<div class="acs-head"><span class="acs-small">' + (A ? 'Dữ liệu từ ' + fmtD(A.first || new Date()) + ' · cập nhật ' + (this.at ? this.at.toLocaleTimeString("vi-VN", { hour: "2-digit", minute: "2-digit" }) : "") : "") + '</span><button class="acs-btn" data-acs="reload">Làm mới</button></div>';
    if (this.err) { el.innerHTML = head + '<p class="acs-err">' + esc(this.err) + '</p>'; return; }
    if (!A) { el.innerHTML = head + '<p class="acs-small">' + (this.loading ? "Đang tải thống kê…" : "") + '</p>'; return; }
    var now = new Date(), today = sod(now);
    var users = (o.users || []).filter(function (u) { return u.status !== "removed"; });
    var uMap = {}; users.forEach(function (u) { uMap[String(u.id)] = u; });
    var V = (A.visits || []).map(function (x) { return { u: String(x[0]), d: new Date(x[1] * 1000), g: x[2] || (uMap[String(x[0])] || {}).group || "" }; });
    if (!V.length) { el.innerHTML = head + '<div class="acs-card"><p class="acs-small">Chưa có lượt truy cập nào. Dữ liệu bắt đầu được ghi từ khi cài gói này.</p></div>'; return; }
    var first = A.first ? sod(new Date(A.first)) : today, since = sod(new Date(A.since)), start = first > since ? first : since;
    var inDays = function (n) { var c = new Date(today); c.setDate(c.getDate() - n + 1); return V.filter(function (v) { return v.d >= c; }); };
    var uniq = function (a) { return new Set(a.map(function (v) { return v.u; })).size; };
    var last = {}; Object.keys(A.last || {}).forEach(function (k) { last[String(k)] = new Date(A.last[k] * 1000); });
    var isOld = function (u) { var l = last[String(u.id)]; return !l || (now - l) > o.inactiveDays * 864e5; };
    var t1 = inDays(1), t7 = inDays(7), t30 = inDays(30), oldN = users.filter(isOld).length;
    var h = head + '<div class="acs-kpi"><div><span>Hôm nay</span><b>' + uniq(t1) + '</b><i>' + t1.length + ' lượt</i></div><div><span>7 ngày qua</span><b>' + uniq(t7) + '</b><i>' + t7.length + ' lượt</i></div><div><span>30 ngày qua</span><b>' + uniq(t30) + '</b><i>' + t30.length + ' lượt</i></div><div><span>Lâu không vào (&gt;' + o.inactiveDays + ' ngày)</span><b>' + oldN + '</b><i>trên ' + users.length + ' tài khoản</i></div></div>';
    // theo thời gian
    var L = [], K = [], c = new Map(), m = this.mode, i, d;
    if (m === "d") { for (i = 29; i >= 0; i--) { d = new Date(today); d.setDate(d.getDate() - i); K.push(dkey(d)); L.push(pad(d.getDate()) + "/" + pad(d.getMonth() + 1)); } V.forEach(function (v) { var k = dkey(v.d); c.set(k, (c.get(k) || 0) + 1); }); }
    else if (m === "w") { var m0 = new Date(today); m0.setDate(m0.getDate() - wdi(m0)); for (i = 11; i >= 0; i--) { d = new Date(m0); d.setDate(d.getDate() - 7 * i); K.push(dkey(d)); L.push(pad(d.getDate()) + "/" + pad(d.getMonth() + 1)); }
      V.forEach(function (v) { var x = sod(v.d); x.setDate(x.getDate() - wdi(x)); var k = dkey(x); c.set(k, (c.get(k) || 0) + 1); }); }
    else if (m === "m") { for (i = 11; i >= 0; i--) { d = new Date(today.getFullYear(), today.getMonth() - i, 1); K.push(d.getFullYear() + "-" + d.getMonth()); L.push(pad(d.getMonth() + 1) + "/" + String(d.getFullYear()).slice(2)); } V.forEach(function (v) { var k = v.d.getFullYear() + "-" + v.d.getMonth(); c.set(k, (c.get(k) || 0) + 1); }); }
    else { for (var yy = V[0].d.getFullYear(); yy <= today.getFullYear(); yy++) { K.push(String(yy)); L.push(String(yy)); } V.forEach(function (v) { var k = String(v.d.getFullYear()); c.set(k, (c.get(k) || 0) + 1); }); }
    h += '<div class="acs-card"><div class="acs-ch"><h3>Lượt truy cập theo thời gian</h3><div class="acs-seg">' + [["d", "Ngày"], ["w", "Tuần"], ["m", "Tháng"], ["y", "Năm"]].map(function (x) { return '<button class="' + (x[0] === m ? "on" : "") + '" data-acs="mode" data-v="' + x[0] + '">' + x[1] + '</button>'; }).join("") + '</div></div>' +
      bars(L, K.map(function (k) { return c.get(k) || 0; }), { w: 1100, h: 210, every: m === "d" ? 3 : 1, bw: .55, aria: "Lượt truy cập theo thời gian" }) + '</div>';
    // lịch kiểu GitHub
    var cs = new Date(today); cs.setDate(cs.getDate() - 364); cs.setDate(cs.getDate() - wdi(cs));
    var dc = new Map(), du = new Map(); V.forEach(function (v) { var k = dkey(v.d); dc.set(k, (dc.get(k) || 0) + 1); if (!du.has(k)) du.set(k, new Set()); du.get(k).add(v.u); });
    var cmax = Math.max.apply(null, [1].concat(Array.from(dc.values()))), lv = function (n) { return !n ? 0 : n <= cmax * .25 ? 1 : n <= cmax * .5 ? 2 : n <= cmax * .75 ? 3 : 4; };
    var tot = 0, cells = "", mons = "", lm = -1;
    for (var w = 0; w < 53; w++) { var d0 = new Date(cs); d0.setDate(d0.getDate() + w * 7); if (d0.getMonth() !== lm && d0.getDate() <= 7) { mons += '<div class="m" style="grid-column:' + (w + 2) + '">Th' + (d0.getMonth() + 1) + '</div>'; lm = d0.getMonth(); }
      for (var r = 0; r < 7; r++) { var dd = new Date(d0); dd.setDate(dd.getDate() + r); if (dd > today) continue; var kk = dkey(dd), n = dc.get(kk) || 0, nu = du.get(kk) ? du.get(kk).size : 0; tot += n;
        cells += '<div class="acs-c l' + lv(n) + '" style="grid-column:' + (w + 2) + ';grid-row:' + (r + 2) + '" title="' + WDF[r] + ' ' + fmtD(dd) + ' · ' + n + ' lượt' + (n ? ' · ' + nu + ' người' : '') + '"></div>'; } }
    h += '<div class="acs-card"><div class="acs-ch"><h3>' + tot + ' lượt truy cập <span>trong 12 tháng qua</span></h3></div><div class="acs-cal">' + mons + ["T2", "", "T4", "", "T6", "", ""].map(function (t, i) { return '<div class="d" style="grid-row:' + (i + 2) + '">' + t + '</div>'; }).join("") + cells +
      '</div><div class="acs-leg">Ít<span class="acs-c"></span><span class="acs-c l1"></span><span class="acs-c l2"></span><span class="acs-c l3"></span><span class="acs-c l4"></span>Nhiều</div></div>';
    // theo giờ / thứ / ngày trong tháng
    var hr = new Array(24).fill(0); V.forEach(function (v) { hr[v.d.getHours()]++; });
    var pk = hr.indexOf(Math.max.apply(null, hr)), wk = hr.slice(7, 20), lo = 7 + wk.indexOf(Math.min.apply(null, wk));
    var cW = new Array(7).fill(0), cD = new Array(32).fill(0); for (d = new Date(start); d <= today; d.setDate(d.getDate() + 1)) { cW[wdi(d)]++; cD[d.getDate()]++; }
    var wT = new Array(7).fill(0), dT = new Array(32).fill(0); V.forEach(function (v) { if (v.d >= start) { wT[wdi(v.d)]++; dT[v.d.getDate()]++; } });
    var wA = wT.map(function (t, i) { return cW[i] ? t / cW[i] : 0; }), dA = dT.slice(1).map(function (t, i) { return cD[i + 1] ? t / cD[i + 1] : 0; });
    var mxI = function (a) { return a.indexOf(Math.max.apply(null, a)); }, mnI = function (a) { return a.indexOf(Math.min.apply(null, a)); };
    h += '<div class="acs-2"><div class="acs-card"><div class="acs-ch"><h3>Theo giờ trong ngày</h3></div>' + bars(hr.map(function (_, i) { return i + "h"; }), hr, { every: 3, aria: "Theo giờ" }) + '<p class="acs-cap">Cao điểm ' + pk + ':00 · thấp điểm (7h–19h) ' + lo + ':00</p></div>' +
      '<div class="acs-card"><div class="acs-ch"><h3>Theo thứ trong tuần <span>(trung bình / ngày)</span></h3></div>' + bars(WD, wA, { every: 1, bw: .5, aria: "Theo thứ" }) + '<p class="acs-cap">Đông nhất ' + WDF[mxI(wA)] + ' · vắng nhất ' + WDF[mnI(wA)] + '</p></div></div>';
    var gCard = "";
    if (o.groups && Object.keys(o.groups).length) {
      var tt = t30.length || 1;
      gCard = '<div class="acs-card"><div class="acs-ch"><h3>' + esc(o.groupTitle) + ' <span>(30 ngày)</span></h3></div>' + Object.keys(o.groups).map(function (k) {
        var a = t30.filter(function (v) { return v.g === k; }), hh = new Array(24).fill(0), ww = new Array(7).fill(0); a.forEach(function (v) { hh[v.d.getHours()]++; ww[wdi(v.d)]++; });
        var mem = users.filter(function (u) { return u.group === k; }), seen = mem.filter(function (u) { return a.some(function (v) { return v.u === String(u.id); }); }).length, pc = Math.round(a.length / tt * 1000) / 10;
        return '<div class="acs-gp"><div class="acs-gl"><b>' + esc(o.groups[k]) + '</b><span>' + (a.length ? 'cao điểm ' + mxI(hh) + ':00 · nhiều nhất ' + WDF[mxI(ww)] + ' · ' : '') + seen + '/' + mem.length + ' người đã vào</span><em>' + a.length + ' <small>(' + (a.length ? pc : 0) + '%)</small></em></div><div class="acs-bar"><i style="width:' + (a.length ? Math.max(2, pc) : 0) + '%"></i></div></div>';
      }).join("") + '</div>';
    }
    h += '<div class="acs-2"><div class="acs-card"><div class="acs-ch"><h3>Theo ngày trong tháng <span>(trung bình)</span></h3></div>' + bars(dA.map(function (_, i) { return String(i + 1); }), dA, { every: 4, aria: "Theo ngày trong tháng" }) + '<p class="acs-cap">Cao nhất ngày ' + (mxI(dA) + 1) + ' · thấp nhất ngày ' + (mnI(dA) + 1) + '</p></div>' + (gCard || '<div></div>') + '</div>';
    // từng người
    var f = this.filter, rel = function (dt) { if (!dt) return "Chưa vào lần nào"; var nd = Math.floor((today - sod(dt)) / 864e5); return nd === 0 ? "Hôm nay " + dt.toLocaleTimeString("vi-VN", { hour: "2-digit", minute: "2-digit" }) : nd === 1 ? "Hôm qua" : nd + " ngày trước"; };
    var rows = users.filter(function (u) { return f === "all" || isOld(u); }).sort(function (a, b) { return (last[String(b.id)] || 0) - (last[String(a.id)] || 0); }).map(function (u) {
      var a = t30.filter(function (v) { return v.u === String(u.id); }), days = new Set(a.map(function (v) { return dkey(v.d); })).size;
      return '<tr><td>' + esc(u.name) + (u.status === "invited" ? ' <span class="acs-small">(chưa kích hoạt)</span>' : '') + '</td>' + (o.groups ? '<td>' + esc((o.groups || {})[u.group] || u.group || "") + '</td>' : '') + '<td>' + rel(last[String(u.id)]) + ' ' + (isOld(u) ? '<span class="acs-old">Lâu không vào</span>' : '') + '</td><td>' + days + '</td><td>' + a.length + '</td></tr>';
    }).join("");
    h += '<div class="acs-card"><div class="acs-ch"><h3>Từng người</h3><div class="acs-seg">' + [["all", "Tất cả"], ["old", "Lâu không vào"]].map(function (x) { return '<button class="' + (x[0] === f ? "on" : "") + '" data-acs="filter" data-v="' + x[0] + '">' + x[1] + '</button>'; }).join("") + '</div></div><div class="acs-tw"><table><thead><tr><th>Tên</th>' + (o.groups ? '<th>Nhóm</th>' : '') + '<th>Lần cuối</th><th>Số ngày có vào (30 ngày)</th><th>Lượt (30 ngày)</th></tr></thead><tbody>' + (rows || '<tr><td colspan="5" class="acs-small">Không có ai.</td></tr>') + '</tbody></table></div></div>';
    el.innerHTML = h;
  };

  global.AccessStats = {
    version: "1.0",
    log: function (sb) { try { var p = sb.rpc("fn_log_access"); if (p && p.then) p.then(function () {}, function () {}); } catch (e) {} },
    mount: function (el, opt) { injectCss(); if (typeof el === "string") el = document.querySelector(el); return new Stats(el, opt); }
  };
})(window);
