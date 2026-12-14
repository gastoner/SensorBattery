import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Test;

// Shared fake records exercise restart handoff, not Garmin ScanResult serialization.
(:test)
module BleQueueTestLinks {
    var records as Array<Lang.Dictionary?> = [null, null, null] as Array<Lang.Dictionary?>;
    function reset() as Void { records = [null, null, null] as Array<Lang.Dictionary?>; }
}

(:test)
class BleQueueProbe extends BleManagerProbe {
    function initialize(preserve as Boolean) {
        if (preserve) { BleManagerTestStore.preserveNextInitialize = true; }
        else { BleQueueTestLinks.reset(); }
        BleManagerProbe.initialize(true, true, true);
    }
    protected function loadAssociationRecord(slot as Number) as Lang.Dictionary? {
        if (associationLoadFails) { throw new Lang.Exception(); }
        return BleQueueTestLinks.records[slot];
    }
    (:typecheck(false))
    protected function associationMatchesSelection(slot as Number, record as Lang.Dictionary?) as Boolean {
        return record != null && record["bleResult"] != null &&
            matchesSelectedSensor(slot, record["bleResult"]);
    }
    var associationLoadFails = false;
    function evaluate() as Void {
        syncActivityPreferences();
        updateAutomaticEligibility();
    }
    function battery(slot as Number, pct as Number) as Void {
        var bytes = [0]b;
        bytes[0] = pct;
        processBatteryValue(slot, bytes);
    }
    function next(excludeMask as Number) as Number { return nextQueuedSlot(excludeMask); }
    // Delivers the connect callback for the attempt in progress with the given device handle.
    (:typecheck(false))
    function connectedAs(device) as Void {
        mProfileRegistered = true;
        onConnectedStateChanged(device, BluetoothLowEnergy.CONNECTION_STATE_CONNECTED);
        mProfileRegistered = false;
    }
    // Delivers the asynchronous radio-off callback that follows the end of a presence scan.
    function radioStopped() as Void {
        mProfileRegistered = true;
        onScanStateChange(BluetoothLowEnergy.SCAN_STATE_OFF, BluetoothLowEnergy.STATUS_SUCCESS);
        mProfileRegistered = false;
    }
    // Stands in for subscribeToServices(), which trusts the selected peripheral on connect.
    function trust(slot as Number) as Void { markIdentityTrusted(slot); }
    function eligible(slot as Number) as Boolean { return automaticEligible(slot); }
    // Simulates the seeded selections advertising during the current presence scan.
    (:typecheck(false))
    function see(slots as Array<Number>) as Void {
        var results = [];
        for (var i = 0; i < slots.size(); i++) { results.add(BleManagerTestStore.records[slots[i]]["result"]); }
        liveResults = results;
        recordPresence(new BleScanIterator(results));
    }
    // Advertises results that do not come from the stored selections.
    (:typecheck(false))
    function advertise(results as Array) as Void {
        liveResults = results;
        recordPresence(new BleScanIterator(results));
    }
    // Presence scan at the next tick, the given sensors advertise, the first attempt starts
    // and its own live scan queues the pair for the next tick. Due sensors that were not
    // seen make the presence scan wait out its 10-tick window.
    function present(slots as Array<Number>) as Void {
        step(1);
        see(slots);
        step(1);
        if (getPhaseString().equals("FIND")) { step(9); }
        step(1);
    }
    (:typecheck(false))
    function seed(slot as Number, label as String, antId as Number) as Void {
        var result = new BleScanFixture(slot, label, -40);
        BleManagerTestStore.records[slot] = {
            "version" => 2, "result" => result, "name" => label,
            "security" => BleBatteryStorage.SECURITY_OPEN
        };
        if (antId > 0) {
            BleQueueTestLinks.records[slot] = {
                "version" => 1, "antSerial" => antId, "name" => "Linked " + label,
                "bleResult" => result, "manufacturerId" => 0
            };
        }
        syncActivityPreferences();
    }
}

// Simulates Edge firmware where a persisted ScanResult no longer compares equal
// after deserialization while the stored name, serial and security stay intact.
(:test)
class LossyQueueProbe extends BleQueueProbe {
    var lossy as Boolean = false;
    function initialize(preserve as Boolean) {
        BleQueueProbe.initialize(preserve);
    }
    (:typecheck(false))
    protected function loadSelectionRecord(slot as Number) as Lang.Dictionary? {
        var record = BleManagerTestStore.records[slot];
        if (!lossy || record == null) { return record; }
        return {
            "version" => record["version"],
            "result" => new BleScanFixture(slot, record["name"] as Lang.String, -40),
            "name" => record["name"],
            "security" => record["security"],
            "bleSerial" => record["bleSerial"]
        };
    }
}

