import Toybox.Sensor;
import Toybox.Test;
import Toybox.Lang;
import Toybox.BluetoothLowEnergy;

// Native pairing recreates SensorInfo. Only documented fields are required;
// app-defined keys in SensorInfo.data must not be needed to save the selection.
(:test)
function pairingHandlesNativeSelectionAndScanCompletion(logger as Test.Logger) as Boolean {
    var sensor = new Sensor.SensorInfo();
    sensor.technology = Sensor.SENSOR_TECHNOLOGY_BLE;
    sensor.type = Sensor.SENSOR_HEARTRATE;
    sensor.data = {};
    Test.assertEqual(SensorBatteryPairingInfo.slotForSensor(sensor), 1);

    sensor.technology = Sensor.SENSOR_TECHNOLOGY_BLE;
    sensor.type = Sensor.SENSOR_BIKEPOWER;
    sensor.data = null;
    Test.assertEqual(SensorBatteryPairingInfo.slotForSensor(sensor), 2);

    if (Sensor has :SENSOR_GENERIC) {
        sensor.technology = Sensor.SENSOR_TECHNOLOGY_BLE;
        sensor.type = Sensor.SENSOR_GENERIC;
        sensor.manufacturerId = 1098;
        sensor.data = {};
        Test.assertEqual(SensorBatteryPairingInfo.slotForSensor(sensor), 0);
        sensor.manufacturerId = 0;
        Test.assertEqual(SensorBatteryPairingInfo.slotForSensor(sensor), -1);
    }

    sensor.technology = Sensor.SENSOR_TECHNOLOGY_BLE;
    sensor.type = Sensor.SENSOR_BIKECADENCE;
    sensor.data = {};
    Test.assertEqual(SensorBatteryPairingInfo.slotForSensor(sensor), -1);
    sensor.type = Sensor.SENSOR_HEARTRATE;
    sensor.technology = Sensor.SENSOR_TECHNOLOGY_ANT;
    Test.assertEqual(SensorBatteryPairingInfo.slotForSensor(sensor), -1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("HRM-Pro Plus"), 1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("Garmin HRM 600"), 1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("ASSIOMA PRO MX"), 2);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("Favero sensor"), 2);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("unknown"), -1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName(null), -1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName(""), -1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("My Heart Rate Strap"), 1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("Polar H10 HR Strap"), 1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("heartrate"), 1);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("My aSsIoMa"), 2);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("Shimano Di2"), 0);
    Test.assertEqual(SensorBatteryPairingInfo.slotForAdvertisedName("unnameddi2"), 0);
    // Keep the scan open long enough to collect all supported categories.
    Test.assert(!SensorBatteryPairingInfo.scanComplete(2, 0));
    Test.assert(!SensorBatteryPairingInfo.scanComplete(0, 9000));
    Test.assert(SensorBatteryPairingInfo.scanComplete(0, 10000));
    return true;
}

// Replace native scan control and notifications only. These fixtures exercise
// scan batching and SensorInfo construction, not native ScanResult persistence.
(:test)
class PairingScanProbe extends SensorBatteryPairingDelegate {
    function initialize() { SensorBatteryPairingDelegate.initialize(); }
    var now = 100;
    var completions = 0;
    var stops = 0;
    var reports = [];
    var errors = 0;
    var failNextReport = false;
    protected function scanTime() as Number { return now; }
    protected function startBleScan() as Void {}
    protected function stopBleScan() as Void { stops++; }
    protected function notifyScanFinished() as Void { completions++; }
    protected function reportError(message as String) as Void { errors++; }
    protected function notifySensorFound(sensor as Sensor.SensorInfo) as Void {
        if (failNextReport) {
            failNextReport = false;
            throw new PairingFixtureFailure();
        }
        reports.add(sensor);
    }
    (:typecheck(false))
    function scan(results as Array) as Void {
        onPairingScanResults(new PairingScanIterator(results));
    }
}

(:test)
class PairingFixtureFailure extends Lang.Exception {
    function initialize() {
        Exception.initialize();
        mMessage = "Injected picker failure";
    }
}

(:test)
class PairingScanIterator {
    var values as Array;
    var index = 0;
    function initialize(results as Array) { values = results; }
    function next() {
        if (index >= values.size()) { return null; }
        var value = values[index];
        index++;
        return value;
    }
}

