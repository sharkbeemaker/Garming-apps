import Toybox.Attention;
import Toybox.Lang;

module NavEngine {
    const PRE_ALERT_M = 100.0d;
    const NEAR_ALERT_M = 30.0d;
    const PASS_TURN_M = 18.0d;
    const OFF_ROUTE_M = 35.0d;
    const OFF_ROUTE_SECS = 5;
    const ARRIVAL_M = 25.0d;

    /** Play synthesized Arknights PRTS-style ToneProfile sound (or native Garmin TONE_START fallback when toggled). */
    function playPrtsSound(state as RideState, kind as String) as Void {
        if (!(Toybox has :Attention) || !(Attention has :playTone)) { return; }
        if (state.prtsSound && (Attention has :ToneProfile)) {
            var seq = [] as Array<Attention.ToneProfile>;
            if ("BOOT".equals(kind)) {
                // Crystalline PRTS terminal startup chord (A5 -> E6 -> A6 -> C#7)
                seq = [
                    new Attention.ToneProfile(880, 45),
                    new Attention.ToneProfile(0, 25),
                    new Attention.ToneProfile(1319, 45),
                    new Attention.ToneProfile(0, 25),
                    new Attention.ToneProfile(1760, 65),
                    new Attention.ToneProfile(0, 25),
                    new Attention.ToneProfile(2217, 150),
                ] as Array<Attention.ToneProfile>;
            } else if ("LOCK".equals(kind) || "S".equals(kind)) {
                // Crisp tactical lock-on click (E6 -> B6)
                seq = [
                    new Attention.ToneProfile(1319, 35),
                    new Attention.ToneProfile(0, 20),
                    new Attention.ToneProfile(1976, 70),
                ] as Array<Attention.ToneProfile>;
            } else if ("L".equals(kind) || "SL".equals(kind)) {
                // Left turn: crisp descending fifth (F#6 -> C#6)
                seq = [
                    new Attention.ToneProfile(1480, 60),
                    new Attention.ToneProfile(0, 35),
                    new Attention.ToneProfile(1109, 100),
                ] as Array<Attention.ToneProfile>;
            } else if ("R".equals(kind) || "SR".equals(kind)) {
                // Right turn: crisp ascending fifth (C#6 -> G#6)
                seq = [
                    new Attention.ToneProfile(1109, 60),
                    new Attention.ToneProfile(0, 35),
                    new Attention.ToneProfile(1661, 110),
                ] as Array<Attention.ToneProfile>;
            } else if ("U".equals(kind)) {
                // U-turn: bounce motif (E6 -> B5 -> E6)
                seq = [
                    new Attention.ToneProfile(1319, 50),
                    new Attention.ToneProfile(0, 25),
                    new Attention.ToneProfile(988, 50),
                    new Attention.ToneProfile(0, 25),
                    new Attention.ToneProfile(1319, 85),
                ] as Array<Attention.ToneProfile>;
            } else if ("OFF".equals(kind)) {
                // Off-route tactical warning pulse (G6 -> D6 -> G6)
                seq = [
                    new Attention.ToneProfile(1568, 65),
                    new Attention.ToneProfile(0, 45),
                    new Attention.ToneProfile(1175, 75),
                    new Attention.ToneProfile(0, 45),
                    new Attention.ToneProfile(1568, 85),
                ] as Array<Attention.ToneProfile>;
            } else {
                // Arrival / Mission Accomplished (C6 -> E6 -> G6 -> C7)
                seq = [
                    new Attention.ToneProfile(1047, 55),
                    new Attention.ToneProfile(0, 20),
                    new Attention.ToneProfile(1319, 55),
                    new Attention.ToneProfile(0, 20),
                    new Attention.ToneProfile(1568, 65),
                    new Attention.ToneProfile(0, 25),
                    new Attention.ToneProfile(2093, 180),
                ] as Array<Attention.ToneProfile>;
            }
            try {
                Attention.playTone({ :toneProfile => seq });
                return;
            } catch (ex) {
            }
        }
        try {
            var nativeTone = Attention.TONE_START;
            if ("OFF".equals(kind)) { nativeTone = Attention.TONE_LOUD_BEEP; }
            else if ("A".equals(kind)) { nativeTone = Attention.TONE_SUCCESS; }
            Attention.playTone(nativeTone);
        } catch (ex2) {
        }
    }

