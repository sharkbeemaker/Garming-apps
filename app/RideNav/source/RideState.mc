import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Application.Storage;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.Position;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.UserProfile;

/** Filter modes: 0=HR Radial Glow + Speed Track (default), 1=Clean, 2=HR Track, 3=BB/Stress, 4=Elevation Grade. */
class RideState {
    // Settings
    var filterMode as Number = 0;
    var headingUp as Boolean = true;
    var darkTheme as Boolean = true;
    var vibeEnabled as Boolean = true;
    var toneEnabled as Boolean = true;
    var prtsSound as Boolean = true;
    var autoNativeNav as Boolean = false;
    var recordActivity as Boolean = true;
    var sportMode as String = "cycling";
    var sessionSportMode as String = "cycling";
    var serverMode as Number = 0; // 0=nav.luohao-dev.com (default live), 1=workers.dev, 2=local 127.0.0.1
    var provider as String = "auto";
    var token as String = "265265";
    var zoom as Number = 15;

    // Map & drag-pick camera state
    var dragMode as Boolean = false;
    var viewLat as Double = 31.2304d;
    var viewLon as Double = 121.4737d;

    // Live GPS & telemetry
    var hasGpsFix as Boolean = false;
    var gpsAccuracy as Number = Position.QUALITY_NOT_AVAILABLE;
    var curLat as Double = 31.2304d;
    var curLon as Double = 121.4737d;
    var headingDeg as Double = 0.0d;
    var speedKmh as Float = 0.0f;
    var avgSpeedKmh as Float = 0.0f;
    var heartRate as Number? = null;
    var hrZone as Number = 1;
    var hrZones as Array<Number> = [95, 114, 133, 152, 171, 190] as Array<Number>;
    var bodyBattery as Number? = null;
    var stressScore as Number? = null;
    var altitudeM as Float? = null;
    var totalAscentM as Number = 0;
    var gradePct as Float = 0.0f;
    var elapsedSec as Number = 0;
    var rideDistM as Float = 0.0f;
    var avgHr as Number? = null;
    var calories as Number = 0;

    // Last sample for grade & track spacing
    var _lastTrackLat as Double = 0.0d;
    var _lastTrackLon as Double = 0.0d;
    var _lastAltM as Float? = null;

    // Recorded cycling track ring buffer: each entry = [lat, lon, speedKmh, hrZone, gradePct]
    var trackPts as Array<Array<Numeric>> = [] as Array<Array<Numeric>>;
    const MAX_TRACK_PTS = 240;

    // Waypoints: Array of { "id", "name", "lat", "lon", "tag" } ("home"|"work"|"fav")
    var waypoints as Array<Dictionary> = [] as Array<Dictionary>;
    // Saved offline road routes index: Array of { "id", "name", "distM", "durS", "toLat", "toLon", "ts" }
    var savedRoutesIdx as Array<Dictionary> = [] as Array<Dictionary>;
    const MAX_SAVED_ROUTES = 8;

    // Active navigation route
    var navActive as Boolean = false;
    var offlineNav as Boolean = false;
    var destName as String = "";
    var destLat as Double = 0.0d;
    var destLon as Double = 0.0d;
    var routePts as Array<Array<Double>> = [] as Array<Array<Double>>;
    var routeTurns as Array<Dictionary> = [] as Array<Dictionary>;
    var routeTotalDistM as Double = 0.0d;
    var routeTotalDurS as Number = 0;
    var nextTurnIdx as Number = 0;
    var distToTurnM as Double = 0.0d;
    var distRemainingM as Double = 0.0d;
    var offRouteDistM as Double = 0.0d;
    var offRouteSecs as Number = 0;
    var isOffRoute as Boolean = false;
    var preAlertSentIdx as Number = -1;
    var nearAlertSentIdx as Number = -1;
    var arrivedFlag as Boolean = false;

    // UI transient status toast & 3-second full-screen turn alert popup
    var toastMsg as String = "";
    var toastExpireTick as Number = 0;
    var alertPopupType as String = "";
    var alertPopupTitle as String = "";
    var alertPopupSub as String = "";
    var alertPopupExpireTick as Number = 0;
    var netBusyMsg as String = "";
    var tickCount as Number = 0;

