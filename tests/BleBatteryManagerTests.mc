import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Test;

// Shared across manager instances to simulate Application Storage. This tests
// manager handoff/reload logic; Garmin's ScanResult serialization still needs
// native integration verification.
module BleManagerTestStore {
    var records as Array<Lang.Dictionary?> = [null, null, null] as Array<Lang.Dictionary?>;
    var preserveNextInitialize = false;
    function reset() as Void { records = [null, null, null] as Array<Lang.Dictionary?>; }
}

(:test)
class BleManagerProbe extends BleBatteryManager {
    function initialize(di2 as Boolean, hrm as Boolean, pm as Boolean) {
        if (BleManagerTestStore.preserveNextInitialize) {
            BleManagerTestStore.preserveNextInitialize = false;
        } else {
            BleManagerTestStore.reset();
        }
        BleBatteryManager.initialize(di2, hrm, pm);
    }
    // The fixtures exercise manager state transitions without registering
    // native GATT profiles in the simulator's app bootstrap.
    function start() as Void {}
    // Do not touch the simulator's process-wide BLE delegate/scan state from
    // fixture teardown. Test cases replace scanning and pairing above; calling
    // the production stop() here can crash the native simulator rather than
    // produce a Monkey C test failure.
    function stop() as Void {}
    protected function setRadioScanState(state as BluetoothLowEnergy.ScanState) as Void {}
    var attempts = 0;
    var lastName = "";
    var succeeds = false;
    var paired = null;
    var lastResult = null;
    (:typecheck(false))
    protected function loadSelectionRecord(slot as Number) as Lang.Dictionary? {
        return BleManagerTestStore.records[slot];
    }
    (:typecheck(false))
    protected function saveSelectionRecord(slot as Number, result as BluetoothLowEnergy.ScanResult,
            name as String, security as Number) as Boolean {
        BleManagerTestStore.records[slot] = {
            "version" => 2, "result" => result, "name" => name, "security" => security
        };
        return true;
    }
    (:typecheck(false))
    protected function updateSelectionSecurity(slot as Number, security as Number) as Boolean {
        var record = BleManagerTestStore.records[slot];
        if (record == null) { return false; }
        record["security"] = security;
        return true;
    }
    function clearSelectionRecord(slot as Number) as Boolean {
        BleManagerTestStore.records[slot] = null;
        return true;
    }
    // Sensors seen by the last scan keep advertising; outside the presence window they
    // feed the live scan a sample pairs from. Null stops the advertising.
    var liveResults as Array? = null;
    (:typecheck(false))
    function step(count as Number) as Void {
        for (var i = 0; i < count; i++) {
            computeTick();
            if (liveResults != null && !getPhaseString().equals("FIND")) {
                recordPresence(new BleScanIterator(liveResults));
            }
        }
    }
    (:typecheck(false))
    function scan(slot as Number, results as Array) as Void {
        liveResults = results;
        recordPresence(new BleScanIterator(results));
    }
    function pair() as Void { processPendingPair(); }
    (:typecheck(false))
    protected function pairScanResult(result as BluetoothLowEnergy.ScanResult) as BluetoothLowEnergy.Device? {
        attempts++;
        lastResult = result;
        lastName = result.getDeviceName();
        if (!succeeds) { return null; }
        paired = new BleTestDevice(lastName);
        return paired;
    }
    (:typecheck(false))
    function connection(state as BluetoothLowEnergy.ConnectionState) as Void {
        onConnectedStateChanged(paired, state);
    }

    (:typecheck(false))
    function select(slot as Number, result, label as String) as Void {
        setSelectedSensor(slot, result, label);
    }

    function markSelectionOpen(slot as Number) as Void {
        updateSelectionSecurity(slot, BleBatteryStorage.SECURITY_OPEN);
    }

    (:typecheck(false))
    function selected(slot as Number, result) as Boolean {
        return matchesSelectedSensor(slot, result);
    }

    (:typecheck(false))
    function encryptionFailed(device) as Void {
        // Encryption callback statuses arrived after API 3.3.0. Keep the
        // fixture loadable on older targets such as Edge 530.
        if (BluetoothLowEnergy has :STATUS_ENCRYPTION_BOND_FAIL) {
            onEncryptionStatus(device, BluetoothLowEnergy.STATUS_ENCRYPTION_BOND_FAIL);
        }
    }
    function blocksUnsecuredSelection(slot as Number) as Boolean { return rejectsSelectedFallback(slot); }
    function selectionPrompt(slot as Number) as String { return getSelectionPrompt(slot); }

}

