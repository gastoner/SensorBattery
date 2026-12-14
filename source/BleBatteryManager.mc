import Toybox.Application.Storage;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.System;

// Shared outcomes for settings acknowledgements; no radio work occurs here.
module BatteryRefreshResult {
    const QUEUED = 0;
    const ALREADY_QUEUED = 1;
    const RUNNING = 2;
    const NO_SELECTION = 3;
    const DISABLED = 4;
    const BLOCKED = 5;
    const UNAVAILABLE = 6;
    function emptyCounts() as Array<Number> { return [0, 0, 0, 0, 0, 0, 0]; }
    function unavailableCounts() as Array<Number> {
        var counts = emptyCounts();
        counts[UNAVAILABLE] = 3;
        return counts;
    }
}

module BleBatteryStorage {
    const SELECTION_VERSION = 2;
    const SECURITY_UNCONFIRMED = 0;
    const SECURITY_ENROLLMENT_PENDING = 1;
    const SECURITY_BONDED = 2;
    const SECURITY_OPEN = 3;
    const SECURITY_BLOCKED = 4;
    const SECURITY_NEW_SELECTION = 5;

    function selectedKey(slot as Number) as String {
        if (slot == 1) { return "bleSelectedHrm"; }
        if (slot == 2) { return "bleSelectedPm"; }
        return "bleSelectedDi2";
    }

    function loadSelected(slot as Number) as Lang.Dictionary? {
        var key = selectedKey(slot);
        var value = Storage.getValue(key);
        if (value instanceof Lang.Dictionary) {
            var record = value as Lang.Dictionary;
            var version = record["version"];
            var result = record["result"];
            var name = record["name"];
            if (version instanceof Number && (version == 1 || version == SELECTION_VERSION) &&
                    result instanceof BluetoothLowEnergy.ScanResult && name instanceof String) {
                if (version == SELECTION_VERSION) { return record; }
                return {
                    "version" => SELECTION_VERSION,
                    "result" => result,
                    "name" => name,
                    "security" => SECURITY_UNCONFIRMED
                };
            }
            return null;
        }
        // Read existing installs written before the selection record format.
        if (value instanceof BluetoothLowEnergy.ScanResult) {
            var legacyName = Storage.getValue(key + "Name");
            return {
                "version" => 1,
                "result" => value as BluetoothLowEnergy.ScanResult,
                "name" => legacyName instanceof String ? legacyName as String : "",
                "security" => SECURITY_UNCONFIRMED
            };
        }
        return null;
    }

    function saveSelected(slot as Number, result as BluetoothLowEnergy.ScanResult, name as String,
            security as Number) as Boolean {
        try {
            var bleSerial = "";
            var current = loadSelected(slot);
            if (current != null) {
                var currentResult = current["result"];
                var currentSerial = current["bleSerial"];
                if (currentResult instanceof BluetoothLowEnergy.ScanResult && currentSerial instanceof String) {
                    var same = result.isSameDevice(currentResult as BluetoothLowEnergy.ScanResult);
                    if (!same && security != SECURITY_NEW_SELECTION) {
                        // Same-name identity repair keeps the serial used by the DI2 label.
                        var currentName = current["name"];
                        same = currentName instanceof String && (currentName as String).equals(name);
                    }
                    if (same) { bleSerial = currentSerial as String; }
                }
            }
            Storage.setValue(selectedKey(slot), {
                "version" => SELECTION_VERSION,
                "result" => result,
                "name" => name,
                "security" => security,
                "bleSerial" => bleSerial
            });
            try { Storage.deleteValue(selectedKey(slot) + "Name"); } catch (exLegacy) {}
            return true;
        } catch (ex) { return false; }
    }

    function updateSelectedBleSerial(slot as Number, result as BluetoothLowEnergy.ScanResult,
            serial as String) as Boolean {
        try {
            var record = loadSelected(slot);
            if (record == null) { return false; }
            var savedResult = record["result"];
            var name = record["name"];
            if (!(savedResult instanceof BluetoothLowEnergy.ScanResult) || !(name instanceof String) ||
                    !result.isSameDevice(savedResult as BluetoothLowEnergy.ScanResult)) { return false; }
            Storage.setValue(selectedKey(slot), {
                "version" => SELECTION_VERSION,
                "result" => savedResult as BluetoothLowEnergy.ScanResult,
                "name" => name as String,
                "security" => selectionSecurity(record as Lang.Dictionary),
                "bleSerial" => serial
            });
            return true;
        } catch (ex) { return false; }
    }

    function selectionSecurity(record as Lang.Dictionary) as Number {
        var version = record["version"];
        var value = record["security"];
        if (version instanceof Number && version == SELECTION_VERSION && value instanceof Number &&
                value >= SECURITY_UNCONFIRMED && value <= SECURITY_NEW_SELECTION) {
            return value as Number;
        }
        return SECURITY_UNCONFIRMED;
    }

    function updateSecurity(slot as Number, security as Number) as Boolean {
        var record = loadSelected(slot);
        if (record == null) { return false; }
        var result = record["result"] as BluetoothLowEnergy.ScanResult?;
        var name = record["name"] as String?;
        if (result == null || name == null) { return false; }
        return saveSelected(slot, result as BluetoothLowEnergy.ScanResult, name as String, security);
    }

    function clearSelected(slot as Number) as Boolean {
        try {
            Storage.deleteValue(selectedKey(slot));
            try { Storage.deleteValue(selectedKey(slot) + "Name"); } catch (exLegacy) {}
            return true;
        } catch (ex) { return false; }
    }

}

module BleScanUtils {
    function hasService(result as BluetoothLowEnergy.ScanResult, uuid as BluetoothLowEnergy.Uuid?) as Boolean {
        if (uuid == null) { return false; }
        try {
            var uuids = result.getServiceUuids();
            for (var item = uuids.next(); item != null; item = uuids.next()) {
                if ((item as BluetoothLowEnergy.Uuid).equals(uuid)) { return true; }
            }
        } catch (ex) {}
        return false;
    }

    function hasManufacturerData(result as BluetoothLowEnergy.ScanResult, manufacturerId as Number) as Boolean {
        try { return result.getManufacturerSpecificData(manufacturerId) != null; } catch (ex) {}
        return false;
    }
}

class BleBatteryManager extends BluetoothLowEnergy.BleDelegate {
    private const DEV_DI2 = 0;
    private const DEV_HRM = 1;
    private const DEV_PM = 2;
    private const DEV_COUNT = 3;
    private const SECURITY_UNCONFIRMED = 0;
    private const SECURITY_ENROLLMENT_PENDING = 1;
    private const SECURITY_BONDED = 2;
    private const SECURITY_OPEN = 3;
    private const SECURITY_BLOCKED = 4;
    private const SECURITY_NEW_SELECTION = 5;

    private const PHASE_HRM = 0;
    private const PHASE_HRM_WAIT = 1;
    private const PHASE_PM = 2;
    private const PHASE_PM_WAIT = 3;
    private const PHASE_DI2 = 4;
    private const PHASE_DI2_WAIT = 5;
    private const PHASE_IDLE = 6;

    private const DI2_TIMEOUT = 45;
    private const HRM_TIMEOUT = 45;
    private const PM_TIMEOUT = 45;
    private const UNPAIR_WAIT = 3;
    private const PAIR_TIMEOUT = 30;
    private const HRM_REFRESH_INTERVAL = 1200;
    private const PM_REFRESH_INTERVAL = 7200;
    private const DI2_REFRESH_INTERVAL = 7200;
    private const SCAN_WINDOW = 10;
    private const MAX_SCAN_BACKOFF = 120;
    private const RETRY_AFTER_FAILURE = 30;
    // Minimum gap before the same newly eligible selection can trigger again.
    private const TRIGGER_COOLDOWN = 60;
    // Unmatched presence windows before a stale identity may be repaired by name.
    private const IDENTITY_REPAIR_MISSES = 2;

    private enum {
        DS_IDLE,
        DS_PAIRING,
        DS_SUBSCRIBING,
        DS_ACTIVE,
        DS_DISCONNECTED
    }

    private enum {
        MGR_OFF,
        MGR_SCANNING,
        MGR_RUNNING,
        MGR_ERROR,
        MGR_IDLE
    }

    private var mMgrState as Number = MGR_OFF;
    private var mErrorMsg as String = "";
    protected var mProfileRegistered as Boolean = false;
    private var mSettingsScanPaused as Boolean = false;
    private var mActivityScanActive as Boolean = false;

    private var mDevState as Array<Number>;
    private var mDevBatteryPct as Array<Number>;
    private var mDevSerial as Array<String>;
    private var mRetryCount as Array<Number>;
    private var mNeedsRefresh as Array<Boolean>;
    private var mBatteryRead as Array<Boolean>;
    private var mLastRefreshTick as Array<Number>;
    private var mFailedRetryTick as Array<Number>;
    private var mLastOutcome as Array<String>;
    private var mSlotError as Array<String>;
    private var mRefreshRequested as Array<Boolean>;
    private var mAutomaticState as Array<Lang.Dictionary>;
    private var mWant as Array<Boolean>;
    private var mDeviceName as Array<String>;
    private var mBatterySourceName as Array<String>;
    private var mSelectedResults as Array<BluetoothLowEnergy.ScanResult?>;
    private var mSelectedNames as Array<String>;
    private var mSelectedBleSerials as Array<String>;
    private var mSelectionSecurity as Array<Number>;
    private var mBondRequested as Array<Boolean>;
    private var mBondPending as Array<Boolean>;
    private var mSecureStrategyActive as Array<Boolean>;
    private var mRejectSelectedUnsecured as Array<Boolean>;
    // Only links opened by this manager belong in mDevices and may be unpaired.
    private var mDevices as Array<BluetoothLowEnergy.Device?>;
    private var mSharedHrm as BluetoothLowEnergy.Device?;
    private var mRetiredHrm as BluetoothLowEnergy.Device?;
    private var mHrmPairNotice as Boolean = false;
    private var mBatteryChars as Array<BluetoothLowEnergy.Characteristic?>;
    private var mSerialChars as Array<BluetoothLowEnergy.Characteristic?>;

    private var mPairingSlot as Number = -1;
    // pairDevice must run from compute(), not onScanResults (CIQQA-4261 / VM crash)
    private var mPendingPairSlot as Number = -1;
    private var mPendingPairResult as BluetoothLowEnergy.ScanResult?;
    private var mPendingPairName as String = "";
    private var mSubscribingSlot as Number = -1;
    private var mPhase as Number = 0;
    private var mTickCount as Number = 0;
    private var mPhaseStartTick as Number = 0;
    private var mPairStartTick as Number = 0;
    private var mScanStartTick as Number = 0;
    private var mScanPauseUntilTick as Number = 0;
    private var mErrorRetryTick as Number = 0;
    private var mErrorBackoff as Number = 30;

    private var mBatterySvcUuid as BluetoothLowEnergy.Uuid?;
    private var mBatteryCharUuid as BluetoothLowEnergy.Uuid?;
    private var mDevInfoSvcUuid as BluetoothLowEnergy.Uuid?;
    private var mSerialCharUuid as BluetoothLowEnergy.Uuid?;
    private var mDi2SerialReadAttempts as Number = 0;
    private var mDi2SerialPending as Boolean = false;

    private var mIdentityTrusted as Array<Boolean>;
    // Presence scan: selected sensors seen advertising in the last shared scan window.
    private var mSeenResults as Array<BluetoothLowEnergy.ScanResult?>;
    private var mPresenceMask as Number = 0;
    // Presence diagnostics: per-slot matches and name-only candidates in the last window.
    private var mScanSeenCount as Array<Number>;
    private var mScanNameCount as Array<Number>;
    private var mScanResultCount as Number = 0;
    private var mPresenceMisses as Array<Number>;
    // A saved identity that never matched since start may be repaired by name.
    private var mIdentityStale as Array<Boolean>;
    private var mLiveDi2Manufacturer as Number = 0;

    private function setSlotWanted(slot as Number, wanted as Boolean) as Void {
        var wasWanted = mWant[slot];
        if (wasWanted == wanted) { return; }
        mWant[slot] = wanted;
        if (wanted) {
            mNeedsRefresh[slot] = true;
            mRetryCount[slot] = 0;
            mLastRefreshTick[slot] = 0;
            mFailedRetryTick[slot] = 0;
            mAutomaticState[slot]["requested"] = false;
            return;
        }

        mRefreshRequested[slot] = false;
        mAutomaticState[slot]["requested"] = false;
        mBondRequested[slot] = false;
        mDevBatteryPct[slot] = -1;
        mBatterySourceName[slot] = "";
        mLastRefreshTick[slot] = 0;
        forceDisconnectSlot(slot);
        if (activeSlot() == slot) {
            stopScanning();
            mPhase = waitPhaseForSlot(slot);
            mPhaseStartTick = mTickCount;
        }
    }