// A repair that cannot be persisted must stay a miss; otherwise the phantom
// "seen" result is dropped again when pairing re-checks the stored identity.
(:test)
class UnpersistableQueueProbe extends BleQueueProbe {
    function initialize(preserve as Boolean) {
        BleQueueProbe.initialize(preserve);
    }
    (:typecheck(false))
    protected function saveSelectionRecord(slot as Number, result as BluetoothLowEnergy.ScanResult,
            name as String, security as Number) as Boolean {
        return false;
    }
}

(:test)
function bleQueueManualRequestsKeepArrivalOrder(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "Di2", 100);
    mgr.seed(1, "HRM", 101);
    mgr.seed(2, "PM", 102);
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.refreshSelectedSensor(0), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.next(0), 2);
    Test.assertEqual(mgr.next(4), 0);
    Test.assertEqual(mgr.next(5), 1);
    Test.assertEqual(mgr.next(7), -1);
    Test.assertEqual(mgr.getQueueDebugString(), "PM > Di2 > HRM");
    Test.assertEqual(mgr.attempts, 0);
    return true;
}

(:test)
function bleQueueDuplicateManualRequestDoesNotReorder(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 102);
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.ALREADY_QUEUED);
    Test.assertEqual(mgr.next(0), 2);
    Test.assertEqual(mgr.next(4), 1);
    return true;
}

(:test)
function bleQueueSelectionsAloneQueueHrmPmDi2(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "Di2", 0);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 0);
    mgr.evaluate();
    // No live HR, power or ANT connection is needed to read a battery.
    Test.assert(mgr.eligible(0) && mgr.eligible(1) && mgr.eligible(2));
    Test.assertEqual(mgr.getQueueDebugString(), "HRM > PM > Di2");
    Test.assertEqual(mgr.getEligibilityReason(2), "");
    Test.assertEqual(mgr.attempts, 0);
    return true;
}

(:test)
function bleQueueManualPromotesQueuedSensorWithoutDuplicate(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 102);
    mgr.evaluate();
    Test.assertEqual(mgr.next(0), 1);
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.next(0), 2);
    Test.assertEqual(mgr.next(4), 1);
    Test.assertEqual(mgr.next(6), -1);
    return true;
}

(:test)
function bleQueuePresenceScanSamplesSeenSensorsInOrder(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "Di2", 0);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 0);
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "FIND");
    mgr.see([2, 0, 1]);
    // Every due sensor was seen: the window ends early and HRM goes first.
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.step(2); // HRM's own scan session starts, then it pairs.
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(mgr.lastName, "HRM");
    // After HRM times out and settles, PM starts its own scan session and pairs.
    mgr.step(44);
    Test.assertEqual(mgr.getPhaseString(), "H>P");
    mgr.step(4);
    Test.assertEqual(mgr.getPhaseString(), "PM");
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 2);
    Test.assertEqual(mgr.lastName, "PM");
    return true;
}

(:test)
function bleQueueSensorsNotAdvertisingAreSkippedAndRetried(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "Di2", 0);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 0);
    mgr.step(1);
    mgr.see([2]);
    // Only PM advertises: wait out the 10-tick window, then skip HRM and Di2.
    mgr.step(9);
    Test.assertEqual(mgr.getPhaseString(), "FIND");
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "PM");
    Test.assert(mgr.getSampleStatus(1).find("BLE profile unavailable") != null);
    Test.assert(mgr.getSampleStatus(1).find("Retry in") != null);
    Test.assertEqual(mgr.getDi2BatteryPercent(), -1);
    mgr.step(2); // PM's own scan session starts, then it pairs.
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(mgr.lastName, "PM");
    // Neither absent sensor is queued again before its 30-tick retry (due at tick 41).
    Test.assertEqual(mgr.next(4), -1);
    mgr.step(27);
    Test.assertEqual(mgr.next(4), -1);
    mgr.step(1);
    Test.assertEqual(mgr.getQueueDebugString(), "HRM > Di2");
    return true;
}

(:test)
function di2BlockedOnlyByKnownNonShimanoShifter(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "Di2", 0);
    mgr.evaluate();
    Test.assert(mgr.eligible(0));
    mgr.setShiftingManufacturer(AntBleAssociation.MFR_SRAM);
    mgr.evaluate();
    Test.assert(!mgr.eligible(0));
    Test.assertEqual(mgr.getEligibilityReason(0), "Non-Shimano shifter");
    Test.assertEqual(mgr.refreshSelectedSensor(0), BatteryRefreshResult.DISABLED);
    mgr.setShiftingManufacturer(AntBleAssociation.MFR_CAMPAGNOLO);
    mgr.evaluate();
    Test.assert(!mgr.eligible(0));
    mgr.setShiftingManufacturer(AntBleAssociation.MFR_SHIMANO);
    mgr.evaluate();
    Test.assert(mgr.eligible(0));
    // Unknown or disconnected shifting (0) does not block the selected Di2.
    mgr.setShiftingManufacturer(0);
    mgr.evaluate();
    Test.assert(mgr.eligible(0));
    Test.assertEqual(mgr.getEligibilityReason(0), "");
    return true;
}

