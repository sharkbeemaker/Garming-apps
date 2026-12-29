/** Routing providers (FOSSGIS cycling/walking OSRM + AMap bicycling with GCJ-02 conversion) & CartoDB tile proxy. */

import { gcj02ToWgs84, haversineM, simplifyPolyline, wgs84ToGcj02 } from "./geo.mjs";

function osrmTurnCode(maneuver) {
  const type = maneuver?.type || "";
  const mod = maneuver?.modifier || "";
  if (type === "arrive") return "A";
  if (mod.includes("uturn")) return "U";
  if (mod === "slight left") return "SL";
  if (mod === "slight right") return "SR";
  if (mod.includes("left")) return "L";
  if (mod.includes("right")) return "R";
  return "S";
}

function turnCodeToZh(code, road) {
  const labels = {
    L: "左转",
    R: "右转",
    SL: "微左",
    SR: "微右",
    U: "掉头",
    S: "直行",
    A: "到达终点",
  };
  const act = labels[code] || "直行";
  if (code === "A" || !road) return act;
  return `${act}${road}`;
}

function amapActionToCode(action) {
  const a = action || "";
  if (a.includes("掉头")) return "U";
  if (a.includes("向左前方") || a.includes("微左")) return "SL";
  if (a.includes("向右前方") || a.includes("微右")) return "SR";
  if (a.includes("左转")) return "L";
  if (a.includes("右转")) return "R";
  return "S";
}

async function fetchAmapRoute(from, to, mode, amapKey, maxPts) {
  const [fGcjLat, fGcjLon] = wgs84ToGcj02(from[0], from[1]);
  const [tGcjLat, tGcjLon] = wgs84ToGcj02(to[0], to[1]);
  const endpoint =
    mode === "walk"
      ? "https://restapi.amap.com/v3/direction/walking"
      : "https://restapi.amap.com/v4/direction/bicycling";
  const url = `${endpoint}?origin=${fGcjLon.toFixed(6)},${fGcjLat.toFixed(6)}&destination=${tGcjLon.toFixed(6)},${tGcjLat.toFixed(6)}&key=${encodeURIComponent(amapKey)}`;
  const res = await fetch(url, { signal: AbortSignal.timeout(9000) });
  if (!res.ok) throw new Error(`AMap HTTP ${res.status}`);
  const data = await res.json();
  const path = data?.data?.paths?.[0] || data?.route?.paths?.[0];
  if (!path || !Array.isArray(path.steps) || path.steps.length === 0) {
    throw new Error(`AMap no route: ${data?.errmsg || data?.info || "empty"}`);
  }

  const rawPts = [];
  const rawTurns = [];
  for (const step of path.steps) {
    const startIdx = rawPts.length;
    const pairs = String(step.polyline || "").split(";");
    for (const pair of pairs) {
      const [loStr, laStr] = pair.split(",");
      const lo = Number(loStr), la = Number(laStr);
      if (Number.isFinite(la) && Number.isFinite(lo)) {
        const wgs = gcj02ToWgs84(la, lo);
        if (rawPts.length === 0 || haversineM(rawPts[rawPts.length - 1][0], rawPts[rawPts.length - 1][1], wgs[0], wgs[1]) > 2) {
          rawPts.push(wgs);
        }
      }
    }
    const code = amapActionToCode(step.action || step.instruction);
    const road = String(step.road || "").slice(0, 14);
    rawTurns.push({
      rawIdx: startIdx,
      type: code,
      dist_m: Math.round(Number(step.distance) || 0),
      road,
      text: turnCodeToZh(code, road),
    });
  }
  rawTurns.push({ rawIdx: rawPts.length - 1, type: "A", dist_m: 0, road: "", text: "到达终点" });

  return finalizeRoute(rawPts, rawTurns, Math.round(Number(path.distance) || 0), Math.round(Number(path.duration) || 0), maxPts, "amap");
}

