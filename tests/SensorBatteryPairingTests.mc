import Toybox.Lang;
import Toybox.Test;

// The native sensor-picker API was removed in favor of the on-watch selector.
// Keep regression coverage on the current BLE category labels and records.
(:test)
function settingsKeepStableBleCategories(logger as Test.Logger) as Boolean {
    Test.assertEqual(BleSensorSelection.category(0), "Di2");
    Test.assertEqual(BleSensorSelection.category(1), "HRM");
    Test.assertEqual(BleSensorSelection.category(2), "PM");
    Test.assertEqual(BleSensorSelection.category(3), "Di2");

    var di2 = { "name" => "", "bleSerial" => "RD-12345" } as Lang.Dictionary;
    var namedDi2 = { "name" => "Shimano BLE", "bleSerial" => "RD-12345" } as Lang.Dictionary;
    Test.assertEqual(BleSensorSelection.recordLabel(0, di2), "DI2:RD-12345");
    Test.assertEqual(BleSensorSelection.recordLabel(0, namedDi2), "Shimano BLE");
    Test.assertEqual(BleSensorSelection.recordLabel(0, null), "No BLE sensor selected");
    return true;
}

(:test)
function inlineSensorPagesStayWithinMenuItemLimit(logger as Test.Logger) as Boolean {
    Test.assertEqual(BleSettingsMenuModel.blePageCount(0), 1);
    Test.assertEqual(BleSettingsMenuModel.blePageCount(2), 1);
    Test.assertEqual(BleSettingsMenuModel.blePageCount(3), 2);
    Test.assertEqual(BleSettingsMenuModel.blePageCount(32), 16);
    Test.assertEqual(BleSettingsMenuModel.bleRowsOnPage(32, 0), 2);
    Test.assertEqual(BleSettingsMenuModel.bleRowsOnPage(32, 15), 2);
    Test.assertEqual(BleSettingsMenuModel.antPageCount(9), 3);
    Test.assertEqual(BleSettingsMenuModel.antRowsOnPage(9, 2), 1);
    Test.assert(BleSettingsMenuModel.antRowsOnPage(9, 1) + 1 + 1 + 1 <= 7);
    Test.assert(BleSettingsMenuModel.bleRowsOnPage(32, 0) + 5 <= 7);
    Test.assert(BleSettingsMenuModel.bleRowsOnPage(32, 15) + 5 <= 7);
    Test.assertEqual(BleSettingsMenuModel.slotForMainMenuIndex(0), 1);
    Test.assertEqual(BleSettingsMenuModel.slotForMainMenuIndex(1), 2);
    Test.assertEqual(BleSettingsMenuModel.slotForMainMenuIndex(2), 0);
    return true;
}

(:test)
function inlineSensorRowsKeepTrailingIdentityVisible(logger as Test.Logger) as Boolean {
    Test.assertEqual(BleSettingsMenuModel.identityTail("AssiomaPRO21507L"), "21507L");
    Test.assertEqual(BleSettingsMenuModel.identityTail("H10"), "H10");
    Test.assertEqual(BleSettingsMenuModel.identityTail(""), "");
    return true;
}

(:test)
function selectorReadbackChecksTextContents(logger as Test.Logger) as Boolean {
    var serial = 21507;
    var record = { "version" => 2, "name" => "AssiomaPRO" + serial.format("%d") + "L", "security" => 5 };
    Test.assert(BleSensorSelection.savedMetadataMatches(record, "AssiomaPRO21507L", 5));
    Test.assert(!BleSensorSelection.savedMetadataMatches(record, "AssiomaPRO21508R", 5));
    Test.assert(!BleSensorSelection.savedMetadataMatches(record, "AssiomaPRO21507L", 2));
    return true;
}

(:test)
function selectorHiddenMenusReleaseTheirRows(logger as Test.Logger) as Boolean {
    var main = new BleSensorSettingsMenu();
    main.onShow();
    Test.assert(main.getItem(5) != null);
    main.onHide();
    Test.assert(main.getItem(0) == null);
    var category = new BleSensorCategoryMenu(2);
    category.onShow();
    Test.assert(category.getItem(4) != null);
    category.onHide();
    Test.assert(category.getItem(0) == null);
    category.onShow();
    Test.assert(category.getItem(4) != null);
    Test.assert(category.getItem(5) == null);
    category.onHide();
    main.onShow();
    Test.assert(main.getItem(5) != null);
    Test.assert(main.getItem(6) == null);
    main.onHide();
    return true;
}

// Two scan views must never own the radio at once; this guards repeat rescans.
(:test)
function bleScannerOwnershipHasOneOwner(logger as Test.Logger) as Boolean {
    var held = BleSensorSelection.mActiveScanner;
    if (held != null) { BleSensorSelection.endScanner(held as Lang.Object); }
    var first = new BleScanFixture(0, "Di2", -40);
    var second = new BleScanFixture(1, "HRM", -40);
    Test.assert(BleSensorSelection.beginScanner(first));
    Test.assert(!BleSensorSelection.beginScanner(second));
    Test.assert(BleSensorSelection.ownsScanner(first));
    // A scanner that does not own the radio cannot release it.
    BleSensorSelection.endScanner(second);
    Test.assert(BleSensorSelection.ownsScanner(first));
    BleSensorSelection.endScanner(first);
    Test.assert(!BleSensorSelection.ownsScanner(first));
    Test.assert(BleSensorSelection.beginScanner(second));
    Test.assert(BleSensorSelection.beginScanner(second)); // Idempotent for the owner.
    BleSensorSelection.endScanner(second);
    return true;
}

// The scanner is created without starting it, so the refusal path runs before
// any native delegate or radio call.
(:test)
function bleSettingsScannerRefusesSecondScan(logger as Test.Logger) as Boolean {
    var holder = new BleScanFixture(2, "PM", -40);
    Test.assert(BleSensorSelection.beginScanner(holder));
    var scanner = new BleSensorSettingsScanner();
    scanner.start();
    Test.assert(!scanner.active);
    Test.assertEqual(scanner.error, "Another scan is running");
    Test.assert(BleSensorSelection.ownsScanner(holder));
    // A scanner that never started must not stop the scan that owns the radio.
    scanner.stop();
    Test.assert(BleSensorSelection.ownsScanner(holder));
    BleSensorSelection.endScanner(holder);
    return true;
}