(:test)
function di2WithoutSelectionIsNotEligible(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.setShiftingManufacturer(AntBleAssociation.MFR_SHIMANO);
    mgr.evaluate();
    Test.assert(!mgr.eligible(0));
    Test.assertEqual(mgr.next(0), -1);
    return true;
}

(:test)
function bleQueueAntNamesReloadAcrossRestart(logger as Test.Logger) as Boolean {
    var first = new BleQueueProbe(false);
    first.seed(2, "Power BLE", 102);
    Test.assertEqual(first.getLinkedAntName(2), "Linked Power BLE");
    var restarted = new BleQueueProbe(true);
    restarted.syncActivityPreferences();
    Test.assertEqual(restarted.getLinkedAntName(2), "Linked Power BLE");
    Test.assertEqual(restarted.getSelectedSensorName(2), "Power BLE");
    Test.assert(restarted.eligible(2));
    return true;
}

(:test)
function bleQueueLabelLinkingDoesNotRequeue(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 0);
    mgr.evaluate();
    Test.assertEqual(mgr.next(0), 2);
    BleQueueTestLinks.records[2] = {
        "version" => 1, "antSerial" => 102, "name" => "My bike",
        "bleResult" => BleManagerTestStore.records[2]["result"], "manufacturerId" => 0
    };
    mgr.evaluate();
    Test.assertEqual(mgr.getLinkedAntName(2), "My bike");
    Test.assertEqual(mgr.next(0), 2);
    Test.assertEqual(mgr.next(4), -1);
    Test.assertEqual(mgr.attempts, 0);
    return true;
}

(:test)
function bleQueueMismatchedLabelLinkDoesNotBlockSelectedPm(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 102);
    BleQueueTestLinks.records[2]["bleResult"] = new BleScanFixture(2, "PM", -30);
    mgr.evaluate();
    Test.assert(mgr.eligible(2));
    Test.assertEqual(mgr.next(0), 2);
    // Retain the saved name so settings/debug can explain which link needs repair.
    Test.assertEqual(mgr.getLinkedAntName(2), "Linked PM");
    return true;
}

(:test)
function bleQueueActiveSampleKeepsDeadlineAndIsNotPreempted(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "Di2", 100);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 102);
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.QUEUED);
    mgr.present([2]);
    Test.assertEqual(mgr.getPhaseString(), "PM");
    Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.refreshSelectedSensor(0), BatteryRefreshResult.QUEUED);
    Test.assertEqual(mgr.getQueueDebugString(), "HRM > Di2");
    mgr.step(37);
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.RUNNING);
    mgr.step(6);
    Test.assertEqual(mgr.getPhaseString(), "PM");
    Test.assert(mgr.getBleOverview().find("44/45") != null);
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "P>H");
    Test.assert(mgr.getOperationString(2).find("Sample timed out") != null);
    return true;
}

(:test)
function bleQueueSettlingTransitionTracksRemoval(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "Di2", 100);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 102);
    mgr.refreshSelectedSensor(1);
    mgr.present([1]);
    Test.assertEqual(mgr.refreshSelectedSensor(0), BatteryRefreshResult.QUEUED);
    mgr.step(44);
    // PM missed the presence scan; its 30-tick retry is due again by now.
    Test.assertEqual(mgr.getPhaseString(), "H>D");
    Test.assertEqual(mgr.getQueueDebugString(), "Di2 > PM");
    mgr.configure(false, true, true);
    Test.assertEqual(mgr.getPhaseString(), "H>P");
    Test.assertEqual(mgr.getQueueDebugString(), "PM");
    mgr.configure(false, true, false);
    Test.assertEqual(mgr.getPhaseString(), "SETTLE");
    Test.assertEqual(mgr.getQueueDebugString(), "");
    return true;
}

(:test)
function bleQueueFailedReadRetriesAfterInterval(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    mgr.present([1]);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.step(44);
    Test.assertEqual(mgr.getPhaseString(), "SETTLE");
    // Failure at tick 47 is retried after 30 ticks with a new presence scan.
    mgr.step(29);
    Test.assertEqual(mgr.next(0), -1);
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "FIND");
    return true;
}

(:test)
function bleQueueDebugReasonsDescribeBlockingState(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    Test.assertEqual(mgr.getEligibilityReason(2), "No BLE selection");
    mgr.seed(2, "PM", 0);
    Test.assertEqual(mgr.getEligibilityReason(2), "");
    mgr.configure(true, true, false);
    Test.assertEqual(mgr.getEligibilityReason(2), "Disabled");
    mgr.configure(true, true, true);
    BleManagerTestStore.records[2]["security"] = BleBatteryStorage.SECURITY_BLOCKED;
    mgr.syncActivityPreferences();
    Test.assertEqual(mgr.getEligibilityReason(2), "Security blocked");
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.BLOCKED);
    Test.assertEqual(mgr.next(0), -1);
    Test.assertEqual(mgr.attempts, 0);
    return true;
}

