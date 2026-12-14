import Toybox.Lang;
import Toybox.Test;

(:test)
function fontZoomRowBaselineHonorsScreenAndHeightThresholds(logger as Test.Logger) as Boolean {
    // Compact screens use four row-height bands.
    Test.assertEqual(FontZoom.rowBaseline(25, 279), 0);
    Test.assertEqual(FontZoom.rowBaseline(26, 279), 1);
    Test.assertEqual(FontZoom.rowBaseline(37, 279), 1);
    Test.assertEqual(FontZoom.rowBaseline(38, 279), 2);
    Test.assertEqual(FontZoom.rowBaseline(54, 279), 2);
    Test.assertEqual(FontZoom.rowBaseline(55, 279), 3);

    // Mid-sized and wide layouts use their own measured thresholds.
    Test.assertEqual(FontZoom.rowBaseline(37, 280), 1);
    Test.assertEqual(FontZoom.rowBaseline(38, 280), 2);
    Test.assertEqual(FontZoom.rowBaseline(54, 280), 2);
    Test.assertEqual(FontZoom.rowBaseline(55, 280), 3);
    Test.assertEqual(FontZoom.rowBaseline(89, 399), 3);
    Test.assertEqual(FontZoom.rowBaseline(90, 399), 4);
    Test.assertEqual(FontZoom.rowBaseline(27, 400), 1);
    Test.assertEqual(FontZoom.rowBaseline(28, 400), 2);
    Test.assertEqual(FontZoom.rowBaseline(41, 400), 2);
    Test.assertEqual(FontZoom.rowBaseline(42, 400), 3);
    return true;
}

(:test)
function fontZoomSettingsStayBoundedAtEverySupportedValue(logger as Test.Logger) as Boolean {
    var base = 3;
    var maxIndex = 4;
    for (var zoom = -2; zoom <= 2; zoom++) {
        var index = FontZoom.rowIndex(base, zoom, maxIndex);
        Test.assert(index >= 0 && index <= maxIndex);
    }
    Test.assertEqual(FontZoom.rowIndex(base, 0, maxIndex), base);
    Test.assert(FontZoom.rowIndex(base, 1, maxIndex) < FontZoom.rowIndex(base, 0, maxIndex));
    Test.assert(FontZoom.rowIndex(base, -1, maxIndex) > FontZoom.rowIndex(base, 0, maxIndex));
    Test.assertEqual(FontZoom.rowIndex(4, 2, maxIndex), 1);
    Test.assertEqual(FontZoom.rowIndex(4, 2, 2), 0);
    Test.assertEqual(FontZoom.rowIndex(0, -2, maxIndex), 4);
    Test.assertEqual(FontZoom.rowIndex(100, 2, maxIndex), 1);
    return true;
}