(:test)
function bleSelectionsReloadAcrossManagerInstances(logger as Test.Logger) as Boolean {
    BleManagerTestStore.reset();
    var di2 = new BleScanFixture(0, "Shimano", -40);
    var hrm = new BleScanFixture(1, "Garmin HRM", -40);
    var pm = new BleScanFixture(2, "Assioma", -40);
    var first = new BleManagerProbe(true, true, true);
    first.select(0, di2, "Shimano");
    first.select(1, hrm, "Garmin HRM");
    first.select(2, pm, "Assioma");
    // This test validates persistence and fresh-identity matching; enrollment
    // and bond behavior have dedicated tests and must not call native BLE here.
    first.markSelectionOpen(1);
    first.stop();

    BleManagerTestStore.preserveNextInitialize = true;
    var restarted = new BleManagerProbe(true, true, true);
    Test.assert(restarted.selected(0, di2));
    Test.assert(restarted.selected(1, hrm));
    Test.assert(restarted.selected(2, pm));
    Test.assertEqual(restarted.getSelectedSensorName(1), "Garmin HRM");
    var fresh = new BleScanFixture(1, "Garmin HRM", -30);
    fresh.setIdentity(hrm.getIdentity());
    restarted.step(1); // Starts the shared presence scan for all three selections.
    restarted.scan(1, [new BleScanFixture(1, "Nearby HRM", -5), fresh]);
    restarted.step(10); // Window ends; HRM was seen, PM/Di2 are marked not advertising.
    restarted.step(1); // HRM's own scan session sees the fresh advertisement again.
    restarted.pair();
    Test.assert(restarted.lastResult == fresh);
    Test.assert(restarted.lastResult != hrm);
    restarted.stop();
    BleManagerTestStore.reset();
    return true;
}

(:test)
function bleSelectionSavedWhileSettingsPausedIsPickedUpOnResume(logger as Test.Logger) as Boolean {
    // The activity field may still hold the scan marker from an earlier test.
    BleSensorSelection.setScanActive(false);
    var mgr = new BleManagerProbe(false, true, false);
    mgr.pauseForSettingsScan();
    Test.assertEqual(mgr.getSelectedSensorName(1), "Unnamed HRM");
    // The settings scanner saved an HRM while the manager was paused.
    BleManagerTestStore.records[1] = {
        "version" => 2, "result" => new BleScanFixture(1, "Garmin HRM", -40),
        "name" => "Garmin HRM", "security" => BleBatteryStorage.SECURITY_OPEN
    };
    // The view's resume callback synchronizes the selection made in settings.
    mgr.settingsSelectionChanged();
    Test.assertEqual(mgr.getSelectedSensorName(1), "Garmin HRM");
    // The next activity tick schedules it without any manual refresh.
    mgr.step(1);
    Test.assertEqual(mgr.getSampleStatus(1), "Queued");
    Test.assertEqual(mgr.attempts, 0);
    mgr.stop();
    return true;
}

(:test)
function antLinkMatchesRegisteredDeviceNumberOnly(logger as Test.Logger) as Boolean {
    Test.assert(AntSensorIdentity.matchesRegisteredDevice(48192, 48192));
    Test.assert(!AntSensorIdentity.matchesRegisteredDevice(48192, 127));
    Test.assert(!AntSensorIdentity.matchesRegisteredDevice(0, 127));
    Test.assert(!AntSensorIdentity.matchesRegisteredDevice(48192, 0));
    return true;
}

// Only native BLE advertisements and pairing are replaced. Matching and
// selected-device state transitions remain under test in the manager.
(:test)
module BleScanFixtureIds {
    var nextId = 1;
    function next() as Number {
        var result = nextId;
        nextId++;
        return result;
    }
}

