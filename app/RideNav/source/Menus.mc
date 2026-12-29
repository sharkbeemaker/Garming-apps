import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.WatchUi;

module RideMenus {
    /** Single streamlined, zero-duplication top menu (opened by short-pressing START or long-pressing UP). */
    function pushUnifiedMenu(state as RideState, cache as TileCache, net as NetClient) as Void {
        var m = new WatchUi.Menu2({ :title => "骑行导航" });
        if (state.navActive) {
            m.addItem(new WatchUi.MenuItem("导航控制", state.destName, :u_nav, null));
        } else {
            m.addItem(new WatchUi.MenuItem("开始导航", "离线路线(" + state.savedRoutesIdx.size().toString() + ") / 收藏 / 同步", :u_nav, null));
        }
        m.addItem(new WatchUi.MenuItem("离线地图", "已存 " + cache.getCachedCount().toString() + " 块 · 蓝牙/Wi-Fi", :u_map, null));
        m.addItem(new WatchUi.MenuItem(state.isRecording ? "暂停计时" : "开始计时", "地图页长按START也可切换", :u_rec, null));
        m.addItem(new WatchUi.MenuItem("运动模式", state.getSportNameZh(state.sportMode) + " (点按切换)", :u_sport, null));
        m.addItem(new WatchUi.MenuItem("地图滤镜", state.getFilterName(state.filterMode), :u_filter, null));
        m.addItem(new WatchUi.MenuItem("收藏当前位置", "存入收藏夹与系统路点", :u_savewp, null));
        m.addItem(new WatchUi.MenuItem("更多设置", "震动 / 音效 / 口令 / 服务器", :u_set, null));
        if (state.hasActiveSession()) {
            m.addItem(new WatchUi.MenuItem("结束并保存", "选骑行/徒步/步行同步佳明", :u_finish, null));
        }
        WatchUi.pushView(m, new UnifiedMenuDelegate(state, cache, net), WatchUi.SLIDE_UP);
    }

    /** Drag-Pick action menu triggered by START while crosshair is active (100% offline!). */
    function pushDragPickMenu(state as RideState, net as NetClient) as Void {
        var m = new WatchUi.Menu2({ :title => "选点操作" });
        m.addItem(new WatchUi.MenuItem("离线导航到此点", "断网可用 · 即刻引导", :dp_offline, null));
        m.addItem(new WatchUi.MenuItem("收藏此点", null, :dp_save, null));
        m.addItem(new WatchUi.MenuItem("设为「家」", null, :dp_home, null));
        m.addItem(new WatchUi.MenuItem("设为「公司」", null, :dp_work, null));
        m.addItem(new WatchUi.MenuItem("回到GPS位置", null, :dp_reset, null));
        WatchUi.pushView(m, new DragPickDelegate(state, net), WatchUi.SLIDE_UP);
    }

    function pushSportModeSaveView(state as RideState, fromArrival as Boolean) as Void {
        var view = new SportModeSaveView(state, fromArrival);
        WatchUi.pushView(view, new SportModeSaveDelegate(state, view), WatchUi.SLIDE_UP);
    }
}

class UnifiedMenuDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _c as TileCache;
    var _n as NetClient;

    function initialize(s as RideState, c as TileCache, n as NetClient) {
        Menu2InputDelegate.initialize();
        _s = s; _c = c; _n = n;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        NavEngine.triggerClickVibe(_s);
        if (id == :u_nav) {
            _pushNavMenu(false);
        } else if (id == :u_map) {
            _pushMapMenu();
        } else if (id == :u_rec) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            _s.toggleRecording();
            WatchUi.requestUpdate();
        } else if (id == :u_sport) {
            var nm = _s.cycleSportMode();
            item.setSubLabel(nm + " (点按切换)");
        } else if (id == :u_filter) {
            var fn = _s.cycleFilter();
            item.setSubLabel(fn);
        } else if (id == :u_savewp) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            var wnm = "收藏" + (_s.waypoints.size() + 1).toString();
            _s.addWaypoint(wnm, _s.curLat, _s.curLon, "fav");
            NavEngine.triggerTurnAlert(_s, "S", false);
            _s.showToast("已收藏: " + wnm, 2);
            WatchUi.requestUpdate();
        } else if (id == :u_set) {
            _pushSettingsMenu();
        } else if (id == :u_finish) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            RideMenus.pushSportModeSaveView(_s, false);
        }
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }

    function _pushNavMenu(forcePick as Boolean) as Void {
        var m = new WatchUi.Menu2({ :title => (_s.navActive && !forcePick) ? "导航控制" : "开始导航" });
        if (_s.navActive && !forcePick) {
            m.addItem(new WatchUi.MenuItem("切换离线路线", "已存 " + _s.savedRoutesIdx.size().toString() + " 条", :n_routes, null));
            m.addItem(new WatchUi.MenuItem("写入原生导航", "蓝牙耳机语音+音乐", :n_pushfit, null));
            m.addItem(new WatchUi.MenuItem("更换目的地", "路线库 / 收藏 / 选点", :n_change, null));
            m.addItem(new WatchUi.MenuItem("结束当前导航", _s.hasActiveSession() ? "并选择运动归档" : "返回地图", :n_stop, null));
        } else {
            m.addItem(new WatchUi.MenuItem("离线路线库", "已存 " + _s.savedRoutesIdx.size().toString() + " 条 · 断网沿街导航", :n_routes, null));
            var home = _s.findWaypointByTag("home");
            var work = _s.findWaypointByTag("work");
            if (home != null) {
                m.addItem(new WatchUi.MenuItem("离线回家", home["name"] as String, :n_home, null));
            }
            if (work != null) {
                m.addItem(new WatchUi.MenuItem("离线去公司", work["name"] as String, :n_work, null));
            }
            m.addItem(new WatchUi.MenuItem("收藏点位", _s.waypoints.size().toString() + " 个点 · 离线开导", :n_pick, null));
            m.addItem(new WatchUi.MenuItem("地图十字选点", "离线拖屏定目标", :n_drag, null));
            m.addItem(new WatchUi.MenuItem("系统路线库", "离线运行已存FIT路线", :n_courses, null));
            m.addItem(new WatchUi.MenuItem("同步手机选点与路线", "蓝牙同步 · 口令 " + _s.token, :n_sync, null));
        }
        WatchUi.pushView(m, new NavMenuDelegate(_s, _n, self), WatchUi.SLIDE_LEFT);
    }

    function _pushMapMenu() as Void {
        var m = new WatchUi.Menu2({ :title => "离线地图" });
        m.addItem(new WatchUi.MenuItem("蓝牙更新当前区域", "即时拉取周边底图", :mp_ble, null));
        m.addItem(new WatchUi.MenuItem("Wi-Fi批量更新沿线", "双级缓存(最多90块)", :mp_wifi, null));
        m.addItem(new WatchUi.ToggleMenuItem("暗色夜骑主题", "关则用OSM日间详图", :mp_dark, _s.darkTheme, null));
        m.addItem(new WatchUi.ToggleMenuItem("车头朝上", "关则正北朝上", :mp_head, _s.headingUp, null));
        m.addItem(new WatchUi.MenuItem("清空离线缓存", "已存 " + _c.getCachedCount().toString() + " 块", :mp_clear, null));
        WatchUi.pushView(m, new MapMenuDelegate(_s, _c), WatchUi.SLIDE_LEFT);
    }

    function _pushSettingsMenu() as Void {
        var m = new WatchUi.Menu2({ :title => "更多设置" });
        m.addItem(new WatchUi.ToggleMenuItem("路口轻震动", "左右转区分波形", :s_vibe, _s.vibeEnabled, null));
        m.addItem(new WatchUi.ToggleMenuItem("提示音", null, :s_tone, _s.toneEnabled, null));
        m.addItem(new WatchUi.ToggleMenuItem("PRTS合成音", "关则用佳明开始音", :s_prts, _s.prtsSound, null));
        m.addItem(new WatchUi.ToggleMenuItem("自动原生导航", "同步后自动写FIT", :s_auto, _s.autoNativeNav, null));
        m.addItem(new WatchUi.MenuItem("同步口令", _s.token, :s_tok, null));
        m.addItem(new WatchUi.MenuItem("同步线路", _s.getServerLabel(), :s_srv, null));
        WatchUi.pushView(m, new SettingsMenuDelegate(_s), WatchUi.SLIDE_LEFT);
    }
}

class NavMenuDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _n as NetClient;
    var _parent as UnifiedMenuDelegate;

    function initialize(s as RideState, n as NetClient, parent as UnifiedMenuDelegate) {
        Menu2InputDelegate.initialize();
        _s = s; _n = n; _parent = parent;
    }

    function _popToMap() as Void {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        NavEngine.triggerClickVibe(_s);
        if (id == :n_routes) {
            var rm = new WatchUi.Menu2({ :title => "离线路线库" });
            for (var i = 0; i < _s.savedRoutesIdx.size(); i++) {
                var r = _s.savedRoutesIdx[i];
                var rNm = r["name"] instanceof String ? (r["name"] as String) : "离线路线";
                var rDist = (r["distM"] instanceof Number) ? GeoMath.formatDistZh((r["distM"] as Number).toDouble()) : "";
                rm.addItem(new WatchUi.MenuItem(rNm, rDist + " · 断网可用", i, null));
            }
            if (_s.savedRoutesIdx.size() == 0) {
                rm.addItem(new WatchUi.MenuItem("暂无离线路线", "在手机网页规划后点同步", -1, null));
            }
            WatchUi.pushView(rm, new SavedRouteListDelegate(_s, _n), WatchUi.SLIDE_LEFT);
        } else if (id == :n_home || id == :n_work) {
            var wp = _s.findWaypointByTag(id == :n_home ? "home" : "work");
            _popToMap();
            if (wp != null) {
                _s.startOfflineNav(wp["name"] as String, (wp["lat"] as Numeric).toDouble(), (wp["lon"] as Numeric).toDouble());
                WatchUi.requestUpdate();
            }
        } else if (id == :n_pick) {
            var m = new WatchUi.Menu2({ :title => "收藏点位" });
            for (var i = 0; i < _s.waypoints.size(); i++) {
                var w = _s.waypoints[i];
                var d = GeoMath.haversineM(_s.curLat, _s.curLon, (w["lat"] as Numeric).toDouble(), (w["lon"] as Numeric).toDouble());
                m.addItem(new WatchUi.MenuItem(w["name"] as String, GeoMath.formatDistZh(d), i, null));
            }
            if (_s.waypoints.size() == 0) {
                m.addItem(new WatchUi.MenuItem("暂无收藏点位", "可收藏当前位置或手机同步", -1, null));
            }
            WatchUi.pushView(m, new WaypointListDelegate(_s, _n), WatchUi.SLIDE_LEFT);
        } else if (id == :n_sync) {
            _popToMap();
            _n.syncWaypoints(_s);
        } else if (id == :n_drag) {
            _s.dragMode = true;
            _popToMap();
            _s.showToast("拖图选点后按START", 2);
        } else if (id == :n_courses) {
            var cm = new WatchUi.Menu2({ :title => "系统路线库" });
            var list = [] as Array<PersistedContent.Content>;
            if (Toybox has :PersistedContent) {
                var it = PersistedContent.getCourses();
                while (it != null) {
                    var c = it.next();
                    if (c == null) { break; }
                    cm.addItem(new WatchUi.MenuItem(c.getName(), "启动原生导航", list.size(), null));
                    list.add(c);
                    if (list.size() >= 15) { break; }
                }
            }
            if (list.size() == 0) {
                cm.addItem(new WatchUi.MenuItem("暂无系统路线", "规划后写入原生导航", -1, null));
            }
            WatchUi.pushView(cm, new SystemCourseDelegate(_s, list), WatchUi.SLIDE_LEFT);
        } else if (id == :n_pushfit && _s.navActive) {
            _popToMap();
            _n.downloadFitCourseAndLaunch(_s, _s.destLat, _s.destLon, _s.destName);
        } else if (id == :n_change) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            _parent._pushNavMenu(true);
        } else if (id == :n_stop) {
            _popToMap();
            if (_s.hasActiveSession()) {
                RideMenus.pushSportModeSaveView(_s, false);
            } else {
                _s.stopNavigation();
                _s.showToast("已结束导航", 2);
                WatchUi.requestUpdate();
            }
        }
    }

    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class SavedRouteListDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _n as NetClient;
    function initialize(s as RideState, n as NetClient) {
        Menu2InputDelegate.initialize();
        _s = s; _n = n;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var idx = item.getId() as Number;
        if (idx < 0 || idx >= _s.savedRoutesIdx.size()) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return;
        }
        var r = _s.savedRoutesIdx[idx];
        var nm = r["name"] instanceof String ? (r["name"] as String) : "离线路线";
        var rid = r["id"] instanceof String ? (r["id"] as String) : "";
        var m = new WatchUi.Menu2({ :title => nm });
        m.addItem(new WatchUi.MenuItem("开始离线沿街导航", "断网可用 · 路口弹窗+震动", :sr_go, null));
        m.addItem(new WatchUi.MenuItem("写入原生导航", "蓝牙耳机语音+音乐", :sr_fit, null));
        m.addItem(new WatchUi.MenuItem("删除此离线路线", null, :sr_del, null));
        WatchUi.pushView(m, new SingleSavedRouteDelegate(_s, _n, rid), WatchUi.SLIDE_LEFT);
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class SingleSavedRouteDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _n as NetClient;
    var _rid as String;
    function initialize(s as RideState, n as NetClient, rid as String) {
        Menu2InputDelegate.initialize();
        _s = s; _n = n; _rid = rid;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        NavEngine.triggerClickVibe(_s);
        if (id == :sr_go || id == :sr_fit) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            if (id == :sr_go) {
                if (!_s.loadAndStartOfflineRoute(_rid)) {
                    _s.showToast("路线文件已损坏", 2);
                }
                WatchUi.requestUpdate();
            } else {
                _n.downloadSavedFitCourse(_s, _rid);
            }
            return;
        }
        if (id == :sr_del) {
            _s.deleteOfflineRoute(_rid);
            _s.showToast("已删除离线路线", 2);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class WaypointListDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _n as NetClient;
    function initialize(s as RideState, n as NetClient) {
        Menu2InputDelegate.initialize();
        _s = s; _n = n;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var idx = item.getId() as Number;
        if (idx < 0 || idx >= _s.waypoints.size()) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            return;
        }
        var wp = _s.waypoints[idx];
        var m = new WatchUi.Menu2({ :title => wp["name"] as String });
        m.addItem(new WatchUi.MenuItem("离线导航至此", "优先匹配已存离线路线", :wa_off, null));
        m.addItem(new WatchUi.MenuItem("写入原生导航", "蓝牙耳机语音+音乐", :wa_fit, null));
        m.addItem(new WatchUi.MenuItem("设为「家」", null, :wa_home, null));
        m.addItem(new WatchUi.MenuItem("设为「公司」", null, :wa_work, null));
        m.addItem(new WatchUi.MenuItem("删除此点位", null, :wa_del, null));
        WatchUi.pushView(m, new SingleWaypointDelegate(_s, _n, idx), WatchUi.SLIDE_LEFT);
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class SingleWaypointDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _n as NetClient;
    var _idx as Number;
    function initialize(s as RideState, n as NetClient, idx as Number) {
        Menu2InputDelegate.initialize();
        _s = s; _n = n; _idx = idx;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var wp = _s.waypoints[_idx];
        var lat = (wp["lat"] as Numeric).toDouble();
        var lon = (wp["lon"] as Numeric).toDouble();
        var nm = wp["name"] as String;
        if (id == :wa_off || id == :wa_app || id == :wa_fit) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            if (id == :wa_off) {
                _s.startOfflineNav(nm, lat, lon);
                WatchUi.requestUpdate();
            } else if (id == :wa_app) {
                _n.requestRoute(_s, lat, lon, nm);
            } else {
                _n.downloadFitCourseAndLaunch(_s, lat, lon, nm);
            }
            return;
        }
        if (id == :wa_home) { _s.setWaypointTag(_idx, "home"); _s.showToast("已设为家", 2); }
        else if (id == :wa_work) { _s.setWaypointTag(_idx, "work"); _s.showToast("已设为公司", 2); }
        else if (id == :wa_del) { _s.deleteWaypoint(_idx); _s.showToast("已删除点位", 2); }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class SystemCourseDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _courses as Array<PersistedContent.Content>;
    function initialize(s as RideState, courses as Array<PersistedContent.Content>) {
        Menu2InputDelegate.initialize();
        _s = s; _courses = courses;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var idx = item.getId() as Number;
        if (idx >= 0 && idx < _courses.size()) {
            try {
                System.exitTo(_courses[idx].toIntent());
            } catch (ex) {
                _s.showToast("无法启动该路线", 3);
                WatchUi.popView(WatchUi.SLIDE_RIGHT);
            }
        } else {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class MapMenuDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _c as TileCache;
    function initialize(s as RideState, c as TileCache) { Menu2InputDelegate.initialize(); _s = s; _c = c; }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        NavEngine.triggerClickVibe(_s);
        if (id == :mp_ble) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            _c.requestViewportTiles(_s, true);
        } else if (id == :mp_wifi) {
            var cnt = _c.prepareCorridorSyncJobs(_s);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            if (cnt > 0 && (Communications has :startSync)) {
                Communications.startSync();
            } else {
                _s.showToast("沿线地图已全部缓存", 2);
            }
        } else if (id == :mp_dark && item instanceof WatchUi.ToggleMenuItem) {
            _s.darkTheme = (item as WatchUi.ToggleMenuItem).isEnabled();
            _s.saveSettings();
        } else if (id == :mp_head && item instanceof WatchUi.ToggleMenuItem) {
            _s.headingUp = (item as WatchUi.ToggleMenuItem).isEnabled();
            _s.saveSettings();
        } else if (id == :mp_clear) {
            _c.clearCache();
            item.setSubLabel("已存 0 块");
            _s.showToast("已清空离线地图", 2);
        }
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class SettingsMenuDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    function initialize(s as RideState) { Menu2InputDelegate.initialize(); _s = s; }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :s_vibe && item instanceof WatchUi.ToggleMenuItem) {
            _s.vibeEnabled = (item as WatchUi.ToggleMenuItem).isEnabled();
            _s.saveSettings();
            if (_s.vibeEnabled) { NavEngine.triggerClickVibe(_s); }
        } else if (id == :s_tone && item instanceof WatchUi.ToggleMenuItem) {
            _s.toneEnabled = (item as WatchUi.ToggleMenuItem).isEnabled();
            _s.saveSettings();
        } else if (id == :s_prts && item instanceof WatchUi.ToggleMenuItem) {
            _s.prtsSound = (item as WatchUi.ToggleMenuItem).isEnabled();
            _s.saveSettings();
            NavEngine.triggerTurnAlert(_s, "LOCK", false);
        } else if (id == :s_auto && item instanceof WatchUi.ToggleMenuItem) {
            _s.autoNativeNav = (item as WatchUi.ToggleMenuItem).isEnabled();
            _s.saveSettings();
        } else if (id == :s_tok && (WatchUi has :TextPicker)) {
            WatchUi.pushView(new WatchUi.TextPicker(_s.token), new TokenPickerDelegate(_s, item), WatchUi.SLIDE_LEFT);
        } else if (id == :s_srv) {
            _s.serverMode = (_s.serverMode + 1) % 2;
            _s.saveSettings();
            NavEngine.triggerClickVibe(_s);
            item.setSubLabel(_s.getServerLabel());
        }
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

class TokenPickerDelegate extends WatchUi.TextPickerDelegate {
    var _s as RideState;
    var _item as WatchUi.MenuItem;
    function initialize(s as RideState, item as WatchUi.MenuItem) {
        TextPickerDelegate.initialize();
        _s = s; _item = item;
    }
    function onTextEntered(text as String, changed as Boolean) as Boolean {
        if (changed && text.length() >= 4) {
            _s.token = text;
            _s.saveSettings();
            _item.setSubLabel(_s.token);
        }
        return true;
    }
    function onCancel() as Boolean { return true; }
}

class DragPickDelegate extends WatchUi.Menu2InputDelegate {
    var _s as RideState;
    var _n as NetClient;
    function initialize(s as RideState, n as NetClient) {
        Menu2InputDelegate.initialize();
        _s = s; _n = n;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var lat = _s.viewLat;
        var lon = _s.viewLon;
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id == :dp_offline) {
            _s.startOfflineNav("选定目标", lat, lon);
        } else if (id == :dp_route) {
            _n.requestRoute(_s, lat, lon, "选定目标");
        } else if (id == :dp_save) {
            var nm = "地图点" + (_s.waypoints.size() + 1).toString();
            _s.addWaypoint(nm, lat, lon, "fav");
            _s.showToast("已收藏: " + nm, 2);
        } else if (id == :dp_home) {
            _s.addWaypoint("家", lat, lon, "home");
            _s.showToast("已设为「家」", 2);
        } else if (id == :dp_work) {
            _s.addWaypoint("公司", lat, lon, "work");
            _s.showToast("已设为「公司」", 2);
        } else if (id == :dp_reset) {
            _s.dragMode = false;
            _s.viewLat = _s.curLat;
            _s.viewLon = _s.curLon;
        }
        WatchUi.requestUpdate();
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

/**
 * Arknights PRTS End-of-Navigation Sport Mode Selection & Sync View:
 * Lets the rider choose 骑行 / 徒步 / 步行 to archive & auto-sync to Android Garmin Connect App.
 * Controls: UP/DOWN scroll, START confirm, Touch tap on card, BACK return to map.
 */
class SportModeSaveView extends WatchUi.View {
    var _s as RideState;
    var _fromArrival as Boolean;
    var selectedIdx as Number = 0; // 0=骑行, 1=徒步, 2=步行, 3=放弃不保存

    const MODES = ["cycling", "hiking", "walking"] as Array<String>;
    const TITLES = ["01  骑行", "02  徒步", "03  步行"] as Array<String>;

    function initialize(s as RideState, fromArrival as Boolean) {
        View.initialize();
        _s = s;
        _fromArrival = fromArrival;
        if ("hiking".equals(s.sportMode)) { selectedIdx = 1; }
        else if ("walking".equals(s.sportMode)) { selectedIdx = 2; }
        else { selectedIdx = 0; }
    }

    function _drawCard(dc as Dc, x as Number, y as Number, w as Number, h as Number, focused as Boolean, danger as Boolean) as Void {
        var cut = 10;
        var poly = [
            [x + cut, y], [x + w, y], [x + w, y + h - cut],
            [x + w - cut, y + h], [x, y + h], [x, y + cut]
        ] as Array<[Numeric, Numeric]>;
        var fillCol = focused ? (danger ? 0x3A111A : 0x162433) : 0x111720;
        var borderCol = focused ? (danger ? 0xFF2E4C : 0x00E5FF) : 0x2F3E4E;
        dc.setColor(fillCol, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(poly);
        dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(focused ? 2 : 1);
        for (var i = 0; i < 6; i++) {
            var p1 = poly[i];
            var p2 = poly[(i + 1) % 6];
            dc.drawLine(p1[0], p1[1], p2[0], p2[1]);
        }
        if (focused) {
            dc.setColor(danger ? 0xFF2E4C : 0xF5C518, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x + 2, y + cut, 5, h - cut - 2);
        }
        dc.setPenWidth(1);
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var cx = w / 2;
        if (dc has :setAntiAlias) { dc.setAntiAlias(true); }

        dc.setColor(0x090C10, 0x090C10);
        dc.clear();

        dc.setColor(0xF5C518, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(104, 24, w - 208, 3);
        dc.setColor(0xF0F5FA, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 44, Graphics.FONT_XTINY, _fromArrival ? "已到达 · 选模式" : "选择运动模式", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(0x00E5FF, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 76, Graphics.FONT_XTINY, "自动同步佳明App", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var bx = 42;
        var bw = w - 84;
        var shortSubs = ["公路通勤", "户外探索", "城市漫步"];
        for (var i = 0; i < 3; i++) {
            var cy = 102 + i * 62;
            var ch = 52;
            var midY = cy + (ch / 2);
            var foc = (selectedIdx == i);
            _drawCard(dc, bx, cy, bw, ch, foc, false);
            dc.setColor(foc ? 0xF5C518 : 0xF0F5FA, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + 18, midY, Graphics.FONT_XTINY, TITLES[i], Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(foc ? 0x00E5FF : 0x8EA2B8, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + bw - 14, midY, Graphics.FONT_XTINY, foc ? "[ 确认 ]" : shortSubs[i], Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        var dy = 290;
        var dFoc = (selectedIdx == 3);
        _drawCard(dc, 86, dy, w - 172, 44, dFoc, true);
        dc.setColor(dFoc ? 0xFF2E4C : 0x8EA2B8, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, dy + 22, Graphics.FONT_XTINY, "放弃本次记录", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(0x5A6E82, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 356, Graphics.FONT_XTINY, "BACK 返回继续", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function getSelectedMode() as String {
        if (selectedIdx >= 0 && selectedIdx < 3) {
            return MODES[selectedIdx];
        }
        return _s.sportMode;
    }
}

class SportModeSaveDelegate extends WatchUi.BehaviorDelegate {
    var _s as RideState;
    var _v as SportModeSaveView;

    function initialize(s as RideState, v as SportModeSaveView) {
        BehaviorDelegate.initialize();
        _s = s;
        _v = v;
    }

    function onPreviousPage() as Boolean {
        _v.selectedIdx = (_v.selectedIdx + 3) % 4;
        NavEngine.triggerClickVibe(_s);
        WatchUi.requestUpdate();
        return true;
    }

    function onNextPage() as Boolean {
        _v.selectedIdx = (_v.selectedIdx + 1) % 4;
        NavEngine.triggerClickVibe(_s);
        WatchUi.requestUpdate();
        return true;
    }

    function _confirmSelection() as Void {
        if (_v.selectedIdx == 3) {
            NavEngine.triggerToggleVibe(_s, false);
            _s.discardSession();
            System.exit();
        }
        var mode = _v.getSelectedMode();
        NavEngine.triggerTurnAlert(_s, "A", true);
        var summary = _s.finishAndSaveSession(mode);
        WatchUi.switchToView(new WorkoutSummaryView(summary), new WorkoutSummaryDelegate(), WatchUi.SLIDE_LEFT);
    }

    function onSelect() as Boolean {
        _confirmSelection();
        return true;
    }

    function onTap(clickEvent as WatchUi.ClickEvent) as Boolean {
        var y = clickEvent.getCoordinates()[1];
        var hit = -1;
        if (y >= 102 && y < 156) { hit = 0; }
        else if (y >= 164 && y < 218) { hit = 1; }
        else if (y >= 226 && y < 280) { hit = 2; }
        else if (y >= 290 && y < 336) { hit = 3; }
        if (hit >= 0) {
            if (_v.selectedIdx == hit) {
                _confirmSelection();
            } else {
                _v.selectedIdx = hit;
                NavEngine.triggerClickVibe(_s);
                WatchUi.requestUpdate();
            }
            return true;
        }
        return false;
    }

    function onBack() as Boolean {
        NavEngine.triggerClickVibe(_s);
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}

/** Post-ride Arknights PRTS tactical debrief screen shown right after saving the FIT workout. */
class WorkoutSummaryView extends WatchUi.View {
    var _sum as Dictionary;
    function initialize(sum as Dictionary) {
        View.initialize();
        _sum = sum;
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var cx = w / 2;
        if (dc has :setAntiAlias) { dc.setAntiAlias(true); }
        dc.setColor(0x090C10, 0x090C10);
        dc.clear();

        var savedZh = _sum["savedSportZh"] as String;
        var selZh = _sum["selectedSportZh"] as String;
        var matched = _sum["sportMatched"] as Boolean;

        dc.setColor(0xF5C518, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(96, 30, w - 192, 4);
        dc.drawText(cx, 54, Graphics.FONT_TINY, savedZh + "归档完成", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(matched ? 0x00E5FF : 0xF5C518, Graphics.COLOR_TRANSPARENT);
        var syncSub = matched ? ("已同步佳明App // " + savedZh) : ("按" + savedZh + "存 · 下次" + selZh);
        dc.drawText(cx, 92, Graphics.FONT_XTINY, syncSub, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var bx = 44;
        var bw = w - 88;
        var poly = [
            [bx + 14, 118], [bx + bw, 118], [bx + bw, 304],
            [bx + bw - 14, 318], [bx, 318], [bx, 132]
        ] as Array<[Numeric, Numeric]>;
        dc.setColor(0x131922, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(poly);
        dc.setColor(0x3A4A5C, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < 6; i++) {
            var p1 = poly[i];
            var p2 = poly[(i + 1) % 6];
            dc.drawLine(p1[0], p1[1], p2[0], p2[1]);
        }
        dc.setColor(0x00E5FF, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(bx + 2, 134, 4, 178);

        dc.setColor(0xF0F5FA, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 146, Graphics.FONT_SMALL, (_sum["distKm"] as String) + " km", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(0x2A3644, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(bx + 18, 176, bx + bw - 18, 176);

        dc.setColor(0xF0F5FA, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 198, Graphics.FONT_XTINY, "用时 " + GeoMath.formatDurationZh(_sum["elapsedSec"] as Number) + " // " + (_sum["avgSpeed"] as String) + "km/h", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(cx, 236, Graphics.FONT_XTINY, "心率 " + (_sum["avgHr"] as String) + " // 爬升 " + (_sum["ascentM"] as String) + "m", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(cx, 274, Graphics.FONT_XTINY, "消耗 " + (_sum["calories"] as String) + " kcal", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(0xF5C518, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 344, Graphics.FONT_XTINY, "[ 按任意键退出 ]", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class WorkoutSummaryDelegate extends WatchUi.BehaviorDelegate {
    var _openedAt as Number;
    function initialize() {
        BehaviorDelegate.initialize();
        _openedAt = System.getTimer();
    }
    function _canExit() as Boolean {
        return (System.getTimer() - _openedAt) >= 700;
    }
    function onSelect() as Boolean {
        if (_canExit()) { System.exit(); }
        return true;
    }
    function onBack() as Boolean {
        if (_canExit()) { System.exit(); }
        return true;
    }
}
