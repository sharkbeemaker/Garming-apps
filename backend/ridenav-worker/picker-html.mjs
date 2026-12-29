/** Mobile-first high-detail AMap + Satellite + OSM cycling waypoint picker with automatic GCJ-02 <-> WGS-84 conversion. */

export const WAYPOINT_PICKER_HTML = `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no" />
<title>RideNav 精细选点 · 高德/微信联动</title>
<link rel="manifest" href="/manifest.webmanifest" />
<link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/leaflet@1.9.4/dist/leaflet.css" />
<style>
  :root{--bg:#090c10;--panel:#111822;--line:#263547;--cyan:#00e5ff;--amber:#f5c518;--red:#ff2e4c;--text:#eef4fa;--dim:#8ba0b8}
  *{box-sizing:border-box}
  body{margin:0;background:var(--bg);color:var(--text);font-family:system-ui,-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;height:100dvh;display:flex;flex-direction:column;overflow:hidden}
  .topbar{background:var(--panel);border-bottom:1px solid var(--line);padding:8px 10px;display:flex;flex-direction:column;gap:6px;z-index:500}
  .row{display:flex;gap:6px;align-items:center}
  input,select,button{font-size:14px;border-radius:6px;border:1px solid var(--line);background:#0c121a;color:var(--text);padding:7px 10px;outline:none}
  input:focus,select:focus{border-color:var(--cyan)}
  button{background:var(--cyan);color:#04121a;font-weight:700;border:none;cursor:pointer;white-space:nowrap}
  button.sec{background:#1a2635;color:var(--text);border:1px solid var(--line);font-weight:500}
  button.amber{background:var(--amber);color:#141004}
  button.red{background:var(--red);color:#fff;padding:4px 9px;font-size:12px}
  #q{flex:1;min-width:0}
  #tok{width:84px;text-align:center;font-family:monospace;font-weight:700;color:var(--amber)}
  .map-wrap{position:relative;flex:1;min-height:0}
  #map{width:100%;height:100%;background:#0e151f}
  .layers{position:absolute;top:10px;right:10px;z-index:450;display:flex;gap:4px;background:rgba(11,16,22,.88);padding:4px;border-radius:8px;border:1px solid var(--line);backdrop-filter:blur(6px)}
  .layers button{padding:5px 9px;font-size:12px;border-radius:5px;background:transparent;color:var(--dim);font-weight:600}
  .layers button.on{background:var(--cyan);color:#04121a}
  .badge{position:absolute;bottom:10px;left:10px;z-index:450;background:rgba(11,16,22,.86);border:1px solid var(--line);color:var(--dim);font-size:11px;padding:4px 8px;border-radius:5px;pointer-events:none}
  .badge b{color:var(--cyan)}
  #results{position:absolute;top:0;left:0;right:0;max-height:55%;overflow:auto;background:rgba(14,20,29,.97);border-bottom:1px solid var(--cyan);z-index:480;display:none}
  .res-item{padding:10px 12px;border-bottom:1px solid #1d2a3a;cursor:pointer}
  .res-item:active,.res-item:hover{background:#182636}
  .res-name{font-size:14px;font-weight:600;color:var(--text)}
  .res-addr{font-size:12px;color:var(--dim);margin-top:2px}
  .sheet{background:var(--panel);border-top:2px solid var(--cyan);padding:9px 10px;display:flex;flex-direction:column;gap:7px;z-index:500}
  .pick-bar{display:none;flex-direction:column;gap:6px;background:#14202e;border:1px solid var(--amber);border-radius:8px;padding:8px}
  .pick-meta{font-size:12px;color:var(--dim);display:flex;justify-content:space-between;gap:8px}
  .list{max-height:142px;overflow:auto;display:flex;flex-direction:column;gap:4px}
  .wp{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:6px 8px;background:#0c121a;border:1px solid #1c2938;border-radius:6px;font-size:13px}
  .wp-main{flex:1;min-width:0;cursor:pointer}
  .wp-tag{display:inline-block;font-size:11px;padding:1px 6px;border-radius:4px;margin-right:6px;font-weight:700}
  .t-home{background:#00e676;color:#041a0d}.t-work{background:#00e5ff;color:#03151c}.t-fav{background:#f5c518;color:#1b1502}.t-rt{background:#a855f7;color:#fff}
  .tabs{display:flex;gap:6px;align-items:center}
  .tabs button{flex:1;padding:6px 8px;font-size:13px;background:#0c121a;color:var(--dim);border:1px solid var(--line)}
  .tabs button.on{background:#152536;color:var(--cyan);border-color:var(--cyan)}
  .rt-builder{display:none;flex-direction:column;gap:6px;background:#101925;border:1px solid #26384d;border-radius:8px;padding:7px}
  .rt-builder select{flex:1;min-width:0;font-size:13px;padding:5px 7px}
  .toast{position:fixed;top:58px;left:50%;transform:translateX(-50%);background:#132030;border:1px solid var(--amber);color:#fff;padding:6px 14px;border-radius:6px;font-size:13px;z-index:999;display:none}
</style>
</head>
<body>
<div class="topbar">
  <div class="row">
    <input id="q" placeholder="搜索地标 / 粘贴高德或微信分享链接..." autocomplete="off" />
    <button onclick="doSearch()">搜索</button>
    <button class="amber" onclick="pasteShare()">粘贴分享</button>
    <button class="sec" onclick="locateMe()" title="定位到我">定位</button>
  </div>
  <div class="row" style="font-size:12px;color:var(--dim)">
    <span>手表口令</span>
    <input id="tok" value="265265" maxlength="16" />
    <button class="sec" onclick="loadPts()">同步读取</button>
    <span id="statusTxt" style="margin-left:auto;color:var(--cyan)">高德详图 · 自动纠偏WGS84</span>
  </div>
</div>

<div class="map-wrap">
  <div id="map"></div>
  <div class="layers">
    <button id="ly-amap" class="on" onclick="setLayer('amap')">高德详图</button>
    <button id="ly-sat" onclick="setLayer('sat')">高德卫星</button>
    <button id="ly-osm" onclick="setLayer('osm')">骑行路网</button>
  </div>
  <div class="badge" id="coordBadge">点击地图任意位置选点 · <b>WGS-84 精准同步</b></div>
  <div id="results"></div>
</div>

<div class="sheet">
  <div class="pick-bar" id="pickBar">
    <div class="pick-meta">
      <span id="pickAddr" style="color:var(--amber);font-weight:600">已选中地图位置</span>
      <span id="pickCoord" style="font-family:monospace"></span>
    </div>
    <div class="row">
      <input id="wpName" placeholder="点位名称 (如: 家/公司/咖啡馆)" style="flex:1;min-width:0" maxlength="16" />
      <select id="wpTag">
        <option value="fav" selected>收藏</option>
        <option value="home">设为家</option>
        <option value="work">设为公司</option>
      </select>
      <button class="amber" onclick="confirmAdd()">存给手表</button>
      <button class="sec" onclick="cancelPick()">取消</button>
    </div>
  </div>
  <div class="tabs">
    <button id="tab-wp" class="on" onclick="setTab('wp')">收藏点位 (<span id="cnt-wp">0</span>)</button>
    <button id="tab-rt" onclick="setTab('rt')">离线路线库 (<span id="cnt-rt">0</span>)</button>
  </div>
  <div class="rt-builder" id="rtBuilder">
    <div class="row">
      <select id="rtFrom"></select>
      <span style="color:var(--cyan);font-weight:700">→</span>
      <select id="rtTo"></select>
      <select id="rtMode" style="flex:0 0 68px">
        <option value="bike">骑行</option>
        <option value="walk">步行</option>
      </select>
    </div>
    <div class="row">
      <input id="rtName" placeholder="路线名 (留空自动生成)" style="flex:1;min-width:0;font-size:13px;padding:5px 8px" maxlength="16" />
      <button class="amber" onclick="planOfflineRoute()">规划并存给手表</button>
    </div>
  </div>
  <div class="list" id="list"></div>
  <div class="list" id="rtList" style="display:none"></div>
</div>
<div class="toast" id="toast"></div>

<script src="https://cdn.jsdelivr.net/npm/leaflet@1.9.4/dist/leaflet.js"></script>
<script>
// Exact WGS-84 <-> GCJ-02 China coordinate transform (< 0.5m error) so AMap visual pins map 1:1 to Garmin GPS!
const PI = Math.PI, A = 6378245.0, EE = 0.00669342162296594323;
function wrapLon(lo) { return ((((Number(lo) + 180) % 360) + 360) % 360) - 180; }
function outOfChina(la, lo) { const wl = wrapLon(lo); return wl < 72.004 || wl > 137.8347 || la < 0.8293 || la > 55.8271; }
function tLat(x, y) {
  let r = -100 + 2*x + 3*y + 0.2*y*y + 0.1*x*y + 0.2*Math.sqrt(Math.abs(x));
  r += (20*Math.sin(6*x*PI) + 20*Math.sin(2*x*PI))*2/3;
  r += (20*Math.sin(y*PI) + 40*Math.sin(y/3*PI))*2/3;
  r += (160*Math.sin(y/12*PI) + 320*Math.sin(y*PI/30))*2/3;
  return r;
}
function tLon(x, y) {
  let r = 300 + x + 2*y + 0.1*x*x + 0.1*x*y + 0.1*Math.sqrt(Math.abs(x));
  r += (20*Math.sin(6*x*PI) + 20*Math.sin(2*x*PI))*2/3;
  r += (20*Math.sin(x*PI) + 40*Math.sin(x/3*PI))*2/3;
  r += (150*Math.sin(x/12*PI) + 300*Math.sin(x/30*PI))*2/3;
  return r;
}
function wgs2gcj(la, lo) {
  const wl = wrapLon(lo);
  if (outOfChina(la, wl)) return [la, wl];
  let dLa = tLat(wl - 105, la - 35), dLo = tLon(wl - 105, la - 35);
  const rad = la / 180 * PI;
  let m = Math.sin(rad); m = 1 - EE * m * m;
  const sm = Math.sqrt(m);
  dLa = (dLa * 180) / (((A * (1 - EE)) / (m * sm)) * PI);
  dLo = (dLo * 180) / ((A / sm) * Math.cos(rad) * PI);
  return [la + dLa, wl + dLo];
}
function gcj2wgs(la, lo) {
  const nl = wrapLon(lo);
  if (outOfChina(la, nl)) return [la, nl];
  let wLa = la, wLo = nl;
  for (let i = 0; i < 3; i++) {
    const [gLa, gLo] = wgs2gcj(wLa, wLo);
    wLa += la - gLa; wLo += nl - gLo;
  }
  return [wLa, wrapLon(wLo)];
}

let currentLayer = 'amap'; // 'amap' (GCJ-02), 'sat' (GCJ-02), 'osm' (WGS-84)
function isGcjLayer() { return currentLayer !== 'osm'; }
function wgsToMap(la, lo) { const wl = wrapLon(lo); return isGcjLayer() ? wgs2gcj(la, wl) : [la, wl]; }
function mapToWgs(la, lo) { const wl = wrapLon(lo); return isGcjLayer() ? gcj2wgs(la, wl) : [la, wl]; }

const map = L.map('map', { zoomControl: true, attributionControl: false, worldCopyJump: true }).setView(wgs2gcj(31.2304, 121.4737), 15);
const layers = {
  amap: L.tileLayer('https://wprd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&style=7&x={x}&y={y}&z={z}&scl=1&ltype=0', { subdomains: '1234', maxNativeZoom: 18, maxZoom: 19 }),
  sat: L.layerGroup([
    L.tileLayer('https://wprd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&style=6&x={x}&y={y}&z={z}', { subdomains: '1234', maxNativeZoom: 18, maxZoom: 19 }),
    L.tileLayer('https://wprd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&style=8&x={x}&y={y}&z={z}', { subdomains: '1234', maxNativeZoom: 18, maxZoom: 19 }),
  ]),
  osm: L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 19 }),
};
layers.amap.addTo(map);

let items = [], routes = [], activeRoutePts = null, routeLine = null, curTab = 'wp', markers = [], pickMarker = null, pendingWgs = null, myMarker = null, myWgs = null;

function toast(msg) {
  const el = document.getElementById('toast');
  el.textContent = msg; el.style.display = 'block';
  clearTimeout(window._tt); window._tt = setTimeout(() => el.style.display = 'none', 2600);
}
function tok() { return document.getElementById('tok').value.trim() || '265265'; }

function setLayer(name) {
  if (name === currentLayer) return;
  map.stop();
  map.invalidateSize({ pan: false });
  const zoom = map.getZoom();
  const center = map.getCenter();
  const centerWgs = mapToWgs(center.lat, center.lng);
  // GCJ offsets vary with position. Anchor the visible pin itself, even off-center.
  const pin = pickMarker && map.latLngToContainerPoint(pickMarker.getLatLng());
  const size = map.getSize();
  map.removeLayer(layers[currentLayer]);
  currentLayer = name;
  let target = wgsToMap(...centerWgs);
  if (pendingWgs && pin && L.bounds([0, 0], size).contains(pin)) {
    const projected = map.project(wgsToMap(...pendingWgs), zoom).round();
    target = map.unproject(projected.subtract(pin).add(size.divideBy(2)), zoom);
  }
  map.setView(target, zoom, { animate: false, reset: true });
  layers[name].addTo(map);
  for (const k of ['amap', 'sat', 'osm']) {
    document.getElementById('ly-' + k).classList.toggle('on', k === name);
  }
  const labels = { amap: '高德详图 · 自动纠偏WGS84', sat: '高德卫星+路网 · 自动纠偏WGS84', osm: 'OSM骑行路网 · 原生WGS84' };
  document.getElementById('statusTxt').textContent = labels[name];
  markers.forEach((m, i) => m.setLatLng(wgsToMap(items[i].lat, items[i].lon)));
  if (pickMarker) pickMarker.setLatLng(wgsToMap(...pendingWgs));
  if (myMarker) myMarker.setLatLng(wgsToMap(...myWgs));
  if (routeLine && activeRoutePts) routeLine.setLatLngs(activeRoutePts.map(([la, lo]) => wgsToMap(la, lo)));
}

function tagBadge(t) {
  if (t === 'home') return '<span class="wp-tag t-home">家</span>';
  if (t === 'work') return '<span class="wp-tag t-work">公司</span>';
  return '<span class="wp-tag t-fav">收藏</span>';
}

function setTab(t) {
  curTab = t;
  document.getElementById('tab-wp').classList.toggle('on', t === 'wp');
  document.getElementById('tab-rt').classList.toggle('on', t === 'rt');
  document.getElementById('list').style.display = t === 'wp' ? 'flex' : 'none';
  document.getElementById('rtBuilder').style.display = t === 'rt' ? 'flex' : 'none';
  document.getElementById('rtList').style.display = t === 'rt' ? 'flex' : 'none';
  map.invalidateSize({ pan: false });
}

function drawRouteOnMap(pts) {
  if (routeLine) { map.removeLayer(routeLine); routeLine = null; }
  activeRoutePts = (Array.isArray(pts) && pts.length >= 2) ? pts : null;
  if (!activeRoutePts) return;
  const mapped = activeRoutePts.map(([la, lo]) => wgsToMap(la, lo));
  routeLine = L.polyline(mapped, { color: '#00e5ff', weight: 5, opacity: 0.92 }).addTo(map);
  map.fitBounds(routeLine.getBounds(), { padding: [36, 36], maxZoom: 16 });
}

function populateRouteSelectors() {
  const opts = [];
  if (myWgs) opts.push({ val: myWgs[0].toFixed(5) + ',' + myWgs[1].toFixed(5), label: '我的当前定位' });
  items.forEach((w) => opts.push({ val: w.lat.toFixed(5) + ',' + w.lon.toFixed(5), label: w.name }));
  if (pendingWgs) opts.push({ val: pendingWgs[0].toFixed(5) + ',' + pendingWgs[1].toFixed(5), label: '当前蓝针位置' });
  const html = opts.length
    ? opts.map((o) => '<option value="' + o.val + '">' + esc(o.label) + '</option>').join('')
    : '<option value="">请先添加至少2个点位</option>';
  const sFrom = document.getElementById('rtFrom'), sTo = document.getElementById('rtTo');
  const prevF = sFrom.value, prevT = sTo.value;
  sFrom.innerHTML = html; sTo.innerHTML = html;
  if (prevF && opts.some(o => o.val === prevF)) sFrom.value = prevF;
  if (prevT && opts.some(o => o.val === prevT)) sTo.value = prevT;
  else if (opts.length >= 2) { sFrom.selectedIndex = 0; sTo.selectedIndex = 1; }
}

function renderRoutes() {
  document.getElementById('cnt-rt').textContent = String(routes.length);
  const box = document.getElementById('rtList');
  if (!routes.length) {
    box.innerHTML = '<div style="color:var(--dim);font-size:12px;padding:6px">暂无离线路线：在上方选起终点点「规划并存给手表」，手表同步一次后即可彻底断网沿街导航</div>';
    return;
  }
  box.innerHTML = routes.map((r, i) => {
    const km = (Number(r.dist_m || 0) / 1000).toFixed(1) + 'km';
    const md = r.mode === 'walk' ? '步行' : '骑行';
    return '<div class="wp"><div class="wp-main" onclick="previewRoute(' + i + ')"><span class="wp-tag t-rt">' + md + '</span>' +
      '<strong>' + esc(r.name) + '</strong> <span style="color:var(--cyan);font-size:11px">' + km + '</span></div>' +
      '<button class="red" onclick="rmRoute(' + i + ')">删除</button></div>';
  }).join('');
}

async function previewRoute(i) {
  const r = routes[i]; if (!r) return;
  if (Array.isArray(r.pts) && r.pts.length >= 2) { drawRouteOnMap(r.pts); return; }
  try {
    const res = await fetch('/api/routes?token=' + encodeURIComponent(tok()) + '&id=' + encodeURIComponent(r.id));
    const d = await res.json();
    if (d.ok && d.route?.pts) { routes[i] = d.route; drawRouteOnMap(d.route.pts); }
  } catch {}
}

async function planOfflineRoute() {
  const sFrom = document.getElementById('rtFrom'), sTo = document.getElementById('rtTo');
  if (!sFrom.value || !sTo.value || sFrom.value === sTo.value) return toast('请选择两个不同的起终点');
  const fromLbl = sFrom.options[sFrom.selectedIndex]?.text || '起点';
  const toLbl = sTo.options[sTo.selectedIndex]?.text || '终点';
  const name = document.getElementById('rtName').value.trim() || (fromLbl.slice(0, 6) + '→' + toLbl.slice(0, 6));
  const mode = document.getElementById('rtMode').value;
  toast('正在用成熟道路引擎规划离线路线...');
  try {
    const res = await fetch('/api/routes?token=' + encodeURIComponent(tok()), {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ from: sFrom.value, to: sTo.value, name, mode })
    });
    const d = await res.json();
    if (d.ok && d.route) {
      routes = d.routes || routes;
      document.getElementById('rtName').value = '';
      renderRoutes();
      drawRouteOnMap(d.route.pts);
      toast('离线路线已存好 (' + (d.route.dist_m / 1000).toFixed(1) + 'km)！手表同步后可彻底断网导航');
    } else {
      toast('规划失败: ' + (d.error || res.status));
    }
  } catch { toast('网络请求失败'); }
}

async function rmRoute(i) {
  const r = routes[i]; if (!r) return;
  const res = await fetch('/api/routes?token=' + encodeURIComponent(tok()) + '&id=' + encodeURIComponent(r.id), { method: 'DELETE' });
  const d = await res.json();
  if (d.ok) {
    routes = d.routes || [];
    renderRoutes();
    if (routeLine) { map.removeLayer(routeLine); routeLine = null; activeRoutePts = null; }
    toast('已删除离线路线');
  }
}

function render() {
  document.getElementById('cnt-wp').textContent = String(items.length);
  markers.forEach(m => map.removeLayer(m)); markers = [];
  const box = document.getElementById('list');
  if (!items.length) {
    box.innerHTML = '<div style="color:var(--dim);font-size:12px;padding:6px">暂无云端收藏点，搜索/粘贴高德微信分享或点击地图添加（手表按 START → 开始导航 → 同步手机选点与路线）</div>';
    populateRouteSelectors();
    return;
  }
  box.innerHTML = items.map((w, i) =>
    '<div class="wp"><div class="wp-main" onclick="focusWp(' + i + ')">' + tagBadge(w.tag) +
    '<strong>' + esc(w.name) + '</strong> <span style="color:var(--dim);font-size:11px">' + w.lat.toFixed(5) + ',' + w.lon.toFixed(5) + '</span></div>' +
    '<button class="red" onclick="rm(' + i + ')">删除</button></div>'
  ).join('');
  items.forEach((w) => {
    const pos = wgsToMap(w.lat, w.lon);
    const col = w.tag === 'home' ? '#00e676' : (w.tag === 'work' ? '#00e5ff' : '#f5c518');
    const m = L.circleMarker(pos, { radius: 8, color: '#090c10', weight: 2, fillColor: col, fillOpacity: 0.95 })
      .addTo(map).bindTooltip(w.name, { permanent: true, direction: 'top', offset: [0, -8] });
    markers.push(m);
  });
  populateRouteSelectors();
}

function esc(s) { return String(s).replace(/[&<>"']/g, c => ({ '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;' }[c])); }
function focusWp(i) {
  const w = items[i]; if (!w) return;
  map.setView(wgsToMap(w.lat, w.lon), Math.max(map.getZoom(), 16));
}

async function loadPts() {
  try {
    const [rWp, rRt] = await Promise.all([
      fetch('/api/waypoints?token=' + encodeURIComponent(tok())),
      fetch('/api/routes?token=' + encodeURIComponent(tok())),
    ]);
    const dWp = await rWp.json();
    if (!dWp.ok) return toast('口令无效，请确认 4~32 位口令');
    items = (dWp.waypoints || []).map(w => ({ ...w, lon: Math.round(wrapLon(w.lon) * 1e5) / 1e5 }));
    const dRt = await rRt.json().catch(() => ({ ok: false }));
    routes = (dRt.ok && Array.isArray(dRt.routes)) ? dRt.routes : [];
    render();
    renderRoutes();
    toast('已读取 ' + items.length + ' 点位 / ' + routes.length + ' 条离线路线');
  } catch { toast('网络读取失败'); }
}

async function savePts() {
  const r = await fetch('/api/waypoints?token=' + encodeURIComponent(tok()), {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ waypoints: items })
  });
  const d = await r.json();
  if (d.ok) {
    items = d.waypoints || items;
    render();
    toast('已保存！手表点「开始导航 → 同步手机选点」立即开导');
  } else {
    toast('保存失败: ' + (d.error || r.status));
  }
}

async function rm(i) { items.splice(i, 1); await savePts(); }

function placePickPin(wLat, wLon, fetchName = true, presetName = '', presetAddr = '') {
  pendingWgs = [Math.round(wLat * 1e5) / 1e5, Math.round(wrapLon(wLon) * 1e5) / 1e5];
  const mPos = wgsToMap(pendingWgs[0], pendingWgs[1]);
  if (pickMarker) map.removeLayer(pickMarker);
  pickMarker = L.marker(mPos).addTo(map);
  document.getElementById('pickBar').style.display = 'flex';
  map.invalidateSize({ pan: false });
  populateRouteSelectors();
  document.getElementById('pickCoord').textContent = 'WGS84 ' + pendingWgs[0].toFixed(5) + ', ' + pendingWgs[1].toFixed(5);
  document.getElementById('pickAddr').textContent = presetAddr || '正在识别路名与周边地标...';
  if (presetName) document.getElementById('wpName').value = presetName.slice(0, 16);
  else if (fetchName) document.getElementById('wpName').value = '';

  if (fetchName) {
    const selection = pendingWgs;
    fetch('/api/revgeo?token=' + encodeURIComponent(tok()) + '&lat=' + pendingWgs[0] + '&lon=' + pendingWgs[1])
      .then(r => r.json())
      .then(d => {
        if (pendingWgs !== selection) return;
        document.getElementById('pickAddr').textContent = d.address || d.name || '已选中地图坐标';
        if (d.name && !document.getElementById('wpName').value.trim()) {
          document.getElementById('wpName').value = d.name.slice(0, 16);
        }
      }).catch(() => { if (pendingWgs === selection) document.getElementById('pickAddr').textContent = '已选中地图坐标'; });
  }
}

function cancelPick() {
  pendingWgs = null;
  if (pickMarker) { map.removeLayer(pickMarker); pickMarker = null; }
  document.getElementById('pickBar').style.display = 'none';
  map.invalidateSize({ pan: false });
}

async function confirmAdd() {
  if (!pendingWgs) return;
  const name = document.getElementById('wpName').value.trim() || ('点位' + (items.length + 1));
  const tag = document.getElementById('wpTag').value;
  if (tag === 'home' || tag === 'work') items = items.filter(x => x.tag !== tag);
  items.push({ id: String(Date.now()), name: name.slice(0, 16), lat: pendingWgs[0], lon: pendingWgs[1], tag });
  cancelPick();
  await savePts();
}

map.on('click', (e) => {
  document.getElementById('results').style.display = 'none';
  const [wLat, wLon] = mapToWgs(e.latlng.lat, e.latlng.lng);
  placePickPin(wLat, wLon, true);
});

async function parseShareInput(raw) {
  toast('正在解析高德/微信分享位置...');
  try {
    const r = await fetch('/api/parse-share?token=' + encodeURIComponent(tok()) + '&text=' + encodeURIComponent(raw));
    const d = await r.json();
    if (d.ok && d.result) {
      const it = d.result;
      document.getElementById('results').style.display = 'none';
      map.setView(wgsToMap(it.lat, it.lon), 17);
      placePickPin(it.lat, it.lon, false, it.name, it.address || it.name);
      toast('解析成功！点「存给手表」后手表蓝牙同步即开导');
      return true;
    }
    toast('未识别出坐标，请点地图或输地名搜索');
  } catch { toast('解析超时，请重试'); }
  return false;
}

async function pasteShare() {
  try {
    const txt = await navigator.clipboard.readText();
    if (!txt || !txt.trim()) return toast('剪贴板为空，请先在高德/微信复制分享');
    document.getElementById('q').value = txt.trim();
    await parseShareInput(txt.trim());
  } catch {
    toast('请长按上方输入框粘贴高德/微信分享后点搜索');
    document.getElementById('q').focus();
  }
}

async function doSearch() {
  const q = document.getElementById('q').value.trim();
  const box = document.getElementById('results');
  if (!q) { box.style.display = 'none'; return; }

  // Auto-detect AMap / WeChat / Google share links or bracketed share text
  if (/https?:\\/\\/|【[^】]+】|amap\\.com|map\\.qq\\.com/i.test(q)) {
    await parseShareInput(q);
    return;
  }

  // Direct coordinate paste support: "31.2304,121.4737" or "121.4737,31.2304" (AMap lon,lat order!)
  const coordMatch = q.match(/^\\s*(-?\\d+\\.\\d+)\\s*[,，\\s]+\\s*(-?\\d+\\.\\d+)\\s*$/);
  if (coordMatch) {
    let a = Number(coordMatch[1]), b = Number(coordMatch[2]);
    let lat = Math.abs(a) <= 90 && Math.abs(b) > 90 ? a : (Math.abs(b) <= 90 && Math.abs(a) > 90 ? b : a);
    let lon = lat === a ? b : a;
    // If pasted from AMap (lon,lat), treat as GCJ-02 if user is on AMap layer
    const [wLat, wLon] = isGcjLayer() ? gcj2wgs(lat, lon) : [lat, lon];
    map.setView(wgsToMap(wLat, wLon), 16);
    placePickPin(wLat, wLon, true);
    box.style.display = 'none';
    return;
  }

  box.innerHTML = '<div class="res-item"><div class="res-name">搜索中...</div></div>';
  box.style.display = 'block';
  const c = map.getCenter();
  const [cLat, cLon] = mapToWgs(c.lat, c.lng);
  try {
    const r = await fetch('/api/search?token=' + encodeURIComponent(tok()) + '&q=' + encodeURIComponent(q) + '&near=' + cLat.toFixed(4) + ',' + cLon.toFixed(4));
    const d = await r.json();
    const list = d.results || [];
    if (!list.length) {
      box.innerHTML = '<div class="res-item"><div class="res-name">未找到相关地点，试试加上城市名或直接点击地图选点</div></div>';
      return;
    }
    window._sr = list;
    box.innerHTML = list.map((it, i) =>
      '<div class="res-item" onclick="pickResult(' + i + ')"><div class="res-name">' + esc(it.name) +
      '</div><div class="res-addr">' + esc(it.address || (it.lat.toFixed(4) + ', ' + it.lon.toFixed(4))) + '</div></div>'
    ).join('');
  } catch {
    box.innerHTML = '<div class="res-item"><div class="res-name">搜索超时，请重试</div></div>';
  }
}

function pickResult(i) {
  const it = (window._sr || [])[i];
  if (!it) return;
  document.getElementById('results').style.display = 'none';
  map.setView(wgsToMap(it.lat, it.lon), 17);
  placePickPin(it.lat, it.lon, false, it.name, it.address || it.name);
}

document.getElementById('q').addEventListener('keydown', (e) => { if (e.key === 'Enter') doSearch(); });

function locateMe() {
  if (!navigator.geolocation) return toast('浏览器不支持定位');
  toast('正在获取手机GPS定位...');
  navigator.geolocation.getCurrentPosition((p) => {
    myWgs = [p.coords.latitude, p.coords.longitude];
    const pos = wgsToMap(...myWgs);
    map.setView(pos, 16);
    if (myMarker) map.removeLayer(myMarker);
    myMarker = L.circleMarker(pos, { radius: 7, color: '#fff', weight: 2, fillColor: '#2979ff', fillOpacity: 1 }).addTo(map);
    populateRouteSelectors();
    toast('已定位到你当前位置');
  }, () => toast('定位失败，请允许浏览器位置权限'), { enableHighAccuracy: true, timeout: 8000 });
}

loadPts();
// Support Android PWA Share Target (?text=...&url=...&title=...)
(function handleIncomingShare() {
  const sp = new URLSearchParams(location.search);
  const shared = [sp.get('title'), sp.get('text'), sp.get('url')].filter(Boolean).join(' ').trim();
  if (shared) {
    document.getElementById('q').value = shared;
    parseShareInput(shared);
  }
})();
</script>
</body>
</html>`;