async function fetchOsrmRoute(from, to, mode, maxPts) {
  // Use FOSSGIS dedicated cycling / foot OSRM servers (never the car-only demo server)
  const base =
    mode === "walk"
      ? "https://routing.openstreetmap.de/routed-foot/route/v1/foot"
      : "https://routing.openstreetmap.de/routed-bike/route/v1/bike";
  const url = `${base}/${from[1].toFixed(6)},${from[0].toFixed(6)};${to[1].toFixed(6)},${to[0].toFixed(6)}?overview=full&geometries=geojson&steps=true`;
  const res = await fetch(url, {
    headers: { "User-Agent": "RideNav-FR265/1.0 (https://nav.luohao-dev.com)" },
    signal: AbortSignal.timeout(9000),
  });
  if (!res.ok) throw new Error(`OSRM HTTP ${res.status}`);
  const data = await res.json();
  const route = data?.routes?.[0];
  if (!route || !route.geometry?.coordinates?.length) {
    throw new Error(`OSRM no route: ${data?.code || "empty"}`);
  }

  const rawPts = route.geometry.coordinates.map(([lo, la]) => [la, lo]);
  const rawTurns = [];
  const steps = route.legs?.[0]?.steps || [];
  for (const step of steps) {
    const loc = step.maneuver?.location;
    if (!loc) continue;
    const tLat = loc[1], tLon = loc[0];
    let bestI = 0, bestD = Infinity;
    for (let i = 0; i < rawPts.length; i++) {
      const d = haversineM(rawPts[i][0], rawPts[i][1], tLat, tLon);
      if (d < bestD) {
        bestD = d;
        bestI = i;
      }
    }
    const code = osrmTurnCode(step.maneuver);
    const road = String(step.name || "").slice(0, 14);
    if (step.maneuver?.type === "depart" && rawTurns.length === 0) continue;
    rawTurns.push({
      rawIdx: bestI,
      type: code,
      dist_m: Math.round(step.distance || 0),
      road,
      text: turnCodeToZh(code, road),
    });
  }
  if (rawTurns.length === 0 || rawTurns[rawTurns.length - 1].type !== "A") {
    rawTurns.push({ rawIdx: rawPts.length - 1, type: "A", dist_m: 0, road: "", text: "到达终点" });
  }

  return finalizeRoute(rawPts, rawTurns, Math.round(route.distance || 0), Math.round(route.duration || 0), maxPts, "osrm");
}

function buildFallbackRoute(from, to, mode) {
  // Deterministic L-shaped urban block fallback when upstream routing is offline/unreachable
  const mid = [from[0], to[1]];
  const pts = [];
  const seg1 = 6, seg2 = 6;
  for (let i = 0; i <= seg1; i++) {
    pts.push([from[0] + ((mid[0] - from[0]) * i) / seg1, from[1] + ((mid[1] - from[1]) * i) / seg1]);
  }
  for (let i = 1; i <= seg2; i++) {
    pts.push([mid[0] + ((to[0] - mid[0]) * i) / seg2, mid[1] + ((to[1] - mid[1]) * i) / seg2]);
  }
  const d1 = haversineM(from[0], from[1], mid[0], mid[1]);
  const d2 = haversineM(mid[0], mid[1], to[0], to[1]);
  const totalDist = Math.max(10, Math.round(d1 + d2));
  const speed = mode === "walk" ? 1.4 : 5.5;
  const turnDir = (to[0] - from[0]) * (to[1] - from[1]) >= 0 ? "L" : "R";
  const rawTurns = [
    { rawIdx: seg1, type: turnDir, dist_m: Math.round(d1), road: "主干道", text: turnCodeToZh(turnDir, "主干道") },
    { rawIdx: pts.length - 1, type: "A", dist_m: Math.round(d2), road: "", text: "到达终点" },
  ];
  return finalizeRoute(pts, rawTurns, totalDist, Math.round(totalDist / speed), 40, "fallback");
}

function finalizeRoute(rawPts, rawTurns, distM, durS, maxPts, providerUsed) {
  const cappedMax = Math.max(8, Math.min(80, maxPts || 80));
  const keepIndices = rawTurns.map((t) => t.rawIdx);
  const { pts, indexMap } = simplifyPolyline(rawPts, cappedMax, keepIndices);

  // Deduplicate turns mapped to same point and cap to 24 turns
  const turns = [];
  const seenIdx = new Set();
  for (const t of rawTurns) {
    const mapped = indexMap.get(t.rawIdx) ?? 0;
    if (seenIdx.has(mapped) && t.type !== "A") continue;
    seenIdx.add(mapped);
    turns.push({ i: mapped, type: t.type, dist_m: t.dist_m, road: t.road, text: t.text });
    if (turns.length >= 23 && t.type !== "A") break;
  }
  if (turns.length === 0 || turns[turns.length - 1].type !== "A") {
    turns.push({ i: pts.length - 1, type: "A", dist_m: 0, road: "", text: "到达终点" });
  }

  return {
    ok: true,
    provider: providerUsed,
    dist_m: distM,
    dur_s: durS,
    pts,
    turns,
  };
}