(:test)
function bleQueueReadingSurvivesSamplingDisconnect(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 102);
    mgr.present([2]);
    mgr.battery(2, 81);
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    mgr.step(1);
    Test.assertEqual(mgr.getDevStateString(2), "DISC");
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    Test.assert(mgr.shouldDisplayBleBattery(2));
    Test.assertEqual(mgr.getSampleStatus(2).find("Battery current"), 0);
    return true;
}

(:test)
function bleQueueManualRefreshPublishesBattery(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 102);
    mgr.refreshSelectedSensor(2);
    mgr.present([2]);
    mgr.battery(2, 81);
    mgr.step(1);
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    Test.assert(mgr.shouldDisplayBleBattery(2));
    return true;
}

(:test)
function bleQueueSameIdentityReselectionPreservesSecurity(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 102);
    var selected = BleManagerTestStore.records[2];
    mgr.select(2, selected["result"], "Renamed PM");
    Test.assertEqual(BleManagerTestStore.records[2]["security"], BleBatteryStorage.SECURITY_OPEN);
    mgr.syncActivityPreferences();
    Test.assertEqual(mgr.getLinkedAntName(2), "Linked PM");
    return true;
}

(:test)
function bleQueueLabelChangesAndStorageErrorsDoNotInvalidateRead(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 102);
    mgr.present([2]);
    mgr.battery(2, 81);
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    BleQueueTestLinks.records[2] = null;
    mgr.evaluate();
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    Test.assertEqual(mgr.getLinkedAntName(2), "");
    mgr.associationLoadFails = true;
    mgr.evaluate();
    Test.assert(mgr.shouldDisplayBleBattery(2));
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    Test.assertEqual(mgr.getAntLinkStatus(2), "Could not load ANT link");
    Test.assertEqual(mgr.getEligibilityReason(2), "");
    return true;
}

(:test)
function di2BatterySurvivesSerialMetadataReload(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(0, "", 0);
    mgr.present([0]);
    mgr.trust(0);
    mgr.battery(0, 72);
    Test.assertEqual(mgr.getDi2BatteryPercent(), 72);
    // Simulated storage update after optional serial retrieval, same BLE identity.
    // Selections sync on settings/refresh events, not on every compute tick.
    var record = BleManagerTestStore.records[0] as Lang.Dictionary;
    record["bleSerial"] = "123456";
    mgr.syncActivityPreferences();
    mgr.step(1);
    Test.assertEqual(mgr.getSelectedSensorName(0), "DI2:123456");
    Test.assert(mgr.shouldDisplayBleBattery(0));
    Test.assertEqual(mgr.getDi2BatteryPercent(), 72);
    Test.assertEqual(mgr.getSampleStatus(0), "Battery current");
    // A known non-Shimano shifter hides the Di2 BLE reading.
    mgr.setShiftingManufacturer(AntBleAssociation.MFR_SRAM);
    mgr.evaluate();
    Test.assert(!mgr.shouldDisplayBleBattery(0));
    return true;
}

(:test)
function bleQueueFailedRefreshKeepsLastReadingUntilNextSuccess(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 0);
    mgr.present([2]);
    mgr.battery(2, 81);
    mgr.step(1);
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    // A manual refresh where the PM is not advertising must not blank the value.
    mgr.step(3);
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.QUEUED);
    mgr.present([]);
    Test.assert(mgr.getSampleStatus(2).find("BLE profile unavailable") != null);
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    Test.assert(mgr.shouldDisplayBleBattery(2));
    // The next successful read replaces it.
    Test.assertEqual(mgr.refreshSelectedSensor(2), BatteryRefreshResult.QUEUED);
    mgr.present([2]);
    mgr.battery(2, 64);
    Test.assertEqual(mgr.getPmBatteryPercent(), 64);
    return true;
}

(:test)
function bleQueueLossyStoredIdentityDoesNotRestartSample(logger as Test.Logger) as Boolean {
    var mgr = new LossyQueueProbe(false);
    mgr.seed(2, "PM", 102);
    mgr.present([2]);
    mgr.battery(2, 81);
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    // From now on every storage read yields the same metadata with a new identity.
    mgr.lossy = true;
    for (var i = 0; i < 10; i++) {
        mgr.evaluate();
        mgr.step(1);
    }
    Test.assertEqual(mgr.getPmBatteryPercent(), 81);
    Test.assert(mgr.shouldDisplayBleBattery(2));
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(mgr.getSampleStatus(2), "Battery current");
    // A real metadata change still restarts the selection and requeues it.
    BleManagerTestStore.records[2]["name"] = "Other PM";
    mgr.evaluate();
    Test.assertEqual(mgr.getPmBatteryPercent(), -1);
    Test.assertEqual(mgr.getSampleStatus(2), "Queued");
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "FIND");
    return true;
}

