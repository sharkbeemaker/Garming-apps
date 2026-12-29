/** Cloudflare Worker + SQLite Durable Object for RideNav (nav.luohao-dev.com). */

import { encodeFitCourse } from "./fit-encoder.mjs";
import { wrapLon } from "./geo.mjs";
import { WAYPOINT_PICKER_HTML } from "./picker-html.mjs";
import { fetchTilePng, parseShareText, planRoute, reverseGeocode, searchPoi } from "./providers.mjs";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, X-RideNav-Token",
};

function jsonResp(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", ...CORS_HEADERS },
  });
}

function parseCoord(str) {
  if (!str) return null;
  const parts = String(str).split(",").map(Number);
  if (parts.length !== 2 || !Number.isFinite(parts[0]) || !Number.isFinite(parts[1])) return null;
  if (Math.abs(parts[0]) > 90) return null;
  return [parts[0], wrapLon(parts[1])];
}

export function extractToken(request, url) {
  return (url.searchParams.get("token") || request.headers.get("X-RideNav-Token") || "").trim();
}

export function isTokenAllowed(token, env) {
  if (!token || token.length < 4 || token.length > 32) return false;
  const allow = (env?.ALLOWED_TOKENS || "").trim();
  if (!allow) return true;
  return allow.split(",").map((s) => s.trim()).includes(token);
}