    /** Play PRTS system startup chime + crisp staged haptic pulse when RideNav boots. */
    function triggerPrtsBoot(state as RideState) as Void {
        if (state.toneEnabled) {
            playPrtsSound(state, "BOOT");
        }
        if (state.vibeEnabled && (Toybox has :Attention) && (Attention has :vibrate)) {
            var bootVibe = [
                new Attention.VibeProfile(50, 45),
                new Attention.VibeProfile(0, 45),
                new Attention.VibeProfile(75, 60),
                new Attention.VibeProfile(0, 45),
                new Attention.VibeProfile(100, 110),
            ] as Array<Attention.VibeProfile>;
            try {
                Attention.vibrate(bootVibe);
            } catch (ex) {
            }
        }
    }

    /** Subtle crisp tactile click for UI filter switch, zoom, or mode scrolling. */
    function triggerClickVibe(state as RideState) as Void {
        if (state.vibeEnabled && (Toybox has :Attention) && (Attention has :vibrate)) {
            try {
                Attention.vibrate([new Attention.VibeProfile(65, 35)] as Array<Attention.VibeProfile>);
            } catch (ex) {
            }
        }
    }

    /** Tactile feedback for Start/Pause or Toggle feedback. */
    function triggerToggleVibe(state as RideState, active as Boolean) as Void {
        if (state.vibeEnabled && (Toybox has :Attention) && (Attention has :vibrate)) {
            var prof = active
                ? ([new Attention.VibeProfile(85, 95)] as Array<Attention.VibeProfile>)
                : ([
                    new Attention.VibeProfile(65, 45),
                    new Attention.VibeProfile(0, 40),
                    new Attention.VibeProfile(65, 45),
                ] as Array<Attention.VibeProfile>);
            try {
                Attention.vibrate(prof);
            } catch (ex) {
            }
        }
    }

    /** Trigger direction-distinguishable light vibration & PRTS synthesized alerts on FR265. */
    function triggerTurnAlert(state as RideState, turnType as String, strong as Boolean) as Void {
        if (state.vibeEnabled && (Toybox has :Attention) && (Attention has :vibrate)) {
            // Light-to-moderate crisp wrist feedback (distinct without harsh buzz)
            var duty = strong ? 75 : 55;
            var profile = [] as Array<Attention.VibeProfile>;
            if ("L".equals(turnType) || "SL".equals(turnType)) {
                // Left: 2 crisp light pulses
                profile = [
                    new Attention.VibeProfile(duty, 110),
                    new Attention.VibeProfile(0, 90),
                    new Attention.VibeProfile(duty, 110),
                ] as Array<Attention.VibeProfile>;
            } else if ("R".equals(turnType) || "SR".equals(turnType)) {
                // Right: 1 smooth pulse
                profile = [
                    new Attention.VibeProfile(duty, strong ? 320 : 220),
                ] as Array<Attention.VibeProfile>;
            } else if ("U".equals(turnType)) {
                // U-turn: 3 crisp light pulses
                profile = [
                    new Attention.VibeProfile(duty, 90),
                    new Attention.VibeProfile(0, 75),
                    new Attention.VibeProfile(duty, 90),
                    new Attention.VibeProfile(0, 75),
                    new Attention.VibeProfile(duty, 90),
                ] as Array<Attention.VibeProfile>;
            } else if ("OFF".equals(turnType)) {
                // Off-route: 3 firm warning pulses
                profile = [
                    new Attention.VibeProfile(90, 200),
                    new Attention.VibeProfile(0, 90),
                    new Attention.VibeProfile(90, 200),
                    new Attention.VibeProfile(0, 90),
                    new Attention.VibeProfile(90, 200),
                ] as Array<Attention.VibeProfile>;
            } else if ("A".equals(turnType)) {
                // Arrival / Archive: long-short-long celebration
                profile = [
                    new Attention.VibeProfile(85, 260),
                    new Attention.VibeProfile(0, 90),
                    new Attention.VibeProfile(75, 110),
                    new Attention.VibeProfile(0, 90),
                    new Attention.VibeProfile(85, 260),
                ] as Array<Attention.VibeProfile>;
            } else {
                // Target lock / waypoint saved: crisp light double-tap
                profile = [
                    new Attention.VibeProfile(60, 40),
                    new Attention.VibeProfile(0, 35),
                    new Attention.VibeProfile(75, 65),
                ] as Array<Attention.VibeProfile>;
            }
            try {
                Attention.vibrate(profile);
            } catch (ex) {
            }
        }

        if (state.toneEnabled) {
            playPrtsSound(state, turnType);
        }
    }

