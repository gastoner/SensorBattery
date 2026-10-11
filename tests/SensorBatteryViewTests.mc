import Toybox.Activity;
import Toybox.AntPlus;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.Test;

(:test)
class RegisteredSensorFixture {
    var name as String;
    var type as Sensor.SensorType;
    var enabled as Boolean = true;
    var data as Dictionary;
    function initialize(sensorType as Sensor.SensorType, label as String, id as Number) {
        type = sensorType;
        name = label;
        data = { :antSerialNumber => id };
    }
}

(:test)
class IdentityFeedViewProbe extends SensorBatteryView {
    function initialize(slot as Number) {
        SensorBatteryView.initialize();
        mBleMgr = new BleManagerProbe(false, slot == 1, slot == 2);
    }

    // Avoid opening native ANT channels or changing persistent settings in tests.
    public function loadSettings() as Void {}

    (:typecheck(false))
    protected function registeredSensors(sensorType as Sensor.SensorType) as Sensor.SensorInfoIterator {
        if (sensorType == Sensor.SENSOR_HEARTRATE) {
            return new BleScanIterator([
                new RegisteredSensorFixture(sensorType, "My strap", 12345)
            ]);
        }
        return new BleScanIterator([
            new RegisteredSensorFixture(sensorType, "My power meter", 23456)
        ]);
    }

    function manager() as BleManagerProbe { return mBleMgr as BleManagerProbe; }
}

(:test)
class BatteryColorProbe extends SensorBatteryView {
    function initialize() { SensorBatteryView.initialize(); }
    public function loadSettings() as Void {}
    function colorForPercent(pct as Number or Float) as Graphics.ColorValue { return percentToColor(pct); }
    function colorForStatus(status as AntPlus.BatteryStatusValue) as Graphics.ColorValue {
        return batteryStatusToColor(status);
    }
    function percentForStatus(status as AntPlus.BatteryStatusValue) as Number {
        return batteryStatusToPercent(status);
    }
}

(:test)
function batteryColorUsesCommonPercentBands(logger as Test.Logger) as Boolean {
    var view = new BatteryColorProbe();
    Test.assertEqual(view.colorForPercent(-1.0f), Graphics.COLOR_LT_GRAY);
    Test.assertEqual(view.colorForPercent(0.0f), Graphics.COLOR_RED);
    Test.assertEqual(view.colorForPercent(24.9f), Graphics.COLOR_RED);
    Test.assertEqual(view.colorForPercent(25.0f), Graphics.COLOR_ORANGE);
    Test.assertEqual(view.colorForPercent(49.9f), Graphics.COLOR_ORANGE);
    Test.assertEqual(view.colorForPercent(50.0f), Graphics.COLOR_DK_GREEN);
    Test.assertEqual(view.colorForPercent(73.0f), Graphics.COLOR_DK_GREEN);
    Test.assertEqual(view.colorForPercent(100.0f), Graphics.COLOR_DK_GREEN);
    Test.assertEqual(view.colorForPercent(-1), Graphics.COLOR_LT_GRAY);
    Test.assertEqual(view.colorForPercent(0), Graphics.COLOR_RED);
    Test.assertEqual(view.colorForPercent(24), Graphics.COLOR_RED);
    Test.assertEqual(view.colorForPercent(25), Graphics.COLOR_ORANGE);
    Test.assertEqual(view.colorForPercent(49), Graphics.COLOR_ORANGE);
    Test.assertEqual(view.colorForPercent(50), Graphics.COLOR_DK_GREEN);

    var statuses = [
        AntPlus.BATT_STATUS_INVALID,
        AntPlus.BATT_STATUS_CRITICAL,
        AntPlus.BATT_STATUS_LOW,
        AntPlus.BATT_STATUS_OK,
        AntPlus.BATT_STATUS_GOOD,
        AntPlus.BATT_STATUS_NEW
    ] as Array<AntPlus.BatteryStatusValue>;
    for (var i = 0; i < statuses.size(); i++) {
        var status = statuses[i];
        Test.assertEqual(view.colorForStatus(status), view.colorForPercent(view.percentForStatus(status)));
    }
    return true;
}

(:test)
class ViewLabelManager extends BleBatteryManager {
    function initialize() { BleBatteryManager.initialize(false, false, false); }
    function getSelectionPrompt(slot as Number) as String { return "Select BLE sensor"; }
    function getGarminNamesDebug(slot as Number) as String { return "ANT sensor"; }
    function hasSelectedSensor(slot as Number) as Boolean { return slot == 2; }
    function getSelectedSensorName(slot as Number) as String { return slot == 2 ? "Assioma BLE" : ""; }
    function getObservedBleSerial(slot as Number) as String { return slot == 2 ? "BLE-42" : ""; }
}

(:test)
class SensorLabelViewProbe extends SensorBatteryView {
    function initialize() {
        SensorBatteryView.initialize();
        mBleMgr = new ViewLabelManager();
    }
    function selectionPrompt(category as String, slot as Number) as String {
        return categorySelectionPrompt(category, slot);
    }
    function debugSuffix(slot as Number, attemptedName as String) as String {
        return formatBleDebugSuffix(slot, attemptedName);
    }
}

(:test)
function bleSelectionNameAppearsUnderAntLabelWithAttemptAndSerial(logger as Test.Logger) as Boolean {
    var view = new SensorLabelViewProbe();
    Test.assertEqual(view.selectionPrompt("HRM", 1), "HRM: Select BLE sensor");
    Test.assertEqual(view.selectionPrompt("PM", 2), "PM: Select BLE sensor");
    Test.assertEqual(view.selectionPrompt("Di2", 0), "Di2: Select BLE sensor");

    var suffix = view.debugSuffix(2, "Assioma current attempt");
    Test.assert(suffix.find("A:ANT sensor|Assioma BLE") != null);
    Test.assert(suffix.find("SEL:") == null);
    Test.assert(suffix.find("P:Assioma current attempt") != null);
    Test.assert(suffix.find("SN:BLE-42") != null);
    Test.assert(suffix.find("P:BLE-42") == null);
    Test.assert(suffix.find("SN:Assioma current attempt") == null);
    return true;
}

// Exercise the complete compute -> registry -> candidate feed. Calling the
// manager alone misses the large caller frame responsible for the Edge 530 crash.
(:test)
function viewFeedsHrmAndPmIdsDuringCompute(logger as Test.Logger) as Boolean {
    for (var slot = 1; slot <= 2; slot++) {
        var view = new IdentityFeedViewProbe(slot);
        view.compute(Activity.getActivityInfo());
        var mgr = view.manager();
        Test.assert(mgr.getAntMatchDebug(1).find("12345") != null);
        Test.assert(mgr.getAntMatchDebug(2).find("23456") != null);
        var matchingName = slot == 1 ? "HRM 12345" : "PM 23456";
        mgr.scan(slot, [new BleScanFixture(slot, "Nearby sensor", -20),
            new BleScanFixture(slot, matchingName, -80)]);
        mgr.pair();
        Test.assertEqual(mgr.lastName, matchingName);
        mgr.stop();
    }
    return true;
}
