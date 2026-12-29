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
    var _enterDownMs as Number = 0;
    var _enterLongFired as Boolean = false;
    var _enterHandledPress as Boolean = false;
    var _holdTimer as Timer.Timer? = null;

    function initialize(state as RideState, cache as TileCache, net as NetClient) {
        BehaviorDelegate.initialize();
        _state = state;
        _cache = cache;
        _net = net;
    }

    function _stopHoldTimer() as Void {
        if (_holdTimer != null) {
            (_holdTimer as Timer.Timer).stop();
            _holdTimer = null;
        }
    }

    function onStartHoldTimeout() as Void {
        _stopHoldTimer();
        if (_enterDownMs > 0 && !_enterLongFired) {
            _enterLongFired = true;
            _enterDownMs = 0;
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

    // Return false so KEY_ENTER flows to onKeyPressed/onKeyReleased/onKey instead of firing Menu on long-press!
    function onSelect() as Boolean {
        return false;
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
     * Intercept KEY_ENTER in onKey() so BehaviorDelegate never fires onSelect() before we measure hold duration:
     * - Short-press START (< 650ms): open streamlined Menu
     * - Long-press START (>= 650ms): manually Start / Pause workout timer!
     * NEVER intercept DOWN-hold (reserved for FR265 native Bluetooth music controller!).
     */
    function onKey(keyEvent as WatchUi.KeyEvent) as Boolean {
        if (keyEvent.getKey() == WatchUi.KEY_ENTER) {
            if (_enterHandledPress) {
                _enterHandledPress = false;
                return true;
            }
            _openMenu();
            return true;
        }
        return false;
    }

    function onKeyPressed(keyEvent as WatchUi.KeyEvent) as Boolean {
        if (keyEvent.getKey() == WatchUi.KEY_ENTER) {
            _enterDownMs = System.getTimer();
            _enterLongFired = false;
            _enterHandledPress = true;
            _stopHoldTimer();
            _holdTimer = new Timer.Timer();
            (_holdTimer as Timer.Timer).start(method(:onStartHoldTimeout), 650, false);
            return true;
        }
        return false;
    }

    function onKeyReleased(keyEvent as WatchUi.KeyEvent) as Boolean {
        if (keyEvent.getKey() == WatchUi.KEY_ENTER) {
            _stopHoldTimer();
            if (_enterLongFired) {
                _enterLongFired = false;
                _enterDownMs = 0;
                return true;
            }
            if (_enterDownMs > 0) {
                var held = System.getTimer() - _enterDownMs;
                _enterDownMs = 0;
                if (held >= 650) {
                    _state.toggleRecording();
                    WatchUi.requestUpdate();
                } else {
                    _openMenu();
                }
                return true;
            }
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