(:test)
function bleQueueStaleIdentityIsRepairedByNameAndService(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 102);
    var stored = BleManagerTestStore.records[2]["result"] as BleScanFixture;
    stored.setServices(["battery"]);
    var live = new BleScanFixture(2, "PM", -30);
    live.setServices(["battery"]);
    // First window: the saved identity is stale, but one miss cannot repair it.
    mgr.step(1);
    mgr.advertise([live]);
    mgr.step(10);
    Test.assertEqual(mgr.attempts, 0);
    Test.assertEqual((BleManagerTestStore.records[2]["result"] as BleScanFixture).getIdentity(),
        stored.getIdentity());
    // Second window: the same name and service UUID re-adopt the live identity.
    mgr.step(30);
    mgr.advertise([live]);
    Test.assert(mgr.getSampleStatus(2).find("Re-matched by name") != null);
    Test.assertEqual((BleManagerTestStore.records[2]["result"] as BleScanFixture).getIdentity(),
        live.getIdentity());
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "PM");
    mgr.step(2); // PM's own scan session starts, then it pairs.
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(mgr.lastName, "PM");
    mgr.battery(2, 66);
    Test.assertEqual(mgr.getPmBatteryPercent(), 66);
    return true;
}

(:test)
function bleQueueNameMatchWithoutServiceIsNotAdopted(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(2, "PM", 102);
    var stored = BleManagerTestStore.records[2]["result"] as BleScanFixture;
    stored.setServices(["battery"]);
    // Same name, different services: the look-alike must never be adopted.
    var lookAlike = new BleScanFixture(2, "PM", -30);
    lookAlike.setServices(["other"]);
    mgr.step(1);
    mgr.advertise([lookAlike]);
    mgr.step(10);
    mgr.step(30);
    mgr.advertise([lookAlike]);
    Test.assertEqual(mgr.getScanDebug(2), "seen 0/1");
    Test.assertEqual((BleManagerTestStore.records[2]["result"] as BleScanFixture).getIdentity(),
        stored.getIdentity());
    mgr.step(10);
    Test.assertEqual(mgr.attempts, 0);
    Test.assert(mgr.getSampleStatus(2).find("Re-matched by name") == null);
    // The second miss in a row backs off to the PM refresh interval.
    Test.assert(mgr.getSampleStatus(2).find("Retry in 7200t") != null);
    return true;
}

(:test)
function bleQueueRepeatedMissBacksOffToRefreshInterval(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    mgr.step(1);
    mgr.step(10);
    Test.assert(mgr.getSampleStatus(1).find("Retry in 30t") != null);
    // The second miss in a row drops to the category interval instead of 30 ticks.
    mgr.step(30);
    mgr.step(10);
    Test.assert(mgr.getSampleStatus(1).find("Retry in 1200t") != null);
    Test.assertEqual(mgr.next(0), -1);
    mgr.step(1200);
    Test.assertEqual(mgr.getPhaseString(), "FIND");
    return true;
}

// The presence scan only proves a sensor is advertising. Pairing must use a fresh
// advertisement from the sample's own scan session, as 1.4.0 did: on Edge 530 an HRM
// paired from the presence-scan result never connects, and a scan session that keeps
// running from the presence scan does not report it again.
(:test)
function bleQueueSamplePairsFromFreshAdvertisement(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    var stored = BleManagerTestStore.records[1]["result"] as BleScanFixture;
    mgr.step(1);
    mgr.see([1]);
    mgr.liveResults = null;
    mgr.step(1);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    // The presence session has ended; results arriving before the new session are ignored.
    mgr.advertise([stored]);
    mgr.liveResults = null;
    mgr.step(1);
    Test.assertEqual(mgr.getOperationString(1), "SCAN");
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 0);
    var fresh = new BleScanFixture(1, "HRM", -30);
    fresh.setIdentity(stored.getIdentity());
    mgr.advertise([fresh]);
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 1);
    Test.assert(mgr.lastResult == fresh);
    return true;
}

// A sensor that stops advertising after the presence scan is not paired from the
// old result; the live scan gives up and the sample fails cleanly.
(:test)
function bleQueueSampleWithoutFreshAdvertisementFails(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    mgr.step(1);
    mgr.see([1]);
    mgr.liveResults = null;
    mgr.step(1); // The sample begins; its own scan session starts on the next tick.
    mgr.step(10);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    // The live scan gets the same ten-tick window as the presence scan.
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 0);
    Test.assert(mgr.getSampleStatus(1).find("Advertisement lost") != null);
    Test.assert(mgr.getSampleStatus(1).find("Retry in 30t") != null);
    return true;
}

