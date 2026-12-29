/** Geographic math: WGS-84 <-> GCJ-02 China datum, Haversine, Douglas-Peucker simplification. */

const PI = Math.PI;
const A = 6378245.0;
const EE = 0.00669342162296594323;
const EARTH_R = 6371000.0;

export function wrapLon(lon) {
  const n = Number(lon);
  if (!Number.isFinite(n)) return 0;
  return ((((n + 180) % 360) + 360) % 360) - 180;
}

export function outOfChina(lat, lon) {
  const wLon = wrapLon(lon);
  return wLon < 72.004 || wLon > 137.8347 || lat < 0.8293 || lat > 55.8271;
}

function transformLat(x, y) {
  let ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * Math.sqrt(Math.abs(x));
  ret += ((20.0 * Math.sin(6.0 * x * PI) + 20.0 * Math.sin(2.0 * x * PI)) * 2.0) / 3.0;
  ret += ((20.0 * Math.sin(y * PI) + 40.0 * Math.sin((y / 3.0) * PI)) * 2.0) / 3.0;
  ret += ((160.0 * Math.sin((y / 12.0) * PI) + 320 * Math.sin((y * PI) / 30.0)) * 2.0) / 3.0;
  return ret;
}

function transformLon(x, y) {
  let ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * Math.sqrt(Math.abs(x));
  ret += ((20.0 * Math.sin(6.0 * x * PI) + 20.0 * Math.sin(2.0 * x * PI)) * 2.0) / 3.0;
  ret += ((20.0 * Math.sin(x * PI) + 40.0 * Math.sin((x / 3.0) * PI)) * 2.0) / 3.0;
  ret += ((150.0 * Math.sin((x / 12.0) * PI) + 300.0 * Math.sin((x / 30.0) * PI)) * 2.0) / 3.0;
  return ret;
}

export function wgs84ToGcj02(lat, lon) {
  const wLon = wrapLon(lon);
  if (outOfChina(lat, wLon)) return [lat, wLon];
  let dLat = transformLat(wLon - 105.0, lat - 35.0);
  let dLon = transformLon(wLon - 105.0, lat - 35.0);
  const radLat = (lat / 180.0) * PI;
  let magic = Math.sin(radLat);
  magic = 1 - EE * magic * magic;
  const sqrtMagic = Math.sqrt(magic);
  dLat = (dLat * 180.0) / (((A * (1 - EE)) / (magic * sqrtMagic)) * PI);
  dLon = (dLon * 180.0) / ((A / sqrtMagic) * Math.cos(radLat) * PI);
  return [lat + dLat, wLon + dLon];
}

export function gcj02ToWgs84(lat, lon) {
  const nLon = wrapLon(lon);
  if (outOfChina(lat, nLon)) return [lat, nLon];
  let wLat = lat;
  let wLon = nLon;
  // Two-step fixed-point iteration achieves < 0.5m inverse accuracy
  for (let i = 0; i < 3; i++) {
    const [gLat, gLon] = wgs84ToGcj02(wLat, wLon);
    wLat += lat - gLat;
    wLon += nLon - gLon;
  }
  return [wLat, wrapLon(wLon)];
}

export function haversineM(lat1, lon1, lat2, lon2) {
  const toRad = PI / 180.0;
  const dLat = (lat2 - lat1) * toRad;
  const dLon = (lon2 - lon1) * toRad;
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(lat1 * toRad) * Math.cos(lat2 * toRad) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH_R * Math.asin(Math.min(1, Math.sqrt(a)));
}

function perpDistM(p, a, b) {
  const cosLat = Math.cos(((a[0] + b[0]) * 0.5 * PI) / 180.0);
  const ax = a[1] * cosLat, ay = a[0];
  const bx = b[1] * cosLat, by = b[0];
  const px = p[1] * cosLat, py = p[0];
  const dx = bx - ax, dy = by - ay;
  const len2 = dx * dx + dy * dy;
  let t = len2 > 1e-18 ? ((px - ax) * dx + (py - ay) * dy) / len2 : 0;
  t = Math.max(0, Math.min(1, t));
  const projLat = ay + t * dy;
  const projLon = (ax + t * dx) / (cosLat || 1);
  return haversineM(p[0], p[1], projLat, projLon);
}

/**
 * Douglas-Peucker simplification capped at maxPts while preserving pinned turn indices.
 * Returns { pts: [[lat, lon], ...], indexMap: Map<oldIdx, newIdx> }.
 */
export function simplifyPolyline(pts, maxPts = 80, keepIndices = []) {
  const n = pts.length;
  if (n <= 2) {
    const indexMap = new Map(pts.map((_, i) => [i, i]));
    return { pts: pts.map(([la, lo]) => [round5(la), round5(lo)]), indexMap };
  }

  const kept = new Set([0, n - 1]);
  for (const idx of keepIndices) {
    if (idx >= 0 && idx < n) kept.add(idx);
  }

  // Iteratively split the segment with the largest perpendicular error until maxPts or < 4m error
  while (kept.size < maxPts) {
    const sorted = Array.from(kept).sort((a, b) => a - b);
    let bestIdx = -1;
    let bestErr = 4.0; // stop once all deviations < 4 meters
    for (let s = 0; s < sorted.length - 1; s++) {
      const i0 = sorted[s];
      const i1 = sorted[s + 1];
      if (i1 - i0 <= 1) continue;
      for (let i = i0 + 1; i < i1; i++) {
        const err = perpDistM(pts[i], pts[i0], pts[i1]);
        if (err > bestErr) {
          bestErr = err;
          bestIdx = i;
        }
      }
    }
    if (bestIdx === -1) break;
    kept.add(bestIdx);
  }

  // If pinned turns alone exceeded maxPts, uniformly downsample non-endpoint kept indices
  let finalIdx = Array.from(kept).sort((a, b) => a - b);
  if (finalIdx.length > maxPts) {
    const trimmed = [0];
    const step = (finalIdx.length - 1) / (maxPts - 1);
    for (let k = 1; k < maxPts - 1; k++) {
      trimmed.push(finalIdx[Math.round(k * step)]);
    }
    trimmed.push(n - 1);
    finalIdx = Array.from(new Set(trimmed)).sort((a, b) => a - b);
  }

  const indexMap = new Map();
  for (let oldI = 0; oldI < n; oldI++) {
    // Map each original index to nearest kept new index
    let bestNew = 0;
    let bestDiff = Infinity;
    for (let ni = 0; ni < finalIdx.length; ni++) {
      const diff = Math.abs(finalIdx[ni] - oldI);
      if (diff < bestDiff) {
        bestDiff = diff;
        bestNew = ni;
      }
    }
    indexMap.set(oldI, bestNew);
  }

  return {
    pts: finalIdx.map((i) => [round5(pts[i][0]), round5(pts[i][1])]),
    indexMap,
  };
}

export function round5(v) {
  return Math.round(v * 1e5) / 1e5;
}