    // Narrow storage seam keeps production validation in BleBatteryStorage
    // while allowing restart/control-flow tests to share a simulated store.
    protected function loadSelectionRecord(slot as Number) as Lang.Dictionary? {
        return BleBatteryStorage.loadSelected(slot);
    }

    protected function saveSelectionRecord(slot as Number, result as BluetoothLowEnergy.ScanResult,
            name as String, security as Number) as Boolean {
        return BleBatteryStorage.saveSelected(slot, result, name, security);
    }

    protected function updateSelectionSecurity(slot as Number, security as Number) as Boolean {
        return BleBatteryStorage.updateSecurity(slot, security);
    }

    protected function clearSelectionRecord(slot as Number) as Boolean {
        return BleBatteryStorage.clearSelected(slot);
    }

    function configure(wantDi2 as Boolean, wantHrm as Boolean, wantPm as Boolean) as Void {
        if (mWant[DEV_DI2] == wantDi2 && mWant[DEV_HRM] == wantHrm && mWant[DEV_PM] == wantPm) { return; }
        setSlotWanted(DEV_DI2, wantDi2);
        setSlotWanted(DEV_HRM, wantHrm);
        setSlotWanted(DEV_PM, wantPm);
    }

    function initialize(wantDi2 as Boolean, wantHrm as Boolean, wantPm as Boolean) {
        BleDelegate.initialize();
        mWant = new Array<Boolean>[DEV_COUNT];
        mWant[DEV_DI2] = wantDi2;
        mWant[DEV_HRM] = wantHrm;
        mWant[DEV_PM] = wantPm;

        mDevState = new Array<Number>[DEV_COUNT];
        mDevBatteryPct = new Array<Number>[DEV_COUNT];
        mDevSerial = new Array<String>[DEV_COUNT];
        mRetryCount = new Array<Number>[DEV_COUNT];
        mNeedsRefresh = new Array<Boolean>[DEV_COUNT];
        mBatteryRead = new Array<Boolean>[DEV_COUNT];
        mLastRefreshTick = new Array<Number>[DEV_COUNT];
        mFailedRetryTick = new Array<Number>[DEV_COUNT];
        mLastOutcome = new Array<String>[DEV_COUNT];
        mSlotError = new Array<String>[DEV_COUNT];
        mRefreshRequested = new Array<Boolean>[DEV_COUNT];
        mAutomaticState = new Array<Lang.Dictionary>[DEV_COUNT];
        mDeviceName = new Array<String>[DEV_COUNT];
        mBatterySourceName = new Array<String>[DEV_COUNT];
        mSelectedResults = new Array<BluetoothLowEnergy.ScanResult?>[DEV_COUNT];
        mSelectedNames = new Array<String>[DEV_COUNT];
        mSelectedBleSerials = new Array<String>[DEV_COUNT];
        mSelectionSecurity = new Array<Number>[DEV_COUNT];
        mBondRequested = new Array<Boolean>[DEV_COUNT];
        mBondPending = new Array<Boolean>[DEV_COUNT];
        mSecureStrategyActive = new Array<Boolean>[DEV_COUNT];
        mRejectSelectedUnsecured = new Array<Boolean>[DEV_COUNT];
        mDevices = new Array<BluetoothLowEnergy.Device?>[DEV_COUNT];
        mBatteryChars = new Array<BluetoothLowEnergy.Characteristic?>[DEV_COUNT];
        mSerialChars = new Array<BluetoothLowEnergy.Characteristic?>[DEV_COUNT];
        mIdentityTrusted = new Array<Boolean>[DEV_COUNT];
        mSeenResults = new Array<BluetoothLowEnergy.ScanResult?>[DEV_COUNT];
        mScanSeenCount = new Array<Number>[DEV_COUNT];
        mScanNameCount = new Array<Number>[DEV_COUNT];
        mPresenceMisses = new Array<Number>[DEV_COUNT];
        mIdentityStale = new Array<Boolean>[DEV_COUNT];

        for (var i = 0; i < DEV_COUNT; i++) {
            mDevState[i] = DS_IDLE;
            mDevBatteryPct[i] = -1;
            mDevSerial[i] = "";
            mRetryCount[i] = 0;
            mNeedsRefresh[i] = true;
            mBatteryRead[i] = false;
            mLastRefreshTick[i] = 0;
            mFailedRetryTick[i] = 0;
            mLastOutcome[i] = "Not sampled";
            mSlotError[i] = "";
            mRefreshRequested[i] = false;
            mAutomaticState[i] = { "requested" => false, "triggerTick" => 0,
                "manual" => false, "preferBle" => false, "eligible" => false,
                "order" => 0, "sequence" => 0, "linkId" => 0, "linked" => false,
                "linkName" => "", "linkError" => false, "sessionValid" => false };
            mDeviceName[i] = "";
            mBatterySourceName[i] = "";
            mSelectedBleSerials[i] = "";
            var selection = null;
            try {
                selection = loadSelectionRecord(i);
            } catch (exStorage) {
                mErrorMsg = "storage:" + exStorage.getErrorMessage();
            }
            if (selection != null) {
                mSelectedResults[i] = selection["result"] as BluetoothLowEnergy.ScanResult?;
                mSelectedNames[i] = selection["name"] as String;
                var selectedSerial = selection["bleSerial"];
                if (selectedSerial instanceof String) {
                    mSelectedBleSerials[i] = selectedSerial as String;
                }
                mSelectionSecurity[i] = BleBatteryStorage.selectionSecurity(selection as Lang.Dictionary);
            } else {
                mSelectedResults[i] = null;
                mSelectedNames[i] = "";
                mSelectedBleSerials[i] = "";
                mSelectionSecurity[i] = SECURITY_UNCONFIRMED;
            }
            mBondRequested[i] = false;
            mBondPending[i] = false;
            mSecureStrategyActive[i] = false;
            mRejectSelectedUnsecured[i] = false;
            mDevices[i] = null;
            mBatteryChars[i] = null;
            mSerialChars[i] = null;
            mIdentityTrusted[i] = false;
            mSeenResults[i] = null;
            mScanSeenCount[i] = 0;
            mScanNameCount[i] = 0;
            mPresenceMisses[i] = 0;
            mIdentityStale[i] = true;
        }

        mPhase = bootPhase();
    }

    private function bootPhase() as Number { return PHASE_IDLE; }

    function hasSelectedSensor(slot as Number) as Boolean {
        return slot >= 0 && slot < DEV_COUNT && mSelectedResults[slot] != null;
    }

    function requiresSensorSelection(slot as Number) as Boolean {
        return slot >= 0 && slot < DEV_COUNT && !hasSelectedSensor(slot);
    }

    private function slotWanted(slot as Number) as Boolean {
        return mWant[slot];
    }

    private function slotCanSample(slot as Number) as Boolean {
        return slotWanted(slot) && !requiresSensorSelection(slot) &&
            mSelectionSecurity[slot] != SECURITY_BLOCKED;
    }

    private function sampleTimeout(slot as Number) as Number {
        if (slot == DEV_HRM) { return HRM_TIMEOUT; }
        if (slot == DEV_PM) { return PM_TIMEOUT; }
        return DI2_TIMEOUT;
    }

    private function refreshInterval(slot as Number) as Number {
        if (slot == DEV_HRM) { return HRM_REFRESH_INTERVAL; }
        if (slot == DEV_PM) { return PM_REFRESH_INTERVAL; }
        return DI2_REFRESH_INTERVAL;
    }

    private function finishSample(slot as Number, success as Boolean) as Void {
        SensorBatteryDebug.log("sample finish slot=" + slot + " tick=" + mTickCount + " success=" + success + " error=" + mSlotError[slot]);
        var current = success && (mAutomaticState[slot]["sessionValid"] as Boolean) && automaticEligible(slot);
        if (success) {
            mAutomaticState[slot]["preferBle"] = current;
        } else {
            mAutomaticState[slot]["preferBle"] = false;
        }
        mAutomaticState[slot]["manual"] = false;
        if (success && !current) {
            invalidateReading(slot);
            mNeedsRefresh[slot] = mAutomaticState[slot]["requested"] as Boolean;
            var reason = getEligibilityReason(slot);
            mLastOutcome[slot] = "READ OK · " +
                (reason.equals("") ? "Activity connection changed" : reason);
        } else if (success) {
            mLastRefreshTick[slot] = mTickCount;
            mFailedRetryTick[slot] = 0;
            mRetryCount[slot] = 0;
            mNeedsRefresh[slot] = false;
            mSlotError[slot] = "";
            mLastOutcome[slot] = "Battery current";
        } else {
            // Keep the last successful reading; only a new successful read replaces it.
            mLastRefreshTick[slot] = 0;
            mRetryCount[slot]++;
            var delay = mRetryCount[slot] == 1 ? RETRY_AFTER_FAILURE : refreshInterval(slot);
            mFailedRetryTick[slot] = mTickCount + delay;
            mNeedsRefresh[slot] = true;
            if (mSlotError[slot].equals("")) { mSlotError[slot] = "Not found"; }
            mLastOutcome[slot] = mSlotError[slot] + " - retry pending";
        }
    }

    function refreshSelectedSensor(slot as Number) as Number {
        syncActivityPreferences();
        return queueSelectedRefresh(slot);
    }

    function refreshAllSelectedSensors() as Array<Number> {
        syncActivityPreferences();
        var counts = BatteryRefreshResult.emptyCounts();
        for (var slot = 0; slot < DEV_COUNT; slot++) {
            counts[queueSelectedRefresh(slot)]++;
        }
        return counts;
    }

    private function queueSelectedRefresh(slot as Number) as Number {
        if (slot < 0 || slot >= DEV_COUNT) { return BatteryRefreshResult.UNAVAILABLE; }
        if (!hasSelectedSensor(slot)) { return BatteryRefreshResult.NO_SELECTION; }
        if (!mWant[slot]) { return BatteryRefreshResult.DISABLED; }
        if (slot == DEV_DI2 && isNonShimanoShifter()) { return BatteryRefreshResult.DISABLED; }
        if (mSelectionSecurity[slot] == SECURITY_BLOCKED) { return BatteryRefreshResult.BLOCKED; }
        // The current sample already fulfils a manual refresh for this slot.
        // Otherwise queue it; pairing is only started by the next compute tick.
        if (activeSlot() == slot || mPendingPairSlot == slot) { return BatteryRefreshResult.RUNNING; }
        if (mRefreshRequested[slot]) { return BatteryRefreshResult.ALREADY_QUEUED; }
        mRefreshRequested[slot] = true;
        stampRequest(slot);
        mAutomaticState[slot]["requested"] = false;
        mNeedsRefresh[slot] = true;
        mFailedRetryTick[slot] = 0;
        mRetryCount[slot] = 0;
        mSlotError[slot] = "";
        return BatteryRefreshResult.QUEUED;
    }

