import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.WatchUi;

class NetClient {
    var _pendingDestName as String = "";
    var _pendingDestLat as Double = 0.0d;
    var _pendingDestLon as Double = 0.0d;
    var _syncRouteQueue as Array<String> = [] as Array<String>;
    var _syncWpCount as Number = 0;
    var _syncRtCount as Number = 0;
    var _syncLastWpName as String = "";
    var _syncLastWpLat as Double = 0.0d;
    var _syncLastWpLon as Double = 0.0d;
    var _syncNewestRouteId as String = "";

    function initialize() {
    }

    function _isNum(v as Object?) as Boolean {
        return (v instanceof Number) || (v instanceof Float) || (v instanceof Double) || (v instanceof Long);
    }

    function _formatNetErr(code as Number) as String {
        if (code == 401) { return "口令无效(401)"; }
        if (code == -104) { return "手机蓝牙未连"; }
        if (code == -300) { return "网络请求超时"; }
        if (code == -402 || code == -403) { return "数据过大"; }
        if (code == -1001) { return "需HTTPS地址"; }
        return "请求失败(" + code.toString() + ")";
    }

    /** Request simplified cycling/walking road polyline when online; auto-falls back to 100% offline navigation if disconnected. */
    function requestRoute(state as RideState, toLat as Double, toLon as Double, destName as String) as Void {
        if (!System.getDeviceSettings().phoneConnected) {
            state.startOfflineNav(destName, toLat, toLon);
            WatchUi.requestUpdate();
            return;
        }
        _pendingDestName = destName;
        _pendingDestLat = toLat;
        _pendingDestLon = toLon;
        state.netBusyMsg = "在线规划道路...";
        WatchUi.requestUpdate();

        var url = state.getBaseUrl() + "/api/route";
        var params = {
            "token" => state.token,
            "from" => state.curLat.format("%.5f") + "," + state.curLon.format("%.5f"),
            "to" => toLat.format("%.5f") + "," + toLon.format("%.5f"),
            "mode" => state.getRouteMode(),
            "max_pts" => "80",
            "provider" => state.provider,
        };
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
        };
        Communications.makeWebRequest(url, params, options, method(:onRouteResponse));
    }

    function onRouteResponse(responseCode as Number, data as Dictionary or String or Null) as Void {
        var state = RideCore.getState();
        state.netBusyMsg = "";

        if (responseCode != 200 || !(data instanceof Dictionary)) {
            // Network unavailable or offline -> seamlessly start 100% offline navigation instead of failing!
            state.startOfflineNav(_pendingDestName, _pendingDestLat, _pendingDestLon);
            WatchUi.requestUpdate();
            return;
        }
        var d = data as Dictionary;
        var rawPts = d["pts"];
        if (!(rawPts instanceof Array) || (rawPts as Array).size() < 2) {
            state.showToast("无可用骑行路线", 3);
            WatchUi.requestUpdate();
            return;
        }

        var pts = [] as Array<Array<Double>>;
        var arr = rawPts as Array;
        for (var i = 0; i < arr.size(); i++) {
            var pair = arr[i];
            if (pair instanceof Array && (pair as Array).size() >= 2) {
                var p = pair as Array;
                pts.add([(p[0] as Numeric).toDouble(), (p[1] as Numeric).toDouble()] as Array<Double>);
            }
        }

        var turns = [] as Array<Dictionary>;
        var rawTurns = d["turns"];
        if (rawTurns instanceof Array) {
            var ta = rawTurns as Array;
            for (var j = 0; j < ta.size(); j++) {
                if (ta[j] instanceof Dictionary) {
                    turns.add(ta[j] as Dictionary);
                }
            }
        }

        var distM = _isNum(d["dist_m"] as Object?) ? (d["dist_m"] as Numeric).toDouble() : 0.0d;
        var durS = _isNum(d["dur_s"] as Object?) ? (d["dur_s"] as Numeric).toNumber() : 0;

        state.setActiveRoute(_pendingDestName, _pendingDestLat, _pendingDestLon, pts, turns, distM, durS);
        NavEngine.updateNavigation(state);
        NavEngine.triggerTurnAlert(state, "LOCK", false);
        state.showToast("路线就绪 " + GeoMath.formatDistZh(distM), 3);
        WatchUi.requestUpdate();

        if (state.autoNativeNav) {
            downloadFitCourseAndLaunch(state, _pendingDestLat, _pendingDestLon, _pendingDestName);
        }
    }

    /** Download binary .FIT Course into FR265 system course library and launch native cycling navigation (supports locked Android Bluetooth voice + music ducking). */
    function downloadFitCourseAndLaunch(state as RideState, toLat as Double, toLon as Double, destName as String) as Void {
        state.netBusyMsg = "写入系统路线...";
        WatchUi.requestUpdate();

        var url = state.getBaseUrl() + "/api/route.fit";
        var params = {
            "token" => state.token,
            "from" => state.curLat.format("%.5f") + "," + state.curLon.format("%.5f"),
            "to" => toLat.format("%.5f") + "," + toLon.format("%.5f"),
            "mode" => state.getRouteMode(),
            "provider" => state.provider,
            "name" => destName,
        };
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_FIT,
        };
        Communications.makeWebRequest(url, params, options, method(:onFitDownloadResponse));
    }

    function onFitDownloadResponse(responseCode as Number, data as Dictionary or String or PersistedContent.Iterator or Null) as Void {
        var state = RideCore.getState();
        state.netBusyMsg = "";

        if (responseCode != 200) {
            state.showToast("路线写入失败:" + _formatNetErr(responseCode), 4);
            WatchUi.requestUpdate();
            return;
        }

        var course = null;
        if (data instanceof PersistedContent.Iterator) {
            course = (data as PersistedContent.Iterator).next();
        }
        if (course == null && (Toybox has :PersistedContent)) {
            var it = PersistedContent.getAppCourses();
            if (it != null) {
                course = it.next();
            }
        }
        if (course != null) {
            try {
                System.exitTo(course.toIntent());
                return;
            } catch (ex) {
                state.showToast("拉起原生导航失败", 3);
            }
        } else {
            state.showToast("已下载,请在系统路线库打开", 4);
        }
        WatchUi.requestUpdate();
    }

    /** Download a pre-planned saved offline route as binary .FIT Course into FR265 native course library. */
    function downloadSavedFitCourse(state as RideState, routeId as String) as Void {
        state.netBusyMsg = "写入原生路线...";
        WatchUi.requestUpdate();
        var url = state.getBaseUrl() + "/api/routes.fit";
        var params = {
            "token" => state.token,
            "id" => routeId,
        };
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_FIT,
        };
        Communications.makeWebRequest(url, params, options, method(:onFitDownloadResponse));
    }

    /** Pull pre-selected waypoints AND pre-planned offline routes from nav.luohao-dev.com into local Storage. */
    function syncWaypoints(state as RideState) as Void {
        _syncRouteQueue = [] as Array<String>;
        _syncWpCount = 0;
        _syncRtCount = 0;
        _syncLastWpName = "";
        _syncNewestRouteId = "";
        state.netBusyMsg = "同步手机点位与路线...";
        WatchUi.requestUpdate();

        var url = state.getBaseUrl() + "/api/waypoints";
        var params = { "token" => state.token };
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
        };
        Communications.makeWebRequest(url, params, options, method(:onWaypointsResponse));
    }

    function onWaypointsResponse(responseCode as Number, data as Dictionary or String or Null) as Void {
        var state = RideCore.getState();

        if (responseCode != 200 || !(data instanceof Dictionary)) {
            state.netBusyMsg = "";
            state.showToast("同步失败:" + _formatNetErr(responseCode), 3);
            WatchUi.requestUpdate();
            return;
        }
        var d = data as Dictionary;
        var list = d["waypoints"];
        if (list instanceof Array) {
            var arr = list as Array;
            for (var i = 0; i < arr.size(); i++) {
                if (arr[i] instanceof Dictionary) {
                    var w = arr[i] as Dictionary;
                    if (_isNum(w["lat"] as Object?) && _isNum(w["lon"] as Object?)) {
                        var nm = w["name"] instanceof String ? (w["name"] as String) : "云端点位";
                        var tg = w["tag"] instanceof String ? (w["tag"] as String) : "fav";
                        var wLat = (w["lat"] as Numeric).toDouble();
                        var wLon = (w["lon"] as Numeric).toDouble();
                        state.addWaypoint(nm, wLat, wLon, tg);
                        _syncLastWpName = nm;
                        _syncLastWpLat = wLat;
                        _syncLastWpLon = wLon;
                        _syncWpCount += 1;
                    }
                }
            }
        }
        // Next pull cloud offline route library index so routes are cached locally for 100% offline navigation!
        state.netBusyMsg = "同步离线路线库...";
        WatchUi.requestUpdate();
        var rUrl = state.getBaseUrl() + "/api/routes";
        var rParams = { "token" => state.token };
        var rOpts = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
        };
        Communications.makeWebRequest(rUrl, rParams, rOpts, method(:onRoutesIndexResponse));
    }

    function onRoutesIndexResponse(responseCode as Number, data as Dictionary or String or Null) as Void {
        var state = RideCore.getState();
        if (responseCode == 200 && data instanceof Dictionary) {
            var list = (data as Dictionary)["routes"];
            if (list instanceof Array) {
                var arr = list as Array;
                for (var i = 0; i < arr.size(); i++) {
                    if (arr[i] instanceof Dictionary) {
                        var r = arr[i] as Dictionary;
                        var rid = r["id"] instanceof String ? (r["id"] as String) : "";
                        var ts = _isNum(r["updated_at"] as Object?) ? ((r["updated_at"] as Numeric).toDouble() / 1000.0d).toNumber() : 1;
                        if (rid.length() > 0) {
                            if (_syncNewestRouteId.length() == 0) { _syncNewestRouteId = rid; }
                            if (!state.hasSavedRoute(rid, ts)) {
                                _syncRouteQueue.add(rid);
                            }
                        }
                    }
                }
            }
        }
        _fetchNextQueuedRoute(state);
    }

    function _fetchNextQueuedRoute(state as RideState) as Void {
        if (_syncRouteQueue.size() > 0) {
            var rid = _syncRouteQueue[0];
            _syncRouteQueue = _syncRouteQueue.slice(1, _syncRouteQueue.size());
            state.netBusyMsg = "缓存离线路线(" + (_syncRtCount + 1).toString() + ")...";
            WatchUi.requestUpdate();
            var url = state.getBaseUrl() + "/api/routes";
            var params = { "token" => state.token, "id" => rid };
            var opts = {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
            };
            Communications.makeWebRequest(url, params, opts, method(:onSingleRouteResponse));
            return;
        }
        // All done syncing! Launch newest offline route (or newest waypoint offline nav)
        state.netBusyMsg = "";
        if (_syncRtCount > 0 && _syncNewestRouteId.length() > 0) {
            state.loadAndStartOfflineRoute(_syncNewestRouteId);
            state.showToast("已同步 " + _syncWpCount.toString() + "点+" + _syncRtCount.toString() + "路线", 3);
        } else if (_syncWpCount > 0 && _syncLastWpName.length() > 0) {
            state.startOfflineNav(_syncLastWpName, _syncLastWpLat, _syncLastWpLon);
            state.showToast("已同步并导航:" + _syncLastWpName, 3);
        } else {
            state.showToast("云端暂无新点位或路线", 3);
        }
        WatchUi.requestUpdate();
    }

    function onSingleRouteResponse(responseCode as Number, data as Dictionary or String or Null) as Void {
        var state = RideCore.getState();
        if (responseCode == 200 && data instanceof Dictionary) {
            var rObj = (data as Dictionary)["route"];
            if (rObj instanceof Dictionary) {
                var r = rObj as Dictionary;
                var rid = r["id"] instanceof String ? (r["id"] as String) : "";
                var nm = r["name"] instanceof String ? (r["name"] as String) : "离线路线";
                var rawPts = r["pts"];
                var toArr = r["to"];
                if (rid.length() > 0 && rawPts instanceof Array && (rawPts as Array).size() >= 2) {
                    var pts = [] as Array<Array<Double>>;
                    var pa = rawPts as Array;
                    for (var i = 0; i < pa.size(); i++) {
                        if (pa[i] instanceof Array && (pa[i] as Array).size() >= 2) {
                            var pair = pa[i] as Array;
                            pts.add([(pair[0] as Numeric).toDouble(), (pair[1] as Numeric).toDouble()] as Array<Double>);
                        }
                    }
                    var turns = [] as Array<Dictionary>;
                    if (r["turns"] instanceof Array) {
                        var ta = r["turns"] as Array;
                        for (var j = 0; j < ta.size(); j++) {
                            if (ta[j] instanceof Dictionary) { turns.add(ta[j] as Dictionary); }
                        }
                    }
                    var lastPt = pts[pts.size() - 1];
                    var toLat = (toArr instanceof Array && (toArr as Array).size() >= 2) ? ((toArr as Array)[0] as Numeric).toDouble() : lastPt[0];
                    var toLon = (toArr instanceof Array && (toArr as Array).size() >= 2) ? ((toArr as Array)[1] as Numeric).toDouble() : lastPt[1];
                    var distM = _isNum(r["dist_m"] as Object?) ? (r["dist_m"] as Numeric).toDouble() : 0.0d;
                    var durS = _isNum(r["dur_s"] as Object?) ? (r["dur_s"] as Numeric).toNumber() : 0;
                    var ts = _isNum(r["updated_at"] as Object?) ? ((r["updated_at"] as Numeric).toDouble() / 1000.0d).toNumber() : 1;
                    if (state.saveOfflineRoute(rid, nm, toLat, toLon, pts, turns, distM, durS, ts)) {
                        _syncRtCount += 1;
                    }
                }
            }
        }
        _fetchNextQueuedRoute(state);
    }
}