// Edge 530 delivers the scan-off callback after the first seen sensor's pair is
// queued. That callback must not drop the pair, or the first sensor (HRM on ties)
// waits out its whole sample window and never reads.
(:test)
function bleQueueLateScanOffCallbackKeepsPendingPair(logger as Test.Logger) as Boolean {
    BleSensorSelection.setScanActive(false);
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    mgr.seed(2, "PM", 0);
    mgr.present([1, 2]);
    Test.assertEqual(mgr.getPhaseString(), "HRM");
    mgr.radioStopped();
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(mgr.lastName, "HRM");
    return true;
}

// Edge 530 can report the HRM connection with a different Device handle than the one
// pairDevice() returned. 1.4.0 accepted the connect for the slot being paired; dropping it
// left the attempt in PAIR until the pair timeout ("No connection").
(:test)
function bleQueueConnectWithNewDeviceHandleIsAccepted(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "HRM", 0);
    mgr.succeeds = true;
    mgr.present([1]);
    mgr.step(1);
    Test.assertEqual(mgr.getDevStateString(1), "PAIR");
    mgr.connectedAs(new BleTestDevice("HRM"));
    Test.assert(!mgr.getDevStateString(1).equals("PAIR"));
    // The connect went on to the battery read; the fake device has no battery service.
    Test.assert(mgr.getSampleStatus(1).find("Battery service unavailable") != null);
    return true;
}

// The sensor advertises and matches, but the Edge refuses pairing. The row must
// name the failing step instead of showing "Waiting for scan".
(:test)
function bleQueueFailedPairExplainsItself(logger as Test.Logger) as Boolean {
    var mgr = new BleQueueProbe(false);
    mgr.seed(1, "Garmin HRM", 0);
    mgr.present([1]);
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 1);
    Test.assert(mgr.getSampleStatus(1).find("Pair failed") != null);
    return true;
}

(:test)
function bleQueueUnpersistableRepairStaysAMiss(logger as Test.Logger) as Boolean {
    var mgr = new UnpersistableQueueProbe(false);
    mgr.seed(2, "PM", 102);
    var stored = BleManagerTestStore.records[2]["result"] as BleScanFixture;
    stored.setServices(["battery"]);
    var live = new BleScanFixture(2, "PM", -30);
    live.setServices(["battery"]);
    mgr.step(1);
    mgr.advertise([live]);
    mgr.step(10);
    // The second window attempts the repair but cannot save it back.
    mgr.step(30);
    mgr.advertise([live]);
    mgr.step(10);
    Test.assertEqual(mgr.getScanDebug(2), "seen 0/1");
    Test.assertEqual(mgr.attempts, 0);
    Test.assert(!mgr.selected(2, live));
    Test.assertEqual((BleManagerTestStore.records[2]["result"] as BleScanFixture).getIdentity(),
        stored.getIdentity());
    Test.assert(mgr.getSampleStatus(2).find("Re-matched by name") == null);
    return true;
}

(:test)
class ConnectedHrmFixture extends BleTestDevice {
    var reads as Number = 0;
    var connected as Boolean = true;
    function initialize(label as String) { BleTestDevice.initialize(label); }
    function isConnected() as Boolean { return connected; }
    function getService(uuid) { return self; }
    function getCharacteristic(uuid) { return self; }
    function requestRead() as Void { reads++; }
}

(:test)
class ConnectedHrmProbe extends BleQueueProbe {
    var devices as Array = [];
    var unpairs as Number = 0;
    function initialize() {
        BleQueueProbe.initialize(false);
        mProfileRegistered = true;
    }
    (:typecheck(false))
    protected function pairedDevices() as BluetoothLowEnergy.Iterator {
        return new BleScanIterator(devices);
    }
    protected function unpair(device as BluetoothLowEnergy.Device) as Void { unpairs++; }
    (:typecheck(false))
    function deliverBattery(char) as Void {
        onCharacteristicRead(char, BluetoothLowEnergy.STATUS_SUCCESS, [72]b);
    }
}

(:test)
function hrmUsesConnectedStrapForAutomaticAndManualReads(logger as Test.Logger) as Boolean {
    var mgr = new ConnectedHrmProbe();
    var strap = new ConnectedHrmFixture("HRM 200");
    mgr.devices = [strap];
    mgr.seed(1, "HRM 200", 0);
    for (var attempt = 1; attempt <= 2; attempt++) {
        if (attempt == 2) {
            Test.assertEqual(mgr.refreshSelectedSensor(1), BatteryRefreshResult.QUEUED);
        }
        mgr.step(2);
        Test.assertEqual(strap.reads, attempt);
        mgr.deliverBattery(strap);
        mgr.step(5);
        Test.assertEqual(mgr.getHrmBatteryPercent(), 72);
        Test.assertEqual(mgr.attempts, 0);
        Test.assertEqual(mgr.unpairs, 0);
    }
    return true;
}