(:test)
class PairingAdvertisement {
    var identity;
    var label;
    var shimano;
    var nameFails = false;
    function initialize(id as Number, name as String?, di2 as Boolean) {
        identity = id;
        label = name;
        shimano = di2;
    }
    function getDeviceName() as String? {
        if (nameFails) { throw new PairingFixtureFailure(); }
        return label;
    }
    function getServiceUuids() { return new PairingScanIterator([]); }
    function getManufacturerSpecificData(id as Number) {
        return shimano && id == 1098 ? [0]b : null;
    }
    function isSameDevice(other) as Boolean { return identity == other.identity; }
}

(:test)
function pairingScansAllCategoriesAndDeduplicatesIdentities(logger as Test.Logger) as Boolean {
    if (!(Sensor has :SensorDelegate)) { return true; }
    var picker = new PairingScanProbe();
    Test.assert(picker.onScan());
    var unnamedDi2 = new PairingAdvertisement(1, null, true);
    var hrm = new PairingAdvertisement(2, "HRM-Pro Plus", false);
    picker.scan([new PairingAdvertisement(99, "Unrelated device", false), unnamedDi2, hrm,
        new PairingAdvertisement(3, "ASSIOMA", false), hrm,
        new PairingAdvertisement(4, "HRM-Pro Plus", false)]);
    Test.assertEqual(picker.reports.size(), 4);
    Test.assertEqual(picker.reports[0].name, "Di2 BLE name unavailable");
    Test.assertEqual(picker.reports[1].name, "HRM-Pro Plus");
    Test.assertEqual(picker.reports[2].name, "ASSIOMA");
    Test.assertEqual(picker.reports[1].type, Sensor.SENSOR_HEARTRATE);
    Test.assertEqual(picker.reports[2].type, Sensor.SENSOR_BIKEPOWER);
    Test.assert(picker.reports[2].partNumber != 0);
    Test.assertEqual(picker.completions, 0);
    picker.finishScan();
    return true;
}

(:test)
function pairingRetriesFailedNotificationAndToleratesMissingName(logger as Test.Logger) as Boolean {
    if (!(Sensor has :SensorDelegate)) { return true; }
    var picker = new PairingScanProbe();
    Test.assert(picker.onScan());
    picker.failNextReport = true;
    var hrm = new PairingAdvertisement(10, "HRM", false);
    var brokenName = new PairingAdvertisement(11, null, true);
    brokenName.nameFails = true;
    picker.scan([hrm, new PairingAdvertisement(12, "Favero", false), brokenName, hrm]);
    Test.assertEqual(picker.reports.size(), 3);
    Test.assertEqual(picker.reports[0].type, Sensor.SENSOR_BIKEPOWER);
    Test.assertEqual(picker.reports[1].name, "Di2 BLE name unavailable");
    Test.assertEqual(picker.reports[2].type, Sensor.SENSOR_HEARTRATE);
    picker.finishScan();
    return true;
}

(:test)
function pairingDeadlineStopsLateResultsAndCompletesOnce(logger as Test.Logger) as Boolean {
    if (!(Sensor has :SensorDelegate)) { return true; }
    var picker = new PairingScanProbe();
    Test.assert(picker.onScan());
    picker.now = 10099;
    picker.scan([new PairingAdvertisement(20, "HRM", false)]);
    Test.assertEqual(picker.completions, 0);
    picker.now = 10100;
    picker.scan([new PairingAdvertisement(21, "ASSIOMA", false)]);
    Test.assertEqual(picker.reports.size(), 1);
    Test.assertEqual(picker.completions, 1);
    picker.finishScan();
    picker.scan([new PairingAdvertisement(22, "Favero", false)]);
    Test.assertEqual(picker.completions, 1);
    Test.assertEqual(picker.stops, 1);
    Test.assertEqual(picker.reports.size(), 1);
    return true;
}

(:test)
function pairingRejectsNonNativeSelectionWithVisibleError(logger as Test.Logger) as Boolean {
    if (!(Sensor has :SensorDelegate)) { return true; }
    var picker = new PairingScanProbe();
    var sensor = new Sensor.SensorInfo();
    sensor.technology = Sensor.SENSOR_TECHNOLOGY_BLE;
    sensor.type = Sensor.SENSOR_HEARTRATE;
    sensor.data = null;
    Test.assert(!picker.onPair(sensor));
    sensor.data = { :bleScanResult => new PairingAdvertisement(30, "HRM", false) };
    Test.assert(!picker.onPair(sensor));
    Test.assertEqual(picker.errors, 2);
    return true;
}
