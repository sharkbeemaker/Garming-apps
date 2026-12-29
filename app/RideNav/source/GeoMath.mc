import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

module GeoMath {
    const EARTH_R = 6371000.0d;
    const DEG2RAD = 0.017453292519943295d;
    const RAD2DEG = 57.29577951308232d;
    const TILE_PX = 256.0d;

    function clampLat(lat as Double) as Double {
        if (lat > 85.0511d) { return 85.0511d; }
        if (lat < -85.0511d) { return -85.0511d; }
        return lat;
    }

    function haversineM(lat1 as Double, lon1 as Double, lat2 as Double, lon2 as Double) as Double {
        var dLat = (lat2 - lat1) * DEG2RAD;
        var dLon = (lon2 - lon1) * DEG2RAD;
        var sLat = Math.sin(dLat * 0.5d);
        var sLon = Math.sin(dLon * 0.5d);
        var a = sLat * sLat + Math.cos(lat1 * DEG2RAD) * Math.cos(lat2 * DEG2RAD) * sLon * sLon;
        if (a > 1.0d) { a = 1.0d; }
        if (a < 0.0d) { a = 0.0d; }
        return 2.0d * EARTH_R * Math.asin(Math.sqrt(a));
    }

    function bearingDeg(lat1 as Double, lon1 as Double, lat2 as Double, lon2 as Double) as Double {
        var phi1 = lat1 * DEG2RAD;
        var phi2 = lat2 * DEG2RAD;
        var dLon = (lon2 - lon1) * DEG2RAD;
        var y = Math.sin(dLon) * Math.cos(phi2);
        var x = Math.cos(phi1) * Math.sin(phi2) - Math.sin(phi1) * Math.cos(phi2) * Math.cos(dLon);
        var deg = Math.atan2(y, x) * RAD2DEG;
        while (deg < 0.0d) { deg += 360.0d; }
        while (deg >= 360.0d) { deg -= 360.0d; }
        return deg;
    }

    /** Perpendicular distance in meters from point P to segment AB. */
    function pointToSegmentDistM(
        pLat as Double, pLon as Double,
        aLat as Double, aLon as Double,
        bLat as Double, bLon as Double
    ) as Double {
        var cosLat = Math.cos(((aLat + bLat) * 0.5d) * DEG2RAD);
        if (cosLat < 0.01d) { cosLat = 0.01d; }
        var ax = aLon * cosLat;
        var ay = aLat;
        var bx = bLon * cosLat;
        var by = bLat;
        var px = pLon * cosLat;
        var py = pLat;
        var dx = bx - ax;
        var dy = by - ay;
        var len2 = dx * dx + dy * dy;
        var t = 0.0d;
        if (len2 > 1.0e-16d) {
            t = ((px - ax) * dx + (py - ay) * dy) / len2;
            if (t < 0.0d) { t = 0.0d; }
            if (t > 1.0d) { t = 1.0d; }
        }
        var projLat = ay + t * dy;
        var projLon = (ax + t * dx) / cosLat;
        return haversineM(pLat, pLon, projLat, projLon);
    }

    /** Fractional Web-Mercator tile coordinates [tx, ty] at zoom z. */
    function latLonToTileFrac(lat as Double, lon as Double, z as Number) as Array<Double> {
        var cLat = clampLat(lat);
        var n = Math.pow(2.0d, z.toDouble()).toDouble();
        var tx = ((lon + 180.0d) / 360.0d) * n;
        var rad = cLat * DEG2RAD;
        var ty = (1.0d - (Math.ln(Math.tan(rad) + (1.0d / Math.cos(rad))) / Math.PI)) * 0.5d * n;
        return [tx, ty] as Array<Double>;
    }

    /** Inverse Web-Mercator from fractional tile coordinates [tx, ty] -> [lat, lon]. */
    function tileFracToLatLon(tx as Double, ty as Double, z as Number) as Array<Double> {
        var n = Math.pow(2.0d, z.toDouble()).toDouble();
        var lon = (tx / n) * 360.0d - 180.0d;
        var m = Math.PI * (1.0d - (2.0d * ty) / n);
        // sinh(m) = (e^m - e^-m) / 2
        var em = Math.pow(2.718281828459045d, m).toDouble();
        var sinhM = (em - (1.0d / em)) * 0.5d;
        var lat = Math.atan(sinhM) * RAD2DEG;
        return [lat, lon] as Array<Double>;
    }

