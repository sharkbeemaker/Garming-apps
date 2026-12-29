/** Zero-dependency local Node HTTP server mirroring Cloudflare Worker for Connect IQ Simulator dev. */

import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { handleApiRequest } from "./worker.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DATA_FILE = path.join(__dirname, ".local-waypoints.json");

function createFileWaypointStore(filePath = DATA_FILE) {
  function readAll() {
    try {
      return JSON.parse(fs.readFileSync(filePath, "utf-8"));
    } catch {
      return {};
    }
  }
  return {
    async get(token) {
      return readAll()[token] || [];
    },
    async set(token, waypoints) {
      const all = readAll();
      all[token] = waypoints;
      fs.writeFileSync(filePath, JSON.stringify(all, null, 2), "utf-8");
    },
    async getRoutes(token) {
      return readAll()["routes:" + token] || [];
    },
    async setRoutes(token, routes) {
      const all = readAll();
      all["routes:" + token] = routes;
      fs.writeFileSync(filePath, JSON.stringify(all, null, 2), "utf-8");
    },
  };
}

export function createLocalServer({ env = process.env, dataFile = DATA_FILE } = {}) {
  const store = createFileWaypointStore(dataFile);
  return http.createServer(async (req, res) => {
    try {
      const host = req.headers.host || "127.0.0.1:8787";
      const fullUrl = `http://${host}${req.url}`;
      const chunks = [];
      for await (const c of req) chunks.push(c);
      const body = chunks.length && !["GET", "HEAD"].includes(req.method) ? Buffer.concat(chunks) : undefined;
      const webReq = new Request(fullUrl, {
        method: req.method,
        headers: req.headers,
        body,
      });
      const webRes = await handleApiRequest(webReq, env, store);
      res.writeHead(webRes.status, Object.fromEntries(webRes.headers.entries()));
      const arrBuf = await webRes.arrayBuffer();
      res.end(Buffer.from(arrBuf));
    } catch (err) {
      res.writeHead(500, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: false, error: err.message }));
    }
  });
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8787);
  const srv = createLocalServer();
  srv.listen(port, "127.0.0.1", () => {
    console.log(`RideNav local backend listening on http://127.0.0.1:${port}`);
  });
}
