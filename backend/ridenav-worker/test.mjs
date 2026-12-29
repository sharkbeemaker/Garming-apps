import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { encodeFitCourse, fitCrc16 } from "./fit-encoder.mjs";
import { gcj02ToWgs84, haversineM, simplifyPolyline, wgs84ToGcj02 } from "./geo.mjs";
import { createLocalServer } from "./local-server.mjs";
import { WAYPOINT_PICKER_HTML } from "./picker-html.mjs";
import { parseShareText } from "./providers.mjs";

test("WGS-84 <-> GCJ-02 round-trip accuracy < 5m in Shanghai and normalizes wrapped longitudes", () => {
  const lat = 31.2304, lon = 121.4737;
  const [gLat, gLon] = wgs84ToGcj02(lat, lon);
  const offset = haversineM(lat, lon, gLat, gLon);
  assert.ok(offset > 200 && offset < 800, `expected China datum shift 200-800m, got ${offset}`);
  const [wLat, wLon] = gcj02ToWgs84(gLat, gLon);
  const err = haversineM(lat, lon, wLat, wLon);
  assert.ok(err < 5, `expected round-trip error < 5m, got ${err}`);
  // Wrapped longitude (-245.93679 == +114.06321 in Shenzhen) must still apply GCJ-02 offset & normalize to +114.x!
  const [szGLa, szGLo] = wgs84ToGcj02(22.55869, -245.93679);
  assert.ok(szGLo > 114.0 && szGLo < 114.1, `expected normalized Shenzhen GCJ lon, got ${szGLo}`);
  assert.ok(haversineM(22.55869, 114.06321, szGLa, szGLo) > 400, "expected real GCJ shift for wrapped Shenzhen lon");
});

test("simplifyPolyline caps points at maxPts and preserves endpoints & turns", () => {
  const pts = [];
  for (let i = 0; i <= 200; i++) {
    const t = i / 200;
    const lat = 31.23 + t * 0.05 + (i === 100 ? 0.01 : 0);
    const lon = 121.47 + t * 0.05;
    pts.push([lat, lon]);
  }
  const { pts: simp, indexMap } = simplifyPolyline(pts, 40, [100]);
  assert.ok(simp.length <= 40, `got ${simp.length} pts`);
  assert.equal(simp[0][0], 31.23);
  assert.equal(simp[simp.length - 1][0], 31.28);
  const mappedTurn = indexMap.get(100);
  assert.ok(mappedTurn > 0 && mappedTurn < simp.length - 1);
});

test("encodeFitCourse outputs valid FIT v2.0 binary with valid header & file CRC-16", () => {
  const fit = encodeFitCourse({
    name: "通勤测试",
    pts: [
      [31.2304, 121.4737],
      [31.2340, 121.4780],
      [31.2385, 121.4820],
    ],
    turns: [
      { i: 1, type: "R", dist_m: 500, road: "南京西路", text: "右转南京西路" },
      { i: 2, type: "A", dist_m: 600, road: "", text: "到达终点" },
    ],
    mode: "bike",
  });
  const dv = new DataView(fit.buffer, fit.byteOffset, fit.byteLength);
  assert.equal(fit[0], 14);
  assert.equal(String.fromCharCode(fit[8], fit[9], fit[10], fit[11]), ".FIT");
  const dataSize = dv.getUint32(4, true);
  assert.equal(fit.length, 14 + dataSize + 2);
  assert.equal(dv.getUint16(12, true), fitCrc16(fit, 0, 12));
  assert.equal(dv.getUint16(14 + dataSize, true), fitCrc16(fit, 0, 14 + dataSize));
});