export async function planRoute({ from, to, mode = "bike", maxPts = 80, provider = "auto", amapKey = "" }) {
  const errors = [];
  if ((provider === "amap" || (provider === "auto" && amapKey)) && amapKey) {
    try {
      return await fetchAmapRoute(from, to, mode, amapKey, maxPts);
    } catch (e) {
      errors.push(`amap: ${e.message}`);
    }
  }
  if (provider !== "fallback") {
    try {
      return await fetchOsrmRoute(from, to, mode, maxPts);
    } catch (e) {
      errors.push(`osrm: ${e.message}`);
    }
  }
  const fb = buildFallbackRoute(from, to, mode);
  fb.fallback_reason = errors.join("; ") || "offline_fallback";
  return fb;
}

/** Parse AMap / WeChat / Tencent / Google / Apple share text or short URLs -> accurate WGS-84 { name, lat, lon, address, source }. */
export async function parseShareText(rawText, { amapKey = "" } = {}) {
  const text = String(rawText || "").trim();
  if (!text) return null;

  // Extract Chinese bracketed place name e.g. 【南京东路步行街】 from AMap / WeChat share text
  const bracketMatch = text.match(/【([^】]{1,24})】/);
  let hintName = bracketMatch ? bracketMatch[1].trim() : "";

  // Extract URL if present (only follow redirects over network if URL doesn't already contain explicit coords)
  const urlMatch = text.match(/https?:\/\/[^\s"'<>]+/i);
  let inspectedUrls = [];
  let htmlSnippet = "";
  if (urlMatch) {
    let curUrl = urlMatch[0].replace(/[，。,.;；)）]+$/, "");
    inspectedUrls.push(curUrl);
    const alreadyHasCoords = /[?&](?:q|position|center|loc|p|coord|ll|lat|latitude)=|@-?\d+\.\d+,-?\d+\.\d+/i.test(curUrl);
    // Follow up to 4 redirects manually so we capture every intermediate Location header (AMap surl -> uri/q=...)
    for (let hop = 0; !alreadyHasCoords && hop < 4; hop++) {
      try {
        const res = await fetch(curUrl, {
          redirect: "manual",
          headers: { "User-Agent": "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36" },
          signal: AbortSignal.timeout(6000),
        });
        const loc = res.headers.get("location");
        if (loc && res.status >= 300 && res.status < 400) {
          curUrl = new URL(loc, curUrl).toString();
          inspectedUrls.push(curUrl);
          continue;
        }
        const ct = res.headers.get("content-type") || "";
        if (ct.includes("text/html") || ct.includes("application/json")) {
          htmlSnippet = (await res.text()).slice(0, 16000);
        }
        break;
      } catch {
        break;
      }
    }
  }

  const combined = [...inspectedUrls.reverse(), text, htmlSnippet].join("\n");
  const isChinaGcjSource = /amap\.com|autonavi\.com|map\.qq\.com|weixin|wechat|surl\.amap/i.test(combined);

  // Try extracting (lat, lon) from known URL / JSON patterns
  let lat = null, lon = null, parsedName = hintName;

  for (const uStr of inspectedUrls.slice().reverse()) {
    try {
      const u = new URL(uStr);
      const qVal = u.searchParams.get("q"); // AMap mobile: q=31.2304,121.4737,Name
      const posVal = u.searchParams.get("position") || u.searchParams.get("center") || u.searchParams.get("loc"); // lon,lat
      const pVal = u.searchParams.get("p"); // p=B00155,31.2304,121.4737,Name
      const coordVal = u.searchParams.get("coord") || u.searchParams.get("ll"); // lat,lon
      const nameParam = u.searchParams.get("name") || u.searchParams.get("title") || u.searchParams.get("poiname");
      if (nameParam && !parsedName) parsedName = decodeURIComponent(nameParam).slice(0, 20);

      if (qVal) {
        const parts = qVal.split(",");
        const a = Number(parts[0]), b = Number(parts[1]);
        if (Number.isFinite(a) && Number.isFinite(b) && Math.abs(a) <= 90 && Math.abs(b) <= 180) {
          lat = a; lon = b;
          if (parts[2] && !parsedName) parsedName = decodeURIComponent(parts[2]).slice(0, 20);
          break;
        }
      }
      if (pVal) {
        const parts = pVal.split(",");
        const a = Number(parts[1]), b = Number(parts[2]);
        if (Number.isFinite(a) && Number.isFinite(b) && Math.abs(a) <= 90 && Math.abs(b) <= 180) {
          lat = a; lon = b;
          if (parts[3] && !parsedName) parsedName = decodeURIComponent(parts[3]).slice(0, 20);
          break;
        }
      }
      if (posVal) {
        const [a, b] = posVal.split(",").map(Number);
        if (Number.isFinite(a) && Number.isFinite(b)) {
          // AMap position/center is lon,lat (lon ~ 72..138, lat ~ 1..55 in China)
          if (Math.abs(a) > 60 && Math.abs(b) <= 60) { lon = a; lat = b; }
          else if (Math.abs(a) <= 90 && Math.abs(b) <= 180) { lat = a; lon = b; }
          break;
        }
      }
      if (coordVal) {
        const [a, b] = coordVal.split(",").map(Number);
        if (Number.isFinite(a) && Number.isFinite(b) && Math.abs(a) <= 90 && Math.abs(b) <= 180) {
          lat = a; lon = b;
          break;
        }
      }
      const latP = Number(u.searchParams.get("lat") || u.searchParams.get("latitude"));
      const lonP = Number(u.searchParams.get("lon") || u.searchParams.get("lng") || u.searchParams.get("longitude"));
      if (Number.isFinite(latP) && Number.isFinite(lonP) && (latP !== 0 || lonP !== 0)) {
        lat = latP; lon = lonP;
        break;
      }
    } catch {}
  }

  // Fallback regex over HTML / URL body (Google @lat,lon, AMap JSON "location":"lon,lat", raw lat,lon)
  if (lat === null || lon === null) {
    const mLoc = combined.match(/"location"\s*:\s*"(\d+\.\d+),(\d+\.\d+)"/);
    const mLatLng = combined.match(/"lat(?:itude)?"\s*:\s*(-?\d+\.\d+)[^}]{0,40}"(?:lng|lon|longitude)"\s*:\s*(-?\d+\.\d+)/i);
    const mAt = combined.match(/@(-?\d+\.\d+),(-?\d+\.\d+)/);
    const mRaw = text.match(/(-?\d+\.\d{3,})\s*[,，\s]+\s*(-?\d+\.\d{3,})/);
    if (mLoc) {
      lon = Number(mLoc[1]); lat = Number(mLoc[2]);
    } else if (mLatLng) {
      lat = Number(mLatLng[1]); lon = Number(mLatLng[2]);
    } else if (mAt) {
      lat = Number(mAt[1]); lon = Number(mAt[2]);
    } else if (mRaw) {
      const a = Number(mRaw[1]), b = Number(mRaw[2]);
      if (Math.abs(a) > 60 && Math.abs(b) <= 60) { lon = a; lat = b; }
      else { lat = a; lon = b; }
    }
  }

  if (lat !== null && lon !== null && Number.isFinite(lat) && Number.isFinite(lon)) {
    const [wLat, wLon] = isChinaGcjSource ? gcj02ToWgs84(lat, lon) : [lat, lon];
    const rLat = Math.round(wLat * 1e5) / 1e5;
    const rLon = Math.round(wLon * 1e5) / 1e5;
    let addr = "";
    if (!parsedName) {
      const rev = await reverseGeocode(rLat, rLon, { amapKey });
      parsedName = rev.name || "分享位置";
      addr = rev.address || "";
    }
    return {
      name: String(parsedName).slice(0, 16),
      address: addr || (isChinaGcjSource ? "高德/微信分享(已自动纠偏WGS84)" : "分享位置"),
      lat: rLat,
      lon: rLon,
      source: isChinaGcjSource ? "share_gcj" : "share_wgs",
    };
  }

  // Last fallback: if share text had a place name (e.g. 【xxx】 or plain address), search POI directly
  const cleanQuery = (parsedName || text.replace(/https?:\/\/\S+/g, "").replace(/我在高德地图上找到了|点击查看|分享位置/g, "")).trim();
  if (cleanQuery.length >= 2) {
    const hits = await searchPoi(cleanQuery, { amapKey });
    if (hits.length > 0) return hits[0];
  }
  return null;
}

