import Toybox.Application.Storage;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

/**
 * Two-tier LRU offline tile cache for FR265:
 * - Disk tier: Application.Storage (up to 60 tiles, each 192x192 8-color <= ~20 KB, safely under 32 KB per-key limit)
 * - RAM tier: up to 9 active BitmapReference/BitmapResource entries (covers 3x3 Heading-Up rotated viewport)
 */
class TileCache {
    static const MAX_DISK_TILES = 300;
    static const MAX_RAM_TILES = 12;
    static const TILE_REQ_SIZE = 192;
    static const MAX_DARK_FETCH_ZOOM = 16; // ArcGIS Dark Gray Base stops at Z16 in China (Z17 returns blank placeholder)

    var _ramMap as Dictionary<String, Graphics.BitmapType> = {} as Dictionary<String, Graphics.BitmapType>;
    var _ramOrder as Array<String> = [] as Array<String>;
    var _diskLru as Array<String> = [] as Array<String>;
    var _pendingQueue as Array<Dictionary> = [] as Array<Dictionary>;
    var _downloading as Boolean = false;
    var _currentJob as Dictionary? = null;
    var _totalJobs as Number = 0;
    var _doneJobs as Number = 0;

    function initialize() {
        var saved = Storage.getValue("tile_lru");
        if (saved instanceof Array) {
            _diskLru = saved as Array<String>;
        }
    }

    function makeKey(theme as String, z as Number, x as Number, y as Number) as String {
        var t = "light".equals(theme) ? "l" : "d";
        return "t_" + t + "_" + z.toString() + "_" + x.toString() + "_" + y.toString();
    }

    function getCachedCount() as Number {
        return _diskLru.size();
    }

    function _touchRam(key as String, bmp as Graphics.BitmapType) as Void {
        _ramMap[key] = bmp;
        var next = [] as Array<String>;
        for (var i = 0; i < _ramOrder.size(); i++) {
            if (!key.equals(_ramOrder[i])) { next.add(_ramOrder[i]); }
        }
        next.add(key);
        while (next.size() > MAX_RAM_TILES) {
            var evict = next[0];
            next = next.slice(1, null);
            _ramMap.remove(evict);
        }
        _ramOrder = next;
    }

    function _saveLru() as Void {
        try {
            Storage.setValue("tile_lru", _diskLru as Storage.ValueType);
        } catch (ex) {
        }
    }

    function _evictOldest(count as Number) as Void {
        for (var i = 0; i < count && _diskLru.size() > 0; i++) {
            var drop = _diskLru[0];
            _diskLru = _diskLru.slice(1, null);
            try { Storage.deleteValue(drop); } catch (ex) {}
        }
    }

    function _putDisk(key as String, bmp as Graphics.BitmapReference or WatchUi.BitmapResource) as Void {
        // Remove existing key position if present
        var next = [] as Array<String>;
        for (var i = 0; i < _diskLru.size(); i++) {
            if (!key.equals(_diskLru[i])) { next.add(_diskLru[i]); }
        }
        _diskLru = next;

        // Evict oldest tiles if at cap or if StorageFullException occurs
        var stored = false;
        for (var attempt = 0; attempt < 5 && !stored; attempt++) {
            if (_diskLru.size() >= MAX_DISK_TILES) {
                _evictOldest(_diskLru.size() - MAX_DISK_TILES + 1);
            }
            try {
                Storage.setValue(key, bmp as Storage.ValueType);
                _diskLru.add(key);
                stored = true;
            } catch (ex) {
                _evictOldest(3);
            }
        }
        _saveLru();
        _touchRam(key, bmp);
    }

    function getTile(theme as String, z as Number, x as Number, y as Number) as Graphics.BitmapType? {
        var key = makeKey(theme, z, x, y);
        if (_ramMap.hasKey(key)) {
            var b = _ramMap[key];
            if (b != null) {
                _touchRam(key, b);
                return b;
            }
        }
        var diskVal = null;
        try {
            diskVal = Storage.getValue(key);
        } catch (ex) {
            diskVal = null;
        }
        if (diskVal != null && (diskVal instanceof WatchUi.BitmapResource || diskVal instanceof Graphics.BitmapReference)) {
            var bmp = diskVal as Graphics.BitmapType;
            _touchRam(key, bmp);
            return bmp;
        }
        return null;
    }

    function clearCache() as Void {
        for (var i = 0; i < _diskLru.size(); i++) {
            try { Storage.deleteValue(_diskLru[i]); } catch (ex) {}
        }
        _diskLru = [] as Array<String>;
        _ramMap = {} as Dictionary<String, Graphics.BitmapType>;
        _ramOrder = [] as Array<String>;
        _saveLru();
    }