    function getSampleStatus(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return "Unavailable"; }
        var reason = getEligibilityReason(slot);
        if (activeSlot() == slot) { return getOperationString(slot); }
        if (mRefreshRequested[slot] || mAutomaticState[slot]["requested"]) { return "Queued"; }
        var status = mLastOutcome[slot];
        if (!reason.equals("")) {
            if (status.equals("Not sampled")) { return reason; }
            return status.find(reason) != null ? status : status + " · " + reason;
        }
        if (mFailedRetryTick[slot] > mTickCount) {
            return status + " · Retry in " + (mFailedRetryTick[slot] - mTickCount).format("%d") + "t";
        }
        if (mDevBatteryPct[slot] >= 0 && status.equals("Battery current")) { return status; }
        var lastTrigger = mAutomaticState[slot]["triggerTick"] as Number;
        if (lastTrigger > 0 && mLastRefreshTick[slot] == 0 && mTickCount - lastTrigger < TRIGGER_COOLDOWN) {
            return status + " · Cooldown " + (TRIGGER_COOLDOWN - (mTickCount - lastTrigger)).format("%d") + "t";
        }
        if (mLastRefreshTick[slot] > 0) {
            return status + " · Next refresh " +
                (refreshInterval(slot) - (mTickCount - mLastRefreshTick[slot])).format("%d") + "t";
        }
        return status;
    }

    // This is a render-safe snapshot: no native calls or storage reads.
    function getEligibilityReason(slot as Number) as String {
        if (!mWant[slot]) { return "Disabled"; }
        if (!hasSelectedSensor(slot)) { return "No BLE selection"; }
        if (mSelectionSecurity[slot] == SECURITY_BLOCKED) { return "Security blocked"; }
        if (mSettingsScanPaused) { return "Settings open"; }
        if (slot == DEV_DI2 && isNonShimanoShifter()) { return "Non-Shimano shifter"; }
        return "";
    }

    function getOperationString(slot as Number) as String {
        if (mSelectionSecurity[slot] == SECURITY_BLOCKED) { return "Security blocked"; }
        if (!mSlotError[slot].equals("")) { return mSlotError[slot]; }
        if (activeSlot() != slot) { return getDevStateString(slot); }
        if (mDevState[slot] == DS_PAIRING) { return "PAIR"; }
        if (mMgrState == MGR_SCANNING) { return "SCAN"; }
        if (mBondPending[slot]) {
            return mBatteryRead[slot] ? "READ OK · BOND" : "BOND · READ battery";
        }
        if (slot == DEV_DI2 && mDi2SerialPending) {
            return mBatteryRead[slot] ? "READ OK · READ serial" : "READ serial";
        }
        if (mBatteryRead[slot]) { return "READ OK"; }
        if (mBatteryChars[slot] != null) { return "READ battery"; }
        if (mDevState[slot] == DS_SUBSCRIBING) { return "SERVICE"; }
        return mProfileRegistered ? "Waiting for scan" : "BLE profile unavailable";
    }

    private function phaseForSlot(slot as Number) as Number {
        if (slot == DEV_HRM) { return PHASE_HRM; }
        if (slot == DEV_PM) { return PHASE_PM; }
        return PHASE_DI2;
    }

    private function waitPhaseForSlot(slot as Number) as Number {
        if (slot == DEV_HRM) { return PHASE_HRM_WAIT; }
        if (slot == DEV_PM) { return PHASE_PM_WAIT; }
        return PHASE_DI2_WAIT;
    }

    // ANT shifting only supplies manufacturer evidence (0 = unknown or not
    // connected) so known SRAM/Campagnolo stays ANT-only. The view clears it
    // when shifting broadcasts stop.
    function setShiftingManufacturer(manufacturerId as Number) as Void {
        mLiveDi2Manufacturer = manufacturerId;
    }

    private function isNonShimanoShifter() as Boolean {
        return mLiveDi2Manufacturer == AntBleAssociation.MFR_SRAM ||
            mLiveDi2Manufacturer == AntBleAssociation.MFR_CAMPAGNOLO;
    }


    private function invalidateReading(slot as Number) as Void {
        mAutomaticState[slot]["preferBle"] = false;
        mAutomaticState[slot]["sessionValid"] = false;
        mDevBatteryPct[slot] = -1;
        mBatterySourceName[slot] = "";
        mLastRefreshTick[slot] = 0;
    }

    protected function loadAssociationRecord(slot as Number) as Lang.Dictionary? {
        return AntBleAssociation.loadChecked(slot);
    }

    protected function associationMatchesSelection(slot as Number, record as Lang.Dictionary?) as Boolean {
        if (record == null || mSelectedResults[slot] == null) { return false; }
        return AntBleAssociation.sameBleIdentity(record["bleResult"], mSelectedResults[slot]);
    }

    function syncActivityPreferences() as Void {
        syncSelectedPreferences();
        for (var slot = 0; slot < DEV_COUNT; slot++) {
            try {
                var record = loadAssociationRecord(slot);
                var linkId = record != null ? record["antSerial"] as Number : 0;
                var linked = associationMatchesSelection(slot, record);
                mAutomaticState[slot]["linkId"] = linkId;
                mAutomaticState[slot]["linked"] = linked;
                mAutomaticState[slot]["linkName"] = record == null ? "" : AntBleAssociation.recordName(record);
                mAutomaticState[slot]["linkError"] = false;
            } catch (exLink) {
                mAutomaticState[slot]["linkError"] = true;
                mAutomaticState[slot]["linked"] = false;
            }
        }
    }

    function getLinkedAntName(slot as Number) as String {
        return mAutomaticState[slot]["linkName"] as String;
    }

    function getAntLinkStatus(slot as Number) as String {
        if (mAutomaticState[slot]["linkError"]) { return "Could not load ANT link"; }
        var name = getLinkedAntName(slot);
        if (name.equals("")) { return "Not linked"; }
        return mAutomaticState[slot]["linked"] ? name : name + " · Relink ANT+ sensor";
    }

    function getShiftingManufacturer() as Number {
        return mLiveDi2Manufacturer;
    }

    protected function automaticEligible(slot as Number) as Boolean {
        if (slot < 0 || slot >= DEV_COUNT || !mWant[slot] || !hasSelectedSensor(slot) ||
                mSelectionSecurity[slot] == SECURITY_BLOCKED) { return false; }
        // No live-data or ANT gate: batteries can be read when not riding. The
        // presence scan skips sensors that are not advertising.
        return slot != DEV_DI2 || !isNonShimanoShifter();
    }

    private function stampRequest(slot as Number) as Void {
        var sequence = (mAutomaticState[0]["sequence"] as Number) + 1;
        mAutomaticState[0]["sequence"] = sequence;
        mAutomaticState[slot]["order"] = sequence;
    }

    protected function updateAutomaticEligibility() as Void {
        // Stable same-frame order; arrivals in different frames retain FIFO.
        for (var index = 0; index < DEV_COUNT; index++) {
            var slot = index == 0 ? DEV_HRM : (index == 1 ? DEV_PM : DEV_DI2);
            var nowEligible = automaticEligible(slot);
            var wasEligible = mAutomaticState[slot]["eligible"];
            mAutomaticState[slot]["eligible"] = nowEligible;
            if (!nowEligible) {
                invalidateReading(slot);
                mAutomaticState[slot]["requested"] = false;
                continue;
            }
            var trigger = mAutomaticState[slot]["triggerTick"] as Number;
            if ((wasEligible && trigger > 0) || mRefreshRequested[slot] ||
                    mAutomaticState[slot]["requested"]) { continue; }
            if (trigger > 0 && mTickCount - trigger < TRIGGER_COOLDOWN) { continue; }
            if ((activeSlot() == slot || mPendingPairSlot == slot) &&
                    mAutomaticState[slot]["sessionValid"]) { continue; }
            stampRequest(slot);
            mAutomaticState[slot]["requested"] = true;
            mAutomaticState[slot]["triggerTick"] = mTickCount > 0 ? mTickCount : 1;
            mNeedsRefresh[slot] = true;
            mFailedRetryTick[slot] = 0;
        }
    }

    function shouldDisplayBleBattery(slot as Number) as Boolean {
        if (slot < 0 || slot >= DEV_COUNT || !automaticEligible(slot)) { return false; }
        return mDevBatteryPct[slot] >= 0;
    }

    private function scanBleNameFromResult(result as BluetoothLowEnergy.ScanResult) as String {
        try {
            var dn = result.getDeviceName();
            if (dn != null && !dn.equals("")) {
                return dn;
            }
        } catch (ex) {}
        return "";
    }

    function start() as Void {
        try {
            mBatterySvcUuid = BluetoothLowEnergy.stringToUuid("0000180f-0000-1000-8000-00805f9b34fb");
            mBatteryCharUuid = BluetoothLowEnergy.stringToUuid("00002a19-0000-1000-8000-00805f9b34fb");
            mDevInfoSvcUuid = BluetoothLowEnergy.stringToUuid("0000180a-0000-1000-8000-00805f9b34fb");
            mSerialCharUuid = BluetoothLowEnergy.stringToUuid("00002a25-0000-1000-8000-00805f9b34fb");

            // Selections are loaded by the constructor; this also loads the ANT links once.
            syncActivityPreferences();
            registerProfile();
        } catch (ex) {
            mMgrState = MGR_ERROR;
            mErrorMsg = "init:" + ex.getErrorMessage();
        }
    }

    function stop() as Void {
        // Mark this manager inactive before native calls can dispatch callbacks.
        mMgrState = MGR_OFF;
        mProfileRegistered = false;
        mPairingSlot = -1;
        mSubscribingSlot = -1;
        mPendingPairSlot = -1;
        mPendingPairResult = null;
        mPendingPairName = "";
        clearPresence();
        if (!BleSensorSelection.isScanActive()) {
            try {
                setRadioScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            } catch (ex) {}
        }
        for (var i = 0; i < DEV_COUNT; i++) {
            var device = mDevices[i];
            if (i == DEV_HRM && device != null) { mRetiredHrm = device; }
            mDevices[i] = null;
            mBatteryChars[i] = null;
            mSerialChars[i] = null;
            mDevState[i] = DS_IDLE;
            mBondRequested[i] = false;
            if (device != null) {
                try { unpair(device as BluetoothLowEnergy.Device); } catch (ex) {}
            }
        }
        mDi2SerialReadAttempts = 0;
        mDi2SerialPending = false;
        mPhase = PHASE_IDLE;
    }

    function compute() as Void {
        if (mMgrState == MGR_OFF) { return; }
        if (BleSensorSelection.isScanActive()) {
            mSettingsScanPaused = true;
            return;
        }
        if (mSettingsScanPaused) {
            mSettingsScanPaused = false;
            // Pick up a selection saved while the settings scanner held the radio, once.
            syncActivityPreferences();
            if (mMgrState == MGR_SCANNING) { mMgrState = MGR_RUNNING; }
            mPendingPairSlot = -1;
            mPendingPairResult = null;
            mPendingPairName = "";
            try {
                if (mProfileRegistered) { BluetoothLowEnergy.setDelegate(self); }
            } catch (exResume) {
                mMgrState = MGR_ERROR;
                mErrorMsg = "delegate:" + exResume.getErrorMessage();
                mErrorRetryTick = mTickCount + mErrorBackoff;
            }
        }
        try {
            computeTick();
        } catch (ex) {
            mErrorMsg = "cmp:" + ex.getErrorMessage();
            try { setRadioScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (ex2) {}
            mMgrState = MGR_ERROR;
        }
    }

    function pauseForSettingsScan() as Void {
        if (mSettingsScanPaused) { return; }
        // Invalidate pending work before disconnect callbacks can run.
        mSettingsScanPaused = true;
        clearPresence();
        mPairingSlot = -1;
        mSubscribingSlot = -1;
        mPendingPairSlot = -1;
        mPendingPairResult = null;
        mPendingPairName = "";
        for (var slot = 0; slot < DEV_COUNT; slot++) {
            var device = mDevices[slot];
            if (slot == DEV_HRM && device != null) { mRetiredHrm = device; }
            mDevices[slot] = null;
            mBatteryChars[slot] = null;
            mSerialChars[slot] = null;
            mDevState[slot] = DS_DISCONNECTED;
            mBondPending[slot] = false;
            mSecureStrategyActive[slot] = false;
            if (device != null) {
                try { unpair(device); } catch (ex) {}
            }
        }
        try { setRadioScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (exScan) {}
        mDi2SerialPending = false;
        mPhase = PHASE_IDLE;
        if (mMgrState != MGR_OFF) { mMgrState = MGR_RUNNING; }
    }

    function settingsSelectionChanged() as Void {
        // Synchronize metadata and invalidate forgotten readings while paused.
        syncActivityPreferences();
        if (BleSensorSelection.isScanActive()) { return; }
        if (mMgrState == MGR_OFF) { return; }
        mSettingsScanPaused = false;
        mPendingPairSlot = -1;
        mPendingPairResult = null;
        mPendingPairName = "";
        try {
            if (mProfileRegistered) { BluetoothLowEnergy.setDelegate(self); }
        } catch (ex) {
            mMgrState = MGR_ERROR;
            mErrorMsg = "delegate:" + ex.getErrorMessage();
            mErrorRetryTick = mTickCount + mErrorBackoff;
        }
    }

    protected function computeTick() as Void {
        mTickCount++;
        updateAutomaticEligibility();
        cancelAutomaticWorkIfIneligible();
        if (expireActiveSampleIfNeeded()) { return; }
        refreshActiveHrmConnection();
        processPendingPair();

        if (mPhase == PHASE_IDLE && mMgrState == MGR_ERROR) {
            mMgrState = MGR_IDLE;
        }

        if (mMgrState == MGR_ERROR && mProfileRegistered) {
            if (mTickCount >= mErrorRetryTick) {
                mErrorRetryTick = mTickCount + mErrorBackoff;
                mErrorBackoff = nextBackoff(mErrorBackoff);
                mMgrState = MGR_RUNNING;
            }
            return;
        }

        if (mPhase == PHASE_IDLE) {
            computeIdle();
            return;
        }

        var elapsed = mTickCount - mPhaseStartTick;

        if (mPhase == PHASE_HRM) {
            computeBriefPhase(DEV_HRM, elapsed);
        } else if (mPhase == PHASE_HRM_WAIT) {
            if (elapsed >= UNPAIR_WAIT) {
                goIdle();
            }
        } else if (mPhase == PHASE_PM) {
            computeBriefPhase(DEV_PM, elapsed);
        } else if (mPhase == PHASE_PM_WAIT) {
            if (elapsed >= UNPAIR_WAIT) {
                goIdle();
            }
        } else if (mPhase == PHASE_DI2) {
            computeBriefPhase(DEV_DI2, elapsed);
        } else if (mPhase == PHASE_DI2_WAIT) {
            if (elapsed >= UNPAIR_WAIT) {
                goIdle();
            }
        }
    }

    private function cancelAutomaticWorkIfIneligible() as Void {
        var slot = activeSlot();
        if (slot < 0 || mAutomaticState[slot]["manual"] || automaticEligible(slot)) { return; }
        mAutomaticState[slot]["requested"] = false;
        var connecting = mMgrState == MGR_SCANNING || mPendingPairSlot == slot ||
            mDevState[slot] == DS_PAIRING || mDevices[slot] == null;
        if (!connecting) { return; }
        stopScanning();
        forceDisconnectSlot(slot);
        mAutomaticState[slot]["manual"] = false;
        mNeedsRefresh[slot] = true;
        mPhase = waitPhaseForSlot(slot);
        mPhaseStartTick = mTickCount;
        mMgrState = MGR_RUNNING;
    }

    private function nextBackoff(current as Number) as Number {
        var next = current * 2;
        if (next > MAX_SCAN_BACKOFF) { return MAX_SCAN_BACKOFF; }
        return next;
    }

    private function handlePairTimeout(slot as Number, label as String) as Void {
        if (mDevState[slot] != DS_PAIRING) { return; }
        var timeout = PAIR_TIMEOUT;
        var elapsed = mTickCount - mPairStartTick;
        if (elapsed > 0 && elapsed % 10 == 0) {
            SensorBatteryDebug.connection("pair waiting slot=" + slot + " elapsed=" + elapsed, mDevices[slot]);
        }
        if (elapsed < timeout) { return; }
        if (slot == DEV_HRM) {
            if (!mHrmPairNotice) {
                mHrmPairNotice = true;
                SensorBatteryDebug.log("HRM pair pending at 30 ticks; retaining request until sample deadline");
            }
            return;
        }
        SensorBatteryDebug.log("pair timeout slot=" + slot + " elapsed=" + (mTickCount - mPairStartTick) + " limit=" + timeout);
        SensorBatteryDebug.radio();
        SensorBatteryDebug.paired("before timeout cleanup", mDevices[slot]);

        if (mDevices[slot] != null) {
            try { unpair(mDevices[slot] as BluetoothLowEnergy.Device); } catch (ex) {}
        }
        mDevices[slot] = null;
        mPairingSlot = -1;
        mDevState[slot] = DS_DISCONNECTED;
        mIdentityTrusted[slot] = false;
        mErrorMsg = label;
        mSlotError[slot] = "No connection" + securityHint(slot);
    }

    // Says whether this attempt also asked to bond, which some sensors drop the link for.
    private function securityHint(slot as Number) as String {
        return (mSecureStrategyActive[slot] || mBondPending[slot]) ? " · bonding" : "";
    }

    private function expireActiveSampleIfNeeded() as Boolean {
        var slot = activeSlot();
        if (slot < 0 || mPhase == PHASE_IDLE || mPhase == PHASE_HRM_WAIT ||
                mPhase == PHASE_PM_WAIT || mPhase == PHASE_DI2_WAIT ||
                mTickCount - mPhaseStartTick < sampleTimeout(slot)) { return false; }

        SensorBatteryDebug.log("sample deadline slot=" + slot + " state=" + mDevState[slot] + " priorError=" + mSlotError[slot]);
        if (slot != DEV_HRM || mSlotError[slot].equals("")) {
            mSlotError[slot] = slot == DEV_HRM && mDevState[slot] == DS_PAIRING ? "No connection" : "Sample timed out";
        }
        if (mBondPending[slot]) {
            if (selectedIsBonded(slot)) { markBonded(slot); }
            else { markOpenIfUnconfirmed(slot); }
        }
        finishSample(slot, mBatteryRead[slot]);
        forceDisconnectSlot(slot);
        mPhase = waitPhaseForSlot(slot);
        mPhaseStartTick = mTickCount;
        return true;
    }


    private function beginSamplePhase(slot as Number) as Void {
        SensorBatteryDebug.log("sample start slot=" + slot + " tick=" + mTickCount + " limit=" + sampleTimeout(slot) + " selected=" + mSelectedNames[slot] + " security=" + mSelectionSecurity[slot]);
        if ((slot == DEV_HRM || slot == DEV_PM) && mRetryCount[slot] == 0) {
            mScanPauseUntilTick = mTickCount;
        }
        mPhase = phaseForSlot(slot);
        mPhaseStartTick = mTickCount;
        if (slot == DEV_HRM) { mHrmPairNotice = false; }
        reconcileSelectionSecurity(slot);
        mBatteryRead[slot] = false;
        mSlotError[slot] = "";
        mLastOutcome[slot] = "Finding selected sensor";
        mErrorMsg = "";
        mDeviceName[slot] = "";
        mAutomaticState[slot]["sessionValid"] = automaticEligible(slot);
        mAutomaticState[slot]["manual"] = mRefreshRequested[slot];
        mRefreshRequested[slot] = false;
        mAutomaticState[slot]["requested"] = false;
        mAutomaticState[slot]["preferBle"] = false;
        mAutomaticState[slot]["order"] = 0;
        mBondRequested[slot] = false;
        mBondPending[slot] = false;
        mSecureStrategyActive[slot] = false;
        if (slot == DEV_DI2) { mDi2SerialPending = false; }
        // The presence scan only proves the sensor is advertising. computeBriefPhase()
        // starts this sample's own scan session and pairs from a fresh advertisement.
        mSeenResults[slot] = null;
    }

    // As 1.4.0 did: on Edge 530 an HRM paired from the presence-scan result never connects,
    // and a session left running from the presence scan does not report it again. Start
    // a new session one tick after the presence scan stopped.
    private function startSampleScan(slot as Number) as Void {
        mScanStartTick = mTickCount;
        try {
            setRadioScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            mActivityScanActive = true;
            mMgrState = MGR_SCANNING;
        } catch (ex) {
            mSlotError[slot] = "Scan failed";
        }
    }

    // Live scan callbacks during a sample queue the selected sensor's advertisement;
    // pairDevice() still runs from compute() via processPendingPair().
    private function queueLivePair(scanResults as BluetoothLowEnergy.Iterator) as Void {
        var slot = activeSlot();
        if (slot < 0 || !mActivityScanActive || mPairingSlot >= 0 || mPendingPairSlot >= 0 ||
                !needsDevice(slot) || mRejectSelectedUnsecured[slot]) { return; }
        for (var sr = scanResults.next(); sr != null; sr = scanResults.next()) {
            var result = sr as BluetoothLowEnergy.ScanResult;
            if (!matchesSelectedSensor(slot, result)) { continue; }
            SensorBatteryDebug.log("advertisement matched slot=" + slot + " tick=" + mTickCount);
            SensorBatteryDebug.scan(result, slot);
            mPendingPairSlot = slot;
            mPendingPairResult = result;
            mPendingPairName = scanBleNameFromResult(result);
            if (mPendingPairName.equals("")) { mPendingPairName = mSelectedNames[slot]; }
            return;
        }
    }

    private function computeBriefPhase(slot as Number, elapsed as Number) as Void {
        if (slot != DEV_DI2 && !mWant[slot]) {
            forceDisconnectSlot(slot);
            mPhase = waitPhaseForSlot(slot);
            mPhaseStartTick = mTickCount;
            return;
        }

        if (elapsed >= sampleTimeout(slot)) { return; }
        if (mScanStartTick < mPhaseStartTick && mBatteryChars[slot] == null) {
            startSampleScan(slot);
        } else if (mActivityScanActive && mPendingPairSlot != slot && mTickCount - mScanStartTick >= SCAN_WINDOW) {
            stopScanning();
            if (mSlotError[slot].equals("")) { mSlotError[slot] = "Advertisement lost"; }
            finishSample(slot, false);
            forceDisconnectSlot(slot);
            mPhase = waitPhaseForSlot(slot);
            mPhaseStartTick = mTickCount;
            return;
        }
        handlePairTimeout(slot, slot == DEV_HRM ? "pair timeout" :
            (slot == DEV_PM ? "pm pair timeout" : "di2 pair timeout"));

        var serialPending = slot == DEV_DI2 && mDi2SerialPending;
        if ((mBatteryRead[slot] && !mBondPending[slot] && !serialPending) ||
                elapsed >= sampleTimeout(slot)) {
            if (mBondPending[slot]) {
                if (selectedIsBonded(slot)) { markBonded(slot); }
                else { markOpenIfUnconfirmed(slot); }
            }
            finishSample(slot, mBatteryRead[slot]);
            forceDisconnectSlot(slot);
            mPhase = waitPhaseForSlot(slot);
            mPhaseStartTick = mTickCount;
        }
    }


    function setSelectedSensor(slot as Number, result as BluetoothLowEnergy.ScanResult, name as String) as Void {
        if (slot < 0 || slot >= DEV_COUNT) { return; }
        var sameSelection = matchesSelectedSensor(slot, result);
        var preservedSerial = matchesSelectedSensor(slot, result) ? mSelectedBleSerials[slot] : "";
        var security = sameSelection ? mSelectionSecurity[slot] : SECURITY_NEW_SELECTION;
        if (!saveSelectionRecord(slot, result, name, security)) { return; }
        mSelectedResults[slot] = result;
        mSelectedNames[slot] = name;
        mSelectedBleSerials[slot] = preservedSerial;
        mSelectionSecurity[slot] = security;
        if (sameSelection) { return; }
        mRejectSelectedUnsecured[slot] = false;
        AntBleAssociation.clear(slot);
        restartSlotForSelectionChange(slot, true);
    }

    protected function matchesSelectedSensor(slot as Number, result as BluetoothLowEnergy.ScanResult) as Boolean {
        if (slot < 0 || slot >= DEV_COUNT || mSelectedResults[slot] == null || result == null) { return false; }
        try { return result.isSameDevice(mSelectedResults[slot] as BluetoothLowEnergy.ScanResult); } catch (ex) {}
        return false;
    }

    protected function rejectsSelectedFallback(slot as Number) as Boolean {
        return slot >= 0 && slot < DEV_COUNT && mRejectSelectedUnsecured[slot];
    }

    function clearSelectedSensor(slot as Number, result as BluetoothLowEnergy.ScanResult?) as Void {
        if (slot < 0 || slot >= DEV_COUNT) { return; }
        if (result != null && !matchesSelectedSensor(slot, result as BluetoothLowEnergy.ScanResult)) { return; }
        if (!clearSelectionRecord(slot)) { return; }
        mSelectedResults[slot] = null;
        mSelectedNames[slot] = "";
        mSelectedBleSerials[slot] = "";
        mSelectionSecurity[slot] = SECURITY_UNCONFIRMED;
        mRejectSelectedUnsecured[slot] = false;
        AntBleAssociation.clear(slot);
        restartSlotForSelectionChange(slot, false);
    }

    private function sameStoredResult(left as BluetoothLowEnergy.ScanResult?, right as BluetoothLowEnergy.ScanResult?) as Boolean {
        if (left == null || right == null) { return left == null && right == null; }
        try { return (left as BluetoothLowEnergy.ScanResult).isSameDevice(right as BluetoothLowEnergy.ScanResult); } catch (ex) {}
        return false;
    }

    private function restartSlotForSelectionChange(slot as Number, selected as Boolean) as Void {
        mSeenResults[slot] = null;
        mPresenceMisses[slot] = 0;
        mIdentityStale[slot] = true;
        mScanSeenCount[slot] = 0;
        mScanNameCount[slot] = 0;
        var wasActive = activeSlot() == slot || mPairingSlot == slot || mPendingPairSlot == slot || mDevices[slot] != null;
        if (wasActive) {
            forceDisconnectSlot(slot);
            stopScanning();
        } else {
            mPendingPairSlot = mPendingPairSlot == slot ? -1 : mPendingPairSlot;
            if (mPendingPairSlot < 0) { mPendingPairResult = null; mPendingPairName = ""; }
            mDevices[slot] = null;
            mBatteryChars[slot] = null;
            mSerialChars[slot] = null;
            mDevState[slot] = DS_DISCONNECTED;
        }
        mDeviceName[slot] = "";
        mBatterySourceName[slot] = "";
        mDevSerial[slot] = "";
        mDevBatteryPct[slot] = -1;
        mBatteryRead[slot] = false;
        mRetryCount[slot] = 0;
        mFailedRetryTick[slot] = 0;
        mLastRefreshTick[slot] = 0;
        mNeedsRefresh[slot] = true;
        mLastOutcome[slot] = selected ? "Waiting to read" : "Select BLE sensor";
        mSlotError[slot] = "";
        mRefreshRequested[slot] = false;
        mAutomaticState[slot]["requested"] = false;
        mAutomaticState[slot]["triggerTick"] = 0;
        mAutomaticState[slot]["eligible"] = false;
        mAutomaticState[slot]["sessionValid"] = false;
        mAutomaticState[slot]["order"] = 0;
        mAutomaticState[slot]["manual"] = false;
        mAutomaticState[slot]["preferBle"] = false;
        mAutomaticState[slot]["order"] = 0;
        mBondRequested[slot] = false;
        mBondPending[slot] = false;
        mSecureStrategyActive[slot] = false;
        if (slot == DEV_DI2) { mDi2SerialPending = false; }
        if (mPhase == phaseForSlot(slot)) {
            mPhase = selected ? phaseForSlot(slot) : waitPhaseForSlot(slot);
            mPhaseStartTick = mTickCount;
        }
    }

    // A persisted ScanResult can lose enough identity across deserialization that
    // isSameDevice() reports a change every read (Edge firmware). Identical name, BLE
    // serial and security still mean the same selection, so a stale comparison must not
    // restart the sample. A cleared or different record still restarts.
    private function selectionUnchanged(slot as Number, nextResult as BluetoothLowEnergy.ScanResult?,
            nextName as String, nextSerial as String, nextSecurity as Number) as Boolean {
        var cached = mSelectedResults[slot];
        if (cached == null || nextResult == null) { return cached == null && nextResult == null; }
        if (sameStoredResult(cached, nextResult)) { return true; }
        return mSelectedNames[slot].equals(nextName) && mSelectedBleSerials[slot].equals(nextSerial) &&
            mSelectionSecurity[slot] == nextSecurity;
    }

    private function syncSelectedPreferences() as Void {
        for (var slot = 0; slot < DEV_COUNT; slot++) {
            var stored = null;
            try { stored = loadSelectionRecord(slot); } catch (exRead) { continue; }
            var nextResult = stored != null ? stored["result"] as BluetoothLowEnergy.ScanResult? : null;
            var nextName = stored != null ? stored["name"] as String : "";
            var nextSerial = "";
            if (stored != null) {
                var serialValue = stored["bleSerial"];
                if (serialValue instanceof String) { nextSerial = serialValue as String; }
            }
            var nextSecurity = stored != null
                ? BleBatteryStorage.selectionSecurity(stored as Lang.Dictionary) : SECURITY_UNCONFIRMED;
            if (!selectionUnchanged(slot, nextResult, nextName, nextSerial, nextSecurity)) {
                mSelectedResults[slot] = nextResult;
                mSelectedNames[slot] = nextName;
                mSelectedBleSerials[slot] = nextSerial;
                mSelectionSecurity[slot] = nextSecurity;
                mRejectSelectedUnsecured[slot] = nextSecurity == SECURITY_BLOCKED;
                mBondRequested[slot] = nextSecurity == SECURITY_ENROLLMENT_PENDING ||
                    nextSecurity == SECURITY_BONDED || nextSecurity == SECURITY_OPEN || nextSecurity == SECURITY_BLOCKED;
                mBondPending[slot] = false;
                restartSlotForSelectionChange(slot, nextResult != null);
            } else if (stored != null) {
                var previousSecurity = mSelectionSecurity[slot];
                mSelectedNames[slot] = nextName;
                mSelectedBleSerials[slot] = nextSerial;
                mSelectionSecurity[slot] = nextSecurity;
                if (nextSecurity == SECURITY_NEW_SELECTION && previousSecurity != SECURITY_NEW_SELECTION) {
                    // Re-selecting the same entry is an explicit user retry.
                    mRejectSelectedUnsecured[slot] = false;
                    mBondRequested[slot] = false;
                    mBondPending[slot] = false;
                    restartSlotForSelectionChange(slot, true);
                } else if (nextSecurity == SECURITY_BLOCKED) {
                    mRejectSelectedUnsecured[slot] = true;
                }
            }
        }
    }

    private function markOpenIfUnconfirmed(slot as Number) as Void {
        if (mSelectionSecurity[slot] == SECURITY_ENROLLMENT_PENDING ||
                mSelectionSecurity[slot] == SECURITY_UNCONFIRMED ||
                mSelectionSecurity[slot] == SECURITY_NEW_SELECTION) {
            mSelectionSecurity[slot] = SECURITY_OPEN;
            updateSelectionSecurity(slot, SECURITY_OPEN);
        }
        mBondPending[slot] = false;
    }

    private function reconcileSelectionSecurity(slot as Number) as Void {
        if (mSelectedResults[slot] == null) { return; }
        if (mSelectionSecurity[slot] == SECURITY_BONDED ||
                mSelectionSecurity[slot] == SECURITY_OPEN ||
                mSelectionSecurity[slot] == SECURITY_BLOCKED ||
                mSelectionSecurity[slot] == SECURITY_NEW_SELECTION) { return; }
        if (selectedIsBonded(slot)) {
            markBonded(slot);
        } else {
            // A prior app instance may have ended during enrollment. Do not
            // launch another system prompt without a fresh picker selection.
            markOpenIfUnconfirmed(slot);
        }
    }

    private function markBonded(slot as Number) as Void {
        mSelectionSecurity[slot] = SECURITY_BONDED;
        mBondPending[slot] = false;
        mBondRequested[slot] = true;
        updateSelectionSecurity(slot, SECURITY_BONDED);
    }

    private function markSecurityBlocked(slot as Number, reason as String) as Void {
        mSelectionSecurity[slot] = SECURITY_BLOCKED;
        mBondPending[slot] = false;
        mBondRequested[slot] = true;
        mRejectSelectedUnsecured[slot] = true;
        updateSelectionSecurity(slot, SECURITY_BLOCKED);
        mErrorMsg = reason;
    }

    private function needsRefresh(slot as Number) as Boolean {
        if (!slotCanSample(slot)) { return false; }
        if (mRefreshRequested[slot]) { return true; }
        if (!automaticEligible(slot)) { return false; }
        if (mAutomaticState[slot]["requested"]) { return true; }
        if (mFailedRetryTick[slot] > 0) { return mTickCount >= mFailedRetryTick[slot]; }
        var lastTrigger = mAutomaticState[slot]["triggerTick"] as Number;
        if (mLastRefreshTick[slot] == 0 && lastTrigger > 0 && mTickCount - lastTrigger < TRIGGER_COOLDOWN) { return false; }
        if (mLastRefreshTick[slot] == 0) { return true; }
        var interval = refreshInterval(slot);
        return (mTickCount - mLastRefreshTick[slot]) >= interval;
    }

    // The scheduler and debug queue both call this comparator.
    protected function nextQueuedSlot(excludeMask as Number) as Number {
        var best = -1;
        var bestPriority = 3;
        var bestOrder = 0x7fffffff;
        for (var index = 0; index < DEV_COUNT; index++) {
            var slot = index == 0 ? DEV_HRM : (index == 1 ? DEV_PM : DEV_DI2);
            if ((excludeMask & (1 << slot)) != 0 || activeSlot() == slot || !needsRefresh(slot)) { continue; }
            var priority = mRefreshRequested[slot] ? 0 : (mAutomaticState[slot]["requested"] ? 1 : 2);
            var order = mAutomaticState[slot]["order"] as Number;
            if (priority == 2) {
                order = mFailedRetryTick[slot] > 0 ? mFailedRetryTick[slot] :
                    (mLastRefreshTick[slot] == 0 ? 0 : mLastRefreshTick[slot] + refreshInterval(slot));
            }
            if (best < 0 || priority < bestPriority || (priority == bestPriority && order < bestOrder)) {
                best = slot;
                bestPriority = priority;
                bestOrder = order;
            }
        }
        return best;
    }

    protected function pairedDevices() as BluetoothLowEnergy.Iterator {
        return BluetoothLowEnergy.getPairedDevices();
    }

    private function connectedSelectedHrm() as BluetoothLowEnergy.Device? {
        var name = mSelectedNames[DEV_HRM];
        if (!mProfileRegistered || name.equals("")) { return null; }
        // Device exposes a GAP name but no ScanResult/address. A duplicate name
        // among connected devices is ambiguous even if only one exposes a battery.
        try {
            var devices = pairedDevices();
            var match = null as BluetoothLowEnergy.Device?;
            for (var item = devices.next(); item != null; item = devices.next()) {
                var device = item as BluetoothLowEnergy.Device;
                if (!device.isConnected() || !name.equals(device.getName())) { continue; }
                if (match != null) { return null; }
                match = device;
            }
            if (match != null) {
                var service = (match as BluetoothLowEnergy.Device).getService(mBatterySvcUuid as BluetoothLowEnergy.Uuid);
                if (service != null && service.getCharacteristic(mBatteryCharUuid as BluetoothLowEnergy.Uuid) != null) { return match; }
            }
        } catch (ex) {}
        return null;
    }

    private function reuseHrmConnection(device as BluetoothLowEnergy.Device) as Void {
        stopScanning();
        mPendingPairSlot = -1;
        mPendingPairResult = null;
        mPendingPairName = "";
        mSharedHrm = device;
        mPresenceMisses[DEV_HRM] = 0;
        mDeviceName[DEV_HRM] = mSelectedNames[DEV_HRM];
        SensorBatteryDebug.connection("reuse existing HRM link", device);
        subscribeToServices(device, DEV_HRM);
    }

    private function refreshActiveHrmConnection() as Void {
        if (activeSlot() != DEV_HRM || !mProfileRegistered || mSettingsScanPaused ||
                BleSensorSelection.isScanActive() || mBatteryRead[DEV_HRM] ||
                mBatteryChars[DEV_HRM] != null) { return; }
        var owned = mDevices[DEV_HRM];
        if (owned != null) {
            if (mPairingSlot == DEV_HRM && mDevState[DEV_HRM] == DS_PAIRING) {
                try {
                    if (owned.isConnected()) {
                        SensorBatteryDebug.log("HRM connection detected by polling");
                        onConnectedStateChanged(owned, BluetoothLowEnergy.CONNECTION_STATE_CONNECTED);
                    }
                } catch (ex) { SensorBatteryDebug.log("HRM connection poll error=" + ex.getErrorMessage()); }
            }
            return;
        }
        if (mPairingSlot >= 0 || (mDevState[DEV_HRM] != DS_IDLE &&
                mDevState[DEV_HRM] != DS_DISCONNECTED)) { return; }
        var connected = connectedSelectedHrm();
        if (connected != null) { reuseHrmConnection(connected); }
    }

    private function computeIdle() as Void {
        if (mPresenceMask != 0) {
            if (!presenceComplete() && mTickCount - mScanStartTick < SCAN_WINDOW) { return; }
            finishPresenceScan();
        }
        if (mTickCount < mScanPauseUntilTick) { return; }
        var next = nextQueuedSlot(0);
        if (next < 0) { return; }
        var connected = needsRefresh(DEV_HRM) ? connectedSelectedHrm() : null;
        // Preserve queue priority when an already connected strap is ready
        // but a higher-priority sensor still needs its presence scan.
        if (next == DEV_HRM && connected != null) {
            beginSamplePhase(DEV_HRM);
            reuseHrmConnection(connected);
            if (!mSlotError[DEV_HRM].equals("")) {
                // The link changed during discovery/read setup. Reacquire normally.
                mBatteryChars[DEV_HRM] = null;
                mDevState[DEV_HRM] = DS_DISCONNECTED;
                mSlotError[DEV_HRM] = "";
            }
            return;
        }
        // Sample sensors seen by the last presence scan, HRM -> PM -> Di2 on ties.
        var unseen = 0;
        for (var i = 0; i < DEV_COUNT; i++) {
            if (mSeenResults[i] == null || (i == DEV_HRM && connected != null)) { unseen |= 1 << i; }
        }
        var slot = nextQueuedSlot(unseen);
        if (slot >= 0) {
            mNeedsRefresh[slot] = true;
            beginSamplePhase(slot);
            return;
        }
        var due = 0;
        for (var i = 0; i < DEV_COUNT; i++) {
            if (needsRefresh(i)) { due |= 1 << i; }
        }
        if (connected != null) { due &= ~(1 << DEV_HRM); }
        if (due != 0) { startPresenceScan(due); }
    }

    // One shared scan window finds which due selected sensors are advertising.
    private function startPresenceScan(due as Number) as Void {
        if (BleSensorSelection.isScanActive()) { return; }
        for (var i = 0; i < DEV_COUNT; i++) {
            mSeenResults[i] = null;
            if ((due & (1 << i)) != 0) {
                mLastOutcome[i] = "Looking for sensor";
                mScanSeenCount[i] = 0;
                mScanNameCount[i] = 0;
            }
        }
        mScanResultCount = 0;
        mPresenceMask = due;
        mScanStartTick = mTickCount;
        if (!mProfileRegistered) { return; }
        try {
            setRadioScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            mMgrState = MGR_SCANNING;
            mActivityScanActive = true;
            mErrorBackoff = 30;
        } catch (ex) {
            mMgrState = MGR_ERROR;
            mErrorMsg = "scan:" + ex.getErrorMessage();
            mErrorRetryTick = mTickCount + mErrorBackoff;
        }
    }

    private function clearPresence() as Void {
        mPresenceMask = 0;
        for (var i = 0; i < DEV_COUNT; i++) { mSeenResults[i] = null; }
    }

    private function presenceComplete() as Boolean {
        for (var i = 0; i < DEV_COUNT; i++) {
            if ((mPresenceMask & (1 << i)) != 0 && mSeenResults[i] == null) { return false; }
        }
        return true;
    }

    private function finishPresenceScan() as Void {
        var mask = mPresenceMask;
        mPresenceMask = 0;
        stopScanning();
        for (var slot = 0; slot < DEV_COUNT; slot++) {
            if ((mask & (1 << slot)) == 0) { continue; }
            if (mSeenResults[slot] != null) {
                mPresenceMisses[slot] = 0;
                continue;
            }
            // Asleep, out of range, or held by another BLE connection (e.g. the Edge itself).
            mRefreshRequested[slot] = false;
            mAutomaticState[slot]["requested"] = false;
            mAutomaticState[slot]["manual"] = false;
            mAutomaticState[slot]["order"] = 0;
            mPresenceMisses[slot]++;
            mSlotError[slot] = notSeenReason(slot);
            finishSample(slot, false);
        }
    }

    // Tell apart "the radio heard nothing", "something with our name but a lost identity",
    // and "an ANT-only or externally connected sensor" so the row explains the failure.
    private function notSeenReason(slot as Number) as String {
        if (!mProfileRegistered) { return "BLE profile unavailable"; }
        if (mScanNameCount[slot] > 0) { return "No BLE match - reselect sensor"; }
        return "Not advertising (ANT-only or in use)";
    }

    protected function recordPresence(scanResults as BluetoothLowEnergy.Iterator) as Void {
        if (mPresenceMask == 0) { queueLivePair(scanResults); return; }
        for (var sr = scanResults.next(); sr != null; sr = scanResults.next()) {
            var result = sr as BluetoothLowEnergy.ScanResult;
            mScanResultCount++;
            var liveName = scanResultName(result);
            for (var slot = 0; slot < DEV_COUNT; slot++) {
                if ((mPresenceMask & (1 << slot)) == 0 || mRejectSelectedUnsecured[slot]) { continue; }
                if (matchesSelectedSensor(slot, result)) {
                    mSeenResults[slot] = result;
                    mScanSeenCount[slot]++;
                    mIdentityStale[slot] = false;
                    continue;
                }
                if (mSeenResults[slot] != null || liveName.equals("") ||
                        !liveName.equals(mSelectedNames[slot])) { continue; }
                mScanNameCount[slot]++;
                // This window counts as one unmatched scan too: adopt on the second in a row.
                if (!mIdentityStale[slot] || mPresenceMisses[slot] + 1 < IDENTITY_REPAIR_MISSES ||
                        !sameServiceSet(slot, result)) { continue; }
                // A repair that cannot be persisted is not a match; keep it a miss.
                if (!adoptSelectedIdentity(slot, result)) { continue; }
                mSeenResults[slot] = result;
                mScanSeenCount[slot]++;
            }
        }
    }

    private function scanResultName(result as BluetoothLowEnergy.ScanResult) as String {
        try {
            var name = result.getDeviceName();
            if (name instanceof String) { return name as String; }
        } catch (ex) {}
        return "";
    }

    // Conservative repair gate: same name is not enough, at least one advertised service
    // must match the saved result so a look-alike sensor with the same label is refused.
    private function sameServiceSet(slot as Number, result as BluetoothLowEnergy.ScanResult) as Boolean {
        var stored = mSelectedResults[slot];
        if (stored == null) { return false; }
        var liveUuids = null;
        try { liveUuids = result.getServiceUuids(); } catch (exLive) { return false; }
        for (var live = liveUuids.next(); live != null; live = liveUuids.next()) {
            var storedUuids = null;
            try {
                storedUuids = (stored as BluetoothLowEnergy.ScanResult).getServiceUuids();
            } catch (exStored) { return false; }
            for (var kept = storedUuids.next(); kept != null; kept = storedUuids.next()) {
                try {
                    if ((kept as Lang.Object).equals(live as Lang.Object)) { return true; }
                } catch (exEquals) {}
            }
        }
        return false;
    }

    private function adoptSelectedIdentity(slot as Number, result as BluetoothLowEnergy.ScanResult) as Boolean {
        var security = mSelectionSecurity[slot];
        if (!saveSelectionRecord(slot, result, mSelectedNames[slot], security)) { return false; }
        mSelectedResults[slot] = result;
        mIdentityStale[slot] = false;
        mSlotError[slot] = "";
        mLastOutcome[slot] = "Re-matched by name";
        return true;
    }

    function getScanDebug(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT || mScanResultCount == 0) { return ""; }
        return "seen " + mScanSeenCount[slot].format("%d") + "/" + mScanResultCount.format("%d");
    }

    private function categoryLabel(slot as Number) as String {
        return slot == DEV_HRM ? "HRM" : (slot == DEV_PM ? "PM" : "Di2");
    }

    function getQueueDebugString() as String {
        var text = "";
        var excluded = 0;
        for (var i = 0; i < DEV_COUNT; i++) {
            var slot = nextQueuedSlot(excluded);
            if (slot < 0) { break; }
            if (!text.equals("")) { text += " > "; }
            text += categoryLabel(slot);
            excluded |= 1 << slot;
        }
        return text;
    }

    function getBleOverview() as String {
        var manager = getMgrStateString();
        var phase = getPhaseString();
        var text = "BLE: " + manager + (manager.equals(phase) ? "" : " " + phase);
        var slot = activeSlot();
        if (slot >= 0) {
            text += " · " + getOperationString(slot) + " · " +
                (mTickCount - mPhaseStartTick).format("%d") + "/" + sampleTimeout(slot).format("%d");
        }
        if (!mErrorMsg.equals("")) { text += " E:" + mErrorMsg; }
        return text;
    }

    function getDebugSensorName(slot as Number) as String {
        if (activeSlot() == slot && !mDeviceName[slot].equals("")) { return mDeviceName[slot]; }
        return hasSelectedSensor(slot) ? getSelectedSensorName(slot) : "No BLE selection";
    }



    private function goIdle() as Void {
        stopScanning();
        mPhase = PHASE_IDLE;
        mPhaseStartTick = mTickCount;
        mMgrState = MGR_IDLE;
    }


    protected function setRadioScanState(state as BluetoothLowEnergy.ScanState) as Void {
        BluetoothLowEnergy.setScanState(state);
    }

    private function stopScanning() as Void {

        mPendingPairSlot = -1;
        mPendingPairResult = null;
        mPendingPairName = "";
        if ((mActivityScanActive || mMgrState == MGR_SCANNING) &&
                !mSettingsScanPaused && !BleSensorSelection.isScanActive()) {
            try { setRadioScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (ex) {}
        }
        mActivityScanActive = false;
        if (mMgrState == MGR_SCANNING) { mMgrState = MGR_RUNNING; }
    }


    function getBleSourceName(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        return mBatterySourceName[slot];
    }


    protected function unpair(device as BluetoothLowEnergy.Device) as Void {
        SensorBatteryDebug.connection("app unpair", device);
        BluetoothLowEnergy.unpairDevice(device);
    }

    private function forceDisconnectSlot(slot as Number) as Void {
        var owned = mDevices[slot];
        if (slot == DEV_HRM && owned != null) { mRetiredHrm = owned; }
        mDevices[slot] = null;
        if (mPairingSlot == slot) { mPairingSlot = -1; }
        if (owned != null) {
            try { unpair(owned); } catch (ex) {}
        }
        mBatteryChars[slot] = null;
        mSerialChars[slot] = null;
        mDevState[slot] = DS_DISCONNECTED;
        mIdentityTrusted[slot] = false;
        if (mPairingSlot == slot) {
            mPairingSlot = -1;
        }
        if (mPendingPairSlot == slot) {
            mPendingPairSlot = -1;
            mPendingPairResult = null;
            mPendingPairName = "";
        }
        if (!mSettingsScanPaused && !BleSensorSelection.isScanActive()) {
            try { setRadioScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (ex) {}
        }
        mActivityScanActive = false;
    }

    private function activeSlot() as Number {
        if (mPhase == PHASE_HRM) { return DEV_HRM; }
        if (mPhase == PHASE_PM) { return DEV_PM; }
        if (mPhase == PHASE_DI2) { return DEV_DI2; }
        return -1;
    }

    function onProfileRegister(uuid as BluetoothLowEnergy.Uuid, status as BluetoothLowEnergy.Status) as Void {
        SensorBatteryDebug.log("profile registered uuid=" + uuid.toString() + " status=" + status);
    }

    private function registerProfile() as Void {
        try {
            BluetoothLowEnergy.registerProfile({
                :uuid => mBatterySvcUuid,
                :characteristics => [{ :uuid => mBatteryCharUuid }]
            });
        } catch (ex) { SensorBatteryDebug.log("profile registration error=" + ex.getErrorMessage()); }

        try {
            BluetoothLowEnergy.registerProfile({
                :uuid => mDevInfoSvcUuid,
                :characteristics => [{ :uuid => mSerialCharUuid }]
            });
        } catch (ex) { SensorBatteryDebug.log("profile registration error=" + ex.getErrorMessage()); }

        mProfileRegistered = true;
        if (!BleSensorSelection.isScanActive()) {
            BluetoothLowEnergy.setDelegate(self);
        } else {
            mSettingsScanPaused = true;
        }
        if (mPhase == PHASE_IDLE) { mMgrState = MGR_IDLE; }
    }


    protected function processPendingPair() as Void {
        if (mPendingPairSlot < 0 || mPendingPairResult == null) { return; }
        if (mPairingSlot >= 0) { return; }
        var slot = mPendingPairSlot;
        var result = mPendingPairResult;
        var name = mPendingPairName;
        mPendingPairSlot = -1;
        mPendingPairResult = null;
        mPendingPairName = "";
        if (!mWant[slot] || !needsDevice(slot)) { return; }
        if (mPhase != phaseForSlot(slot)) { return; }
        if (activeSlot() != slot) { return; }
        if (mTickCount - mPhaseStartTick >= sampleTimeout(slot)) { return; }
        if (!mAutomaticState[slot]["manual"] && !automaticEligible(slot)) { return; }
        if (requiresSensorSelection(slot)) { return; }
        if (!matchesSelectedSensor(slot, result)) { mSlotError[slot] = "Identity mismatch"; return; }
        if (mRejectSelectedUnsecured[slot]) { return; }

        if (name.equals("")) { name = mSelectedNames[slot]; }
        if (slot == DEV_DI2) { mDeviceName[slot] = name; }
        var secureBond = false;
        try {
            secureBond = configureSecureBonding(slot);
        } catch (exSecurity) {
            restoreDefaultConnectionStrategy();
            mRejectSelectedUnsecured[slot] = true;
            mSlotError[slot] = "Bond failed";
            recoverFailedPair(slot, "bond:" + exSecurity.getErrorMessage());
            return;
        }
        try {
            if (slot == DEV_DI2) { mDi2SerialReadAttempts = 0; }
            SensorBatteryDebug.log("pair request slot=" + slot + " name=" + name + " secure=" + secureBond + " tick=" + mTickCount);
            SensorBatteryDebug.advertisement(result);
            SensorBatteryDebug.radio();
            SensorBatteryDebug.paired("before pair", null);
            var pairStartedMs = System.getTimer();
            var device = pairScanResult(result);
            SensorBatteryDebug.log("pair call durationMs=" + (System.getTimer() - pairStartedMs));
            SensorBatteryDebug.connection("pair returned slot=" + slot, device);
            SensorBatteryDebug.radio();
            SensorBatteryDebug.paired("after pair", device);
            if (secureBond) { restoreDefaultConnectionStrategy(); }
            if (device == null) {
                markOpenIfUnconfirmed(slot);
                mSlotError[slot] = "Pair failed";
                recoverFailedPair(slot, "pair:no device");
                return;
            }
            if (!name.equals("")) { mDeviceName[slot] = name; }
            if (slot == DEV_HRM) {
                mSharedHrm = null;
                if (mRetiredHrm == device) { mRetiredHrm = null; }
            }
            mDevices[slot] = device;
            mPairingSlot = slot;
            mDevState[slot] = DS_PAIRING;
            mPairStartTick = mTickCount;
            try { setRadioScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (exOff) {}
            mActivityScanActive = false;
            mMgrState = MGR_RUNNING;
            if (slot != DEV_DI2) {
                markIdentityTrusted(slot);
            }
        } catch (ex) {
            restoreDefaultConnectionStrategy();
            markOpenIfUnconfirmed(slot);
            mSlotError[slot] = "Pair error";
            recoverFailedPair(slot, "pair:" + ex.getErrorMessage());
        }
    }

    private function configureSecureBonding(slot as Number) as Boolean {
        // Preserve the plain-pairing HRM policy; this is not evidence of sensor security state.
        if (slot == DEV_HRM) {
            SensorBatteryDebug.log("HRM policy=plain; no bond requested");
            markOpenIfUnconfirmed(slot); return false;
        }
        if (mSelectionSecurity[slot] != SECURITY_NEW_SELECTION) { return false; }
        if (selectedIsBonded(slot)) { markBonded(slot); return false; }
        if (!(BluetoothLowEnergy has :setConnectionStrategy)) { return false; }
        try {
            // Persist before asking Garmin to enroll, so a restart cannot prompt again.
            mSelectionSecurity[slot] = SECURITY_ENROLLMENT_PENDING;
            mBondPending[slot] = true;
            mBondRequested[slot] = true;
            updateSelectionSecurity(slot, SECURITY_ENROLLMENT_PENDING);
            BluetoothLowEnergy.setConnectionStrategy(BluetoothLowEnergy.CONNECTION_STRATEGY_SECURE_PAIR_BOND);
            mSecureStrategyActive[slot] = true;
            return true;
        } catch (ex) {
            markOpenIfUnconfirmed(slot);
            restoreDefaultConnectionStrategy();
            return false;
        }
    }

    private function selectedIsBonded(slot as Number) as Boolean {
        if (mSelectedResults[slot] == null || !(BluetoothLowEnergy has :getBondedDevices)) { return false; }
        try {
            var bonded = BluetoothLowEnergy.getBondedDevices();
            var candidate = bonded.next();
            while (candidate != null) {
                try {
                    var result = candidate as BluetoothLowEnergy.ScanResult;
                    if (result.isSameDevice(mSelectedResults[slot] as BluetoothLowEnergy.ScanResult)) { return true; }
                } catch (exCandidate) {}
                candidate = bonded.next();
            }
        } catch (ex) {}
        return false;
    }

    private function restoreDefaultConnectionStrategy() as Void {
        if (!(BluetoothLowEnergy has :setConnectionStrategy)) { return; }
        try { BluetoothLowEnergy.setConnectionStrategy(BluetoothLowEnergy.CONNECTION_STRATEGY_DEFAULT); } catch (ex) {}
    }

    protected function pairScanResult(result as BluetoothLowEnergy.ScanResult) as BluetoothLowEnergy.Device? {
        return BluetoothLowEnergy.pairDevice(result);
    }

    private function recoverFailedPair(slot as Number, message as String) as Void {
        SensorBatteryDebug.log("pair failed slot=" + slot + " reason=" + message);
        // One pair attempt per sample, as before; the next attempt follows the retry policy.
        stopScanning();
        mPairingSlot = -1;
        mDevices[slot] = null;
        mDevState[slot] = DS_DISCONNECTED;
        mIdentityTrusted[slot] = false;
        mErrorMsg = message;
        mScanPauseUntilTick = mTickCount;
    }

    private function needsDevice(slot as Number) as Boolean {
        var st = mDevState[slot];
        return st == DS_IDLE || st == DS_DISCONNECTED;
    }

    function onScanStateChange(scanState as BluetoothLowEnergy.ScanState, status as BluetoothLowEnergy.Status) as Void {
        SensorBatteryDebug.log("scan state=" + scanState + " status=" + status + " tick=" + mTickCount);
        if (mSettingsScanPaused || BleSensorSelection.isScanActive()) { return; }
        if (!mProfileRegistered) { return; }

        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            mActivityScanActive = false;
            try { setRadioScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (exOff) {}
            mMgrState = MGR_ERROR;
            mErrorMsg = "scan state:" + status.toString();
            mErrorRetryTick = mTickCount + mErrorBackoff;
            return;
        }

        // Keep the pending pair: the presence scan stops before its seen sensor pairs, and
        // Edge 530 reports SCAN_STATE_OFF after that pair is queued. processPendingPair()
        // re-validates phase, deadline and identity itself.
        if (scanState != BluetoothLowEnergy.SCAN_STATE_SCANNING) { mActivityScanActive = false; }
        if (scanState == BluetoothLowEnergy.SCAN_STATE_SCANNING) { mActivityScanActive = true; }
        if (scanState != BluetoothLowEnergy.SCAN_STATE_SCANNING && mMgrState == MGR_SCANNING) {
            mMgrState = MGR_RUNNING;
        }
        mDi2SerialReadAttempts = 0;
    }

    protected function markIdentityTrusted(slot as Number) as Void {
        if (slot >= 0 && slot < DEV_COUNT) {
            mIdentityTrusted[slot] = true;
        }
    }

    function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        if (mSettingsScanPaused || BleSensorSelection.isScanActive()) { return; }
        if (!mProfileRegistered) { return; }
        try {
            recordPresence(scanResults);
        } catch (ex) {
            mErrorMsg = "scanR:" + ex.getErrorMessage();
        }
    }



    function onConnectedStateChanged(device as BluetoothLowEnergy.Device, state as BluetoothLowEnergy.ConnectionState) as Void {
        SensorBatteryDebug.log("connection state=" + state + " pairingSlot=" + mPairingSlot + " activeSlot=" + activeSlot() + " tick=" + mTickCount + " settingsPaused=" + mSettingsScanPaused);
        SensorBatteryDebug.connection("connection callback", device);
        if (mRetiredHrm != null && mRetiredHrm == device) {
            SensorBatteryDebug.log("ignoring callback for retired HRM request");
            if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
                try { unpair(device); } catch (exRetired) {}
            }
            return;
        }
        if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED && activeSlot() == DEV_HRM &&
                mDevices[DEV_HRM] == device && mPairingSlot != DEV_HRM &&
                (mDevState[DEV_HRM] == DS_SUBSCRIBING || mDevState[DEV_HRM] == DS_ACTIVE)) {
            SensorBatteryDebug.log("ignoring duplicate HRM connected callback");
            return;
        }
        if (mSharedHrm != null && mSharedHrm == device) {
            if (state == BluetoothLowEnergy.CONNECTION_STATE_DISCONNECTED) {
                mSharedHrm = null;
                if (activeSlot() == DEV_HRM && mBatteryChars[DEV_HRM] != null && !mBatteryRead[DEV_HRM]) {
                    mBatteryChars[DEV_HRM] = null;
                    mDevState[DEV_HRM] = DS_DISCONNECTED;
                }
            }
            return;
        }
        if (mSettingsScanPaused || BleSensorSelection.isScanActive()) { return; }
        if (!mProfileRegistered || mMgrState == MGR_OFF) {
            if (mSharedHrm == null && state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
                try { unpair(device); } catch (ex) {}
            }
            return;
        }
        if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            var slot = mPairingSlot;
            if (slot < 0) {
                SensorBatteryDebug.log("connection callback has no pending pair");
                // A shared system link may report an unsolicited callback on a new handle.
                if (mSharedHrm == null) { try { unpair(device); } catch (ex) {} }
                return;
            }
            // Edge 530 can report the connect with a different handle than pairDevice()
            // returned (seen with an HRM). 1.4.0 accepted it for the slot being paired.
            if (mDevices[slot] != null && mDevices[slot] != device) {
                SensorBatteryDebug.log("connection callback uses new handle slot=" + slot);
                mErrorMsg = "conn:new handle";
            }
            if (activeSlot() != slot || mTickCount - mPhaseStartTick >= sampleTimeout(slot)) {
                SensorBatteryDebug.log("connection callback rejected: sample inactive or expired slot=" + slot);
                mPairingSlot = -1;
                mDevices[slot] = null;
                mDevState[slot] = DS_DISCONNECTED;
                try { unpair(device); } catch (exLate) {}
                return;
            }
            mPairingSlot = -1;
            mDevices[slot] = device;
            mDevState[slot] = DS_SUBSCRIBING;
            if (mErrorMsg.find("pair:") == 0 || mErrorMsg.equals("pair timeout") ||
                    mErrorMsg.equals("pm pair timeout") || mErrorMsg.equals("di2 pair timeout")) {
                mErrorMsg = "";
            }
            try {
                var devName = device.getName();
                if (devName != null && !devName.equals("") && mDeviceName[slot].equals("")) {
                    mDeviceName[slot] = devName;
                }
            } catch (ex) {}
            requestBondIfNeeded(device, slot);
            subscribeToServices(device, slot);
            return;
        }

        var slot = findDeviceSlot(device);
        if (slot < 0) {
            if (mSharedHrm == null) { try { unpair(device); } catch (ex) {} }
            return;
        }
        if ((BluetoothLowEnergy has :CONNECTION_STATE_REJECTED) &&
                state == BluetoothLowEnergy.CONNECTION_STATE_REJECTED) {
            markSecurityBlocked(slot, "connection rejected");
        }
        if (mPairingSlot == slot) { mPairingSlot = -1; }
        if (state == BluetoothLowEnergy.CONNECTION_STATE_DISCONNECTED && activeSlot() == slot) {
            mErrorMsg = "conn:disconnected";
            if (!mBatteryRead[slot]) {
                mSlotError[slot] = (mDevState[slot] == DS_PAIRING ? "Dropped before connect" : "Dropped after connect") +
                    " at " + (mTickCount - mPhaseStartTick).format("%d") + "t" + securityHint(slot);
            }
        }
        try { unpair(device); } catch (ex) {}
        mDevices[slot] = null;
        mBatteryChars[slot] = null;
        mSerialChars[slot] = null;
        mDevState[slot] = DS_DISCONNECTED;
        mIdentityTrusted[slot] = false;
    }

    function onEncryptionStatus(device as BluetoothLowEnergy.Device, status as BluetoothLowEnergy.Status) as Void {
        SensorBatteryDebug.log("encryption status=" + status + " tick=" + mTickCount);
        if (mSettingsScanPaused || BleSensorSelection.isScanActive()) { return; }
        if (!mProfileRegistered || mMgrState == MGR_OFF) { return; }
        var slot = findDeviceSlot(device);
        if (slot < 0 || activeSlot() != slot ||
                mTickCount - mPhaseStartTick >= sampleTimeout(slot)) { return; }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            if (selectedIsBonded(slot) || (device has :isBonded && device.isBonded())) {
                markBonded(slot);
            }
            return;
        }
        var code = status.toString();
        if ((BluetoothLowEnergy has :STATUS_ENCRYPTION_PEER_KEYS_LOST) && status == BluetoothLowEnergy.STATUS_ENCRYPTION_PEER_KEYS_LOST) {
            markSecurityBlocked(slot, "bond keys lost");
        } else if ((BluetoothLowEnergy has :STATUS_ENCRYPTION_SECURITY_INSUFFICIENT) && status == BluetoothLowEnergy.STATUS_ENCRYPTION_SECURITY_INSUFFICIENT) {
            markSecurityBlocked(slot, "bond security failed");
        } else if (mSelectionSecurity[slot] == SECURITY_ENROLLMENT_PENDING || mSelectionSecurity[slot] == SECURITY_NEW_SELECTION) {
            // A bond attempt failed, but the live connection may still allow an open read.
            // Keep enrollment pending until a successful read or sample timeout proves the fallback.
            mBondPending[slot] = false;
            mErrorMsg = "bond:" + code;
        }
    }

    private function requestBondIfNeeded(device as BluetoothLowEnergy.Device, slot as Number) as Void {
        try {
            if ((device has :isBonded && device.isBonded()) || selectedIsBonded(slot)) { markBonded(slot); return; }
            if (slot == DEV_HRM) { markOpenIfUnconfirmed(slot); return; }
            if (mSelectionSecurity[slot] == SECURITY_BONDED || mSelectionSecurity[slot] == SECURITY_OPEN ||
                    mSelectionSecurity[slot] == SECURITY_BLOCKED || mBondRequested[slot]) { return; }
            if (mSecureStrategyActive[slot]) { return; }
            if (mSelectionSecurity[slot] != SECURITY_NEW_SELECTION) { return; }
            if (device has :requestBond) {
                mSelectionSecurity[slot] = SECURITY_ENROLLMENT_PENDING;
                mBondPending[slot] = true;
                mBondRequested[slot] = true;
                updateSelectionSecurity(slot, SECURITY_ENROLLMENT_PENDING);
                device.requestBond();
            } else {
                markOpenIfUnconfirmed(slot);
            }
        } catch (ex) {
            // Some peripherals reject bonding but still permit a battery read.
            mErrorMsg = "bond:" + ex.getErrorMessage();
            markOpenIfUnconfirmed(slot);
        }
    }

    private function subscribeToServices(device as BluetoothLowEnergy.Device, slot as Number) as Void {
        mSubscribingSlot = slot;
        if (slot == DEV_DI2) {
            mDi2SerialReadAttempts = 0;
            // The selected identity was proven by isSameDevice before pairing.
            // Read the battery first; request the optional serial only
            // after its callback, rather than issuing two GATT reads together.
            markIdentityTrusted(DEV_DI2);
        }
        requestBatteryRead(device, slot);
    }

    private function requestBatteryRead(device as BluetoothLowEnergy.Device, slot as Number) as Void {
        SensorBatteryDebug.log("battery request slot=" + slot + " tick=" + mTickCount);
        try {
            var battSvc = device.getService(mBatterySvcUuid);
            SensorBatteryDebug.log("battery service slot=" + slot + " found=" + (battSvc != null));
            if (battSvc != null) {
                var battChar = battSvc.getCharacteristic(mBatteryCharUuid);
                SensorBatteryDebug.log("battery characteristic slot=" + slot + " found=" + (battChar != null));
                if (battChar != null) {
                    mBatteryChars[slot] = battChar;
                    try {
                        battChar.requestRead();
                    } catch (exRead) {
                        SensorBatteryDebug.log("battery read request error=" + exRead.getErrorMessage());
                        mErrorMsg = "read:request";
                        mSlotError[slot] = "Read failed";
                    }
                } else {
                    mErrorMsg = "service:battery char missing";
                    mSlotError[slot] = "Battery characteristic unavailable";
                }
            } else {
                mErrorMsg = "service:battery missing";
                mSlotError[slot] = "Battery service unavailable";
            }
        } catch (ex) {
            mErrorMsg = "service:" + ex.getErrorMessage();
            mSlotError[slot] = "Battery service unavailable";
        }
        finishSubscribe();
    }

    private function serialStringFromValue(value as Lang.ByteArray) as String {
        var s = "";
        for (var i = 0; i < value.size(); i++) {
            var b = value[i] & 0xFF;
            if (b >= 0x20 && b < 0x7F) {
                s = s + b.toChar().toString();
            }
        }
        return s;
    }

    private function requestDi2SerialRead(device as BluetoothLowEnergy.Device) as Boolean {
        try {
            var devInfoSvc = device.getService(mDevInfoSvcUuid);
            if (devInfoSvc == null) { return false; }
            var serialChar = devInfoSvc.getCharacteristic(mSerialCharUuid);
            if (serialChar == null) { return false; }
            mSerialChars[DEV_DI2] = serialChar;
            mDi2SerialReadAttempts++;
            mDi2SerialPending = true;
            serialChar.requestRead();
            return true;
        } catch (ex) {
            mDi2SerialPending = false;
            mSerialChars[DEV_DI2] = null;
        }
        return false;
    }

    private function processDi2SerialRead(status as BluetoothLowEnergy.Status, value as Lang.ByteArray?) as Void {
        mDi2SerialPending = false;
        if (status != BluetoothLowEnergy.STATUS_SUCCESS || value == null || value.size() == 0) { return; }
        var serial = serialStringFromValue(value);
        if (serial.equals("")) { return; }
        mDevSerial[DEV_DI2] = serial;
        mSelectedBleSerials[DEV_DI2] = serial;
        if (mBatteryRead[DEV_DI2] && mBatterySourceName[DEV_DI2].equals("")) {
            mBatterySourceName[DEV_DI2] = "DI2:" + serial;
        }
        var selectedResult = mSelectedResults[DEV_DI2];
        if (selectedResult != null) {
            BleBatteryStorage.updateSelectedBleSerial(DEV_DI2,
                selectedResult as BluetoothLowEnergy.ScanResult, serial);
        }
    }

    private function finishSubscribe() as Void {
        if (mSubscribingSlot >= 0) {
            mDevState[mSubscribingSlot] = DS_ACTIVE;
        }
        mMgrState = MGR_RUNNING;
        mSubscribingSlot = -1;
    }

    function onCharacteristicRead(char as BluetoothLowEnergy.Characteristic, status as BluetoothLowEnergy.Status, value as Lang.ByteArray) as Void {
        SensorBatteryDebug.log("read callback status=" + status + " tick=" + mTickCount);
        if (mSettingsScanPaused || BleSensorSelection.isScanActive()) { return; }
        if (!mProfileRegistered || mMgrState == MGR_OFF) { return; }
        var active = activeSlot();
        if (active >= 0 && mTickCount - mPhaseStartTick >= sampleTimeout(active)) { return; }
        var serialSlot = findCharSlot(mSerialChars, char);
        try {
            if (serialSlot == DEV_DI2 && mSerialCharUuid != null && char.getUuid().equals(mSerialCharUuid)) {
                processDi2SerialRead(status, value);
                return;
            }
        } catch (exSer) {}
        var battSlot = findCharSlot(mBatteryChars, char);
        if ((BluetoothLowEnergy has :STATUS_GATT_INSUFFICIENT_AUTHENTICATION_FAIL) &&
                status == BluetoothLowEnergy.STATUS_GATT_INSUFFICIENT_AUTHENTICATION_FAIL && battSlot >= 0) {
            markSecurityBlocked(battSlot, "BLE authentication failed");
            return;
        }
        if ((BluetoothLowEnergy has :STATUS_GATT_INSUFFICIENT_ENCRYPTION_FAIL) &&
                status == BluetoothLowEnergy.STATUS_GATT_INSUFFICIENT_ENCRYPTION_FAIL && battSlot >= 0) {
            markSecurityBlocked(battSlot, "BLE encryption failed");
            return;
        }
        if (battSlot >= 0 && status != BluetoothLowEnergy.STATUS_SUCCESS) {
            mErrorMsg = "read:" + status.toString();
            mSlotError[battSlot] = "Read failed:" + status.toString();
            return;
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS && value != null) {
            processValue(char, value);
            if (battSlot == DEV_DI2 && mBatteryRead[DEV_DI2] && mSelectedBleSerials[DEV_DI2].equals("") &&
                    mDi2SerialReadAttempts == 0) {
                var device = mDevices[DEV_DI2];
                if (device != null) { requestDi2SerialRead(device); }
            }
        }
    }

    function onCharacteristicChanged(char as BluetoothLowEnergy.Characteristic, value as Lang.ByteArray) as Void {
        if (mSettingsScanPaused || BleSensorSelection.isScanActive()) { return; }
        if (!mProfileRegistered || mMgrState == MGR_OFF) { return; }
        var active = activeSlot();
        if (active >= 0 && mTickCount - mPhaseStartTick >= sampleTimeout(active)) { return; }
        processValue(char, value);
    }

    private function findCharSlot(chars as Array<BluetoothLowEnergy.Characteristic?>, char as BluetoothLowEnergy.Characteristic) as Number {
        for (var i = 0; i < DEV_COUNT; i++) {
            if (chars[i] != null && chars[i] == char) {
                return i;
            }
        }
        return -1;
    }

    private function processValue(char as BluetoothLowEnergy.Characteristic, value as Lang.ByteArray) as Void {
        var serialSlot = findCharSlot(mSerialChars, char);
        if (serialSlot >= 0) {
            mDevSerial[serialSlot] = serialStringFromValue(value);
            return;
        }

        var battSlot = findCharSlot(mBatteryChars, char);
        if (battSlot >= 0) {
            processBatteryValue(battSlot, value);
        }
    }

    protected function processBatteryValue(slot as Number, value as Lang.ByteArray) as Void {
        if (slot < 0 || slot >= DEV_COUNT || activeSlot() != slot ||
                mTickCount - mPhaseStartTick >= sampleTimeout(slot)) { return; }
        if (!isNameMatch(slot)) {
            return;
        }
        if (value.size() < 1) { return; }
        var pct = value[0] & 0xFF;
        if (pct > 100) { return; }
        mBatteryRead[slot] = true;
        if (!mAutomaticState[slot]["sessionValid"] || !automaticEligible(slot)) { return; }
        SensorBatteryDebug.log("battery value slot=" + slot + " percent=" + pct);
        mDevBatteryPct[slot] = pct;
        mBatterySourceName[slot] = mDeviceName[slot];
        if (mSelectionSecurity[slot] == SECURITY_ENROLLMENT_PENDING &&
                selectedIsBonded(slot)) { markBonded(slot); }
        mRetryCount[slot] = 0;
        mNeedsRefresh[slot] = false;
    }

    private function isNameMatch(slot as Number) as Boolean {
        // Pairing identity is validated before reading; device names can be null or renamed.
        // Selected identity is trusted on connect (subscribeToServices).
        if (mIdentityTrusted[slot] || slot != DEV_DI2) {
            return true;
        }
        mErrorMsg = "nm" + slot + ":noSer";
        return false;
    }

    private function findDeviceSlot(device as BluetoothLowEnergy.Device) as Number {
        for (var i = 0; i < DEV_COUNT; i++) {
            if (mDevices[i] != null && mDevices[i] == device) {
                return i;
            }
        }
        return -1;
    }

    function getDi2BatteryPercent() as Number { return mDevBatteryPct[DEV_DI2]; }
    function getHrmBatteryPercent() as Number { return mDevBatteryPct[DEV_HRM]; }
    function getPmBatteryPercent() as Number { return mDevBatteryPct[DEV_PM]; }
    function getSelectionPrompt(slot as Number) as String {
        return requiresSensorSelection(slot) ? "Select BLE sensor" : "";
    }

    function getSelectedSensorName(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        if (!mSelectedNames[slot].equals("")) { return mSelectedNames[slot]; }
        if (slot == DEV_DI2) {
            var serial = mSelectedBleSerials[slot];
            if (serial.equals("")) { serial = mDevSerial[slot]; }
            if (!serial.equals("")) { return "DI2:" + serial; }
            return "Unnamed Di2";
        }
        return slot == DEV_HRM ? "Unnamed HRM" : "Unnamed PM";
    }

    // Display the source captured with the last successful battery read.
    function getPreferredDisplayName(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        var sourceName = mBatterySourceName[slot];
        if (!sourceName.equals("")) {
            return sourceName;
        }
        return hasSelectedSensor(slot) ? getSelectedSensorName(slot) : "";
    }

    function getDevStateString(slot as Number) as String {
        var st = mDevState[slot];
        switch (st) {
            case DS_IDLE:          return "IDLE";
            case DS_PAIRING:       return "PAIR";
            case DS_SUBSCRIBING:   return "SUB";
            case DS_ACTIVE:        return "ACT";
            case DS_DISCONNECTED:  return "DISC";
        }
        return "?";
    }


    function getPhaseString() as String {
        if (mPresenceMask != 0) { return "FIND"; }
        var current = activeSlot();
        if (current >= 0) { return categoryLabel(current); }
        var previous = mPhase == PHASE_HRM_WAIT ? DEV_HRM :
            (mPhase == PHASE_PM_WAIT ? DEV_PM : (mPhase == PHASE_DI2_WAIT ? DEV_DI2 : -1));
        if (previous < 0) { return "IDLE"; }
        var next = nextQueuedSlot(0);
        if (next < 0) { return "SETTLE"; }
        var from = previous == DEV_HRM ? "H" : (previous == DEV_PM ? "P" : "D");
        var to = next == DEV_HRM ? "H" : (next == DEV_PM ? "P" : "D");
        return from + ">" + to;
    }

    function getMgrStateString() as String {
        switch (mMgrState) {
            case MGR_OFF:       return "OFF";
            case MGR_SCANNING:  return "SCAN";
            case MGR_RUNNING:   return "RUN";
            case MGR_ERROR:     return "ERR";
            case MGR_IDLE:      return "IDLE";
        }
        return "?";
    }

}
