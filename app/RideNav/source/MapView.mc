import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Position;
import Toybox.System;
import Toybox.WatchUi;

/**
 * 416x416 Round AMOLED Map Canvas — Arknights / Hypergryph PRTS Tactical Industrial UI:
 * - Chamfered beveled HUD plates (45-deg cut corners), L-brackets, hazard stripes, steel dividers
 * - Offline LRU cached tiles (drawBitmap2 + AffineTransform) + tactical radar grid fallback
 * - Planned cyan cycling route + speed-colored recorded cycling track
 * - Radial Vignette Perimeter Biometric Filter (center transparent -> outer edge deep HR-zone glow)
 */
class MapView extends WatchUi.View {
    var _state as RideState;
    var _cache as TileCache;

    // Arknights PRTS Industrial Palette
    const COL_BG_DARK = 0x090C10;
    const COL_BG_LIGHT = 0xECE9E1;
    const COL_CYAN = 0x00E5FF;
    const COL_AMBER = 0xF5C518;
    const COL_CRIMSON = 0xFF2E4C;
    const COL_STEEL = 0x3A4A5C;
    const COL_TEXT_HI = 0xF0F5FA;
    const COL_TEXT_DIM = 0x8EA2B8;

    function initialize(state as RideState, cache as TileCache) {
        View.initialize();
        _state = state;
        _cache = cache;
    }