    function _paletteForTheme(theme as String) as Array<Number> {
        if ("light".equals(theme)) {
            return [
                0xF2EFE9, 0xDCE8D5, 0xAAD3DF, 0xFFFFFF,
                0xFCD6A4, 0xD0CBC2, 0x8C8A86, 0x333333,
            ] as Array<Number>;
        }
        // High-contrast dark night cycling palette (8 colors -> tiny Storage footprint)
        return [
            0x0B1016, 0x111A24, 0x1A2636, 0x26384E,
            0x364F6B, 0x4E6B8A, 0x7A9BB8, 0xC8D8E6,
        ] as Array<Number>;
    }

    function effectiveFetchZoom(theme as String, requestedZ as Number) as Number {
        if ("dark".equals(theme) && requestedZ > MAX_DARK_FETCH_ZOOM) {
            return MAX_DARK_FETCH_ZOOM;
        }
        return requestedZ;
    }

    /** Enqueue 3x3 viewport tiles around current view center for sequential BLE download. */
    function requestViewportTiles(state as RideState, forceRefresh as Boolean) as Void {
        var theme = state.darkTheme ? "dark" : "light";
        var fetchZ = effectiveFetchZoom(theme, state.zoom);
        var tf = GeoMath.latLonToTileFrac(state.viewLat, state.viewLon, fetchZ);
        var cx = tf[0].toNumber();
        var cy = tf[1].toNumber();
        var nTiles = Math.pow(2.0d, fetchZ.toDouble()).toNumber();

        _pendingQueue = [] as Array<Dictionary>;
        // Center tile first so screen populates from center outward
        var offsets = [
            [0, 0], [0, -1], [0, 1], [-1, 0], [1, 0],
            [-1, -1], [1, -1], [-1, 1], [1, 1],
        ];
        for (var i = 0; i < offsets.size(); i++) {
            var tx = cx + offsets[i][0];
            var ty = cy + offsets[i][1];
            if (tx < 0 || ty < 0 || tx >= nTiles || ty >= nTiles) { continue; }
            var key = makeKey(theme, fetchZ, tx, ty);
            if (!forceRefresh && getTile(theme, fetchZ, tx, ty) != null) { continue; }
            _pendingQueue.add({
                "key" => key,
                "z" => fetchZ,
                "x" => tx,
                "y" => ty,
                "theme" => theme,
                "baseUrl" => state.getBaseUrl(),
                "token" => state.token,
            });
        }
        _totalJobs = _pendingQueue.size();
        _doneJobs = 0;
        if (_totalJobs == 0) {
            state.showToast("当前区域已缓存", 2);
            WatchUi.requestUpdate();
            return;
        }
        state.netBusyMsg = "更新底图 0/" + _totalJobs.toString();
        WatchUi.requestUpdate();
        if (!_downloading) {
            _pumpNext();
        }
    }

    function buildTileUrl(theme as String, z as Number, x as Number, y as Number) as String {
        if ("light".equals(theme)) {
            // OpenStreetMap has full Chinese street detail all the way up to Z17+
            return "https://tile.openstreetmap.org/" + z.toString() + "/" + x.toString() + "/" + y.toString() + ".png";
        }
        // ArcGIS Dark Gray Base (crisp dark Chinese streets Z12..Z16; Z17 automatically overzooms from Z16)
        return "https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/"
            + z.toString() + "/" + y.toString() + "/" + x.toString();
    }

    function _pumpNext() as Void {
        if (_pendingQueue.size() == 0) {
            _downloading = false;
            _currentJob = null;
            var s = RideCore.getState();
            s.netBusyMsg = "";
            s.showToast("底图更新完成(" + _doneJobs.toString() + ")", 2);
            WatchUi.requestUpdate();
            return;
        }
        _downloading = true;
        var job = _pendingQueue[0];
        _pendingQueue = _pendingQueue.slice(1, null);
        _currentJob = job;

        var url = buildTileUrl(
            job["theme"] as String,
            job["z"] as Number,
            job["x"] as Number,
            job["y"] as Number
        );

        var options = {
            :maxWidth => TILE_REQ_SIZE,
            :maxHeight => TILE_REQ_SIZE,
            :dithering => Communications.IMAGE_DITHERING_NONE,
            :packingFormat => Communications.PACKING_FORMAT_PNG,
        };
        Communications.makeImageRequest(url, null, options, method(:onTileImageResponse));
    }

    function onTileImageResponse(responseCode as Number, data as Graphics.BitmapReference or WatchUi.BitmapResource or Null) as Void {
        var s = RideCore.getState();
        System.println("TileResp code=" + responseCode.toString() + " hasData=" + (data != null).toString());
        if (responseCode == 200 && data != null && _currentJob != null) {
            var key = _currentJob["key"] as String;
            _putDisk(key, data);
            _doneJobs += 1;
        } else if (responseCode == -104) {
            // BLE disconnected -> abort remaining queue cleanly
            _pendingQueue = [] as Array<Dictionary>;
            _downloading = false;
            _currentJob = null;
            s.netBusyMsg = "";
            s.showToast("蓝牙未连接", 3);
            WatchUi.requestUpdate();
            return;
        }
        if (_pendingQueue.size() > 0) {
            s.netBusyMsg = "更新底图 " + _doneJobs.toString() + "/" + _totalJobs.toString();
            WatchUi.requestUpdate();
        }
        _pumpNext();
    }

