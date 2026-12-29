import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.Timer;
import Toybox.WatchUi;

/** Full-app singleton state holder (excluded from 64 KB Glance binary). */
module RideCore {
    var state as RideState? = null;
    var cache as TileCache? = null;
    var net as NetClient? = null;
    var timer as Timer.Timer? = null;

    function getState() as RideState {
        if (state == null) { state = new RideState(); }
        return state as RideState;
    }

    function getCache() as TileCache {
        if (cache == null) { cache = new TileCache(); }
        return cache as TileCache;
    }

    function getNet() as NetClient {
        if (net == null) { net = new NetClient(); }
        return net as NetClient;
    }

    function startFullApp(app as RideNavApp) as Void {
        var s = getState();
        getCache();
        getNet();
        if (Toybox has :Position) {
            // Use FR265 system default AutoGNSS (SatIQ) fusion positioning
            var posOpts = { :acquisitionType => Position.LOCATION_CONTINUOUS };
            if ((Position has :hasConfigurationSupport) && (Position has :CONFIGURATION_SAT_IQ)
                && Position.hasConfigurationSupport(Position.CONFIGURATION_SAT_IQ)) {
                posOpts[:configuration] = Position.CONFIGURATION_SAT_IQ;
            }
            try {
                Position.enableLocationEvents(posOpts, app.method(:onPosition));
            } catch (ex) {
                Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, app.method(:onPosition));
            }
            var cur = Position.getInfo();
            if (cur != null) {
                s.onPositionUpdate(cur);
            }
        }
        // Lifestyle navigator: NEVER auto-start workout timer on open (long-press START when ready to record!)
        timer = new Timer.Timer();
        (timer as Timer.Timer).start(app.method(:onTick), 1000, true);
    }

    function stopFullApp(app as RideNavApp) as Void {
        if (timer != null) {
            (timer as Timer.Timer).stop();
            timer = null;
        }
        if (Toybox has :Position) {
            Position.enableLocationEvents(Position.LOCATION_DISABLE, app.method(:onPosition));
        }
        if (state != null) {
            (state as RideState).saveSettings();
            (state as RideState).saveWaypoints();
        }
    }

    function handlePosition(info as Position.Info) as Void {
        if (state == null) { return; }
        var s = state as RideState;
        s.onPositionUpdate(info);
        if (s.navActive) {
            var ev = NavEngine.updateNavigation(s);
            if ("ARRIVED".equals(ev)) {
                RideMenus.pushSportModeSaveView(s, true);
                return;
            }
        }
        WatchUi.requestUpdate();
    }

    function handleTick() as Void {
        if (state == null) { return; }
        var s = state as RideState;
        s.pollTelemetry();
        if (s.navActive) {
            var ev = NavEngine.updateNavigation(s);
            if ("ARRIVED".equals(ev)) {
                RideMenus.pushSportModeSaveView(s, true);
                return;
            }
        }
        WatchUi.requestUpdate();
    }
}

/** Lightweight Arknights PRTS Glance card so users can open RideNav 1 flick from the watch face (no training menu needed). */
(:glance)
class RideNavGlanceView extends WatchUi.GlanceView {
    function initialize() {
        GlanceView.initialize();
    }

    function onUpdate(dc as Dc) as Void {
        var h = dc.getHeight();
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        // Left amber/cyan Arknights tactical bar
        dc.setColor(0x00E5FF, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(0, 8, 4, h - 16);
        dc.setColor(0xF5C518, Graphics.COLOR_TRANSPARENT);
        dc.drawText(14, (h * 30) / 100, Graphics.FONT_XTINY, "骑行导航", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(0xA6BACF, Graphics.COLOR_TRANSPARENT);
        dc.drawText(14, (h * 72) / 100, Graphics.FONT_XTINY, "离线地图 · 点按进入", Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class RideNavApp extends Application.AppBase {
    var _fullAppActive as Boolean = false;

    (:glance)
    function initialize() {
        AppBase.initialize();
    }

    (:glance)
    function onStart(params as Dictionary?) as Void {
    }

    (:typecheck(disableGlanceCheck))
    function onStop(params as Dictionary?) as Void {
        if (_fullAppActive) {
            RideCore.stopFullApp(self);
            _fullAppActive = false;
        }
    }

    (:typecheck(disableGlanceCheck))
    function onPosition(info as Position.Info) as Void {
        RideCore.handlePosition(info);
    }

    (:typecheck(disableGlanceCheck))
    function onTick() as Void {
        RideCore.handleTick();
    }

    (:glance)
    function getGlanceView() as [GlanceView] or [GlanceView, GlanceViewDelegate] or Null {
        return [ new RideNavGlanceView() ];
    }

    (:typecheck(disableGlanceCheck))
    function getInitialView() as [Views] or [Views, InputDelegates] {
        _fullAppActive = true;
        RideCore.startFullApp(self);
        return [
            new MapView(RideCore.getState(), RideCore.getCache()),
            new MapDelegate(RideCore.getState(), RideCore.getCache(), RideCore.getNet()),
        ];
    }

    (:typecheck(disableGlanceCheck))
    function getSyncDelegate() as Communications.SyncDelegate? {
        return new RideSyncDelegate(RideCore.getState(), RideCore.getCache());
    }
}
