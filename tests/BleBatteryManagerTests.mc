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
    var attempts = 0;
    var lastName = "";
    var gone = false;
    var succeeds = false;
    var paired = null;
    var lastResult = null;
    var nativeSelection = false;
    protected function nativeSensorSelectionSupported() as Boolean { return nativeSelection; }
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
    function step(count as Number) as Void {
        for (var i = 0; i < count; i++) { computeTick(); }
    }
    (:typecheck(false))
    function scan(slot as Number, results as Array) as Void {
        onHrmPmScanResults(slot, new BleScanIterator(results));
    }
    function pair() as Void { processPendingPair(); }
    (:typecheck(false))
    function failedRead() as Void { onCharacteristicRead(null, BluetoothLowEnergy.STATUS_READ_FAIL, null); }
    (:typecheck(false))
    protected function isSignalTypeCandidate(slot as Number, result as BluetoothLowEnergy.ScanResult) as Boolean {
        return result.getCategory() == slot;
    }
    (:typecheck(false))
    protected function pairScanResult(result as BluetoothLowEnergy.ScanResult) as BluetoothLowEnergy.Device? {
        attempts++;
        lastResult = result;
        lastName = result.getDeviceName();
        if (gone) { throw new BleCandidateGone(); }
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

    (:typecheck(false))
    function selected(slot as Number, result) as Boolean {
        return matchesSelectedSensor(slot, result);
    }

    function fallback(slot as Number) as Boolean { return isFallbackAttempt(slot); }
    (:typecheck(false))
    function encryptionFailed(device) as Void { onEncryptionStatus(device, BluetoothLowEnergy.STATUS_ENCRYPTION_BOND_FAIL); }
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
    first.stop();

    BleManagerTestStore.preserveNextInitialize = true;
    var restarted = new BleManagerProbe(true, true, true);
    restarted.nativeSelection = true;
    Test.assert(restarted.selected(0, di2));
    Test.assert(restarted.selected(1, hrm));
    Test.assert(restarted.selected(2, pm));
    Test.assertEqual(restarted.getSelectedSensorName(1), "Garmin HRM");
    var fresh = new BleScanFixture(1, "Garmin HRM", -30);
    fresh.setIdentity(hrm.getIdentity());
    restarted.scan(1, [new BleScanFixture(1, "Nearby HRM", -5), fresh]);
    restarted.pair();
    Test.assert(restarted.lastResult == fresh);
    Test.assert(restarted.lastResult != hrm);
    restarted.stop();
    BleManagerTestStore.reset();
    return true;
}

(:test)
function bleSearchesHrmBeforePmAndDi2(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(true, true, true);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.stop();
    return true;
}

(:test)
function bleUsesOldSampleBudgets(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(true, true, true);
    mgr.step(44);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "H>P");
    mgr.step(3);
    Test.assertEqual(mgr.getPhaseString(), "PM");
    mgr.step(45);
    Test.assertEqual(mgr.getPhaseString(), "P>D");
    mgr.step(3);
    Test.assertEqual(mgr.getPhaseString(), "DI2");
    mgr.stop();
    return true;
}

// Only native BLE advertisements and pairing are replaced. Matching, selection,
// deferred handoff, timeout transitions and failure recovery run in the manager.
(:test)
class BleScanFixture {
    var category;
    var name;
    var rssi;
    var identity = 0;
    function initialize(slot as Number, label as String, strength as Number) {
        category = slot; name = label; rssi = strength;
    }
    function getCategory() as Number { return category; }
    function getDeviceName() as String { return name; }
    function getRssi() as Number { return rssi; }
    function setIdentity(value as Number) as Void { identity = value; }
    function getIdentity() as Number { return identity; }
    (:typecheck(false))
    function isSameDevice(other as BluetoothLowEnergy.ScanResult) as Boolean {
        if (other != null && other has :getIdentity && identity > 0 && other.getIdentity() > 0) {
            return identity == other.getIdentity();
        }
        return other != null && other.getDeviceName().equals(name);
    }
}

(:test)
function bleSettingsUpdateKeepsEnabledHrmAndAddsPm(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.configure(false, true, true);
    mgr.step(45);
    Test.assertEqual(mgr.getPhaseString(), "H>P");
    mgr.step(3);
    Test.assertEqual(mgr.getPhaseString(), "PM");
    mgr.stop();
    mgr.stop();
    return true;
}

