import Toybox.Lang;
import Toybox.Test;

(:test)
function testGeoMathHaversineAndBearing(logger as Test.Logger) as Boolean {
    // 1 degree of latitude is ~111.19 km
    var d = GeoMath.haversineM(31.0d, 121.0d, 32.0d, 121.0d);
    Test.assert(d > 110500.0d && d < 112000.0d);
    var brgN = GeoMath.bearingDeg(31.0d, 121.0d, 32.0d, 121.0d);
    Test.assert(brgN < 1.0d || brgN > 359.0d);
    var brgE = GeoMath.bearingDeg(31.0d, 121.0d, 31.0d, 122.0d);
    Test.assert(brgE > 85.0d && brgE < 95.0d);
    return true;
}

(:test)
function testGeoMathTileRoundTripAndOffRouteDist(logger as Test.Logger) as Boolean {
    var tf = GeoMath.latLonToTileFrac(31.2304d, 121.4737d, 15);
    var ll = GeoMath.tileFracToLatLon(tf[0], tf[1], 15);
    var err = GeoMath.haversineM(31.2304d, 121.4737d, ll[0], ll[1]);
    logger.debug("Tile round-trip err(m): " + err.format("%.2f"));
    Test.assert(err < 1.0d);

    // Point ~111m north of an east-west segment
    var offM = GeoMath.pointToSegmentDistM(31.2314d, 121.4750d, 31.2304d, 121.4700d, 31.2304d, 121.4800d);
    Test.assert(offM > 100.0d && offM < 120.0d);
    return true;
}

(:test)
function testGeoMathSpeedAndHrColors(logger as Test.Logger) as Boolean {
    Test.assertEqual(GeoMath.speedColor(8.0f), 0x29B6F6);
    Test.assertEqual(GeoMath.speedColor(16.0f), 0x00E676);
    Test.assertEqual(GeoMath.speedColor(24.0f), 0xFFA726);
    Test.assertEqual(GeoMath.speedColor(32.0f), 0xFF2E63);
    Test.assertEqual(GeoMath.hrZoneColor(5), 0xFF2644);
    return true;
}

(:test)
function testNavEngineTurnOffRouteAndArrival(logger as Test.Logger) as Boolean {
    var s = new RideState();
    s.vibeEnabled = false;
    s.toneEnabled = false;
    s.recordActivity = false;

    // 3-point route ~222m long heading north
    var pts = [
        [31.2300d, 121.4737d] as Array<Double>,
        [31.2310d, 121.4737d] as Array<Double>,
        [31.2320d, 121.4737d] as Array<Double>,
    ] as Array<Array<Double>>;
    var turns = [
        { "i" => 1, "type" => "R", "dist_m" => 111, "road" => "南京路", "text" => "右转" },
        { "i" => 2, "type" => "A", "dist_m" => 111, "road" => "", "text" => "到达" },
    ] as Array<Dictionary>;
    s.setActiveRoute("公司", 31.2320d, 121.4737d, pts, turns, 222.0d, 40);

    // 1. At ~66m before turn 1 -> triggers PRE_TURN
    s.curLat = 31.2304d;
    s.curLon = 121.4737d;
    var ev1 = NavEngine.updateNavigation(s);
    Test.assertEqual(ev1, "PRE_TURN");

    // 2. At ~22m before turn 1 -> triggers NEAR_TURN
    s.curLat = 31.2308d;
    var ev2 = NavEngine.updateNavigation(s);
    Test.assertEqual(ev2, "NEAR_TURN");

    // 3. Off-route ~80m east for 5 ticks -> triggers OFF_ROUTE
    s.curLon = 121.4746d;
    var evOff = null;
    for (var k = 0; k < 5; k++) {
        evOff = NavEngine.updateNavigation(s);
    }
    Test.assertEqual(evOff, "OFF_ROUTE");
    Test.assert(s.isOffRoute);

    // 4. At destination -> triggers ARRIVED
    s.curLat = 31.2320d;
    s.curLon = 121.4737d;
    var evArr = NavEngine.updateNavigation(s);
    Test.assertEqual(evArr, "ARRIVED");
    Test.assert(s.arrivedFlag);
    return true;
}

(:test)
function testSportModeAndRouteMode(logger as Test.Logger) as Boolean {
    var s = new RideState();
    s.vibeEnabled = false;
    s.toneEnabled = false;
    s.recordActivity = false;

    s.setSportMode("cycling");
    Test.assertEqual(s.getSportNameZh(s.sportMode), "骑行");
    Test.assertEqual(s.getRouteMode(), "bike");

    s.cycleSportMode();
    Test.assertEqual(s.sportMode, "hiking");
    Test.assertEqual(s.getSportNameZh(s.sportMode), "徒步");
    Test.assertEqual(s.getRouteMode(), "walk");

    s.cycleSportMode();
    Test.assertEqual(s.sportMode, "walking");
    Test.assertEqual(s.getSportNameZh(s.sportMode), "步行");
    Test.assertEqual(s.getRouteMode(), "walk");
    return true;
}