export async function handleApiRequest(request, env, waypointStore) {
  const url = new URL(request.url);
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }

  if (url.pathname === "/manifest.webmanifest") {
    return new Response(
      JSON.stringify({
        name: "RideNav 手表选点",
        short_name: "RideNav",
        start_url: "/",
        display: "standalone",
        background_color: "#090c10",
        theme_color: "#090c10",
        share_target: {
          action: "/",
          method: "GET",
          params: { title: "title", text: "text", url: "url" },
        },
      }),
      { headers: { "Content-Type": "application/manifest+json; charset=utf-8", ...CORS_HEADERS } }
    );
  }

  if (url.pathname === "/" || url.pathname === "/index.html") {
    return new Response(WAYPOINT_PICKER_HTML, {
      headers: { "Content-Type": "text/html; charset=utf-8" },
    });
  }

  if (url.pathname === "/api/health") {
    return jsonResp({ ok: true, service: "ridenav-worker", has_amap_key: Boolean(env?.AMAP_KEY) });
  }

  const token = extractToken(request, url);
  if (!isTokenAllowed(token, env)) {
    return jsonResp({ ok: false, error: "unauthorized_token" }, 401);
  }

  if (url.pathname === "/api/route" || url.pathname === "/api/route.fit") {
    const from = parseCoord(url.searchParams.get("from"));
    const to = parseCoord(url.searchParams.get("to"));
    if (!from || !to) {
      return jsonResp({ ok: false, error: "invalid_from_or_to" }, 400);
    }
    const mode = url.searchParams.get("mode") === "walk" ? "walk" : "bike";
    const maxPts = Number(url.searchParams.get("max_pts") || 80);
    const provider = url.searchParams.get("provider") || "auto";
    const route = await planRoute({
      from,
      to,
      mode,
      maxPts,
      provider,
      amapKey: env?.AMAP_KEY || "",
    });

    if (url.pathname === "/api/route.fit") {
      const name = (url.searchParams.get("name") || "RideNav").slice(0, 22);
      const fitBytes = encodeFitCourse({
        name,
        pts: route.pts,
        turns: route.turns,
        mode,
        totalDistM: route.dist_m,
        totalTimeS: route.dur_s,
      });
      return new Response(fitBytes, {
        status: 200,
        headers: {
          "Content-Type": "application/octet-stream",
          "Content-Disposition": 'attachment; filename="route.fit"',
          ...CORS_HEADERS,
        },
      });
    }
    return jsonResp(route);
  }

  if (url.pathname === "/api/tile") {
    const z = Number(url.searchParams.get("z"));
    const x = Number(url.searchParams.get("x"));
    const y = Number(url.searchParams.get("y"));
    const theme = url.searchParams.get("theme") === "light" ? "light" : "dark";
    if (!Number.isInteger(z) || z < 1 || z > 19 || !Number.isInteger(x) || !Number.isInteger(y)) {
      return jsonResp({ ok: false, error: "invalid_tile_xyz" }, 400);
    }
    try {
      const png = await fetchTilePng(z, x, y, theme);
      return new Response(png, {
        status: 200,
        headers: {
          "Content-Type": "image/png",
          "Cache-Control": "public, max-age=86400",
          ...CORS_HEADERS,
        },
      });
    } catch (e) {
      return jsonResp({ ok: false, error: e.message }, 502);
    }
  }

  if (url.pathname === "/api/routes" || url.pathname === "/api/routes.fit") {
    const getRoutes = async () => (waypointStore.getRoutes ? await waypointStore.getRoutes(token) : []);
    const setRoutes = async (arr) => (waypointStore.setRoutes ? await waypointStore.setRoutes(token, arr) : undefined);

    if (request.method === "GET") {
      const all = await getRoutes();
      const id = (url.searchParams.get("id") || "").trim();
      if (url.pathname === "/api/routes.fit") {
        const found = all.find((r) => r.id === id) || all[0];
        if (!found || !Array.isArray(found.pts) || found.pts.length < 2) {
          return jsonResp({ ok: false, error: "route_not_found" }, 404);
        }
        const fitBytes = encodeFitCourse({
          name: (found.name || "RideNav").slice(0, 22),
          pts: found.pts,
          turns: found.turns || [],
          mode: found.mode || "bike",
          totalDistM: found.dist_m,
          totalTimeS: found.dur_s,
        });
        return new Response(fitBytes, {
          status: 200,
          headers: {
            "Content-Type": "application/octet-stream",
            "Content-Disposition": 'attachment; filename="route.fit"',
            ...CORS_HEADERS,
          },
        });
      }
      if (id) {
        const found = all.find((r) => r.id === id);
        if (!found) return jsonResp({ ok: false, error: "route_not_found" }, 404);
        return jsonResp({ ok: true, route: found });
      }
      const includePts = url.searchParams.get("full") === "1";
      const list = all.map((r) =>
        includePts
          ? r
          : {
              id: r.id,
              name: r.name,
              mode: r.mode,
              dist_m: r.dist_m,
              dur_s: r.dur_s,
              from: r.from,
              to: r.to,
              updated_at: r.updated_at,
            }
      );
      return jsonResp({ ok: true, routes: list });
    }

    if (request.method === "DELETE") {
      const id = (url.searchParams.get("id") || "").trim();
      const next = (await getRoutes()).filter((r) => r.id !== id);
      await setRoutes(next);
      return jsonResp({ ok: true, count: next.length, routes: next });
    }

    if (request.method === "POST") {
      const body = await request.json().catch(() => null);
      if (!body) return jsonResp({ ok: false, error: "invalid_body" }, 400);
      const all = await getRoutes();
      if (body.deleteId) {
        const next = all.filter((r) => r.id !== String(body.deleteId));
        await setRoutes(next);
        return jsonResp({ ok: true, count: next.length, routes: next });
      }
      const from = Array.isArray(body.from) ? parseCoord(body.from.join(",")) : parseCoord(body.from);
      const to = Array.isArray(body.to) ? parseCoord(body.to.join(",")) : parseCoord(body.to);
      if (!from || !to) return jsonResp({ ok: false, error: "invalid_from_or_to" }, 400);
      const mode = body.mode === "walk" ? "walk" : "bike";
      const name = String(body.name || "离线路线").trim().slice(0, 16) || "离线路线";
      const planned = await planRoute({
        from,
        to,
        mode,
        maxPts: 60,
        provider: body.provider || "auto",
        amapKey: env?.AMAP_KEY || "",
      });
      const id = String(body.id || Date.now()).slice(0, 20);
      const saved = {
        id,
        name,
        mode,
        provider: planned.provider,
        dist_m: planned.dist_m,
        dur_s: planned.dur_s,
        from: [Math.round(from[0] * 1e5) / 1e5, Math.round(from[1] * 1e5) / 1e5],
        to: [Math.round(to[0] * 1e5) / 1e5, Math.round(to[1] * 1e5) / 1e5],
        pts: planned.pts,
        turns: planned.turns.slice(0, 18),
        updated_at: Date.now(),
      };
      const filtered = all.filter((r) => r.id !== id && r.name !== name);
      filtered.unshift(saved);
      const capped = filtered.slice(0, 8);
      await setRoutes(capped);
      return jsonResp({ ok: true, route: saved, routes: capped });
    }
  }

  if (url.pathname === "/api/parse-share") {
    const raw = url.searchParams.get("text") || "";
    const result = await parseShareText(raw, { amapKey: env?.AMAP_KEY || "" });
    return jsonResp(result ? { ok: true, result } : { ok: false, error: "unrecognized_share" });
  }

  if (url.pathname === "/api/search") {
    const q = url.searchParams.get("q") || "";
    const near = parseCoord(url.searchParams.get("near"));
    const results = await searchPoi(q, { near, amapKey: env?.AMAP_KEY || "" });
    return jsonResp({ ok: true, results });
  }

  if (url.pathname === "/api/revgeo") {
    const lat = Number(url.searchParams.get("lat"));
    const lon = Number(url.searchParams.get("lon"));
    if (!Number.isFinite(lat) || !Number.isFinite(lon)) {
      return jsonResp({ ok: false, error: "invalid_lat_lon" }, 400);
    }
    const info = await reverseGeocode(lat, lon, { amapKey: env?.AMAP_KEY || "" });
    return jsonResp({ ok: true, ...info });
  }

  if (url.pathname === "/api/waypoints") {
    const normalizeList = (raw) =>
      (Array.isArray(raw) ? raw.slice(0, 20) : [])
        .filter((w) => Number.isFinite(Number(w.lat)) && Number.isFinite(Number(w.lon)))
        .map((w, idx) => ({
          id: String(w.id || idx + 1).slice(0, 20),
          name: String(w.name || `点位${idx + 1}`).slice(0, 16),
          lat: Math.round(Math.max(-90, Math.min(90, Number(w.lat))) * 1e5) / 1e5,
          lon: Math.round(wrapLon(Number(w.lon)) * 1e5) / 1e5,
          tag: ["home", "work", "fav"].includes(w.tag) ? w.tag : "fav",
        }));

    if (request.method === "GET") {
      const list = normalizeList(await waypointStore.get(token));
      return jsonResp({ ok: true, waypoints: list });
    }
    if (request.method === "POST") {
      const body = await request.json().catch(() => null);
      if (!Array.isArray(body?.waypoints)) return jsonResp({ ok: false, error: "invalid_waypoints" }, 400);
      const sanitized = normalizeList(body.waypoints);
      await waypointStore.set(token, sanitized);
      return jsonResp({ ok: true, count: sanitized.length, waypoints: sanitized });
    }
  }

  return jsonResp({ ok: false, error: "not_found" }, 404);
}