(:test)
function bleDisablingCurrentSlotDropsPendingPair(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.scan(1, [new BleScanFixture(1, "Pending strap", -20)]);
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
    mgr.scan(1, [new BleScanFixture(1, "Nearby strap", -10), selected]);
    Test.assert(mgr.selected(1, selected));
    Test.assert(!mgr.selected(1, new BleScanFixture(1, "Nearby strap", -10)));
    mgr.pair();
    Test.assertEqual(mgr.lastName, "Preferred strap");
    mgr.stop();
    return true;
}

(:test)
function bleSelectedSensorFallsBackAfterOneSampleWindow(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.select(1, new BleScanFixture(1, "Preferred strap", -50), "Preferred strap");
    mgr.step(44);
    Test.assert(!mgr.fallback(1));
    mgr.step(1);
    Test.assert(mgr.fallback(1));
    mgr.step(2);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.step(44);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "H>P");
    mgr.stop();
    return true;
}

(:test)
function bleFailedBondCanKeepAnOpenReadPath(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    var selected = new BleScanFixture(1, "Secure strap", -40);
    mgr.select(1, selected, "Secure strap");
    mgr.succeeds = true;
    mgr.scan(1, [selected]);
    mgr.pair();
    mgr.connection(BluetoothLowEnergy.CONNECTION_STATE_CONNECTED);
    mgr.encryptionFailed(mgr.paired);
    Test.assert(!mgr.blocksUnsecuredSelection(1));
    mgr.stop();
    return true;
}

(:test)
function bleNativePickerRequiresSelectionAndNeverFallsBack(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.nativeSelection = true;
    mgr.step(100);
    Test.assertEqual(mgr.attempts, 0);
    Test.assertEqual(mgr.selectionPrompt(1), "Select BLE sensor");
    Test.assert(!mgr.fallback(1));
    mgr.stop();
    return true;
}