    /** Draw a 45-degree chamfered tactical polygon plate (cut top-left & bottom-right corners). */
    function drawChamferPlate(
        dc as Dc,
        x as Number, y as Number, w as Number, h as Number,
        cut as Number,
        fillA as Number, fillR as Number, fillG as Number, fillB as Number,
        borderCol as Number
    ) as Void {
        var poly = [
            [x + cut, y],
            [x + w, y],
            [x + w, y + h - cut],
            [x + w - cut, y + h],
            [x, y + h],
            [x, y + cut],
        ] as Array<[Numeric, Numeric]>;

        if ((dc has :setFill) && (Graphics has :createColor)) {
            dc.setFill(Graphics.createColor(fillA, fillR, fillG, fillB));
            dc.fillPolygon(poly);
        } else {
            dc.setColor((fillR << 16) | (fillG << 8) | fillB, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon(poly);
        }

        dc.setColor(borderCol, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        for (var i = 0; i < 6; i++) {
            var p1 = poly[i];
            var p2 = poly[(i + 1) % 6];
            dc.drawLine(p1[0], p1[1], p2[0], p2[1]);
        }
    }

    /** Draw crisp L-shaped tactical corner brackets around a rectangle. */
    function drawCornerBrackets(dc as Dc, x as Number, y as Number, w as Number, h as Number, arm as Number, col as Number) as Void {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        // Top-left
        dc.drawLine(x, y, x + arm, y);
        dc.drawLine(x, y, x, y + arm);
        // Top-right
        dc.drawLine(x + w - arm, y, x + w, y);
        dc.drawLine(x + w, y, x + w, y + arm);
        // Bottom-left
        dc.drawLine(x, y + h - arm, x, y + h);
        dc.drawLine(x, y + h, x + arm, y + h);
        // Bottom-right
        dc.drawLine(x + w - arm, y + h, x + w, y + h);
        dc.drawLine(x + w, y + h - arm, x + w, y + h);
        dc.setPenWidth(1);
    }

    /** Draw Arknights-style diagonal industrial hazard slashes inside a small vertical band. */
    function drawHazardSlashes(dc as Dc, x as Number, y as Number, w as Number, h as Number, col as Number) as Void {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        for (var sy = y + 4; sy < y + h - 2; sy += 8) {
            dc.drawLine(x, sy + 4, x + w, sy - 2);
        }
        dc.setPenWidth(1);
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var cy = h / 2;

        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }

        // 1. Base carbon background
        var bgColor = _state.darkTheme ? COL_BG_DARK : COL_BG_LIGHT;
        dc.setColor(bgColor, bgColor);
        dc.clear();

        var rotDeg = (_state.headingUp && !_state.dragMode) ? _state.headingDeg : 0.0d;
        var centerTf = GeoMath.latLonToTileFrac(_state.viewLat, _state.viewLon, _state.zoom);

        // 2. Offline cached tiles (3x3) + tactical radar grid fallback
        var tilesDrawn = drawTiles(dc, centerTf[0], centerTf[1], rotDeg, cx, cy);
        if (tilesDrawn == 0) {
            drawOfflineGrid(dc, centerTf[0], centerTf[1], cx, cy, w, h);
        }

        // 3. Planned route polyline (Arknights cyan with dark casing)
        drawPlannedRoute(dc, centerTf[0], centerTf[1], rotDeg, cx, cy);

        // 4. Recorded cycling track (speed-colored by default!)
        drawRecordedTrack(dc, centerTf[0], centerTf[1], rotDeg, cx, cy);

        // 5. Saved waypoints (tactical diamonds with non-colliding Chinese tags)
        drawWaypoints(dc, centerTf[0], centerTf[1], rotDeg, cx, cy);

        // 6. PRTS Delta Heading Cursor & Target-Lock Crosshair
        drawPositionAndCrosshair(dc, centerTf[0], centerTf[1], rotDeg, cx, cy);

        // 7. Signature Radial Vignette Perimeter Biometric Filter + Outer Tactical Degree Ticks
        drawRadialBioFilter(dc, cx, cy, w / 2);
        drawBezelTicks(dc, cx, cy, w / 2);

        // 8. Tactical HUD overlays
        drawCompassAndScale(dc, rotDeg, w, h);
        drawGpsWaitingBox(dc, h);
        drawTopHud(dc, w);
        drawBottomHud(dc, w, h);
        drawToastOverlay(dc, w, h);
        drawTurnAlertPopup(dc, w, h);
    }

    function _drawScaledTile(
        dc as Dc,
        bmp as Graphics.BitmapType,
        ox as Float, oy as Float,
        targetPx as Float,
        rotDeg as Double, rad as Float,
        cx as Number, cy as Number
    ) as Void {
        var bw = bmp.getWidth().toFloat();
        var scale = bw > 0.0f ? (targetPx / bw) : 1.0f;
        var xform = new Graphics.AffineTransform();
        xform.translate(cx.toFloat(), cy.toFloat());
        if (rotDeg != 0.0d) {
            xform.rotate(rad);
        }
        xform.translate(ox, oy);
        xform.scale(scale, scale);
        dc.drawBitmap2(0, 0, bmp, { :transform => xform });
    }

    /**
     * Draw 3x3 viewport tiles with full-range overzoom (all coarser cached zooms down to Z12)
     * and underzoom (z+1 & z+2) fallback so zooming in/out NEVER turns black or blank.
     * In dark theme, never trust stale cached Z17 Esri placeholders — always overzoom from <= Z16.
     */
    function drawTiles(dc as Dc, centerTx as Double, centerTy as Double, rotDeg as Double, cx as Number, cy as Number) as Number {
        var theme = _state.darkTheme ? "dark" : "light";
        var z = _state.zoom;
        var maxNativeZ = "dark".equals(theme) ? TileCache.MAX_DARK_FETCH_ZOOM : 17;
        var baseX = centerTx.toNumber();
        var baseY = centerTy.toNumber();
        var nTiles = Math.pow(2.0d, z.toDouble()).toNumber();
        var rad = (-rotDeg * GeoMath.DEG2RAD).toFloat();
        var drawn = 0;

        // First collect valid exact-zoom tiles and identify missing slots
        var exactBmps = [] as Array<Graphics.BitmapType?>;
        var exactCoords = [] as Array<Array<Number>>;
        var missing = [] as Array<Array<Number>>;
        for (var dx = -1; dx <= 1; dx++) {
            for (var dy = -1; dy <= 1; dy++) {
                var tx = baseX + dx;
                var ty = baseY + dy;
                if (tx < 0 || ty < 0 || tx >= nTiles || ty >= nTiles) { continue; }
                var bmp = (z <= maxNativeZ) ? _cache.getTile(theme, z, tx, ty) : null;
                if (bmp != null) {
                    exactBmps.add(bmp);
                    exactCoords.add([tx, ty] as Array<Number>);
                } else {
                    missing.add([tx, ty] as Array<Number>);
                }
            }
        }

        // Layer 1 (Fallback background): Full-range overzoom (z-1 .. Z12) or underzoom (z+1, z+2)
        var drawnFallback = {} as Dictionary<String, Boolean>;
        for (var m = 0; m < missing.size(); m++) {
            var mtx = missing[m][0];
            var mty = missing[m][1];
            var foundParent = false;
            for (var dz = 1; dz <= 5 && !foundParent; dz++) {
                var pz = z - dz;
                if (pz < 12) { break; }
                if (pz > maxNativeZ) { continue; }
                var factor = 1 << dz;
                var px = mtx / factor;
                var py = mty / factor;
                var pKey = pz.toString() + "_" + px.toString() + "_" + py.toString();
                if (drawnFallback.hasKey(pKey)) {
                    foundParent = true;
                    break;
                }
                var pbmp = _cache.getTile(theme, pz, px, py);
                if (pbmp != null) {
                    drawnFallback[pKey] = true;
                    var pox = (((px * factor).toDouble() - centerTx) * GeoMath.TILE_PX).toFloat();
                    var poy = (((py * factor).toDouble() - centerTy) * GeoMath.TILE_PX).toFloat();
                    _drawScaledTile(dc, pbmp, pox, poy, 256.0f * factor.toFloat(), rotDeg, rad, cx, cy);
                    drawn += 1;
                    foundParent = true;
                }
            }
            if (!foundParent && z < maxNativeZ) {
                // Underzoom fallback from cached z+1 children (2x2 sub-tiles)
                var cz = z + 1;
                var gotChild = false;
                for (var sx = 0; sx <= 1; sx++) {
                    for (var sy = 0; sy <= 1; sy++) {
                        var ctx = mtx * 2 + sx;
                        var cty = mty * 2 + sy;
                        var cbmp = _cache.getTile(theme, cz, ctx, cty);
                        if (cbmp != null) {
                            var cox = (((mtx.toDouble() + sx.toDouble() * 0.5d) - centerTx) * GeoMath.TILE_PX).toFloat();
                            var coy = (((mty.toDouble() + sy.toDouble() * 0.5d) - centerTy) * GeoMath.TILE_PX).toFloat();
                            _drawScaledTile(dc, cbmp, cox, coy, 128.0f, rotDeg, rad, cx, cy);
                            drawn += 1;
                            gotChild = true;
                        }
                    }
                }
                // Secondary underzoom fallback from z+2 (4x4) for center viewport slots so Z13 still shows Z15 maps!
                if (!gotChild && (z + 2) <= maxNativeZ && mtx == baseX && mty == baseY) {
                    var cz2 = z + 2;
                    for (var sx2 = 0; sx2 < 4; sx2++) {
                        for (var sy2 = 0; sy2 < 4; sy2++) {
                            var cbmp2 = _cache.getTile(theme, cz2, mtx * 4 + sx2, mty * 4 + sy2);
                            if (cbmp2 != null) {
                                var cox2 = (((mtx.toDouble() + sx2.toDouble() * 0.25d) - centerTx) * GeoMath.TILE_PX).toFloat();
                                var coy2 = (((mty.toDouble() + sy2.toDouble() * 0.25d) - centerTy) * GeoMath.TILE_PX).toFloat();
                                _drawScaledTile(dc, cbmp2, cox2, coy2, 64.0f, rotDeg, rad, cx, cy);
                                drawn += 1;
                            }
                        }
                    }
                }
            }
        }

        // Layer 2 (Foreground crisp tiles): Draw exact-zoom tiles cleanly on top
        for (var e = 0; e < exactBmps.size(); e++) {
            var ebmp = exactBmps[e];
            if (ebmp == null) { continue; }
            var etx = exactCoords[e][0];
            var ety = exactCoords[e][1];
            var ox = ((etx.toDouble() - centerTx) * GeoMath.TILE_PX).toFloat();
            var oy = ((ety.toDouble() - centerTy) * GeoMath.TILE_PX).toFloat();
            _drawScaledTile(dc, ebmp, ox, oy, 256.0f, rotDeg, rad, cx, cy);
            drawn += 1;
        }
        return drawn;
    }

    function drawOfflineGrid(dc as Dc, centerTx as Double, centerTy as Double, cx as Number, cy as Number, w as Number, h as Number) as Void {
        var gridColor = _state.darkTheme ? 0x161E29 : 0xD4D0C7;
        var ringColor = _state.darkTheme ? 0x202D3C : 0xC2BDB2;
        dc.setPenWidth(1);
        dc.setColor(gridColor, Graphics.COLOR_TRANSPARENT);

        var step = 52;
        var offX = -((centerTx - centerTx.toNumber()) * GeoMath.TILE_PX).toNumber() % step;
        var offY = -((centerTy - centerTy.toNumber()) * GeoMath.TILE_PX).toNumber() % step;
        for (var x = offX; x < w; x += step) {
            dc.drawLine(x, 0, x, h);
        }
        for (var y = offY; y < h; y += step) {
            dc.drawLine(0, y, w, y);
        }
        // Subtle PRTS radar range rings & tactical micro-crosses at ring cardinals
        dc.setColor(ringColor, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(cx, cy, 74);
        dc.drawCircle(cx, cy, 140);
        dc.drawLine(cx - 10, cy, cx + 10, cy);
        dc.drawLine(cx, cy - 10, cx, cy + 10);
    }

    function drawBezelTicks(dc as Dc, cx as Number, cy as Number, outerR as Number) as Void {
        dc.setPenWidth(1);
        for (var deg = 0; deg < 360; deg += 15) {
            var rad = deg.toDouble() * GeoMath.DEG2RAD;
            var sn = Math.sin(rad);
            var cs = Math.cos(rad);
            var major = (deg % 45 == 0);
            var rOut = outerR - 2;
            var rIn = major ? (outerR - 11) : (outerR - 6);
            dc.setColor(major ? 0x5A6E82 : 0x2A3644, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(
                (cx + sn * rIn).toNumber(), (cy - cs * rIn).toNumber(),
                (cx + sn * rOut).toNumber(), (cy - cs * rOut).toNumber()
            );
        }
    }

    function drawPlannedRoute(dc as Dc, centerTx as Double, centerTy as Double, rotDeg as Double, cx as Number, cy as Number) as Void {
        if (!_state.navActive || _state.routePts.size() < 2) { return; }
        var pts = _state.routePts;
        var prev = GeoMath.projectToScreen(pts[0][0], pts[0][1], centerTx, centerTy, _state.zoom, rotDeg, cx, cy);

        // Dark tactical casing
        dc.setPenWidth(8);
        dc.setColor(0x051824, Graphics.COLOR_TRANSPARENT);
        for (var i = 1; i < pts.size(); i++) {
            var cur = GeoMath.projectToScreen(pts[i][0], pts[i][1], centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
            dc.drawLine(prev[0], prev[1], cur[0], cur[1]);
            prev = cur;
        }

        // Rhodes Island Cyan primary vector line
        prev = GeoMath.projectToScreen(pts[0][0], pts[0][1], centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
        dc.setPenWidth(4);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        for (var j = 1; j < pts.size(); j++) {
            var cur2 = GeoMath.projectToScreen(pts[j][0], pts[j][1], centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
            dc.drawLine(prev[0], prev[1], cur2[0], cur2[1]);
            prev = cur2;
        }

        // Next turn diamond beacon (Arknights Amber)
        var nextT = NavEngine.getCurrentTurn(_state);
        if (nextT != null) {
            var ti = nextT["i"] as Number;
            if (ti >= 0 && ti < pts.size()) {
                var tp = GeoMath.projectToScreen(pts[ti][0], pts[ti][1], centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
                var dPoly = [[tp[0], tp[1] - 9], [tp[0] + 9, tp[1]], [tp[0], tp[1] + 9], [tp[0] - 9, tp[1]]] as Array<[Numeric, Numeric]>;
                dc.setColor(COL_BG_DARK, Graphics.COLOR_TRANSPARENT);
                dc.fillPolygon(dPoly);
                var dIn = [[tp[0], tp[1] - 6], [tp[0] + 6, tp[1]], [tp[0], tp[1] + 6], [tp[0] - 6, tp[1]]] as Array<[Numeric, Numeric]>;
                dc.setColor(COL_AMBER, Graphics.COLOR_TRANSPARENT);
                dc.fillPolygon(dIn);
            }
        }

        // Destination crimson diamond target
        var destP = GeoMath.projectToScreen(pts[pts.size() - 1][0], pts[pts.size() - 1][1], centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
        var ePoly = [[destP[0], destP[1] - 9], [destP[0] + 9, destP[1]], [destP[0], destP[1] + 9], [destP[0] - 9, destP[1]]] as Array<[Numeric, Numeric]>;
        dc.setColor(COL_CRIMSON, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(ePoly);
        dc.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(destP[0] - 2, destP[1] - 2, 5, 5);
        dc.setPenWidth(1);
    }

    function drawRecordedTrack(dc as Dc, centerTx as Double, centerTy as Double, rotDeg as Double, cx as Number, cy as Number) as Void {
        var tr = _state.trackPts;
        if (tr.size() < 2) { return; }
        dc.setPenWidth(4);
        var prev = GeoMath.projectToScreen((tr[0][0] as Numeric).toDouble(), (tr[0][1] as Numeric).toDouble(), centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
        for (var i = 1; i < tr.size(); i++) {
            var p = tr[i];
            var cur = GeoMath.projectToScreen((p[0] as Numeric).toDouble(), (p[1] as Numeric).toDouble(), centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
            var col = COL_AMBER;
            if (_state.filterMode == 0 || _state.filterMode == 3) {
                // Default filter: color cycling track by segment speed
                col = GeoMath.speedColor((p[2] as Numeric).toFloat());
            } else if (_state.filterMode == 2) {
                col = GeoMath.hrZoneColor((p[3] as Numeric).toNumber());
            } else if (_state.filterMode == 4) {
                col = GeoMath.gradeColor((p[4] as Numeric).toFloat());
            }
            dc.setColor(col, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(prev[0], prev[1], cur[0], cur[1]);
            prev = cur;
        }
        dc.setPenWidth(1);
    }

    function drawWaypoints(dc as Dc, centerTx as Double, centerTy as Double, rotDeg as Double, cx as Number, cy as Number) as Void {
        var wps = _state.waypoints;
        var drawnPos = [] as Array<Array<Number>>;
        for (var i = 0; i < wps.size(); i++) {
            var w = wps[i];
            var lat = (w["lat"] as Numeric).toDouble();
            var lon = (w["lon"] as Numeric).toDouble();
            var pt = GeoMath.projectToScreen(lat, lon, centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
            if (pt[0] < 20 || pt[0] > 396 || pt[1] < 86 || pt[1] > 322) { continue; }
            var tag = w["tag"] as String;
            var col = COL_AMBER;
            if ("home".equals(tag)) { col = 0x00E676; }
            else if ("work".equals(tag)) { col = COL_CYAN; }

            // Tactical rotated diamond pin
            var pin = [[pt[0], pt[1] - 7], [pt[0] + 7, pt[1]], [pt[0], pt[1] + 7], [pt[0] - 7, pt[1]]] as Array<[Numeric, Numeric]>;
            dc.setColor(COL_BG_DARK, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon(pin);
            var pinIn = [[pt[0], pt[1] - 4], [pt[0] + 4, pt[1]], [pt[0], pt[1] + 4], [pt[0] - 4, pt[1]]] as Array<[Numeric, Numeric]>;
            dc.setColor(col, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon(pinIn);

            var lbl = w["name"] as String;
            if (lbl.length() > 6) {
                var sub = lbl.substring(0, 6);
                if (sub != null) { lbl = sub; }
            }
            var lx = pt[0] + 10;
            var ly = pt[1] - 12;
            var dcx = pt[0] - cx;
            var dcy = pt[1] - cy;
            if (dcx * dcx + dcy * dcy < 780) {
                lx = pt[0] + 20;
                ly = pt[1] + 16;
            }
            var collides = false;
            for (var k = 0; k < drawnPos.size(); k++) {
                var ex = drawnPos[k][0] - lx;
                var ey = drawnPos[k][1] - ly;
                if (ex > -86 && ex < 86 && ey > -28 && ey < 28) {
                    collides = true;
                    break;
                }
            }
            if (!collides) {
                drawnPos.add([lx, ly] as Array<Number>);
                // Exact pixel width measurement so Chinese labels fit tightly inside the chamfered frame
                var tw = dc.getTextWidthInPixels(lbl, Graphics.FONT_XTINY) + 16;
                if (lx + tw < 374) {
                    drawChamferPlate(dc, lx - 6, ly - 3, tw, 36, 7, 210, 13, 19, 27, col);
                    dc.setColor(COL_TEXT_HI, Graphics.COLOR_TRANSPARENT);
                    dc.drawText(lx + 2, ly + 15, Graphics.FONT_XTINY, lbl, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                }
            }
        }
    }

    function drawPositionAndCrosshair(dc as Dc, centerTx as Double, centerTy as Double, rotDeg as Double, cx as Number, cy as Number) as Void {
        var pos = GeoMath.projectToScreen(_state.curLat, _state.curLon, centerTx, centerTy, _state.zoom, rotDeg, cx, cy);
        var px = pos[0];
        var py = pos[1];

        var arrowDeg = (_state.headingUp && !_state.dragMode) ? 0.0d : _state.headingDeg;
        var aRad = arrowDeg * GeoMath.DEG2RAD;
        var sn = Math.sin(aRad);
        var cs = Math.cos(aRad);

        // PRTS subtle cyan target brackets around GPS cursor
        if (!_state.dragMode) {
            drawCornerBrackets(dc, px - 18, py - 18, 36, 36, 6, 0x1D5C70);
        }

        // Sharp Delta Chevron Arrow
        var raw = [[0.0d, -16.0d], [11.0d, 11.0d], [0.0d, 4.0d], [-11.0d, 11.0d]];
        var poly = [] as Array<[Numeric, Numeric]>;
        for (var i = 0; i < raw.size(); i++) {
            var rx = raw[i][0] * cs - raw[i][1] * sn;
            var ry = raw[i][0] * sn + raw[i][1] * cs;
            poly.add([(px + rx).toNumber(), (py + ry).toNumber()]);
        }
        dc.setColor(COL_BG_DARK, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(poly);
        dc.setColor(0xFFFFFF, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(poly);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(px - 2, py - 2, 5, 5);

        // PRTS Target-Lock Reticle in Drag-Pick mode
        if (_state.dragMode) {
            drawCornerBrackets(dc, cx - 22, cy - 22, 44, 44, 10, COL_AMBER);
            dc.setColor(COL_CRIMSON, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawLine(cx - 14, cy, cx - 5, cy);
            dc.drawLine(cx + 5, cy, cx + 14, cy);
            dc.drawLine(cx, cy - 14, cx, cy - 5);
            dc.drawLine(cx, cy + 5, cx, cy + 14);
            dc.fillRectangle(cx - 2, cy - 2, 5, 5);
            dc.setPenWidth(1);
        }
    }

    /**
     * Radial Vignette Biometric Filter around circular map edge:
     * Center transparent -> progressively deeper HR-zone (or Stress/Grade) color toward bezel.
     */
    function drawRadialBioFilter(dc as Dc, cx as Number, cy as Number, outerR as Number) as Void {
        if (_state.filterMode == 1) {
            return;
        }
        var rgb = GeoMath.hrZoneRgb(_state.hrZone);
        if (_state.filterMode == 3) {
            var st = _state.stressScore != null ? (_state.stressScore as Number) : 25;
            rgb = GeoMath.stressRgb(st);
        } else if (_state.filterMode == 4) {
            rgb = GeoMath.gradeRgb(_state.gradePct);
        }

        if ((dc has :setStroke) && (Graphics has :createColor)) {
            var alphas = [14, 28, 46, 70, 96, 126, 156];
            var ringW = 8;
            dc.setPenWidth(ringW);
            var startR = outerR - (alphas.size() * (ringW - 1)) + 4;
            for (var i = 0; i < alphas.size(); i++) {
                var r = startR + i * (ringW - 1);
                dc.setStroke(Graphics.createColor(alphas[i], rgb[0], rgb[1], rgb[2]));
                dc.drawCircle(cx, cy, r);
            }
            dc.setPenWidth(1);
        } else {
            var col = (rgb[0] << 16) | (rgb[1] << 8) | rgb[2];
            dc.setPenWidth(6);
            dc.setColor(col, Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(cx, cy, outerR - 3);
            dc.setPenWidth(1);
        }
    }

    function drawCompassAndScale(dc as Dc, rotDeg as Double, w as Number, h as Number) as Void {
        // Arknights chamfered North Compass Box (right-top, keeps left side clear for UP/DOWN zoom)
        var nx = w - 64;
        var ny = 104;
        drawChamferPlate(dc, nx, ny, 34, 34, 7, 210, 14, 19, 27, COL_STEEL);
        var nRad = -rotDeg * GeoMath.DEG2RAD;
        var tipX = (nx + 17 + Math.sin(nRad) * 12.0d).toNumber();
        var tipY = (ny + 17 - Math.cos(nRad) * 12.0d).toNumber();
        dc.setColor(COL_CRIMSON, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(tipX - 2, tipY - 2, 5, 5);
        dc.setColor(COL_TEXT_HI, Graphics.COLOR_TRANSPARENT);
        dc.drawText(nx + 17, ny + 17, Graphics.FONT_XTINY, "N", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Left-side chamfered tactical +/- zoom badges aligned with physical UP / DOWN buttons
        drawChamferPlate(dc, 18, 166, 28, 28, 6, 195, 14, 19, 27, COL_STEEL);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(32, 180, Graphics.FONT_TINY, "+", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        drawChamferPlate(dc, 18, 224, 28, 28, 6, 195, 14, 19, 27, COL_STEEL);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(32, 238, Graphics.FONT_TINY, "-", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Right-side chamfered tactical Menu (START) & Return (BACK) badges aligned with physical right buttons
        var rx = w - 46;
        drawChamferPlate(dc, rx, 166, 28, 28, 6, 195, 14, 19, 27, COL_STEEL);
        dc.setColor(COL_AMBER, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(rx + 7, 174, rx + 21, 174);
        dc.drawLine(rx + 7, 180, rx + 21, 180);
        dc.drawLine(rx + 7, 186, rx + 21, 186);

        drawChamferPlate(dc, rx, 224, 28, 28, 6, 195, 14, 19, 27, COL_STEEL);
        dc.setColor(COL_TEXT_HI, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        // Clean vector back/return arrow (<-|)
        dc.drawLine(rx + 8, 238, rx + 20, 238);
        dc.drawLine(rx + 8, 238, rx + 13, 233);
        dc.drawLine(rx + 8, 238, rx + 13, 243);
        dc.drawLine(rx + 20, 238, rx + 20, 244);
        dc.setPenWidth(1);

        // Right-bottom industrial scale bracket (keeps bottom-left clear for GPS alert box)
        var mpp = GeoMath.metersPerPixel(_state.viewLat, _state.zoom);
        var barM = mpp * 56.0d;
        var niceM = 50.0d;
        if (barM >= 1500.0d) { niceM = 2000.0d; }
        else if (barM >= 750.0d) { niceM = 1000.0d; }
        else if (barM >= 350.0d) { niceM = 500.0d; }
        else if (barM >= 150.0d) { niceM = 200.0d; }
        else if (barM >= 75.0d) { niceM = 100.0d; }
        var barPx = (niceM / mpp).toNumber();
        if (barPx < 28) { barPx = 28; }
        if (barPx > 68) { barPx = 68; }

        var sx = w - 42 - barPx;
        var sy = h - 102;
        dc.setPenWidth(2);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(sx, sy, sx + barPx, sy);
        dc.drawLine(sx, sy - 6, sx, sy + 1);
        dc.drawLine(sx + barPx, sy - 6, sx + barPx, sy + 1);
        dc.setColor(_state.darkTheme ? COL_TEXT_HI : 0x16202A, Graphics.COLOR_TRANSPARENT);
        dc.drawText(sx + barPx, sy - 38, Graphics.FONT_XTINY, GeoMath.formatDistZh(niceM), Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setPenWidth(1);
    }

    /** Prominent bottom-left Arknights PRTS alert box while waiting for live 3D GPS lock. */
    function drawGpsWaitingBox(dc as Dc, h as Number) as Void {
        if (_state.gpsAccuracy >= Position.QUALITY_USABLE) {
            return;
        }
        var dots = ".";
        var phase = _state.tickCount % 3;
        if (phase == 1) { dots = ".."; }
        else if (phase == 2) { dots = "..."; }

        var baseTxt = "等待GPS";
        var isPoor = (_state.gpsAccuracy == Position.QUALITY_POOR);
        if (isPoor) {
            baseTxt = "GPS信号弱";
        } else if (_state.gpsAccuracy == Position.QUALITY_LAST_KNOWN) {
            baseTxt = "搜星中";
        }
        var label = isPoor ? baseTxt : (baseTxt + dots);

        var blink = isPoor ? true : (_state.tickCount % 2 == 0);
        var accent = blink ? COL_AMBER : COL_CRIMSON;
        var tw = dc.getTextWidthInPixels(baseTxt + "...", Graphics.FONT_XTINY);
        var gx = 38;
        var gy = h - 130;
        var gw = tw + 30;
        var gh = 34;

        drawChamferPlate(dc, gx, gy, gw, gh, 7, 232, 42, 22, 12, accent);
        dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(gx + 2, gy + 7, 4, gh - 10);
        dc.fillRectangle(gx + 11, gy + 13, 8, 8);
        dc.setColor(0xFFF3C4, Graphics.COLOR_TRANSPARENT);
        dc.drawText(gx + 24, gy + (gh / 2), Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawVectorTurnArrow(dc as Dc, x as Number, y as Number, turnType as String, col as Number) as Void {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        if ("L".equals(turnType) || "SL".equals(turnType)) {
            dc.drawLine(x + 5, y + 10, x + 5, y - 2);
            dc.drawLine(x + 5, y - 2, x - 8, y - 2);
            dc.drawLine(x - 8, y - 2, x - 2, y - 8);
            dc.drawLine(x - 8, y - 2, x - 2, y + 4);
        } else if ("R".equals(turnType) || "SR".equals(turnType)) {
            dc.drawLine(x - 5, y + 10, x - 5, y - 2);
            dc.drawLine(x - 5, y - 2, x + 8, y - 2);
            dc.drawLine(x + 8, y - 2, x + 2, y - 8);
            dc.drawLine(x + 8, y - 2, x + 2, y + 4);
        } else if ("U".equals(turnType)) {
            dc.drawLine(x + 5, y + 9, x + 5, y - 5);
            dc.drawLine(x + 5, y - 5, x - 5, y - 5);
            dc.drawLine(x - 5, y - 5, x - 5, y + 7);
            dc.drawLine(x - 5, y + 7, x - 9, y + 2);
            dc.drawLine(x - 5, y + 7, x - 1, y + 2);
        } else if ("A".equals(turnType)) {
            var d = [[x, y - 8], [x + 8, y], [x, y + 8], [x - 8, y]] as Array<[Numeric, Numeric]>;
            dc.fillPolygon(d);
        } else {
            dc.drawLine(x, y + 10, x, y - 8);
            dc.drawLine(x, y - 8, x - 6, y - 2);
            dc.drawLine(x, y - 8, x + 6, y - 2);
        }
        dc.setPenWidth(1);
    }

    function drawTopHud(dc as Dc, w as Number) as Void {
        var cx = w / 2;

        // Priority 1: Drag-Pick Target-Lock Plate (Amber border, inside round safe chord)
        if (_state.dragMode) {
            var px = 74;
            var pw = w - 148;
            drawChamferPlate(dc, px, 22, pw, 68, 12, 225, 16, 22, 30, COL_AMBER);
            dc.setColor(COL_AMBER, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(px + 2, 34, 4, 46);
            dc.drawText(cx + 2, 38, Graphics.FONT_XTINY, "目标锁定 按START", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            var d = GeoMath.haversineM(_state.curLat, _state.curLon, _state.viewLat, _state.viewLon);
            var brg = GeoMath.bearingDeg(_state.curLat, _state.curLon, _state.viewLat, _state.viewLon);
            dc.setColor(COL_TEXT_HI, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx + 2, 70, Graphics.FONT_XTINY, GeoMath.compassLabelZh(brg) + " // " + GeoMath.formatDistZh(d), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        // Priority 2: Active Navigation Tactical Directive Plate (inside round safe chord, zero text overlap)
        if (_state.navActive) {
            var px = 74;
            var pw = w - 148;
            var py = 24;
            var ph = 72;
            var bgR = 13; var bgG = 19; var bgB = 27;
            var borderCol = COL_CYAN;
            var stripeCol = COL_AMBER;
            var mainCol = COL_TEXT_HI;
            var arrowCol = COL_AMBER;
            var tType = "S";
            var line1 = "";
            var line2 = "";
            var hazard = false;

            if (_state.offlineNav) {
                var brg = GeoMath.bearingDeg(_state.curLat, _state.curLon, _state.destLat, _state.destLon);
                borderCol = COL_CYAN;
                stripeCol = COL_CYAN;
                arrowCol = COL_CYAN;
                // Compute on-watch relative turn arrow when moving, or compass bearing direction when stationary
                tType = "S";
                if (_state.speedKmh > 2.5f) {
                    var rel = brg - _state.headingDeg;
                    while (rel > 180.0d) { rel -= 360.0d; }
                    while (rel < -180.0d) { rel += 360.0d; }
                    if (rel > 135.0d || rel < -135.0d) { tType = "U"; }
                    else if (rel >= 60.0d) { tType = "R"; }
                    else if (rel >= 22.0d) { tType = "SR"; }
                    else if (rel <= -60.0d) { tType = "L"; }
                    else if (rel <= -22.0d) { tType = "SL"; }
                }
                line1 = GeoMath.compassLabelZh(brg) + " " + GeoMath.formatDistZh(_state.distRemainingM);
                line2 = "离线 · " + _state.destName;
            } else if (_state.isOffRoute) {
                bgR = 95; bgG = 14; bgB = 24;
                borderCol = COL_CRIMSON;
                stripeCol = COL_CRIMSON;
                arrowCol = COL_TEXT_HI;
                tType = "U";
                hazard = true;
                line1 = "偏航 " + _state.offRouteDistM.toNumber().toString() + "m";
                line2 = "按START重新规划";
            } else {
                var turn = NavEngine.getCurrentTurn(_state);
                tType = turn != null ? (turn["type"] as String) : "S";
                var road = _state.destName;
                if (turn != null && turn["road"] instanceof String) {
                    var rStr = turn["road"] as String;
                    if (rStr.length() > 0) { road = rStr; }
                }
                if (road.length() > 7) {
                    var sub = road.substring(0, 7);
                    if (sub != null) { road = sub; }
                }
                if (_state.distToTurnM <= NavEngine.NEAR_ALERT_M) {
                    bgR = 72; bgG = 52; bgB = 8;
                    borderCol = COL_AMBER;
                    hazard = true;
                }
                line1 = NavEngine.turnArrowText(tType) + " " + GeoMath.formatDistZh(_state.distToTurnM);
                line2 = road.length() > 0 ? road : _state.destName;
            }

            drawChamferPlate(dc, px, py, pw, ph, 13, 232, bgR, bgG, bgB, borderCol);
            if (hazard) {
                drawHazardSlashes(dc, px + 4, py + 14, 6, ph - 20, stripeCol);
            } else {
                dc.setColor(stripeCol, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(px + 2, py + 14, 4, ph - 20);
            }
            // Framed tactical turn arrow box safely inside round bezel
            drawChamferPlate(dc, px + 14, py + 20, 32, 32, 6, 220, 22, 32, 44, stripeCol);
            drawVectorTurnArrow(dc, px + 30, py + 36, tType, arrowCol);

            // Both lines use FONT_XTINY with VCENTER & 34px spacing -> 0% overlap
            dc.setColor(mainCol, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx + 22, py + 20, Graphics.FONT_XTINY, line1, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(COL_TEXT_DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx + 22, py + 54, Graphics.FONT_XTINY, line2, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        // Priority 3: Arknights PRTS Top Status Bar (Chamfered Carbon + LED Squares)
        var sx = 82;
        var sw = w - 164;
        drawChamferPlate(dc, sx, 18, sw, 44, 10, 220, 14, 19, 27, COL_STEEL);
        dc.setColor(COL_CYAN, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(sx + sw - 32, 18, 32, 3);

        var gpsCol = COL_CRIMSON;
        if (_state.gpsAccuracy == Position.QUALITY_GOOD) { gpsCol = 0x00E676; }
        else if (_state.gpsAccuracy == Position.QUALITY_USABLE) { gpsCol = COL_AMBER; }
        dc.setColor(gpsCol, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(sx + 16, 36, 9, 9);

        var clk = System.getClockTime();
        var timeStr = clk.hour.format("%02d") + ":" + clk.min.format("%02d");
        var modeTag = " " + _state.getSportShortZh(_state.sportMode);
        var recTag = _state.isRecording ? "录" : "";
        var bleTag = System.getDeviceSettings().phoneConnected ? " BT" : "";
        dc.setColor(COL_TEXT_HI, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + 10, 40, Graphics.FONT_XTINY, timeStr + modeTag + recTag + bleTag, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawBottomHud(dc as Dc, w as Number, h as Number) as Void {
        var cx = w / 2;
        var px = 56;
        var pw = w - 112;
        var py = h - 86;
        var ph = 68;

        // Accent color tracks active biometric filter
        var accentCol = COL_CYAN;
        if (_state.filterMode == 0 || _state.filterMode == 2) {
            accentCol = GeoMath.hrZoneColor(_state.hrZone);
        } else if (_state.filterMode == 3) {
            var st = _state.stressScore != null ? (_state.stressScore as Number) : 25;
            var srgb = GeoMath.stressRgb(st);
            accentCol = (srgb[0] << 16) | (srgb[1] << 8) | srgb[2];
        } else if (_state.filterMode == 4) {
            accentCol = GeoMath.gradeColor(_state.gradePct);
        }

        drawChamferPlate(dc, px, py, pw, ph, 13, 226, 13, 18, 25, COL_STEEL);
        // Top glowing tactical accent bar along the chamfer plate
        dc.setColor(accentCol, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(px + 16, py, pw - 32, 3);

        var hrStr = _state.heartRate != null ? (_state.heartRate as Number).toString() : "--";
        var spdStr = _state.speedKmh.format("%.1f") + "km/h";
        var rightStr = "";
        if (_state.navActive) {
            var etaS = _state.speedKmh > 3.0f
                ? (_state.distRemainingM / (_state.speedKmh.toDouble() / 3.6d)).toNumber()
                : (_state.distRemainingM / 5.5d).toNumber();
            rightStr = "剩" + GeoMath.formatDistZh(_state.distRemainingM) + " // " + GeoMath.formatDurationZh(etaS);
        } else {
            rightStr = (_state.rideDistM / 1000.0f).format("%.1f") + "km // Z" + _state.zoom.toString();
        }

        var line1 = "";
        var line2 = "";
        if (_state.filterMode == 0 || _state.filterMode == 2) {
            line1 = "心率" + hrStr + "  " + spdStr;
            line2 = rightStr;
            // Miniature 5-segment Arknights HR Zone equalizer bars on left of line 1
            for (var z = 1; z <= 5; z++) {
                var bx = px + 16 + (z - 1) * 6;
                var by = py + 15;
                dc.setColor(z <= _state.hrZone ? accentCol : 0x263240, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(bx, by + (5 - z), 4, 6 + z);
            }
        } else if (_state.filterMode == 3) {
            var bbStr = _state.bodyBattery != null ? (_state.bodyBattery as Number).toString() : "--";
            var stStr = _state.stressScore != null ? (_state.stressScore as Number).toString() : "--";
            line1 = "电量" + bbStr + " // 压力" + stStr;
            line2 = "心率" + hrStr + "  " + spdStr;
        } else if (_state.filterMode == 4) {
            var altStr = _state.altitudeM != null ? (_state.altitudeM as Float).toNumber().toString() + "m" : "--m";
            line1 = "海拔" + altStr + " // 坡" + _state.gradePct.format("%.0f") + "%";
            line2 = "爬升" + _state.totalAscentM.toString() + "m  " + spdStr;
        } else {
            line1 = spdStr + " // " + (_state.rideDistM / 1000.0f).format("%.1f") + "km";
            line2 = "纯净模式 // Z" + _state.zoom.toString();
        }

        var l1x = (_state.filterMode == 0 || _state.filterMode == 2) ? (cx + 16) : cx;
        dc.setColor(accentCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(l1x, py + 20, Graphics.FONT_XTINY, line1, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(COL_TEXT_DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, py + 52, Graphics.FONT_XTINY, line2, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawToastOverlay(dc as Dc, w as Number, h as Number) as Void {
        var msg = "";
        if (_state.netBusyMsg.length() > 0) {
            msg = _state.netBusyMsg;
        } else if (_state.toastMsg.length() > 0 && _state.tickCount <= _state.toastExpireTick) {
            msg = _state.toastMsg;
        }
        if (msg.length() == 0) { return; }

        var cx = w / 2;
        var px = 54;
        var pw = w - 108;
        var ty = h / 2 - 52;
        drawChamferPlate(dc, px, ty, pw, 42, 10, 235, 16, 24, 34, COL_AMBER);
        // Arknights left amber warning stripe
        dc.setColor(COL_AMBER, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(px + 2, ty + 10, 5, 28);
        dc.setColor(COL_TEXT_HI, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + 4, ty + 6, Graphics.FONT_XTINY, msg, Graphics.TEXT_JUSTIFY_CENTER);
    }

    /** Bold large vector maneuver arrow for the 3-second full-screen turn popup. */
    function drawBigTurnArrow(dc as Dc, x as Number, y as Number, tType as String, col as Number) as Void {
        dc.setColor(col, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(8);
        if ("L".equals(tType) || "SL".equals(tType)) {
            dc.drawLine(x + 18, y + 32, x + 18, y - 6);
            dc.drawLine(x + 18, y - 6, x - 26, y - 6);
            dc.drawLine(x - 26, y - 6, x - 8, y - 24);
            dc.drawLine(x - 26, y - 6, x - 8, y + 12);
        } else if ("R".equals(tType) || "SR".equals(tType)) {
            dc.drawLine(x - 18, y + 32, x - 18, y - 6);
            dc.drawLine(x - 18, y - 6, x + 26, y - 6);
            dc.drawLine(x + 26, y - 6, x + 8, y - 24);
            dc.drawLine(x + 26, y - 6, x + 8, y + 12);
        } else if ("U".equals(tType)) {
            dc.drawLine(x + 18, y + 28, x + 18, y - 20);
            dc.drawLine(x + 18, y - 20, x - 16, y - 20);
            dc.drawLine(x - 16, y - 20, x - 16, y + 24);
            dc.drawLine(x - 16, y + 24, x - 30, y + 8);
            dc.drawLine(x - 16, y + 24, x - 2, y + 8);
        } else if ("OFF".equals(tType)) {
            dc.drawLine(x, y - 28, x, y + 6);
            dc.fillRectangle(x - 5, y + 18, 11, 11);
        } else {
            dc.drawLine(x, y + 30, x, y - 26);
            dc.drawLine(x, y - 26, x - 18, y - 8);
            dc.drawLine(x, y - 26, x + 18, y - 8);
        }
        dc.setPenWidth(1);
    }

    /** 3-second full-screen Arknights PRTS critical turn / U-turn / off-route popup overlay. */
    function drawTurnAlertPopup(dc as Dc, w as Number, h as Number) as Void {
        if (!_state.isAlertPopupActive()) { return; }
        var cx = w / 2;
        var cy = h / 2;
        var tType = _state.alertPopupType;
        var isOff = "OFF".equals(tType);
        var accent = isOff ? COL_CRIMSON : COL_AMBER;
        var subCol = isOff ? 0xFF8A9B : COL_CYAN;

        // Semi-opaque deep carbon full-screen cover
        if ((dc has :setFill) && (Graphics has :createColor)) {
            dc.setFill(Graphics.createColor(238, 9, 12, 16));
            dc.fillRectangle(0, 0, w, h);
        } else {
            dc.setColor(COL_BG_DARK, COL_BG_DARK);
            dc.fillRectangle(0, 0, w, h);
        }

        // Bold outer circular warning bezel ring
        dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(7);
        dc.drawCircle(cx, cy, (w / 2) - 5);
        dc.setPenWidth(1);

        // Top tactical bar + alert tag
        dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(124, 34, w - 248, 4);
        dc.drawText(cx, 56, Graphics.FONT_XTINY, isOff ? "偏航警示" : "前方转向提示", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Centered giant chamfered arrow plate
        var bx = cx - 58;
        var by = 82;
        drawChamferPlate(dc, bx, by, 116, 116, 16, 235, isOff ? 48 : 20, isOff ? 12 : 28, isOff ? 18 : 38, accent);
        drawCornerBrackets(dc, bx - 8, by - 8, 132, 132, 12, subCol);
        drawBigTurnArrow(dc, cx, by + 58, tType, accent);

        // Primary maneuver instruction + distance (ZERO overlap)
        dc.setColor(COL_TEXT_HI, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 242, Graphics.FONT_SMALL, _state.alertPopupTitle, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Road / action subtitle
        dc.setColor(subCol, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 294, Graphics.FONT_XTINY, _state.alertPopupSub, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // 3-second countdown bar at bottom
        var rem = _state.alertPopupExpireTick - _state.tickCount;
        if (rem < 1) { rem = 1; }
        if (rem > 3) { rem = 3; }
        var barW = 144;
        var barX = cx - (barW / 2);
        var barY = 334;
        dc.setColor(0x253240, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(barX, barY, barW, 6);
        dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(barX, barY, (barW * rem) / 3, 6);
    }
}