    /** Save current route corridor tile coordinates into Storage for Wi-Fi SyncDelegate bulk download. */
    function prepareCorridorSyncJobs(state as RideState) as Number {
        var theme = state.darkTheme ? "dark" : "light";
        var jobs = [] as Array<Dictionary>;
        var seen = {} as Dictionary<String, Boolean>;

        var samplePts = [] as Array<Array<Double>>;
        if (state.navActive && state.routePts.size() >= 2) {
            samplePts = state.routePts;
        } else {
            samplePts.add([state.viewLat, state.viewLon] as Array<Double>);
        }

        var baseZ = effectiveFetchZoom(theme, state.zoom);
        var zooms = [baseZ] as Array<Number>;
        if (baseZ > 13) {
            zooms.add(baseZ - 1);
        }
        for (var zi = 0; zi < zooms.size(); zi++) {
            var z = zooms[zi];
            var nTiles = Math.pow(2.0d, z.toDouble()).toNumber();
            for (var i = 0; i < samplePts.size(); i++) {
                var tf = GeoMath.latLonToTileFrac(samplePts[i][0], samplePts[i][1], z);
                var cx = tf[0].toNumber();
                var cy = tf[1].toNumber();
                for (var dx = -1; dx <= 1; dx++) {
                    for (var dy = -1; dy <= 1; dy++) {
                        var tx = cx + dx;
                        var ty = cy + dy;
                        if (tx < 0 || ty < 0 || tx >= nTiles || ty >= nTiles) { continue; }
                        var key = makeKey(theme, z, tx, ty);
                        if (seen.hasKey(key)) { continue; }
                        seen[key] = true;
                        if (getTile(theme, z, tx, ty) != null) { continue; }
                        jobs.add({
                            "key" => key,
                            "z" => z,
                            "x" => tx,
                            "y" => ty,
                            "theme" => theme,
                        });
                        if (jobs.size() >= 90) { break; }
                    }
                    if (jobs.size() >= 90) { break; }
                }
                if (jobs.size() >= 90) { break; }
            }
            if (jobs.size() >= 90) { break; }
        }
        try { Storage.setValue("sync_jobs", jobs as Storage.ValueType); } catch (ex) {}
        return jobs.size();
    }
}

/** Wi-Fi Bulk SyncDelegate for caching an entire commute corridor offline without draining BLE. */
class RideSyncDelegate extends Communications.SyncDelegate {
    var _jobs as Array<Dictionary> = [] as Array<Dictionary>;
    var _total as Number = 0;
    var _done as Number = 0;
    var _cur as Dictionary? = null;
    var _cache as TileCache;
    var _state as RideState;

    function initialize(state as RideState, cache as TileCache) {
        SyncDelegate.initialize();
        _state = state;
        _cache = cache;
        var saved = Storage.getValue("sync_jobs");
        if (saved instanceof Array) {
            _jobs = saved as Array<Dictionary>;
        }
        _total = _jobs.size();
    }

    function isSyncNeeded() as Boolean {
        return _jobs.size() > 0;
    }

    function onStartSync() as Void {
        if (_jobs.size() == 0) {
            Communications.notifySyncComplete(null);
            return;
        }
        _nextSyncTile();
    }

    function _nextSyncTile() as Void {
        if (_jobs.size() == 0) {
            try { Storage.deleteValue("sync_jobs"); } catch (ex) {}
            Communications.notifySyncComplete(null);
            return;
        }
        var job = _jobs[0];
        _jobs = _jobs.slice(1, null);
        _cur = job;
        var url = _cache.buildTileUrl(
            job["theme"] as String,
            job["z"] as Number,
            job["x"] as Number,
            job["y"] as Number
        );
        var options = {
            :maxWidth => TileCache.TILE_REQ_SIZE,
            :maxHeight => TileCache.TILE_REQ_SIZE,
            :dithering => Communications.IMAGE_DITHERING_NONE,
            :packingFormat => Communications.PACKING_FORMAT_PNG,
        };
        Communications.makeImageRequest(url, null, options, method(:onSyncTileResp));
    }

    function onSyncTileResp(code as Number, data as Graphics.BitmapReference or WatchUi.BitmapResource or Null) as Void {
        if (code == 200 && data != null && _cur != null) {
            _cache._putDisk(_cur["key"] as String, data);
        }
        _done += 1;
        if (_total > 0) {
            Communications.notifySyncProgress((_done * 100) / _total);
        }
        _nextSyncTile();
    }

    function onStopSync() as Void {
        Communications.cancelAllRequests();
        Communications.notifySyncComplete(null);
    }
}