(:test)
class BleScanFixture {
    var name;
    var rssi;
    var identity as Number;
    var services = [] as Array;
    function initialize(slot as Number, label as String, strength as Number) {
        name = label; rssi = strength;
        identity = BleScanFixtureIds.next();
    }
    function getDeviceName() as String { return name; }
    function getRssi() as Number { return rssi; }
    function getAppearance() as Number { return 0; }
    function getRawData() as Lang.ByteArray { return []b; }
    function setIdentity(value as Number) as Void { identity = value; }
    function getIdentity() as Number { return identity; }
    // Service UUIDs gate the name-based identity repair; strings compare like Uuids.
    function setServices(values as Array) as Void { services = values; }
    function getServiceUuids() as BleScanIterator { return new BleScanIterator(services); }
    (:typecheck(false))
    function isSameDevice(other as BluetoothLowEnergy.ScanResult) as Boolean {
        return other != null && other has :getIdentity && identity == other.getIdentity();
    }
}

(:test)
function bleDisablingCurrentSlotDropsPendingPair(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    var selected = new BleScanFixture(1, "Pending strap", -20);
    mgr.select(1, selected, "Pending strap");
    mgr.scan(1, [selected]);
    mgr.configure(false, false, true);
    mgr.pair();
    Test.assertEqual(mgr.attempts, 0);
    mgr.stop();
    return true;
}

(:test)
function bleSelectedIdentityDisambiguatesDuplicateNames(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    var selected = new BleScanFixture(1, "Same name", -40);
    selected.setIdentity(1001);
    var differentDevice = new BleScanFixture(1, "Same name", -20);
    differentDevice.setIdentity(1002);
    mgr.select(1, selected, "Same name");
    Test.assert(mgr.selected(1, selected));
    Test.assert(!mgr.selected(1, differentDevice));
    mgr.stop();
    return true;
}

(:test)
function bleSelectedSensorWinsAndDoesNotAcceptAnotherAdvertisement(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    var selected = new BleScanFixture(1, "Preferred strap", -80);
    mgr.select(1, selected, "Preferred strap");
    mgr.markSelectionOpen(1);
    mgr.step(1);
    mgr.scan(1, [new BleScanFixture(1, "Nearby strap", -10), selected]);
    Test.assert(mgr.selected(1, selected));
    Test.assert(!mgr.selected(1, new BleScanFixture(1, "Nearby strap", -10)));
    mgr.step(1); // Every due sensor was seen, so the attempt starts without waiting.
    mgr.step(1); // The attempt's own scan session sees the strap again.
    mgr.pair();
    Test.assertEqual(mgr.lastName, "Preferred strap");
    mgr.stop();
    return true;
}

(:test)
function selectedHrmThatIsNotAdvertisingIsNeverPaired(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    var selected = new BleScanFixture(1, "Preferred strap", -50);
    mgr.select(1, selected, "Preferred strap");
    mgr.step(100);
    Test.assert(mgr.selected(1, selected));
    Test.assertEqual(mgr.attempts, 0);
    Test.assert(mgr.getSampleStatus(1).find("BLE profile unavailable") != null);
    mgr.stop();
    return true;
}

(:test)
function bleFailedBondCanKeepAnOpenReadPath(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    var selected = new BleScanFixture(1, "Secure strap", -40);
    mgr.select(1, selected, "Secure strap");
    mgr.succeeds = true;
    mgr.step(1);
    mgr.scan(1, [selected]);
    mgr.step(1);
    mgr.pair();
    mgr.connection(BluetoothLowEnergy.CONNECTION_STATE_CONNECTED);
    mgr.encryptionFailed(mgr.paired);
    Test.assert(!mgr.blocksUnsecuredSelection(1));
    mgr.stop();
    return true;
}

// HR straps were read without bonding in 1.4.0; asking them to bond can drop the link.
(:test)
function bleHrmPairsWithoutBonding(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    var strap = new BleScanFixture(1, "HRM-Pro", -40);
    mgr.select(1, strap, "HRM-Pro");
    Test.assertEqual(BleManagerTestStore.records[1]["security"], BleBatteryStorage.SECURITY_NEW_SELECTION);
    mgr.succeeds = true;
    mgr.step(1);
    mgr.scan(1, [strap]);
    mgr.step(2);
    mgr.pair();
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(BleManagerTestStore.records[1]["security"], BleBatteryStorage.SECURITY_OPEN);
    mgr.stop();
    return true;
}

(:test)
function bleOnWatchSelectorRequiresSelection(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.step(100);
    Test.assertEqual(mgr.attempts, 0);
    Test.assertEqual(mgr.selectionPrompt(1), "Select BLE sensor");
    mgr.stop();
    return true;
}

(:test)
class BleScanIterator {
    var results as Array;
    var index as Number = 0;
    function initialize(values as Array) { results = values; }
    function next() {
        if (index >= results.size()) { return null; }
        var result = results[index];
        index++;
        return result;
    }
}