    // Native Garmin FIT ActivityRecording session (syncs automatically to Garmin Connect App)
    var session as ActivityRecording.Session? = null;
    var isRecording as Boolean = false;

    function initialize() {
        loadSettings();
        loadWaypoints();
        loadSavedRoutesIdx();
        loadHrZones();
    }

    function loadHrZones() as Void {
        if (Toybox has :UserProfile) {
            var z = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_BIKING);
            if (z != null && z.size() >= 6) {
                hrZones = z;
            }
        }
    }

    function computeHrZone(hr as Number) as Number {
        if (hr < hrZones[1]) { return 1; }
        if (hr < hrZones[2]) { return 2; }
        if (hr < hrZones[3]) { return 3; }
        if (hr < hrZones[4]) { return 4; }
        return 5;
    }

    function getBaseUrl() as String {
        if (serverMode == 1) {
            return "https://ridenav-worker.luohao-dev.workers.dev";
        }
        return "https://nav.luohao-dev.com";
    }

    function getServerLabel() as String {
        if (serverMode == 1) { return "备用线路"; }
        return "主线路";
    }

    function getSportNameZh(mode as String) as String {
        if ("hiking".equals(mode)) { return "徒步"; }
        if ("walking".equals(mode)) { return "步行"; }
        return "骑行";
    }

    function getSportShortZh(mode as String) as String {
        if ("hiking".equals(mode)) { return "徒"; }
        if ("walking".equals(mode)) { return "步"; }
        return "骑";
    }

    function getRouteMode() as String {
        return "cycling".equals(sportMode) ? "bike" : "walk";
    }

    function _sportEnum(mode as String) as Activity.Sport {
        if ("hiking".equals(mode)) { return Activity.SPORT_HIKING; }
        if ("walking".equals(mode)) { return Activity.SPORT_WALKING; }
        return Activity.SPORT_CYCLING;
    }

    function _subSportEnum(mode as String) as Activity.SubSport {
        if ("hiking".equals(mode)) { return Activity.SUB_SPORT_GENERIC; }
        if ("walking".equals(mode)) { return Activity.SUB_SPORT_CASUAL_WALKING; }
        return Activity.SUB_SPORT_ROAD;
    }

    function _sessionTitle(mode as String) as String {
        if ("hiking".equals(mode)) { return "户外徒步"; }
        if ("walking".equals(mode)) { return "城市步行"; }
        return "城市骑行";
    }

    function setSportMode(mode as String) as Boolean {
        sportMode = mode;
        saveSettings();
        if (session != null && rideDistM < 30.0f && !mode.equals(sessionSportMode)) {
            var wasRec = isRecording;
            discardSession();
            if (wasRec || recordActivity) {
                startRecordingSilent();
            }
            return true;
        }
        return (session == null) || mode.equals(sessionSportMode);
    }

    function cycleSportMode() as String {
        var next = "cycling";
        if ("cycling".equals(sportMode)) { next = "hiking"; }
        else if ("hiking".equals(sportMode)) { next = "walking"; }
        setSportMode(next);
        var nm = getSportNameZh(sportMode);
        showToast("运动模式: " + nm, 2);
        return nm;
    }

    function getFilterName(mode as Number) as String {
        if (mode == 0) { return "心率渐晕+速度轨迹"; }
        if (mode == 1) { return "纯净地图"; }
        if (mode == 2) { return "纯心率热力"; }
        if (mode == 3) { return "电量与压力"; }
        return "海拔坡度";
    }

    function cycleFilter() as String {
        filterMode = (filterMode + 1) % 5;
        saveSettings();
        var nm = getFilterName(filterMode);
        showToast("滤镜: " + nm, 3);
        return nm;
    }

    function showToast(msg as String, durationSec as Number) as Void {
        toastMsg = msg;
        toastExpireTick = tickCount + durationSec;
    }

    function showAlertPopup(turnType as String, title as String, sub as String, durationSec as Number) as Void {
        alertPopupType = turnType;
        alertPopupTitle = title;
        alertPopupSub = sub;
        alertPopupExpireTick = tickCount + durationSec;
    }

    function isAlertPopupActive() as Boolean {
        return alertPopupType.length() > 0 && tickCount < alertPopupExpireTick;
    }

    function dismissAlertPopup() as Void {
        alertPopupType = "";
        alertPopupExpireTick = 0;
    }

    function loadSettings() as Void {
        var cfg = Storage.getValue("cfg");
        if (cfg instanceof Dictionary) {
            var d = cfg as Dictionary;
            if (d["filterMode"] instanceof Number) { filterMode = d["filterMode"] as Number; }
            if (d["headingUp"] instanceof Boolean) { headingUp = d["headingUp"] as Boolean; }
            if (d["darkTheme"] instanceof Boolean) { darkTheme = d["darkTheme"] as Boolean; }
            if (d["vibeEnabled"] instanceof Boolean) { vibeEnabled = d["vibeEnabled"] as Boolean; }
            if (d["toneEnabled"] instanceof Boolean) { toneEnabled = d["toneEnabled"] as Boolean; }
            if (d["prtsSound"] instanceof Boolean) { prtsSound = d["prtsSound"] as Boolean; }
            if (d["autoNativeNav"] instanceof Boolean) { autoNativeNav = d["autoNativeNav"] as Boolean; }
            if (d["recordActivity"] instanceof Boolean) { recordActivity = d["recordActivity"] as Boolean; }
            if (d["sportMode"] instanceof String) { sportMode = d["sportMode"] as String; }
            if (d["serverMode"] instanceof Number) { serverMode = d["serverMode"] as Number; }
            if (d["provider"] instanceof String) { provider = d["provider"] as String; }
            if (d["token"] instanceof String && (d["token"] as String).length() >= 4) { token = d["token"] as String; }
            if (d["zoom"] instanceof Number) { zoom = d["zoom"] as Number; }
        }
    }

    function saveSettings() as Void {
        try {
            Storage.setValue("cfg", {
                "filterMode" => filterMode,
                "headingUp" => headingUp,
                "darkTheme" => darkTheme,
                "vibeEnabled" => vibeEnabled,
                "toneEnabled" => toneEnabled,
                "prtsSound" => prtsSound,
                "autoNativeNav" => autoNativeNav,
                "recordActivity" => recordActivity,
                "sportMode" => sportMode,
                "serverMode" => serverMode,
                "provider" => provider,
                "token" => token,
                "zoom" => zoom,
            });
        } catch (ex) {
        }
    }

    function loadWaypoints() as Void {
        var saved = Storage.getValue("waypoints");
        var cleaned = [] as Array<Dictionary>;
        var changed = false;
        if (saved instanceof Array) {
            var arr = saved as Array;
            for (var i = 0; i < arr.size(); i++) {
                if (arr[i] instanceof Dictionary) {
                    var w = arr[i] as Dictionary;
                    var nm = w["name"] instanceof String ? (w["name"] as String) : "";
                    if ("家(示例)".equals(nm) || "公司(示例)".equals(nm) || "滨江骑行道".equals(nm)) {
                        changed = true;
                        continue;
                    }
                    cleaned.add(w);
                }
            }
        }
        waypoints = cleaned;
        if (changed) {
            saveWaypoints();
        }
        // Center initial camera on user's saved Home (or first waypoint) until live GPS locks
        if (!hasGpsFix && waypoints.size() > 0) {
            var anchor = findWaypointByTag("home");
            if (anchor == null) { anchor = waypoints[0]; }
            if (_isNumVal(anchor["lat"] as Object?) && _isNumVal(anchor["lon"] as Object?)) {
                curLat = (anchor["lat"] as Numeric).toDouble();
                curLon = (anchor["lon"] as Numeric).toDouble();
                viewLat = curLat;
                viewLon = curLon;
            }
        }
    }

    function saveWaypoints() as Void {
        try {
            Storage.setValue("waypoints", waypoints as Storage.ValueType);
        } catch (ex) {
        }
    }

    function findWaypointByTag(tag as String) as Dictionary? {
        for (var i = 0; i < waypoints.size(); i++) {
            if (tag.equals(waypoints[i]["tag"] as Object?)) {
                return waypoints[i];
            }
        }
        return null;
    }

    function addWaypoint(name as String, lat as Double, lon as Double, tag as String) as Void {
        if ("home".equals(tag) || "work".equals(tag)) {
            var filtered = [] as Array<Dictionary>;
            for (var i = 0; i < waypoints.size(); i++) {
                if (!tag.equals(waypoints[i]["tag"] as Object?)) {
                    filtered.add(waypoints[i]);
                }
            }
            waypoints = filtered;
        }
        if (waypoints.size() >= 20) {
            waypoints = waypoints.slice(1, null);
        }
        waypoints.add({
            "id" => "wp" + System.getTimer().toString(),
            "name" => name,
            "lat" => lat,
            "lon" => lon,
            "tag" => tag,
        });
        saveWaypoints();

        // Also persist into FR265 system waypoint list
        if (Toybox has :PersistedContent && PersistedContent has :saveWaypoint) {
            try {
                var loc = new Position.Location({
                    :latitude => lat,
                    :longitude => lon,
                    :format => :degrees,
                });
                PersistedContent.saveWaypoint(loc, { :name => name });
            } catch (ex) {
            }
        }
    }

    function setWaypointTag(index as Number, tag as String) as Void {
        if (index < 0 || index >= waypoints.size()) { return; }
        var target = waypoints[index];
        if ("home".equals(tag) || "work".equals(tag)) {
            for (var i = 0; i < waypoints.size(); i++) {
                if (tag.equals(waypoints[i]["tag"] as Object?)) {
                    waypoints[i]["tag"] = "fav";
                }
            }
        }
        target["tag"] = tag;
        saveWaypoints();
    }

    function deleteWaypoint(index as Number) as Void {
        if (index < 0 || index >= waypoints.size()) { return; }
        var next = [] as Array<Dictionary>;
        for (var i = 0; i < waypoints.size(); i++) {
            if (i != index) { next.add(waypoints[i]); }
        }
        waypoints = next;
        saveWaypoints();
    }

    function setActiveRoute(dest as String, tLat as Double, tLon as Double, pts as Array<Array<Double>>, turns as Array<Dictionary>, distM as Double, durS as Number) as Void {
        destName = dest;
        destLat = tLat;
        destLon = tLon;
        routePts = pts;
        routeTurns = turns;
        routeTotalDistM = distM;
        routeTotalDurS = durS;
        nextTurnIdx = 0;
        distRemainingM = distM;
        distToTurnM = distM;
        offRouteDistM = 0.0d;
        offRouteSecs = 0;
        isOffRoute = false;
        preAlertSentIdx = -1;
        nearAlertSentIdx = -1;
        arrivedFlag = false;
        offlineNav = false;
        navActive = true;
        dragMode = false;
        viewLat = curLat;
        viewLon = curLon;
        saveCachedRoute();
    }

    function loadSavedRoutesIdx() as Void {
        var saved = null;
        try { saved = Storage.getValue("rt_idx"); } catch (ex) { saved = null; }
        if (saved instanceof Array) {
            savedRoutesIdx = saved as Array<Dictionary>;
        } else {
            savedRoutesIdx = [] as Array<Dictionary>;
        }
    }

    function _saveRoutesIdx() as Void {
        try {
            Storage.setValue("rt_idx", savedRoutesIdx as Storage.ValueType);
        } catch (ex) {
        }
    }

    function hasSavedRoute(id as String, updatedAt as Number) as Boolean {
        for (var i = 0; i < savedRoutesIdx.size(); i++) {
            var r = savedRoutesIdx[i];
            if (id.equals(r["id"] as Object?)) {
                var ts = _isNumVal(r["ts"] as Object?) ? (r["ts"] as Numeric).toNumber() : 0;
                return ts >= updatedAt;
            }
        }
        return false;
    }

    function saveOfflineRoute(
        id as String,
        name as String,
        toLat as Double,
        toLon as Double,
        pts as Array<Array<Double>>,
        turns as Array<Dictionary>,
        distM as Double,
        durS as Number,
        updatedAt as Number
    ) as Boolean {
        if (pts.size() < 2) { return false; }
        try {
            var payload = {
                "id" => id,
                "name" => name,
                "destLat" => toLat,
                "destLon" => toLon,
                "pts" => pts,
                "turns" => turns,
                "distM" => distM,
                "durS" => durS,
            } as Dictionary<Storage.KeyType, Storage.ValueType>;
            Storage.setValue("rt_" + id, payload);
        } catch (ex) {
            return false;
        }
        var next = [{
            "id" => id,
            "name" => name,
            "distM" => distM.toNumber(),
            "durS" => durS,
            "toLat" => toLat,
            "toLon" => toLon,
            "ts" => updatedAt,
        } as Dictionary] as Array<Dictionary>;
        for (var i = 0; i < savedRoutesIdx.size(); i++) {
            var old = savedRoutesIdx[i];
            var oldId = old["id"] instanceof String ? (old["id"] as String) : "";
            if (!id.equals(oldId)) {
                if (next.size() < MAX_SAVED_ROUTES) {
                    next.add(old);
                } else if (oldId.length() > 0) {
                    try { Storage.deleteValue("rt_" + oldId); } catch (ex) {}
                }
            }
        }
        savedRoutesIdx = next;
        _saveRoutesIdx();
        return true;
    }

    function deleteOfflineRoute(id as String) as Void {
        try { Storage.deleteValue("rt_" + id); } catch (ex) {}
        var next = [] as Array<Dictionary>;
        for (var i = 0; i < savedRoutesIdx.size(); i++) {
            if (!id.equals(savedRoutesIdx[i]["id"] as Object?)) {
                next.add(savedRoutesIdx[i]);
            }
        }
        savedRoutesIdx = next;
        _saveRoutesIdx();
    }

    function _activateStoredRouteDict(d as Dictionary, fallbackName as String) as Boolean {
        if (!_isNumVal(d["destLat"] as Object?) || !_isNumVal(d["destLon"] as Object?)) { return false; }
        if (!(d["pts"] instanceof Array) || (d["pts"] as Array).size() < 2) { return false; }
        var sLat = (d["destLat"] as Numeric).toDouble();
        var sLon = (d["destLon"] as Numeric).toDouble();
        destName = (d["name"] instanceof String) ? (d["name"] as String)
            : ((d["destName"] instanceof String) ? (d["destName"] as String) : fallbackName);
        destLat = sLat;
        destLon = sLon;
        routePts = d["pts"] as Array<Array<Double>>;
        routeTurns = (d["turns"] instanceof Array) ? (d["turns"] as Array<Dictionary>) : ([] as Array<Dictionary>);
        routeTotalDistM = _isNumVal(d["distM"] as Object?) ? (d["distM"] as Numeric).toDouble() : GeoMath.haversineM(curLat, curLon, sLat, sLon);
        routeTotalDurS = _isNumVal(d["durS"] as Object?) ? (d["durS"] as Numeric).toNumber() : 0;
        nextTurnIdx = 0;
        distRemainingM = routeTotalDistM;
        distToTurnM = routeTotalDistM;
        offRouteDistM = 0.0d;
        offRouteSecs = 0;
        isOffRoute = false;
        preAlertSentIdx = -1;
        nearAlertSentIdx = -1;
        arrivedFlag = false;
        offlineNav = false;
        navActive = true;
        dragMode = false;
        viewLat = curLat;
        viewLon = curLon;
        NavEngine.updateNavigation(self);
        NavEngine.triggerTurnAlert(self, "LOCK", false);
        return true;
    }

    /** 100% offline launch of any pre-synced turn-by-turn road route from watch flash storage. */
    function loadAndStartOfflineRoute(id as String) as Boolean {
        var saved = null;
        try { saved = Storage.getValue("rt_" + id); } catch (ex) { saved = null; }
        if (!(saved instanceof Dictionary)) { return false; }
        if (_activateStoredRouteDict(saved as Dictionary, "离线路线")) {
            showToast("离线沿街导航 " + GeoMath.formatDistZh(routeTotalDistM), 2);
            return true;
        }
        return false;
    }

    /** Instant 100% offline navigation: matches pre-synced offline road route library first, else offline bearing guidance. */
    function startOfflineNav(dest as String, tLat as Double, tLon as Double) as Void {
        // 1. Check saved offline multi-route library for any pre-planned road route ending near this target (<250m)
        for (var i = 0; i < savedRoutesIdx.size(); i++) {
            var r = savedRoutesIdx[i];
            if (_isNumVal(r["toLat"] as Object?) && _isNumVal(r["toLon"] as Object?)) {
                var rLat = (r["toLat"] as Numeric).toDouble();
                var rLon = (r["toLon"] as Numeric).toDouble();
                if (GeoMath.haversineM(rLat, rLon, tLat, tLon) <= 250.0d && r["id"] instanceof String) {
                    if (loadAndStartOfflineRoute(r["id"] as String)) {
                        return;
                    }
                }
            }
        }
        // 2. Check last cached route (<150m)
        if (loadCachedRouteIfMatches(tLat, tLon)) {
            destName = dest;
            showToast("离线载入缓存路线", 2);
            return;
        }
        // 3. Fallback: instant 100% offline direct-bearing guidance on offline map
        var dM = GeoMath.haversineM(curLat, curLon, tLat, tLon);
        var spd = "cycling".equals(sportMode) ? 5.5d : 1.4d;
        var durS = (dM / spd).toNumber();
        var pts = [
            [curLat, curLon] as Array<Double>,
            [tLat, tLon] as Array<Double>,
        ] as Array<Array<Double>>;
        var turns = [
            { "i" => 1, "type" => "A", "dist_m" => dM.toNumber(), "road" => dest, "text" => "到达" + dest },
        ] as Array<Dictionary>;
        destName = dest;
        destLat = tLat;
        destLon = tLon;
        routePts = pts;
        routeTurns = turns;
        routeTotalDistM = dM;
        routeTotalDurS = durS;
        nextTurnIdx = 0;
        distRemainingM = dM;
        distToTurnM = dM;
        offRouteDistM = 0.0d;
        offRouteSecs = 0;
        isOffRoute = false;
        preAlertSentIdx = -1;
        nearAlertSentIdx = -1;
        arrivedFlag = false;
        offlineNav = true;
        navActive = true;
        dragMode = false;
        viewLat = curLat;
        viewLon = curLon;
        NavEngine.triggerTurnAlert(self, "LOCK", false);
        showToast("离线方位引导 " + GeoMath.formatDistZh(dM), 2);
    }

    function saveCachedRoute() as Void {
        if (routePts.size() < 2) { return; }
        try {
            var payload = {
                "destName" => destName,
                "destLat" => destLat,
                "destLon" => destLon,
                "pts" => routePts,
                "turns" => routeTurns,
                "distM" => routeTotalDistM,
                "durS" => routeTotalDurS,
            } as Dictionary<Storage.KeyType, Storage.ValueType>;
            Storage.setValue("last_route", payload);
        } catch (ex) {
        }
    }

    function _isNumVal(v as Object?) as Boolean {
        return (v instanceof Number) || (v instanceof Float) || (v instanceof Double) || (v instanceof Long);
    }

    function loadCachedRouteIfMatches(tLat as Double, tLon as Double) as Boolean {
        var saved = null;
        try { saved = Storage.getValue("last_route"); } catch (ex) { saved = null; }
        if (!(saved instanceof Dictionary)) { return false; }
        var d = saved as Dictionary;
        if (!_isNumVal(d["destLat"] as Object?) || !_isNumVal(d["destLon"] as Object?)) { return false; }
        var sLat = (d["destLat"] as Numeric).toDouble();
        var sLon = (d["destLon"] as Numeric).toDouble();
        if (GeoMath.haversineM(sLat, sLon, tLat, tLon) > 150.0d) { return false; }
        return _activateStoredRouteDict(d, "缓存路线");
    }

    function stopNavigation() as Void {
        navActive = false;
        offlineNav = false;
        destName = "";
        routePts = [] as Array<Array<Double>>;
        routeTurns = [] as Array<Dictionary>;
        isOffRoute = false;
        offRouteSecs = 0;
        arrivedFlag = false;
    }

    /** Native FIT Activity Recording (Cycling / Hiking / Walking) -> syncs directly to Garmin Connect mobile App. */
    function _startRecordingImpl(silent as Boolean) as Boolean {
        if (!(Toybox has :ActivityRecording)) { return false; }
        if (session == null) {
            try {
                session = ActivityRecording.createSession({
                    :name => _sessionTitle(sportMode),
                    :sport => _sportEnum(sportMode),
                    :subSport => _subSportEnum(sportMode),
                });
                sessionSportMode = sportMode;
            } catch (ex) {
                return false;
            }
        }
        if (session != null && !(session as ActivityRecording.Session).isRecording()) {
            (session as ActivityRecording.Session).start();
            isRecording = true;
            if (!silent) {
                showToast("开始记录" + getSportNameZh(sessionSportMode), 2);
            }
            return true;
        }
        return isRecording;
    }

    function startRecording() as Boolean {
        return _startRecordingImpl(false);
    }

    function startRecordingSilent() as Boolean {
        return _startRecordingImpl(true);
    }

    function pauseRecording() as Void {
        if (session != null && (session as ActivityRecording.Session).isRecording()) {
            (session as ActivityRecording.Session).stop();
            isRecording = false;
            showToast("已暂停记录", 2);
        }
    }

    function toggleRecording() as Void {
        if (isRecording) {
            pauseRecording();
            NavEngine.triggerToggleVibe(self, false);
        } else {
            startRecording();
            NavEngine.triggerToggleVibe(self, true);
        }
    }

    function hasActiveSession() as Boolean {
        return session != null;
    }

    function finishAndSaveSession(selectedMode as String) as Dictionary {
        sportMode = selectedMode;
        saveSettings();

        // If user hasn't moved far yet (or no session exists), create FIT session directly in chosen sport mode
        if ((session == null || (rideDistM < 30.0f && !selectedMode.equals(sessionSportMode))) && (Toybox has :ActivityRecording)) {
            if (session != null) {
                discardSession();
            }
            try {
                var ns = ActivityRecording.createSession({
                    :name => _sessionTitle(selectedMode),
                    :sport => _sportEnum(selectedMode),
                    :subSport => _subSportEnum(selectedMode),
                });
                ns.start();
                session = ns;
                sessionSportMode = selectedMode;
                isRecording = true;
            } catch (ex) {
            }
        }

        var actualMode = session != null ? sessionSportMode : selectedMode;
        var summary = getWorkoutSummary(selectedMode, actualMode);
        if (session != null) {
            var s = session as ActivityRecording.Session;
            if (s.isRecording()) { s.stop(); }
            s.save();
            session = null;
        }
        isRecording = false;
        stopNavigation();
        return summary;
    }

    function discardSession() as Void {
        if (session != null) {
            var s = session as ActivityRecording.Session;
            if (s.isRecording()) { s.stop(); }
            s.discard();
            session = null;
        }
        isRecording = false;
    }

    function getWorkoutSummary(selectedMode as String, actualMode as String) as Dictionary {
        return {
            "distKm" => (rideDistM / 1000.0f).format("%.2f"),
            "elapsedSec" => elapsedSec,
            "avgSpeed" => avgSpeedKmh.format("%.1f"),
            "avgHr" => avgHr != null ? (avgHr as Number).toString() : "--",
            "ascentM" => totalAscentM.toString(),
            "calories" => calories.toString(),
            "selectedSportZh" => getSportNameZh(selectedMode),
            "savedSportZh" => getSportNameZh(actualMode),
            "sportMatched" => selectedMode.equals(actualMode),
        };
    }

    function onPositionUpdate(info as Position.Info) as Void {
        gpsAccuracy = info.accuracy;
        if (info.position != null && info.accuracy != Position.QUALITY_NOT_AVAILABLE) {
            var deg = (info.position as Position.Location).toDegrees();
            curLat = deg[0].toDouble();
            curLon = deg[1].toDouble();
            hasGpsFix = (info.accuracy >= Position.QUALITY_POOR);
            if (!dragMode) {
                viewLat = curLat;
                viewLon = curLon;
            }
            if (info.speed != null) {
                speedKmh = (info.speed as Float) * 3.6f;
            }
            if (info.heading != null && speedKmh > 2.5f) {
                var hDeg = (info.heading as Float).toDouble() * GeoMath.RAD2DEG;
                while (hDeg < 0.0d) { hDeg += 360.0d; }
                while (hDeg >= 360.0d) { hDeg -= 360.0d; }
                headingDeg = hDeg;
            }
            if (hasGpsFix) {
                appendTrackSample();
            }
        }
    }

    function appendTrackSample() as Void {
        if (!hasGpsFix) { return; }
        var stepM = 0.0d;
        if (trackPts.size() > 0) {
            stepM = GeoMath.haversineM(_lastTrackLat, _lastTrackLon, curLat, curLon);
            if (stepM < 8.0d) { return; }
        }
        if (altitudeM != null && _lastAltM != null && stepM > 5.0d) {
            var dAlt = (altitudeM as Float) - (_lastAltM as Float);
            gradePct = (dAlt / stepM.toFloat()) * 100.0f;
            if (gradePct > 25.0f) { gradePct = 25.0f; }
            if (gradePct < -25.0f) { gradePct = -25.0f; }
        }
        _lastAltM = altitudeM;
        _lastTrackLat = curLat;
        _lastTrackLon = curLon;

        trackPts.add([curLat, curLon, speedKmh, hrZone, gradePct] as Array<Numeric>);
        if (trackPts.size() > MAX_TRACK_PTS) {
            // Decimate by 2x keeping start and latest point -> bounded memory forever
            var dec = [] as Array<Array<Numeric>>;
            for (var i = 0; i < trackPts.size(); i += 2) {
                dec.add(trackPts[i]);
            }
            if (dec[dec.size() - 1] != trackPts[trackPts.size() - 1]) {
                dec.add(trackPts[trackPts.size() - 1]);
            }
            trackPts = dec;
        }
    }

    function pollTelemetry() as Void {
        tickCount += 1;
        if (Toybox has :Position) {
            var pInfo = Position.getInfo();
            if (pInfo != null && pInfo.accuracy != Position.QUALITY_NOT_AVAILABLE) {
                onPositionUpdate(pInfo);
            }
        }
        var aInfo = Activity.getActivityInfo();
        if (aInfo != null) {
            if (aInfo.currentHeartRate != null) {
                heartRate = aInfo.currentHeartRate as Number;
                hrZone = computeHrZone(heartRate as Number);
            }
            if (aInfo.averageHeartRate != null) {
                avgHr = aInfo.averageHeartRate as Number;
            }
            if (aInfo.currentSpeed != null) {
                speedKmh = (aInfo.currentSpeed as Float) * 3.6f;
            }
            if (aInfo.averageSpeed != null) {
                avgSpeedKmh = (aInfo.averageSpeed as Float) * 3.6f;
            }
            if (aInfo.altitude != null) {
                altitudeM = aInfo.altitude as Float;
            }
            if (aInfo.totalAscent != null) {
                totalAscentM = (aInfo.totalAscent as Float).toNumber();
            }
            if (aInfo.elapsedDistance != null) {
                rideDistM = aInfo.elapsedDistance as Float;
            }
            if (aInfo.timerTime != null) {
                elapsedSec = ((aInfo.timerTime as Number) / 1000).toNumber();
            }
            if (aInfo.calories != null) {
                calories = aInfo.calories as Number;
            }
            if (aInfo.currentLocation != null && !hasGpsFix) {
                var deg = (aInfo.currentLocation as Position.Location).toDegrees();
                curLat = deg[0].toDouble();
                curLon = deg[1].toDouble();
                hasGpsFix = true;
                if (!dragMode) {
                    viewLat = curLat;
                    viewLon = curLon;
                }
            }
        }

        // Poll Body Battery & Stress every 10 ticks to save CPU
        if (tickCount % 10 == 1 && (Toybox has :SensorHistory)) {
            if (SensorHistory has :getBodyBatteryHistory) {
                try {
                    var bbIt = SensorHistory.getBodyBatteryHistory({ :period => 1, :order => SensorHistory.ORDER_NEWEST_FIRST });
                    var s = bbIt != null ? bbIt.next() : null;
                    if (s != null && s.data != null) {
                        bodyBattery = (s.data as Numeric).toNumber();
                    }
                } catch (ex) {
                }
            }
            if (SensorHistory has :getStressHistory) {
                try {
                    var stIt = SensorHistory.getStressHistory({ :period => 1, :order => SensorHistory.ORDER_NEWEST_FIRST });
                    var s2 = stIt != null ? stIt.next() : null;
                    if (s2 != null && s2.data != null) {
                        stressScore = (s2.data as Numeric).toNumber();
                    }
                } catch (ex) {
                }
            }
        }
    }
}