test("Local HTTP server enforces token auth and serves route, FIT course, and waypoints", async () => {
  const tmpFile = path.join(os.tmpdir(), `ridenav-test-${Date.now()}.json`);
  const srv = createLocalServer({ env: { ALLOWED_TOKENS: "265265" }, dataFile: tmpFile });
  await new Promise((resolve) => srv.listen(0, "127.0.0.1", resolve));
  const port = srv.address().port;
  const base = `http://127.0.0.1:${port}`;
  try {
    // 1. Unauthorized without token
    const r401 = await fetch(`${base}/api/route?from=31.23,121.47&to=31.24,121.48`);
    assert.equal(r401.status, 401);

    // 2. Fallback route JSON <= 6KB
    const rRoute = await fetch(`${base}/api/route?token=265265&from=31.2304,121.4737&to=31.2400,121.4850&provider=fallback`);
    assert.equal(rRoute.status, 200);
    const routeTxt = await rRoute.text();
    assert.ok(routeTxt.length <= 6144, `route JSON too large: ${routeTxt.length}`);
    const route = JSON.parse(routeTxt);
    assert.equal(route.ok, true);
    assert.ok(route.pts.length >= 2 && route.pts.length <= 80);
    assert.ok(route.turns.length >= 1);

    // 3. Binary FIT course
    const rFit = await fetch(`${base}/api/route.fit?token=265265&from=31.2304,121.4737&to=31.2400,121.4850&provider=fallback&name=TestBike`);
    assert.equal(rFit.status, 200);
    const fitBytes = new Uint8Array(await rFit.arrayBuffer());
    assert.equal(String.fromCharCode(fitBytes[8], fitBytes[9], fitBytes[10], fitBytes[11]), ".FIT");

    // 4. Waypoints POST + GET round-trip
    const rPost = await fetch(`${base}/api/waypoints?token=265265`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        waypoints: [{ id: "h1", name: "家", lat: 31.2304, lon: 121.4737, tag: "home" }],
      }),
    });
    assert.equal(rPost.status, 200);
    const rGet = await fetch(`${base}/api/waypoints?token=265265`);
    const wp = await rGet.json();
    assert.equal(wp.waypoints.length, 1);
    assert.equal(wp.waypoints[0].name, "家");

    // 5. Offline multi-route library: POST -> GET index -> GET single -> GET .fit -> DELETE
    const rAddRt = await fetch(`${base}/api/routes?token=265265`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        name: "家→公司",
        from: [22.55988, 114.04054],
        to: [22.50994, 114.05429],
        mode: "bike",
        provider: "fallback",
      }),
    });
    assert.equal(rAddRt.status, 200);
    const rtCreated = await rAddRt.json();
    assert.equal(rtCreated.ok, true);
    assert.ok(rtCreated.route.id && rtCreated.route.pts.length >= 2);

    const rListRt = await fetch(`${base}/api/routes?token=265265`);
    const rtIdx = await rListRt.json();
    assert.equal(rtIdx.routes.length, 1);
    assert.equal(rtIdx.routes[0].name, "家→公司");
    assert.equal(rtIdx.routes[0].pts, undefined, "index endpoint should omit pts to stay lightweight");

    const rOneRt = await fetch(`${base}/api/routes?token=265265&id=${encodeURIComponent(rtCreated.route.id)}`);
    const rtFull = await rOneRt.json();
    assert.ok(rtFull.route.pts.length >= 2);

    const rRtFit = await fetch(`${base}/api/routes.fit?token=265265&id=${encodeURIComponent(rtCreated.route.id)}`);
    assert.equal(rRtFit.status, 200);
    const rtFitBytes = new Uint8Array(await rRtFit.arrayBuffer());
    assert.equal(String.fromCharCode(rtFitBytes[8], rtFitBytes[9], rtFitBytes[10], rtFitBytes[11]), ".FIT");

    const rDelRt = await fetch(`${base}/api/routes?token=265265&id=${encodeURIComponent(rtCreated.route.id)}`, { method: "DELETE" });
    const rtAfter = await rDelRt.json();
    assert.equal(rtAfter.count, 0);
  } finally {
    srv.close();
    try { fs.unlinkSync(tmpFile); } catch {}
  }
});

test("parseShareText parses AMap & WeChat/Tencent share links and converts GCJ-02 to WGS-84", async () => {
  const gcj = wgs84ToGcj02(31.2304, 121.4737);
  const amapShare = `我在高德地图上找到了【人民广场】 https://uri.amap.com/marker?position=${gcj[1].toFixed(6)},${gcj[0].toFixed(6)}&name=%E4%BA%BA%E6%B0%91%E5%B9%BF%E5%9C%BA`;
  const r1 = await parseShareText(amapShare);
  assert.ok(r1, "expected parsed AMap share result");
  assert.equal(r1.name, "人民广场");
  assert.equal(r1.source, "share_gcj");
  assert.ok(haversineM(31.2304, 121.4737, r1.lat, r1.lon) < 10, `expected <10m error, got ${r1.lat},${r1.lon}`);

  const wxShare = `https://apis.map.qq.com/uri/v1/marker?marker=coord:${gcj[0].toFixed(6)},${gcj[1].toFixed(6)}&coord=${gcj[0].toFixed(6)},${gcj[1].toFixed(6)}&title=外滩`;
  const r2 = await parseShareText(wxShare);
  assert.ok(r2, "expected parsed WeChat/QQ share result");
  assert.equal(r2.name, "外滩");
  assert.ok(haversineM(31.2304, 121.4737, r2.lat, r2.lon) < 10);
});

test("WAYPOINT_PICKER_HTML inline <script> has valid JavaScript syntax", () => {
  const m = WAYPOINT_PICKER_HTML.match(/<script>([\s\S]+)<\/script>/);
  assert.ok(m && m[1].length > 500);
  new Function(m[1]);
});