(:test)
class BleTestDevice {
    var name;
    function initialize(label as String) { name = label; }
    function getName() as String { return name; }
    function isConnected() as Boolean { return false; }
    function getService(uuid) { return null; }
}

(:test)
function manualRefreshAcknowledgesEligibilityAndDuplicates(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(true, true, false);
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.NO_SELECTION);
    mgr.select(1, new BleScanFixture(1, "HRM", -40), "HRM");
    mgr.pauseForSettingsScan();
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.ALREADY_QUEUED);
    mgr.settingsSelectionChanged();
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.ALREADY_QUEUED);
    Test.assertEqual(mgr.attempts, 0);
    mgr.select(2, new BleScanFixture(2, "PM", -40), "PM");
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.DISABLED);
    BleManagerTestStore.records[1]["security"] = BleBatteryStorage.SECURITY_BLOCKED;
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.BLOCKED);
    Test.assertEqual(mgr.refreshSelectedSensor(-1), BatteryRefreshResult.UNAVAILABLE);
    mgr.stop();
    return true;
}

(:test)
function manualRefreshAllSynchronizesAndPreservesSelections(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(true, true, true);
    mgr.pauseForSettingsScan();
    // Simulate the settings screen saving a selection after manager creation.
    var hrm = new BleScanFixture(1, "HRM", -40);
    var pm = new BleScanFixture(2, "PM", -40);
    BleManagerTestStore.records[1] = { "version" => 2, "result" => hrm,
        "name" => "HRM", "security" => BleBatteryStorage.SECURITY_OPEN };
    BleManagerTestStore.records[2] = { "version" => 2, "result" => pm,
        "name" => "PM", "security" => BleBatteryStorage.SECURITY_BONDED };
    var counts = mgr.refreshAllSelectedSensors();
    Test.assertEqual(counts[BatteryRefreshResult.QUEUED], 2);
    Test.assertEqual(counts[BatteryRefreshResult.NO_SELECTION], 1);
    counts = mgr.refreshAllSelectedSensors();
    Test.assertEqual(counts[BatteryRefreshResult.ALREADY_QUEUED], 2);
    Test.assertEqual(counts[BatteryRefreshResult.QUEUED], 0);
    Test.assertEqual(mgr.attempts, 0);
    Test.assert(mgr.selected(1, hrm));
    Test.assert(mgr.selected(2, pm));
    Test.assertEqual(BleManagerTestStore.records[1]["security"], BleBatteryStorage.SECURITY_OPEN);
    Test.assertEqual(BleManagerTestStore.records[2]["security"], BleBatteryStorage.SECURITY_BONDED);
    mgr.stop();
    return true;
}

(:test)
function manualRefreshKeepsActiveDeadline(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, false, false);
    mgr.select(1, new BleScanFixture(1, "HRM", -40), "HRM");
    mgr.configure(false, true, false);
    // Keep enrollment out of this scheduling test; bonding has separate coverage.
    mgr.markSelectionOpen(1);
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.QUEUED);
    mgr.step(1); // Presence scan starts at tick 1.
    mgr.scan(1, [BleManagerTestStore.records[1]["result"]]);
    mgr.step(1); // HRM was seen; its sample starts at tick 2.
    mgr.step(38);
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.RUNNING);
    // The repeated request must not move the deadline: elapsed 44 remains
    // active and elapsed 45 enters the settling phase.
    mgr.step(6);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    Test.assert(mgr.getBleOverview().find("44/45") != null);
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "SETTLE");
    mgr.stop();
    return true;
}

(:test)
function manualRefreshFeedbackHandlesUnavailableAndPartialResults(logger as Test.Logger) as Boolean {
    Test.assertEqual(BatteryRefreshFeedback.single(BatteryRefreshResult.NO_SELECTION), "Select a BLE sensor first");
    Test.assertEqual(BatteryRefreshFeedback.all(BatteryRefreshResult.unavailableCounts()), "Open the activity field first");
    var counts = BatteryRefreshResult.emptyCounts();
    counts[BatteryRefreshResult.QUEUED] = 2;
    counts[BatteryRefreshResult.NO_SELECTION] = 1;
    Test.assertEqual(BatteryRefreshFeedback.all(counts), "2 queued, 1 skipped — Return to activity");
    return true;
}