(:test)
function hrmScansForMissingOrAmbiguousConnectedStrap(logger as Test.Logger) as Boolean {
    for (var count = 0; count <= 2; count += 2) {
        var mgr = new ConnectedHrmProbe();
        mgr.seed(1, "HRM 200", 0);
        mgr.devices.add(new ConnectedHrmFixture("HRM-Dual"));
        for (var i = 0; i < count; i++) { mgr.devices.add(new ConnectedHrmFixture("HRM 200")); }
        mgr.present([1]);
        mgr.step(1);
        Test.assertEqual(mgr.attempts, 1);
        Test.assertEqual(mgr.lastName, "HRM 200");
    }
    return true;
}

(:test)
function connectedHrmWaitsForEarlierManualRequest(logger as Test.Logger) as Boolean {
    var mgr = new ConnectedHrmProbe();
    var strap = new ConnectedHrmFixture("HRM 200");
    mgr.devices = [strap];
    mgr.seed(2, "PM", 0);
    mgr.seed(1, "HRM 200", 0);
    mgr.refreshSelectedSensor(2);
    mgr.present([2]);
    mgr.step(1);
    Test.assertEqual(mgr.lastName, "PM");
    Test.assertEqual(strap.reads, 0);
    mgr.step(50);
    Test.assertEqual(strap.reads, 1);
    Test.assertEqual(mgr.attempts, 1);
    return true;
}

(:test, :typecheck(false))
function lostSharedHrmScansAndIgnoresLateBattery(logger as Test.Logger) as Boolean {
    var mgr = new ConnectedHrmProbe();
    var strap = new ConnectedHrmFixture("HRM 200");
    mgr.devices = [strap];
    mgr.seed(1, "HRM 200", 0);
    mgr.step(1);
    Test.assertEqual(strap.reads, 1);
    strap.connected = false;
    mgr.onConnectedStateChanged(strap, BluetoothLowEnergy.CONNECTION_STATE_DISCONNECTED);
    mgr.deliverBattery(strap);
    Test.assertEqual(mgr.getHrmBatteryPercent(), -1);
    mgr.step(1);
    mgr.advertise([BleManagerTestStore.records[1]["result"]]);
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(mgr.unpairs, 0);
    return true;
}

(:test)
class PendingHrmProbe extends ConnectedHrmProbe {
    var owned as ConnectedHrmFixture;
    function initialize() {
        ConnectedHrmProbe.initialize();
        owned = new ConnectedHrmFixture("HRM 200");
        owned.connected = false;
    }
    (:typecheck(false))
    protected function pairScanResult(result as BluetoothLowEnergy.ScanResult) as BluetoothLowEnergy.Device? {
        attempts++;
        lastName = result.getDeviceName();
        return owned;
    }
    (:typecheck(false))
    function connectOwned() as Void {
        owned.connected = true;
        onConnectedStateChanged(owned, BluetoothLowEnergy.CONNECTION_STATE_CONNECTED);
    }
    function shutdown() as Void { BleBatteryManager.stop(); }
}

(:test)
function hrmReusesConnectionAppearingDuringScan(logger as Test.Logger) as Boolean {
    var mgr = new ConnectedHrmProbe();
    mgr.seed(1, "HRM 200", 0);
    mgr.present([1]); // A live advertisement is queued but has not paired yet.
    var strap = new ConnectedHrmFixture("HRM 200");
    mgr.devices = [strap];
    mgr.step(1);
    Test.assertEqual(strap.reads, 1);
    Test.assertEqual(mgr.attempts, 0);
    mgr.step(3);
    Test.assertEqual(strap.reads, 1);
    mgr.deliverBattery(strap);
    mgr.step(1);
    Test.assertEqual(mgr.getHrmBatteryPercent(), 72);
    Test.assertEqual(mgr.unpairs, 0);
    return true;
}

(:test)
function hrmKeepsPendingPairPastThirtyTicks(logger as Test.Logger) as Boolean {
    var mgr = new PendingHrmProbe();
    mgr.seed(1, "HRM 200", 0);
    mgr.present([1]);
    mgr.step(1); // Pair begins at sample elapsed 2.
    mgr.step(30);
    Test.assertEqual(mgr.unpairs, 0);
    Test.assertEqual(mgr.getDevStateString(1), "PAIR");
    mgr.connectOwned();
    Test.assertEqual(mgr.owned.reads, 1);
    mgr.deliverBattery(mgr.owned);
    mgr.step(1);
    Test.assertEqual(mgr.getHrmBatteryPercent(), 72);
    Test.assertEqual(mgr.unpairs, 1);
    return true;
}

(:test)
function hrmPollsOwnedConnectionAndIgnoresDuplicateCallback(logger as Test.Logger) as Boolean {
    var mgr = new PendingHrmProbe();
    mgr.seed(1, "HRM 200", 0);
    mgr.present([1]);
    mgr.step(1);
    mgr.owned.connected = true;
    mgr.step(1);
    Test.assertEqual(mgr.owned.reads, 1);
    mgr.connectOwned();
    Test.assertEqual(mgr.owned.reads, 1);
    Test.assertEqual(mgr.unpairs, 0);
    mgr.deliverBattery(mgr.owned);
    mgr.step(1);
    Test.assertEqual(mgr.getHrmBatteryPercent(), 72);
    Test.assertEqual(mgr.unpairs, 1);
    return true;
}