(:test)
function bleSelectedNativeSensorExpiresWithoutFallback(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.nativeSelection = true;
    mgr.select(1, new BleScanFixture(1, "Selected HRM", -50), "Selected HRM");
    mgr.step(46);
    Test.assert(!mgr.fallback(1));
    Test.assertEqual(mgr.selectionPrompt(1), "");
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
function bleHandlesFailedReadWithoutPayload(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.failedRead();
    mgr.stop();
    return true;
}

(:test)
class BleCandidateGone extends Lang.Exception {
    function initialize() {
        Exception.initialize();
        mMessage = "Candidate disappeared";
    }
}

(:test)
class BleTestDevice {
    var name;
    function initialize(label as String) { name = label; }
    function getName() as String { return name; }
    function getService(uuid) { return null; }
}

(:test)
function bleImmediatelySelectsGroupIdBeforeSignal(logger as Test.Logger) as Boolean {
    for (var slot = 1; slot <= 2; slot++) {
        var mgr = new BleManagerProbe(false, slot == 1, slot == 2);
        mgr.addCandidateId(slot, 11111);
        mgr.addCandidateId(slot, 22222);
        mgr.setLiveAntTarget(slot, 11111);
        mgr.scan(slot, [new BleScanFixture(3 - slot, "Wrong category 11111", -10),
            new BleScanFixture(slot, "Unmatched", -20),
            new BleScanFixture(slot, "Sensor 22222", -80)]);
        Test.assertEqual(mgr.getScanCandidateDebug(slot), "Sensor 22222 ID");
        Test.assertEqual(mgr.attempts, 0);
        mgr.pair();
        Test.assertEqual(mgr.attempts, 1);
        Test.assertEqual(mgr.lastName, "Sensor 22222");
        Test.assertEqual(mgr.getDevStateString(slot), "DISC");
        Test.assertEqual(mgr.getErrorMsg(), "pair:no device");
        mgr.stop();
    }
    return true;
}

(:test)
function bleImmediatelyFallsBackToStrongestService(logger as Test.Logger) as Boolean {
    for (var slot = 1; slot <= 2; slot++) {
        var mgr = new BleManagerProbe(false, slot == 1, slot == 2);
        mgr.addCandidateId(slot, 12345);
        mgr.scan(slot, [new BleScanFixture(slot, "Weak", -80),
            new BleScanFixture(3 - slot, "Other category", -10),
            new BleScanFixture(slot, "", -30)]);
        Test.assertEqual(mgr.getScanCandidateDebug(slot), "(unnamed) RSSI");
        mgr.pair();
        Test.assertEqual(mgr.attempts, 1);
        Test.assertEqual(mgr.lastName, "");
        mgr.stop();
    }
    return true;
}

(:test)
function bleRetriesDisappearedCandidateWithFreshResult(logger as Test.Logger) as Boolean {
    for (var slot = 1; slot <= 2; slot++) {
        var mgr = new BleManagerProbe(false, slot == 1, slot == 2);
        mgr.gone = true;
        mgr.scan(slot, [new BleScanFixture(slot, "Sensor 12345", -40)]);
        mgr.pair();
        Test.assertEqual(mgr.getDevStateString(slot), "DISC");
        Test.assertEqual(mgr.getErrorMsg(), "pair:Candidate disappeared");
        mgr.pair();
        Test.assertEqual(mgr.attempts, 1);
        mgr.gone = false;
        mgr.scan(slot, [new BleScanFixture(slot, "Fresh sensor", -50)]);
        mgr.pair();
        Test.assertEqual(mgr.attempts, 2);
        Test.assertEqual(mgr.lastName, "Fresh sensor");
        mgr.stop();
    }
    return true;
}

(:test)
function bleDisconnectDuringPairingAllowsAnotherAttempt(logger as Test.Logger) as Boolean {
    for (var slot = 1; slot <= 2; slot++) {
        var mgr = new BleManagerProbe(false, slot == 1, slot == 2);
        mgr.succeeds = true;
        mgr.scan(slot, [new BleScanFixture(slot, "Sensor", -40)]);
        mgr.pair();
        Test.assertEqual(mgr.getDevStateString(slot), "PAIR");
        mgr.connection(BluetoothLowEnergy.CONNECTION_STATE_DISCONNECTED);
        Test.assertEqual(mgr.getDevStateString(slot), "DISC");
        mgr.scan(slot, [new BleScanFixture(slot, "Fresh sensor", -50)]);
        mgr.pair();
        Test.assertEqual(mgr.attempts, 2);
        Test.assertEqual(mgr.lastName, "Fresh sensor");
        mgr.stop();
    }
    return true;
}

(:test)
function bleSuccessfulConnectionClearsPreviousPairError(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.gone = true;
    mgr.scan(1, [new BleScanFixture(1, "Sensor", -40)]);
    mgr.pair();
    mgr.gone = false;
    mgr.succeeds = true;
    mgr.scan(1, [new BleScanFixture(1, "Sensor", -40)]);
    mgr.pair();
    mgr.connection(BluetoothLowEnergy.CONNECTION_STATE_CONNECTED);
    Test.assertEqual(mgr.getErrorMsg(), "");
    mgr.stop();
    return true;
}

(:test)
function bleActiveIdWinsWithinFreshBatch(logger as Test.Logger) as Boolean {
    for (var slot = 1; slot <= 2; slot++) {
        var mgr = new BleManagerProbe(false, slot == 1, slot == 2);
        mgr.addCandidateId(slot, 22222);
        mgr.setLiveAntTarget(slot, 11111);
        mgr.scan(slot, [new BleScanFixture(slot, "Other 22222", -20),
            new BleScanFixture(slot, "Active 11111", -80)]);
        mgr.pair();
        Test.assertEqual(mgr.lastName, "Active 11111");
        mgr.stop();
    }
    return true;
}

(:test)
function bleRefreshesPendingResultFromLatestBatch(logger as Test.Logger) as Boolean {
    for (var slot = 1; slot <= 2; slot++) {
        var mgr = new BleManagerProbe(false, slot == 1, slot == 2);
        mgr.scan(slot, [new BleScanFixture(slot, "Earlier", -20)]);
        mgr.scan(slot, [new BleScanFixture(slot, "Latest weak", -80),
            new BleScanFixture(slot, "Latest winner", -50)]);
        mgr.pair();
        Test.assertEqual(mgr.lastName, "Latest winner");
        Test.assertEqual(mgr.attempts, 1);
        mgr.stop();
    }
    return true;
}

(:test)
function bleScanStopDiscardsPendingNativeResult(logger as Test.Logger) as Boolean {
    var mgr = new BleManagerProbe(false, true, false);
    mgr.scan(1, [new BleScanFixture(1, "Sensor", -20)]);
    mgr.onScanStateChange(BluetoothLowEnergy.SCAN_STATE_OFF, BluetoothLowEnergy.STATUS_SUCCESS);
    mgr.pair();
    Test.assertEqual(mgr.attempts, 0);
    mgr.stop();
    return true;
}