    /** Show 3-second full-screen Arknights turn popup + tone + light vibration. */
    function triggerTurnPopupAndAlert(state as RideState, turnType as String, distM as Double, road as String, strong as Boolean) as Void {
        var title = "";
        var sub = road;
        if ("OFF".equals(turnType)) {
            title = "偏航 " + distM.toNumber().toString() + "m";
            if (sub.length() == 0) { sub = "按START重新规划"; }
        } else {
            title = turnArrowText(turnType) + " " + GeoMath.formatDistZh(distM);
            if (sub.length() == 0) { sub = strong ? "即将转向" : "前方注意转向"; }
        }
        if (sub.length() > 9) {
            var s = sub.substring(0, 9);
            if (s != null) { sub = s; }
        }
        state.showAlertPopup(turnType, title, sub, 3);
        triggerTurnAlert(state, turnType, strong);
    }

    function turnArrowText(turnType as String) as String {
        if ("L".equals(turnType)) { return "左转"; }
        if ("R".equals(turnType)) { return "右转"; }
        if ("SL".equals(turnType)) { return "微左"; }
        if ("SR".equals(turnType)) { return "微右"; }
        if ("U".equals(turnType)) { return "掉头"; }
        if ("A".equals(turnType)) { return "到达"; }
        return "直行";
    }

    function getCurrentTurn(state as RideState) as Dictionary? {
        if (!state.navActive || state.routeTurns.size() == 0) { return null; }
        var idx = state.nextTurnIdx;
        if (idx < 0) { idx = 0; }
        if (idx >= state.routeTurns.size()) { idx = state.routeTurns.size() - 1; }
        return state.routeTurns[idx];
    }