export async function searchPoi(query, { near = null, amapKey = "" } = {}) {
  const q = String(query || "").trim();
  if (!q) return [];
  if (amapKey) {
    try {
      const url = `https://restapi.amap.com/v3/place/text?keywords=${encodeURIComponent(q)}&offset=8&page=1&extensions=base&key=${encodeURIComponent(amapKey)}`;
      const res = await fetch(url, { signal: AbortSignal.timeout(6000) });
      if (res.ok) {
        const data = await res.json();
        if (Array.isArray(data?.pois) && data.pois.length > 0) {
          return data.pois
            .map((p) => {
              const [lo, la] = String(p.location || "").split(",").map(Number);
              if (!Number.isFinite(la) || !Number.isFinite(lo)) return null;
              const [wLat, wLon] = gcj02ToWgs84(la, lo);
              return {
                name: String(p.name || "").slice(0, 24),
                address: String(p.address || p.adname || p.cityname || "").slice(0, 36),
                lat: Math.round(wLat * 1e5) / 1e5,
                lon: Math.round(wLon * 1e5) / 1e5,
                source: "amap",
              };
            })
            .filter(Boolean);
        }
      }
    } catch {}
  }

  // Free fallback: OpenStreetMap Nominatim (Chinese labels, native WGS-84, proxied via Cloudflare edge)
  let url = `https://nominatim.openstreetmap.org/search?format=json&limit=8&addressdetails=1&accept-language=zh-CN&q=${encodeURIComponent(q)}`;
  if (near && Number.isFinite(near[0]) && Number.isFinite(near[1])) {
    const d = 0.25;
    url += `&viewbox=${(near[1] - d).toFixed(4)},${(near[0] + d).toFixed(4)},${(near[1] + d).toFixed(4)},${(near[0] - d).toFixed(4)}`;
  }
  const res = await fetch(url, {
    headers: { "User-Agent": "RideNav-FR265/1.0 (https://nav.luohao-dev.com)" },
    signal: AbortSignal.timeout(7000),
  });
  if (!res.ok) return [];
  const list = await res.json();
  if (!Array.isArray(list)) return [];
  return list.map((item) => {
    const rawName = item.name || String(item.display_name || "").split(",")[0] || q;
    const parts = String(item.display_name || "").split(",").map((s) => s.trim()).filter(Boolean);
    return {
      name: String(rawName).slice(0, 24),
      address: parts.slice(1, 4).join(" · ").slice(0, 36),
      lat: Math.round(Number(item.lat) * 1e5) / 1e5,
      lon: Math.round(Number(item.lon) * 1e5) / 1e5,
      source: "osm",
    };
  });
}

