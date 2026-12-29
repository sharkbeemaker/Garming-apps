import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

/**
 * Cycling-safe 5-button + touch delegate for FR265:
 * - START short (<650ms): Streamlined Unified Menu (or Drag-Pick actions)
 * - START long (>=650ms): Manually Start / Pause workout timer (with immediate haptic feedback!)
 * - UP short (onPreviousPage): Zoom In
 * - UP long (onMenu): Streamlined Unified Menu
 * - DOWN short (onNextPage): Zoom Out
 * - DOWN long: NEVER intercepted -> opens FR265 native Bluetooth Music Controller (pause/skip/volume)!
 * - BACK short (onBack): Dismiss popup / snap to GPS / Sport Mode save screen (if recording) / Exit
 * - Touch Drag: Pan map & enter Drag-Pick crosshair mode
 * - Touch Tap: Bottom capsule cycles filter; Top banner replays turn popup; Left +/- zooms; Right Menu/Back
 */
class MapDelegate extends WatchUi.BehaviorDelegate {
    var _state as RideState;
    var _cache as TileCache;
    var _net as NetClient;
    var _dragLastX as Number = 0;
    var _dragLastY as Number = 0;
    var _dragging as Boolean = false;
    var _enterDown as Boolean = false;
    var _enterDownMs as Number = 0;
    var _enterLongFired as Boolean = false;
    var _enterHandledPress as Boolean = false;
    var _holdTimer as Timer.Timer;

    function initialize(state as RideState, cache as TileCache, net as NetClient) {
        BehaviorDelegate.initialize();
        _state = state;
        _cache = cache;
        _net = net;
        _holdTimer = new Timer.Timer();
    }

    function _isStartKey(key as WatchUi.Key) as Boolean {
        if (key == WatchUi.KEY_ENTER) { return true; }
        if ((WatchUi has :KEY_START) && key == WatchUi.KEY_START) { return true; }
        return false;
    }

    function _stopHoldTimer() as Void {
        try {
            _holdTimer.stop();
        } catch (ex) {
        }
    }

    function _resetEnterState() as Void {
        _stopHoldTimer();
        _enterDown = false;
        _enterLongFired = false;
        _enterHandledPress = false;
    }

    function _clearStaleEnterState() as Void {
        if (_enterDown || _enterLongFired || _enterHandledPress) {
            var age = System.getTimer() - _enterDownMs;
            if (age < 0 || age > 3500) {
                _resetEnterState();
            }
        }
    }

    function onStartHoldTimeout() as Void {
        _stopHoldTimer();
        if (_enterDown && !_enterLongFired) {
            _enterDown = false;
            _enterLongFired = true;
            _state.toggleRecording();
            WatchUi.requestUpdate();
        }
    }

    function _openMenu() as Void {
        if (_state.dragMode) {
            RideMenus.pushDragPickMenu(_state, _net);
        } else {
            RideMenus.pushUnifiedMenu(_state, _cache, _net);
        }
    }

    // If onKeyPressed is actively tracking a START hold, defer to onKeyReleased/holdTimer;
    // otherwise act as a fail-safe so short-press START can never go dead on any firmware!
    function onSelect() as Boolean {
        _clearStaleEnterState();
        if (_enterDown || _enterLongFired || _enterHandledPress) {
            return false;
        }
        _openMenu();
        return true;
    }

    function onMenu() as Boolean {
        RideMenus.pushUnifiedMenu(_state, _cache, _net);
        return true;
    }

    function onPreviousPage() as Boolean {
        if (_state.zoom < 17) {
            _state.zoom += 1;
            _state.saveSettings();
            NavEngine.triggerClickVibe(_state);
            _state.showToast("缩放 Z" + _state.zoom.toString(), 2);
            WatchUi.requestUpdate();
        }
        return true;
    }

    function onNextPage() as Boolean {
        if (_state.zoom > 13) {
            _state.zoom -= 1;
            _state.saveSettings();
            NavEngine.triggerClickVibe(_state);
            _state.showToast("缩放 Z" + _state.zoom.toString(), 2);
            WatchUi.requestUpdate();
        }
        return true;
    }

    function onBack() as Boolean {
        NavEngine.triggerClickVibe(_state);
        if (_state.isAlertPopupActive()) {
            _state.dismissAlertPopup();
            WatchUi.requestUpdate();
            return true;
        }
        if (_state.dragMode) {
            _state.dragMode = false;
            _state.viewLat = _state.curLat;
            _state.viewLon = _state.curLon;
            _state.showToast("已回到当前位置", 2);
            WatchUi.requestUpdate();
            return true;
        }
        if (_state.hasActiveSession()) {
            RideMenus.pushSportModeSaveView(_state, false);
            return true;
        }
        System.exit();
    }