(:test)
function hrmDeadlineCancelsPendingAndRejectsLateConnection(logger as Test.Logger) as Boolean {
    var mgr = new PendingHrmProbe();
    mgr.seed(1, "HRM 200", 0);
    mgr.present([1]);
    mgr.step(1);
    mgr.step(42); // Sample elapsed 44.
    Test.assertEqual(mgr.unpairs, 0);
    Test.assert(mgr.getBleOverview().find("44/45") != null);
    mgr.step(1);
    Test.assertEqual(mgr.unpairs, 1);
    Test.assertEqual(mgr.getPhaseString(), "SETTLE");
    Test.assert(mgr.getSampleStatus(1).find("No connection") != null);
    mgr.connectOwned();
    mgr.deliverBattery(mgr.owned);
    Test.assertEqual(mgr.owned.reads, 0);
    Test.assertEqual(mgr.getHrmBatteryPercent(), -1);
    return true;
}

(:test)
function hrmPendingPairDoesNotAdoptAnotherHandle(logger as Test.Logger) as Boolean {
    var mgr = new PendingHrmProbe();
    mgr.seed(1, "HRM 200", 0);
    mgr.present([1]);
    mgr.step(1);
    var other = new ConnectedHrmFixture("HRM 200");
    mgr.devices = [other];
    mgr.step(3);
    Test.assertEqual(other.reads, 0);
    Test.assertEqual(mgr.attempts, 1);
    Test.assertEqual(mgr.unpairs, 0);
    return true;
}

(:test)
function hrmPendingPairCancelledByLifecycleChanges(logger as Test.Logger) as Boolean {
    for (var action = 0; action < 4; action++) {
        var mgr = new PendingHrmProbe();
        mgr.seed(1, "HRM 200", 0);
        mgr.present([1]);
        mgr.step(1);
        if (action == 0) { mgr.pauseForSettingsScan(); }
        else if (action == 1) { mgr.configure(false, false, false); }
        else if (action == 2) { mgr.select(1, new BleScanFixture(7, "Other HRM", -40), "Other HRM"); }
        else { mgr.shutdown(); }
        Test.assertEqual(mgr.unpairs, 1);
        mgr.connectOwned();
        mgr.deliverBattery(mgr.owned);
        Test.assertEqual(mgr.owned.reads, 0);
        Test.assertEqual(mgr.getHrmBatteryPercent(), -1);
    }
    return true;
}

(:test)
function pmAndDi2StillCancelAtThirtyPairingTicks(logger as Test.Logger) as Boolean {
    for (var slot = 0; slot <= 2; slot += 2) {
        var mgr = new PendingHrmProbe();
        mgr.seed(slot, slot == 0 ? "Di2" : "PM", 0);
        mgr.markSelectionOpen(slot);
        mgr.syncActivityPreferences();
        mgr.present([slot]);
        mgr.step(1);
        mgr.step(29);
        Test.assertEqual(mgr.unpairs, 0);
        mgr.step(1);
        Test.assertEqual(mgr.unpairs, 1);
    }
    return true;
}

(:test)
function hrmAcceptsConnectionJustBeforeSampleDeadline(logger as Test.Logger) as Boolean {
    var mgr = new PendingHrmProbe();
    mgr.seed(1, "HRM 200", 0);
    mgr.present([1]);
    mgr.step(1);
    mgr.step(42);
    Test.assert(mgr.getBleOverview().find("44/45") != null);
    mgr.connectOwned();
    mgr.deliverBattery(mgr.owned);
    mgr.step(1);
    Test.assertEqual(mgr.getHrmBatteryPercent(), 72);
    Test.assertEqual(mgr.unpairs, 1);
    return true;
}

(:test, :typecheck(false))
function retiredHrmCallbackCannotAttachToNextAttempt(logger as Test.Logger) as Boolean {
    var mgr = new PendingHrmProbe();
    mgr.seed(1, "HRM 200", 0);
    mgr.present([1]);
    mgr.step(1);
    var retired = mgr.owned;
    mgr.step(43);
    mgr.step(3);
    mgr.owned = new ConnectedHrmFixture("HRM 200");
    mgr.owned.connected = false;
    mgr.refreshSelectedSensor(1);
    mgr.present([1]);
    mgr.step(1);
    Test.assertEqual(mgr.attempts, 2);
    mgr.onConnectedStateChanged(retired, BluetoothLowEnergy.CONNECTION_STATE_CONNECTED);
    Test.assertEqual(retired.reads, 0);
    Test.assertEqual(mgr.owned.reads, 0);
    mgr.connectOwned();
    Test.assertEqual(mgr.owned.reads, 1);
    return true;
}