export async function reverseGeocode(lat, lon, { amapKey = "" } = {}) {
  if (amapKey) {
    try {
      const [gLat, gLon] = wgs84ToGcj02(lat, lon);
      const url = `https://restapi.amap.com/v3/geocode/regeo?location=${gLon.toFixed(6)},${gLat.toFixed(6)}&extensions=all&radius=120&key=${encodeURIComponent(amapKey)}`;
      const res = await fetch(url, { signal: AbortSignal.timeout(5000) });
      if (res.ok) {
        const d = await res.json();
        const rc = d?.regeocode;
        const poi = rc?.pois?.[0]?.name;
        const road = rc?.roads?.[0]?.name || rc?.addressComponent?.streetNumber?.street;
        const name = String(poi || road || rc?.formatted_address || "").slice(0, 16);
        if (name) return { name, address: String(rc?.formatted_address || "").slice(0, 40), source: "amap" };
      }
    } catch {}
  }

  try {
    const url = `https://nominatim.openstreetmap.org/reverse?format=json&zoom=18&addressdetails=1&accept-language=zh-CN&lat=${lat.toFixed(6)}&lon=${lon.toFixed(6)}`;
    const res = await fetch(url, {
      headers: { "User-Agent": "RideNav-FR265/1.0 (https://nav.luohao-dev.com)" },
      signal: AbortSignal.timeout(6000),
    });
    if (res.ok) {
      const d = await res.json();
      const a = d?.address || {};
      const shortName = d?.name || a.amenity || a.building || a.park || a.road || a.suburb || "";
      const addr = [a.district || a.city_district || a.city, a.road, a.house_number].filter(Boolean).join(" ");
      return { name: String(shortName).slice(0, 16), address: String(addr || d?.display_name || "").slice(0, 40), source: "osm" };
    }
  } catch {}
  return { name: "", address: "", source: "none" };
}

export async function fetchTilePng(z, x, y, theme = "dark") {
  const urls =
    theme === "light"
      ? [
          `https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/${z}/${y}/${x}`,
          `https://tile.openstreetmap.org/${z}/${x}/${y}.png`,
        ]
      : [
          `https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/${z}/${y}/${x}`,
          `https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/${z}/${y}/${x}`,
        ];

  let lastErr = null;
  for (const url of urls) {
    try {
      const res = await fetch(url, {
        headers: { "User-Agent": "RideNav-FR265/1.0 (https://nav.luohao-dev.com)" },
        signal: AbortSignal.timeout(6000),
      });
      if (res.ok) {
        return new Uint8Array(await res.arrayBuffer());
      }
      lastErr = new Error(`Tile HTTP ${res.status} (${url})`);
    } catch (e) {
      lastErr = e;
    }
  }
  throw lastErr || new Error("tile_fetch_failed");
}