    /**
     * Handle START (KEY_ENTER / KEY_START) cleanly across signed 32-bit System.getTimer() wraparound:
     * - Short-press START (< 650ms): open streamlined Menu on release
     * - Long-press START (>= 650ms): toggle workout timer immediately at 650ms with haptic feedback!
     * NEVER intercept DOWN-hold (reserved for FR265 native Bluetooth music controller!).
     */
    function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        if (_isStartKey(keyEvent.getKey())) {
            _clearStaleEnterState();
            if (_enterDown || _enterLongFired || _enterHandledPress) {
                return true;
            }
            _openMenu();
            return true;
        }
        return false;
    }

    function onKeyPressed(keyEvent as WatchUi.KeyEvent) as Boolean {
        if (_isStartKey(keyEvent.getKey())) {
            _enterDown = true;
            _enterDownMs = System.getTimer();
            _enterLongFired = false;
            _enterHandledPress = true;
            _stopHoldTimer();
            try {
                _holdTimer.start(method(:onStartHoldTimeout), 650, false);
            } catch (ex) {
            }
            return true;
        }
        return false;
    }

    function onKeyReleased(keyEvent as WatchUi.KeyEvent) as Boolean {
        if (_isStartKey(keyEvent.getKey())) {
            _stopHoldTimer();
            var wasLong = _enterLongFired;
            var wasDown = _enterDown;
            var downMs = _enterDownMs;
            _enterDown = false;
            _enterLongFired = false;
            _enterHandledPress = false;
            if (wasLong) {
                return true;
            }
            if (wasDown) {
                var held = System.getTimer() - downMs;
                if (held >= 650) {
                    _state.toggleRecording();
                    WatchUi.requestUpdate();
                } else {
                    _openMenu();
                }
                return true;
            }
            return true;
        }
        return false;
    }

    function onTap(clickEvent as WatchUi.ClickEvent) as Boolean {
        if (_state.isAlertPopupActive()) {
            _state.dismissAlertPopup();
            WatchUi.requestUpdate();
            return true;
        }
        var coords = clickEvent.getCoordinates();
        var x = coords[0];
        var y = coords[1];
        // Bottom biometric capsule -> cycle filter (or snap back in drag mode)
        if (y >= 324) {
            if (_state.dragMode) {
                _state.dragMode = false;
                _state.viewLat = _state.curLat;
                _state.viewLon = _state.curLon;
            } else {
                _state.cycleFilter();
            }
            NavEngine.triggerClickVibe(_state);
            WatchUi.requestUpdate();
            return true;
        }
        // Top turn banner -> replay 3s full-screen turn popup + tone + light vibration
        if (y <= 96 && _state.navActive) {
            var turn = NavEngine.getCurrentTurn(_state);
            if (turn != null) {
                var road = (turn["road"] instanceof String) ? (turn["road"] as String) : _state.destName;
                NavEngine.triggerTurnPopupAndAlert(_state, turn["type"] as String, _state.distToTurnM, road, true);
                WatchUi.requestUpdate();
                return true;
            }
        }
        // Left edge +/- touch zones (aligned with physical UP / DOWN zoom buttons)
        if (x <= 68 && y >= 152 && y <= 210) {
            return onPreviousPage();
        }
        if (x <= 68 && y >= 212 && y <= 270) {
            return onNextPage();
        }
        // Right edge Menu (START) & Return (BACK) touch zones
        if (x >= 348 && y >= 152 && y <= 210) {
            _openMenu();
            return true;
        }
        if (x >= 348 && y >= 212 && y <= 270) {
            return onBack();
        }
        return false;
    }

    function onDrag(dragEvent as WatchUi.DragEvent) as Boolean {
        var dtype = dragEvent.getType();
        var coords = dragEvent.getCoordinates();
        var x = coords[0];
        var y = coords[1];

        if (dtype == WatchUi.DRAG_TYPE_START) {
            _dragLastX = x;
            _dragLastY = y;
            _dragging = true;
            return true;
        }
        if (dtype == WatchUi.DRAG_TYPE_CONTINUE && _dragging) {
            var dx = x - _dragLastX;
            var dy = y - _dragLastY;
            _dragLastX = x;
            _dragLastY = y;
            if (dx != 0 || dy != 0) {
                _state.dragMode = true;
                var tf = GeoMath.latLonToTileFrac(_state.viewLat, _state.viewLon, _state.zoom);
                var ntx = tf[0] - (dx.toDouble() / GeoMath.TILE_PX);
                var nty = tf[1] - (dy.toDouble() / GeoMath.TILE_PX);
                var ll = GeoMath.tileFracToLatLon(ntx, nty, _state.zoom);
                _state.viewLat = ll[0];
                _state.viewLon = ll[1];
                WatchUi.requestUpdate();
            }
            return true;
        }
        if (dtype == WatchUi.DRAG_TYPE_STOP) {
            _dragging = false;
            return true;
        }
        return false;
    }
}