    /** Project (lat, lon) onto screen [sx, sy] given center tile frac, zoom, heading rotation (deg), and screen center. */
    function projectToScreen(
        lat as Double, lon as Double,
        centerTx as Double, centerTy as Double,
        z as Number,
        rotDeg as Double,
        cx as Number, cy as Number
    ) as Array<Number> {
        var tf = latLonToTileFrac(lat, lon, z);
        var dx = (tf[0] - centerTx) * TILE_PX;
        var dy = (tf[1] - centerTy) * TILE_PX;
        if (rotDeg != 0.0d) {
            var rad = -rotDeg * DEG2RAD;
            var cs = Math.cos(rad);
            var sn = Math.sin(rad);
            var rx = dx * cs - dy * sn;
            var ry = dx * sn + dy * cs;
            dx = rx;
            dy = ry;
        }
        return [(cx + dx).toNumber(), (cy + dy).toNumber()] as Array<Number>;
    }

    function metersPerPixel(lat as Double, z as Number) as Double {
        var n = Math.pow(2.0d, z.toDouble()).toDouble();
        return (156543.03392d * Math.cos(lat * DEG2RAD)) / n;
    }

    function formatDistZh(meters as Double) as String {
        if (meters < 1000.0d) {
            return meters.toNumber().toString() + "m";
        }
        return (meters / 1000.0d).format("%.1f") + "km";
    }

    function formatDurationZh(seconds as Number) as String {
        var mins = (seconds + 30) / 60;
        if (mins < 60) {
            return mins.toString() + "分";
        }
        var h = mins / 60;
        var m = mins % 60;
        return h.toString() + "时" + m.toString() + "分";
    }

    function compassLabelZh(deg as Double) as String {
        var dirs = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"];
        var idx = (((deg + 22.5d) / 45.0d).toNumber()) % 8;
        return dirs[idx];
    }

    /** Speed-based cycling track palette (<12 blue, 12-20 green, 20-28 orange, >28 magenta-red). */
    function speedColor(speedKmh as Float) as Number {
        if (speedKmh < 12.0f) { return 0x29B6F6; }
        if (speedKmh < 20.0f) { return 0x00E676; }
        if (speedKmh < 28.0f) { return 0xFFA726; }
        return 0xFF2E63;
    }

    /** Heart-rate zone (1..5) RGB tuple [r, g, b] for radial alpha glow & tracks. */
    function hrZoneRgb(zone as Number) as Array<Number> {
        if (zone <= 1) { return [120, 150, 185] as Array<Number>; } // Z1 cool gray-blue
        if (zone == 2) { return [41, 182, 246] as Array<Number>; }  // Z2 ice blue
        if (zone == 3) { return [0, 230, 118] as Array<Number>; }   // Z3 emerald green
        if (zone == 4) { return [255, 152, 0] as Array<Number>; }   // Z4 amber orange
        return [255, 38, 68] as Array<Number>;                      // Z5 crimson red
    }

    function hrZoneColor(zone as Number) as Number {
        var rgb = hrZoneRgb(zone);
        return (rgb[0] << 16) | (rgb[1] << 8) | rgb[2];
    }

    /** Stress RGB tuple [r, g, b] for BB/Stress filter radial glow. */
    function stressRgb(stress as Number) as Array<Number> {
        if (stress <= 25) { return [0, 229, 255] as Array<Number>; }
        if (stress <= 50) { return [0, 230, 118] as Array<Number>; }
        if (stress <= 75) { return [255, 167, 38] as Array<Number>; }
        return [255, 46, 99] as Array<Number>;
    }

    /** Elevation grade (%) color for track & glow. */
    function gradeColor(gradePct as Float) as Number {
        if (gradePct < -2.0f) { return 0x29B6F6; }
        if (gradePct < 2.0f) { return 0x00E676; }
        if (gradePct < 5.0f) { return 0xFFD54F; }
        return 0xFF3D57;
    }

    function gradeRgb(gradePct as Float) as Array<Number> {
        if (gradePct < -2.0f) { return [41, 182, 246] as Array<Number>; }
        if (gradePct < 2.0f) { return [0, 230, 118] as Array<Number>; }
        if (gradePct < 5.0f) { return [255, 213, 79] as Array<Number>; }
        return [255, 61, 87] as Array<Number>;
    }
}