/** SQLite-backed Durable Object (Cloudflare Workers Free Plan). */
export class RideNavStore {
  constructor(state) {
    this.sql = state.storage.sql;
    this.sql.exec(
      "CREATE TABLE IF NOT EXISTS kv (k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at INTEGER NOT NULL)"
    );
  }

  async fetch(request) {
    const url = new URL(request.url);
    const key = url.pathname === "/routes" ? "routes" : "waypoints";
    if (request.method === "GET") {
      const rows = this.sql.exec("SELECT v FROM kv WHERE k = ?", key).toArray();
      const val = rows.length ? JSON.parse(rows[0].v) : [];
      return new Response(JSON.stringify({ [key]: val }), {
        headers: { "Content-Type": "application/json" },
      });
    }
    if (request.method === "POST") {
      const body = await request.json();
      this.sql.exec(
        "INSERT OR REPLACE INTO kv (k, v, updated_at) VALUES (?, ?, ?)",
        key,
        JSON.stringify(body[key] || []),
        Date.now()
      );
      return new Response(JSON.stringify({ ok: true }), {
        headers: { "Content-Type": "application/json" },
      });
    }
    return new Response("method_not_allowed", { status: 405 });
  }
}

export default {
  async fetch(request, env) {
    const waypointStore = {
      async get(token) {
        const stub = env.RIDENAV_STORE.get(env.RIDENAV_STORE.idFromName(token));
        const res = await stub.fetch("https://do.internal/waypoints");
        const data = await res.json();
        return data.waypoints || [];
      },
      async set(token, waypoints) {
        const stub = env.RIDENAV_STORE.get(env.RIDENAV_STORE.idFromName(token));
        await stub.fetch("https://do.internal/waypoints", {
          method: "POST",
          body: JSON.stringify({ waypoints }),
        });
      },
      async getRoutes(token) {
        const stub = env.RIDENAV_STORE.get(env.RIDENAV_STORE.idFromName(token));
        const res = await stub.fetch("https://do.internal/routes");
        const data = await res.json();
        return data.routes || [];
      },
      async setRoutes(token, routes) {
        const stub = env.RIDENAV_STORE.get(env.RIDENAV_STORE.idFromName(token));
        await stub.fetch("https://do.internal/routes", {
          method: "POST",
          body: JSON.stringify({ routes }),
        });
      },
    };
    return handleApiRequest(request, env, waypointStore);
  },
};