    /** Compute min distance to route, advance turns, detect off-route & arrival. Works 100% offline too. */
    function updateNavigation(state as RideState) as String? {
        if (!state.navActive || state.routePts.size() < 2) {
            return null;
        }
        // Offline direct-bearing navigation: continuously update live vector & distance, never trigger false off-route
        if (state.offlineNav) {
            var dDirect = GeoMath.haversineM(state.curLat, state.curLon, state.destLat, state.destLon);
            state.routePts = [
                [state.curLat, state.curLon] as Array<Double>,
                [state.destLat, state.destLon] as Array<Double>,
            ] as Array<Array<Double>>;
            state.distRemainingM = dDirect;
            state.distToTurnM = dDirect;
            state.offRouteDistM = 0.0d;
            state.offRouteSecs = 0;
            state.isOffRoute = false;
            if (dDirect <= ARRIVAL_M && !state.arrivedFlag) {
                state.arrivedFlag = true;
                triggerTurnAlert(state, "A", true);
                state.showToast("已到达: " + state.destName, 5);
                return "ARRIVED";
            }
            if (dDirect <= PRE_ALERT_M && state.preAlertSentIdx != 999) {
                state.preAlertSentIdx = 999;
                triggerTurnPopupAndAlert(state, "A", dDirect, "即将到达 " + state.destName, false);
                return "PRE_TURN";
            }
            return null;
        }
        var pts = state.routePts;
        var nPts = pts.size();

        // 1. Closest distance & segment along route polyline
        var minDist = 1.0e9d;
        var closestSeg = 0;
        for (var i = 0; i < nPts - 1; i++) {
            var d = GeoMath.pointToSegmentDistM(
                state.curLat, state.curLon,
                pts[i][0], pts[i][1],
                pts[i + 1][0], pts[i + 1][1]
            );
            if (d < minDist) {
                minDist = d;
                closestSeg = i;
            }
        }
        state.offRouteDistM = minDist;

        // 2. Remaining distance along polyline from closestSeg to destination
        var rem = GeoMath.haversineM(state.curLat, state.curLon, pts[closestSeg + 1][0], pts[closestSeg + 1][1]);
        for (var j = closestSeg + 1; j < nPts - 1; j++) {
            rem += GeoMath.haversineM(pts[j][0], pts[j][1], pts[j + 1][0], pts[j + 1][1]);
        }
        state.distRemainingM = rem;

        // 3. Check arrival
        var destDist = GeoMath.haversineM(state.curLat, state.curLon, pts[nPts - 1][0], pts[nPts - 1][1]);
        if (destDist <= ARRIVAL_M && !state.arrivedFlag) {
            state.arrivedFlag = true;
            state.distToTurnM = destDist;
            triggerTurnAlert(state, "A", true);
            state.showToast("已到达: " + state.destName, 5);
            return "ARRIVED";
        }

        // 4. Off-route detection (>35m for 5 consecutive ticks)
        if (minDist > OFF_ROUTE_M) {
            state.offRouteSecs += 1;
            if (state.offRouteSecs >= OFF_ROUTE_SECS && !state.isOffRoute) {
                state.isOffRoute = true;
                triggerTurnPopupAndAlert(state, "OFF", minDist, "按START重新规划", true);
                return "OFF_ROUTE";
            }
        } else {
            state.offRouteSecs = 0;
            state.isOffRoute = false;
        }

        // 5. Advance turns & compute distance to next turn
        if (state.routeTurns.size() > 0) {
            while (state.nextTurnIdx < state.routeTurns.size() - 1) {
                var t = state.routeTurns[state.nextTurnIdx];
                var ti = (t["i"] as Number);
                if (ti < 0) { ti = 0; }
                if (ti >= nPts) { ti = nPts - 1; }
                var dTurn = GeoMath.haversineM(state.curLat, state.curLon, pts[ti][0], pts[ti][1]);
                if (dTurn <= PASS_TURN_M || closestSeg > ti) {
                    state.nextTurnIdx += 1;
                } else {
                    break;
                }
            }

            var curT = state.routeTurns[state.nextTurnIdx];
            var cti = (curT["i"] as Number);
            if (cti < 0) { cti = 0; }
            if (cti >= nPts) { cti = nPts - 1; }
            var distT = GeoMath.haversineM(state.curLat, state.curLon, pts[cti][0], pts[cti][1]);
            state.distToTurnM = distT;

            var tType = curT["type"] as String;
            var roadName = (curT["road"] instanceof String) ? (curT["road"] as String) : "";
            var isKeyTurn = "L".equals(tType) || "R".equals(tType) || "SL".equals(tType) || "SR".equals(tType) || "U".equals(tType);
            if (distT <= NEAR_ALERT_M && state.nearAlertSentIdx != state.nextTurnIdx) {
                state.nearAlertSentIdx = state.nextTurnIdx;
                if (isKeyTurn) {
                    triggerTurnPopupAndAlert(state, tType, distT, roadName, true);
                } else {
                    triggerTurnAlert(state, tType, true);
                }
                return "NEAR_TURN";
            }
            if (distT <= PRE_ALERT_M && state.preAlertSentIdx != state.nextTurnIdx) {
                state.preAlertSentIdx = state.nextTurnIdx;
                if (isKeyTurn) {
                    triggerTurnPopupAndAlert(state, tType, distT, roadName, false);
                } else {
                    triggerTurnAlert(state, tType, false);
                }
                return "PRE_TURN";
            }
        }
        return null;
    }
}
