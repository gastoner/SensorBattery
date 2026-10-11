import Toybox.Application.Storage;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.System;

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
                if (currentResult instanceof BluetoothLowEnergy.ScanResult &&
                        result.isSameDevice(currentResult as BluetoothLowEnergy.ScanResult) &&
                        currentSerial instanceof String) {
                    bleSerial = currentSerial as String;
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

    function selectedBleSerial(slot as Number, result as BluetoothLowEnergy.ScanResult) as String {
        try {
            var record = loadSelected(slot);
            if (record == null) { return ""; }
            var savedResult = record["result"];
            var serial = record["bleSerial"];
            if (savedResult instanceof BluetoothLowEnergy.ScanResult && serial instanceof String &&
                    result.isSameDevice(savedResult as BluetoothLowEnergy.ScanResult)) {
                return serial as String;
            }
        } catch (ex) {}
        return "";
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
    private const DI2_SERIAL_READ_MAX = 5;
    private const DI2_REJECTED_SCAN_MAX = 10;
    private const PM_TIMEOUT = 45;
    private const UNPAIR_WAIT = 3;
    private const PAIR_TIMEOUT = 30;
    private const MAX_RETRIES = 5;
    private const HRM_REFRESH_INTERVAL = 1200;
    private const PM_REFRESH_INTERVAL = 7200;
    private const DI2_REFRESH_INTERVAL = 7200;
    private const SCAN_WINDOW = 10;
    private const SCAN_PAUSE = 20;
    private const MAX_SCAN_BACKOFF = 120;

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
    private var mProfileRegistered as Boolean = false;
    private var mNativePickerPaused as Boolean = false;
    private var mScanDeviceCount as Number = 0;

    private var mDevState as Array<Number>;
    private var mDevBatteryPct as Array<Number>;
    private var mDevSerial as Array<String>;
    private var mRetryCount as Array<Number>;
    private var mNeedsRefresh as Array<Boolean>;
    private var mBatteryRead as Array<Boolean>;
    private var mLastRefreshTick as Array<Number>;
    private var mFailedRetryTick as Array<Number>;
    private var mFallbackBattery as Array<Boolean>;
    private var mWant as Array<Boolean>;
    private var mDeviceName as Array<String>;
    private var mBatterySourceName as Array<String>;
    private var mStoredName as Array<String>;
    private var mSelectedResults as Array<BluetoothLowEnergy.ScanResult?>;
    private var mSelectedNames as Array<String>;
    private var mSelectedBleSerials as Array<String>;
    private var mSelectionSecurity as Array<Number>;
    private var mSelectedAttempt as Array<Boolean>;
    private var mFallbackAttempt as Array<Boolean>;
    private var mFallbackPauseUntil as Array<Number>;
    private var mBondRequested as Array<Boolean>;
    private var mBondPending as Array<Boolean>;
    private var mSecureStrategyActive as Array<Boolean>;
    private var mRejectSelectedUnsecured as Array<Boolean>;
    private var mDevices as Array<BluetoothLowEnergy.Device?>;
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
    private var mDi2Needed as Boolean = true;
    private var mDi2ScanName as String = "";
    private var mPairStartTick as Number = 0;
    private var mScanStartTick as Number = 0;
    private var mScanPauseUntilTick as Number = 0;
    private var mScanBackoff as Number = SCAN_PAUSE;
    private var mErrorRetryTick as Number = 0;
    private var mErrorBackoff as Number = 30;

    private var mBatterySvcUuid as BluetoothLowEnergy.Uuid?;
    private var mBatteryCharUuid as BluetoothLowEnergy.Uuid?;
    private var mDevInfoSvcUuid as BluetoothLowEnergy.Uuid?;
    private var mSerialCharUuid as BluetoothLowEnergy.Uuid?;
    private var mHrmSvcUuid as BluetoothLowEnergy.Uuid?;
    private var mShimanoBleUuid as BluetoothLowEnergy.Uuid?;
    private var mShimanoAdvUuid as BluetoothLowEnergy.Uuid?;
    private var mPmSvcUuid as BluetoothLowEnergy.Uuid?;
    private var mDi2ProbeScanResult as BluetoothLowEnergy.ScanResult?;
    private var mDi2ProbeIdMatch as Boolean = false;
    private var mDi2SerialReadAttempts as Number = 0;
    private var mDi2SerialPending as Boolean = false;
    private var mDi2RejectedScans as Array<BluetoothLowEnergy.ScanResult>;

    // Debug/ranking values are primitive; a native result is handed off only
    // from a current scan callback to the next compute tick.
    private var mBestScanSeen as Boolean = false;
    private var mBestScanName as String = "";
    private var mBestScanSlot as Number = -1;
    private var mBestScanTier as Number = 0;

    // Per slot: Garmin can store ~3 HRMs / ~3 PMs / etc.
    // Names: one display entry per stored sensor. IDs: full + 16-bit per sensor, plus live ANT.
    private const MAX_CAND_IDS = 12;
    private const MAX_GARM_NAMES = 3;
    private const MATCH_NONE = 0;
    private const MATCH_ID = 1;
    private const MATCH_STRICT = 2;
    private var mCandIds as Array<Number>;       // flat: slot * MAX_CAND_IDS + i
    private var mCandIdCount as Array<Number>;
    private var mGarminNames as Array<String>;   // flat: slot * MAX_GARM_NAMES + i
    private var mGarminIds as Array<Number>;     // primary ANT ID per Garmin name entry
    private var mGarminNameCount as Array<Number>;
    private var mIdentityTrusted as Array<Boolean>;
    private var mSensorsScanned as Boolean = false;
    private var mLastScanHadRegisteredAntId as Array<Boolean>;
    private var mLiveAntTarget as Array<Number>;

    private function setSlotWanted(slot as Number, wanted as Boolean) as Void {
        var wasWanted = mWant[slot];
        if (wasWanted == wanted) { return; }
        mWant[slot] = wanted;
        if (wanted) {
            mNeedsRefresh[slot] = true;
            mRetryCount[slot] = 0;
            mLastRefreshTick[slot] = 0;
            mFailedRetryTick[slot] = 0;
            if (slot == DEV_DI2) { mDi2Needed = true; }
            return;
        }

        mSelectedAttempt[slot] = false;
        mFallbackAttempt[slot] = false;
        mBondRequested[slot] = false;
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
        mFallbackBattery = new Array<Boolean>[DEV_COUNT];
        mDeviceName = new Array<String>[DEV_COUNT];
        mBatterySourceName = new Array<String>[DEV_COUNT];
        mStoredName = new Array<String>[DEV_COUNT];
        mSelectedResults = new Array<BluetoothLowEnergy.ScanResult?>[DEV_COUNT];
        mSelectedNames = new Array<String>[DEV_COUNT];
        mSelectedBleSerials = new Array<String>[DEV_COUNT];
        mSelectionSecurity = new Array<Number>[DEV_COUNT];
        mSelectedAttempt = new Array<Boolean>[DEV_COUNT];
        mFallbackAttempt = new Array<Boolean>[DEV_COUNT];
        mFallbackPauseUntil = new Array<Number>[DEV_COUNT];
        mBondRequested = new Array<Boolean>[DEV_COUNT];
        mBondPending = new Array<Boolean>[DEV_COUNT];
        mSecureStrategyActive = new Array<Boolean>[DEV_COUNT];
        mRejectSelectedUnsecured = new Array<Boolean>[DEV_COUNT];
        mDevices = new Array<BluetoothLowEnergy.Device?>[DEV_COUNT];
        mBatteryChars = new Array<BluetoothLowEnergy.Characteristic?>[DEV_COUNT];
        mSerialChars = new Array<BluetoothLowEnergy.Characteristic?>[DEV_COUNT];
        mCandIds = new Array<Number>[DEV_COUNT * MAX_CAND_IDS];
        mCandIdCount = new Array<Number>[DEV_COUNT];
        mGarminNames = new Array<String>[DEV_COUNT * MAX_GARM_NAMES];
        mGarminIds = new Array<Number>[DEV_COUNT * MAX_GARM_NAMES];
        mGarminNameCount = new Array<Number>[DEV_COUNT];
        mIdentityTrusted = new Array<Boolean>[DEV_COUNT];
        mLastScanHadRegisteredAntId = new Array<Boolean>[DEV_COUNT];
        mLiveAntTarget = new Array<Number>[DEV_COUNT];

        for (var i = 0; i < DEV_COUNT * MAX_CAND_IDS; i++) {
            mCandIds[i] = 0;
        }
        // Garmin name slots: init empty strings (null elements crash on .equals)
        for (var i = 0; i < DEV_COUNT * MAX_GARM_NAMES; i++) {
            mGarminNames[i] = "";
            mGarminIds[i] = 0;
        }
        for (var i = 0; i < DEV_COUNT; i++) {
            mDevState[i] = DS_IDLE;
            mDevBatteryPct[i] = -1;
            mDevSerial[i] = "";
            mRetryCount[i] = 0;
            mNeedsRefresh[i] = true;
            mBatteryRead[i] = false;
            mLastRefreshTick[i] = 0;
            mFailedRetryTick[i] = 0;
            mFallbackBattery[i] = false;
            mDeviceName[i] = "";
            mBatterySourceName[i] = "";
            mStoredName[i] = "";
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
            mSelectedAttempt[i] = mSelectedResults[i] != null;
            mFallbackAttempt[i] = false;
            mFallbackPauseUntil[i] = 0;
            mBondRequested[i] = false;
            mBondPending[i] = false;
            mSecureStrategyActive[i] = false;
            mRejectSelectedUnsecured[i] = false;
            mDevices[i] = null;
            mBatteryChars[i] = null;
            mSerialChars[i] = null;
            mCandIdCount[i] = 0;
            mGarminNameCount[i] = 0;
            mIdentityTrusted[i] = false;
            mLastScanHadRegisteredAntId[i] = false;
            mLiveAntTarget[i] = 0;
        }

        mPhase = bootPhase();
        mDi2RejectedScans = [] as Array<BluetoothLowEnergy.ScanResult>;

        // Keep legacy identity values intact for older installs and legacy
        // matching. The current selection record takes precedence where present.
        loadStoredDi2Serial();
        loadStoredName(DEV_DI2, "bleDi2Name");
        var scanned = Storage.getValue("bleSensorsScanned");
        mSensorsScanned = (scanned instanceof Boolean && scanned as Boolean);
    }

    private function bootPhase() as Number {
        if (slotCanSample(DEV_HRM)) { return PHASE_HRM; }
        if (slotCanSample(DEV_PM)) { return PHASE_PM; }
        if (slotCanSample(DEV_DI2)) { return PHASE_DI2; }
        return PHASE_IDLE;
    }

    protected function nativeSensorSelectionSupported() as Boolean {
        return (Sensor has :SensorDelegate) && (Sensor has :notifyScanComplete);
    }

    function hasSelectedSensor(slot as Number) as Boolean {
        return slot >= 0 && slot < DEV_COUNT && mSelectedResults[slot] != null;
    }

    function requiresSensorSelection(slot as Number) as Boolean {
        return slot >= 0 && slot < DEV_COUNT && nativeSensorSelectionSupported() && !hasSelectedSensor(slot);
    }

    private function loadStoredName(slot as Number, key as String) as Void {
        var v = Storage.getValue(key);
        if (v instanceof String) {
            mStoredName[slot] = v as String;
        }
    }

    private function slotWanted(slot as Number) as Boolean {
        if (slot == DEV_DI2) {
            return mWant[DEV_DI2] && mDi2Needed;
        }
        return mWant[slot];
    }

    private function slotCanSample(slot as Number) as Boolean {
        return slotWanted(slot) && !requiresSensorSelection(slot) &&
            mRetryCount[slot] < MAX_RETRIES;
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

    // Activity HR includes Garmin's connected ANT+ or BLE HRM on an Edge.
    function setHrDataLive(live as Boolean) as Void {
        if (!live) { mLiveAntTarget[DEV_HRM] = 0; }
    }

    // Prefer Garmin entry whose ANT ID matches the live activity sensor (e.g. worn HRM).
    function setLiveAntTarget(slot as Number, antId as Number) as Void {
        if (slot < 0 || slot >= DEV_COUNT) { return; }
        mLiveAntTarget[slot] = antId > 0 ? antId : 0;
    }

        // Di2: pair strongest Shimano advert, verify via Device Info serial vs ANT serial
    private function allowDi2ShimanoProbe() as Boolean {
        return slotWanted(DEV_DI2);
    }

    private function isShimanoScanResult(result as BluetoothLowEnergy.ScanResult) as Boolean {
        return BleScanUtils.hasManufacturerData(result, 1098) || BleScanUtils.hasService(result, mShimanoAdvUuid);
    }

    // HRM/PM retain service-based signal fallback when no ANT ID matches.
    private function allowSignalFallback(slot as Number) as Boolean {
        if (slot < 0 || slot >= DEV_COUNT) { return false; }
        if (slot == DEV_DI2 && mLastScanHadRegisteredAntId[slot]) { return false; }
        if (slot == DEV_HRM) {
            return slotWanted(DEV_HRM);
        }
        if (slot == DEV_PM) {
            return slotWanted(DEV_PM);
        }
        if (slot == DEV_DI2) {
            return allowDi2ShimanoProbe();
        }
        return false;
    }

    private function resetScanCandidate() as Void {
        mBestScanSeen = false;
        mBestScanName = "";
        mBestScanSlot = -1;
        mBestScanTier = MATCH_NONE;
    }

    private function nameMatchesLiveAntTarget(slot as Number, bleName as String) as Boolean {
        var target = mLiveAntTarget[slot];
        if (target <= 0 || bleName.equals("")) { return false; }
        if (nameContainsAntId(bleName, target)) { return true; }
        var target16 = target & 0xFFFF;
        return target16 > 0 && target16 != target && nameContainsAntId(bleName, target16);
    }

    private function isBetterHrmPmScanMatch(slot as Number, newTier as Number, newRssi as Number,
            newName as String, curTier as Number, curRssi as Number, curName as String) as Boolean {
        if (newTier > MATCH_NONE && curTier > MATCH_NONE && mLiveAntTarget[slot] > 0) {
            var newLive = nameMatchesLiveAntTarget(slot, newName);
            var curLive = nameMatchesLiveAntTarget(slot, curName);
            if (newLive && !curLive) { return true; }
            if (!newLive && curLive) { return false; }
        }
        if (newTier > curTier) { return true; }
        if (newTier < curTier) { return false; }
        return newRssi > curRssi;
    }

    private function garminEntryIdMatchesBle(slot as Number, entryIdx as Number, bleName as String) as Boolean {
        if (bleName.equals("") || entryIdx < 0 || entryIdx >= mGarminNameCount[slot]) {
            return false;
        }
        var base = slot * MAX_GARM_NAMES;
        var gid = mGarminIds[base + entryIdx];
        if (gid > 0 && nameContainsAntId(bleName, gid)) {
            return true;
        }
        var g16 = gid & 0xFFFF;
        if (g16 > 0 && g16 != gid && nameContainsAntId(bleName, g16)) {
            return true;
        }
        return false;
    }

    private function garminEntryMatchesBleStrict(slot as Number, entryIdx as Number, bleName as String?) as Boolean {
        if (bleName == null || bleName.equals("") || entryIdx < 0 || entryIdx >= mGarminNameCount[slot]) {
            return false;
        }
        var base = slot * MAX_GARM_NAMES;
        var gName = mGarminNames[base + entryIdx];
        if (gName.equals("") || !bleName.equals(gName)) {
            return false;
        }
        return garminEntryIdMatchesBle(slot, entryIdx, bleName);
    }

    private function bleNameMatchesAnyGarminEntryIdOnly(slot as Number, bleName as String?) as Boolean {
        if (bleName == null || bleName.equals("")) { return false; }
        for (var i = 0; i < mGarminNameCount[slot]; i++) {
            if (garminEntryIdMatchesBle(slot, i, bleName)) {
                return true;
            }
        }
        return false;
    }

    private function bleNameMatchesAnyGarminEntryStrict(slot as Number, bleName as String?) as Boolean {
        if (bleName == null || bleName.equals("")) { return false; }
        for (var i = 0; i < mGarminNameCount[slot]; i++) {
            if (garminEntryMatchesBleStrict(slot, i, bleName)) {
                return true;
            }
        }
        return false;
    }

    private function bleNameContainsAnyRegisteredGarminAntId(slot as Number, bleName as String?) as Boolean {
        if (bleName == null || bleName.equals("")) { return false; }
        if (bleNameMatchesAnyGarminEntryIdOnly(slot, bleName)) {
            return true;
        }
        if (nameMatchesAnyAntId(slot, bleName)) {
            return true;
        }
        return false;
    }

    private function entryMatchesLiveAntTarget(slot as Number, entryIdx as Number) as Boolean {
        if (mLiveAntTarget[slot] <= 0 || entryIdx < 0 || entryIdx >= mGarminNameCount[slot]) {
            return false;
        }
        var base = slot * MAX_GARM_NAMES;
        var gid = mGarminIds[base + entryIdx];
        if (gid <= 0) { return false; }
        if (gid == mLiveAntTarget[slot]) { return true; }
        var g16 = gid & 0xFFFF;
        var live16 = mLiveAntTarget[slot] & 0xFFFF;
        return g16 > 0 && g16 == live16;
    }

    private function isBetterScanMatch(slot as Number, newTier as Number, newRssi as Number, newEntry as Number,
            curTier as Number, curRssi as Number, curEntry as Number) as Boolean {
        if (newTier > curTier) { return true; }
        if (newTier < curTier) { return false; }
        if (mLiveAntTarget[slot] > 0) {
            var newLive = entryMatchesLiveAntTarget(slot, newEntry);
            var curLive = entryMatchesLiveAntTarget(slot, curEntry);
            if (newLive && !curLive) { return true; }
            if (!newLive && curLive) { return false; }
        }
        return newRssi > curRssi;
    }

    private function bestEntryMatchForBleName(slot as Number, bleName as String?) as Number {
        var tier = MATCH_NONE;
        var entry = -1;
        if (bleName == null || bleName.equals("")) {
            return (tier << 2) | (entry + 1);
        }
        for (var i = 0; i < mGarminNameCount[slot]; i++) {
            if (slot == DEV_DI2 && garminEntryMatchesBleStrict(slot, i, bleName)) {
                if (tier < MATCH_STRICT) {
                    tier = MATCH_STRICT;
                    entry = i;
                }
            } else if (tier < MATCH_ID && garminEntryIdMatchesBle(slot, i, bleName)) {
                tier = MATCH_ID;
                entry = i;
            }
        }
        if (tier < MATCH_ID && slot == DEV_DI2 && nameMatchesAnyAntId(DEV_DI2, bleName)) {
            tier = MATCH_ID;
            entry = -1;
        }
        if (tier < MATCH_ID && (slot == DEV_HRM || slot == DEV_PM) &&
                (nameMatchesAnyAntId(slot, bleName) || nameMatchesLiveAntTarget(slot, bleName))) {
            tier = MATCH_ID;
            entry = -1;
        }
        // Pack the small match tuple into one Number to avoid allocating an
        // Array for each advertisement visited during a scan callback.
        return (tier << 2) | (entry + 1);
    }

    protected function isSignalTypeCandidate(slot as Number, result as BluetoothLowEnergy.ScanResult) as Boolean {
        if (slot == DEV_DI2) {
            return allowDi2ShimanoProbe() && isShimanoScanResult(result);
        }
        return (slot == DEV_HRM || slot == DEV_PM) && (scanHrmPmFlags(result) & (1 << slot)) != 0;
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

    // True when an active wanted slot still needs ANT/registered identity refresh
    function needsIdentityRefresh() as Boolean {
        for (var i = 0; i < DEV_COUNT; i++) {
            if (!slotWanted(i)) { continue; }
            if (mIdentityTrusted[i]) { continue; }
            if (needsDevice(i)) { return true; }
        }
        return false;
    }

    function start() as Void {
        try {
            mBatterySvcUuid = BluetoothLowEnergy.stringToUuid("0000180f-0000-1000-8000-00805f9b34fb");
            mBatteryCharUuid = BluetoothLowEnergy.stringToUuid("00002a19-0000-1000-8000-00805f9b34fb");
            mDevInfoSvcUuid = BluetoothLowEnergy.stringToUuid("0000180a-0000-1000-8000-00805f9b34fb");
            mSerialCharUuid = BluetoothLowEnergy.stringToUuid("00002a25-0000-1000-8000-00805f9b34fb");
            mHrmSvcUuid = BluetoothLowEnergy.stringToUuid("0000180d-0000-1000-8000-00805f9b34fb");
            mShimanoBleUuid = BluetoothLowEnergy.stringToUuid("000018ef-5348-494d-414e-4f5f424c4500");
            mShimanoAdvUuid = BluetoothLowEnergy.stringToUuid("000018ff-5348-494d-414e-4f5f424c4500");
            mPmSvcUuid = BluetoothLowEnergy.stringToUuid("00001818-0000-1000-8000-00805f9b34fb");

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
        resetScanCandidate();
        if (!SensorBatteryPairingInfo.isNativeScanActive()) {
            try {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            } catch (ex) {}
        }
        for (var i = 0; i < DEV_COUNT; i++) {
            var device = mDevices[i];
            mDevices[i] = null;
            mBatteryChars[i] = null;
            mSerialChars[i] = null;
            mDevState[i] = DS_IDLE;
            mSelectedAttempt[i] = false;
            mFallbackAttempt[i] = false;
            mFallbackPauseUntil[i] = 0;
            mBondRequested[i] = false;
            if (device != null) {
                try { BluetoothLowEnergy.unpairDevice(device as BluetoothLowEnergy.Device); } catch (ex) {}
            }
        }
        mDi2ProbeScanResult = null;
        mDi2ProbeIdMatch = false;
        mDi2SerialReadAttempts = 0;
        mDi2SerialPending = false;
        mPhase = PHASE_IDLE;
        mDi2RejectedScans = [] as Array<BluetoothLowEnergy.ScanResult>;
    }

    function compute() as Void {
        if (mMgrState == MGR_OFF) { return; }
        if (SensorBatteryPairingInfo.isNativeScanActive()) {
            mNativePickerPaused = true;
            return;
        }
        if (mNativePickerPaused) {
            mNativePickerPaused = false;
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
            try { BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (ex2) {}
            mMgrState = MGR_ERROR;
        }
    }

    function pauseForNativePicker() as Void {
        mNativePickerPaused = true;
    }

    protected function computeTick() as Void {
        mTickCount++;
        syncSelectedPreferences();
        processPendingPair();

        if (mPhase == PHASE_IDLE && mMgrState == MGR_ERROR) {
            mMgrState = MGR_IDLE;
        }

        if (mMgrState == MGR_ERROR && mProfileRegistered) {
            if (mTickCount >= mErrorRetryTick) {
                mErrorRetryTick = mTickCount + mErrorBackoff;
                mErrorBackoff = nextBackoff(mErrorBackoff);
                startScanning();
            }
            return;
        }

        if (mPhase == PHASE_IDLE) {
            computeIdle();
            return;
        }

        if (mMgrState == MGR_SCANNING && mTickCount - mScanStartTick >= SCAN_WINDOW) {
            stopScanning();
            mScanPauseUntilTick = mTickCount + mScanBackoff;
            mScanBackoff = nextBackoff(mScanBackoff);
            return;
        }

        var elapsed = mTickCount - mPhaseStartTick;
        var timingSlot = activeSlot();
        if (timingSlot >= 0 && mFallbackAttempt[timingSlot] && mFallbackPauseUntil[timingSlot] > 0) {
            elapsed = mTickCount < mFallbackPauseUntil[timingSlot] ? 0 : mTickCount - mFallbackPauseUntil[timingSlot];
        }

        if (mPhase == PHASE_HRM) {
            computeHrmPhase(elapsed);
        } else if (mPhase == PHASE_HRM_WAIT) {
            if (elapsed >= UNPAIR_WAIT) {
                if (slotCanSample(DEV_PM)) {
                    beginSamplePhase(DEV_PM);
                } else if (slotCanSample(DEV_DI2)) {
                    beginSamplePhase(DEV_DI2);
                } else {
                    enterIdleIfDone();
                }
            }
        } else if (mPhase == PHASE_PM) {
            computeBriefPhase(DEV_PM, elapsed);
        } else if (mPhase == PHASE_PM_WAIT) {
            if (elapsed >= UNPAIR_WAIT) {
                if (slotCanSample(DEV_DI2)) {
                    beginSamplePhase(DEV_DI2);
                } else {
                    enterIdleIfDone();
                }
            }
        } else if (mPhase == PHASE_DI2) {
            computeBriefPhase(DEV_DI2, elapsed);
        } else if (mPhase == PHASE_DI2_WAIT) {
            if (elapsed >= UNPAIR_WAIT) {
                enterIdleIfDone();
            }
        }
    }

    private function nextBackoff(current as Number) as Number {
        var next = current * 2;
        if (next > MAX_SCAN_BACKOFF) { return MAX_SCAN_BACKOFF; }
        return next;
    }

    private function handlePairTimeout(slot as Number, label as String) as Void {
        if (mDevState[slot] != DS_PAIRING) { return; }
        if (mTickCount - mPairStartTick < PAIR_TIMEOUT) { return; }

        if (mDevices[slot] != null) {
            try { BluetoothLowEnergy.unpairDevice(mDevices[slot]); } catch (ex) {}
        }
        mDevices[slot] = null;
        mPairingSlot = -1;
        mDevState[slot] = DS_DISCONNECTED;
        mIdentityTrusted[slot] = false;
        mErrorMsg = label;
    }

    private function ensureConnecting(slot as Number) as Void {
        if (requiresSensorSelection(slot)) { return; }
        if (mDevState[slot] == DS_DISCONNECTED || mDevState[slot] == DS_IDLE) {
            if (mFallbackPauseUntil[slot] > mTickCount) { return; }
            if (tryPairedDeviceForSlot(slot)) {
                return;
            }
            requestScan();
        }
    }

    private function tryPairedDeviceForSlot(slot as Number) as Boolean {
        if (requiresSensorSelection(slot)) { return false; }
        // A user-selected identity must be rediscovered from a fresh advertisement.
        if (mSelectedResults[slot] != null) { return false; }
        if (slot == DEV_DI2) {
            return false;
        }
        if (slot != DEV_HRM && slot != DEV_PM) { return false; }
        try {
            var paired = BluetoothLowEnergy.getPairedDevices();
            var dev = paired.next();
            while (dev != null) {
                try {
                    var device = dev as BluetoothLowEnergy.Device;
                    var svc = slot == DEV_HRM ? null : mPmSvcUuid;
                    var battSvc = null;
                    var typed = null;
                    try { battSvc = device.getService(mBatterySvcUuid); } catch (exSvc) {}
                    try { typed = svc != null ? device.getService(svc) : null; } catch (exSvc2) {}
                    if (battSvc == null && typed == null) {
                        dev = paired.next();
                        continue;
                    }
                    if (slot == DEV_HRM) {
                        try {
                            var n = device.getName();
                            if (pairedDeviceStrictMatch(DEV_HRM, n)) {
                                if (tryClaimPaired(DEV_HRM, device, null)) {
                                    return true;
                                }
                            }
                        } catch (ex) {}
                    } else if (tryClaimPaired(DEV_PM, device, mPmSvcUuid)) {
                        return true;
                    }
                } catch (exDev) {}
                dev = paired.next();
            }
        } catch (ex) {}
        return false;
    }

    private function beginSamplePhase(slot as Number) as Void {
        if ((slot == DEV_HRM || slot == DEV_PM) && mRetryCount[slot] == 0) {
            mScanPauseUntilTick = mTickCount;
            mScanBackoff = SCAN_PAUSE;
        }
        mPhase = phaseForSlot(slot);
        mPhaseStartTick = mTickCount;
        reconcileSelectionSecurity(slot);
        mBatteryRead[slot] = false;
        mSelectedAttempt[slot] = mSelectedResults[slot] != null;
        mFallbackAttempt[slot] = false;
        mFallbackPauseUntil[slot] = 0;
        mBondRequested[slot] = false;
        mBondPending[slot] = false;
        mSecureStrategyActive[slot] = false;
        if (slot == DEV_DI2) { mDi2SerialPending = false; }
        if (tryPairedDeviceForSlot(slot)) {
            return;
        }
        requestScan();
    }

    private function computeBriefPhase(slot as Number, elapsed as Number) as Void {
        if (slot == DEV_PM && !mWant[DEV_PM]) {
            mPhase = PHASE_PM_WAIT;
            mPhaseStartTick = mTickCount;
            return;
        }

        handlePairTimeout(slot, slot == DEV_PM ? "pm pair timeout" : "di2 pair timeout");
        ensureConnecting(slot);

        if (!mBatteryRead[slot] && mSelectedAttempt[slot] && !mFallbackAttempt[slot] &&
                elapsed >= sampleTimeout(slot) && !nativeSensorSelectionSupported()) {
            beginFallbackAttempt(slot);
            return;
        }
        var serialPending = slot == DEV_DI2 && mSelectedAttempt[slot] && mDi2SerialPending;
        if ((mBatteryRead[slot] && !mBondPending[slot] && !serialPending) ||
                elapsed >= sampleTimeout(slot)) {
            if (mBondPending[slot]) {
                if (selectedIsBonded(slot)) { markBonded(slot); }
                else { markOpenIfUnconfirmed(slot); }
            }
            if (!mBatteryRead[slot]) {
                if (nativeSensorSelectionSupported() && mSelectedAttempt[slot]) {
                    mRetryCount[slot] = 0;
                    mNeedsRefresh[slot] = false;
                    mLastRefreshTick[slot] = mTickCount;
                } else {
                    mRetryCount[slot]++;
                }
                if (!(nativeSensorSelectionSupported() && mSelectedAttempt[slot]) &&
                        slot == DEV_PM && mRetryCount[slot] >= MAX_RETRIES) {
                    mFailedRetryTick[slot] = mTickCount + refreshInterval(slot);
                }
            }
            else { mLastRefreshTick[slot] = mTickCount; }
            forceDisconnectSlot(slot);
            mPhase = waitPhaseForSlot(slot);
            mPhaseStartTick = mTickCount;
        }
    }

    private function computeHrmPhase(elapsed as Number) as Void {
        if (!mWant[DEV_HRM]) {
            if (slotCanSample(DEV_PM)) {
                beginSamplePhase(DEV_PM);
            } else if (slotCanSample(DEV_DI2)) {
                beginSamplePhase(DEV_DI2);
            } else {
                enterIdleIfDone();
            }
            return;
        }

        handlePairTimeout(DEV_HRM, "pair timeout");
        ensureConnecting(DEV_HRM);

        if (!mBatteryRead[DEV_HRM] && mSelectedAttempt[DEV_HRM] && !mFallbackAttempt[DEV_HRM] &&
                elapsed >= HRM_TIMEOUT && !nativeSensorSelectionSupported()) {
            beginFallbackAttempt(DEV_HRM);
            return;
        }
        if ((mBatteryRead[DEV_HRM] && !mBondPending[DEV_HRM]) || elapsed >= HRM_TIMEOUT) {
            if (mBondPending[DEV_HRM]) {
                if (selectedIsBonded(DEV_HRM)) { markBonded(DEV_HRM); }
                else { markOpenIfUnconfirmed(DEV_HRM); }
            }
            if (!mBatteryRead[DEV_HRM]) {
                if (nativeSensorSelectionSupported() && mSelectedAttempt[DEV_HRM]) {
                    mRetryCount[DEV_HRM] = 0;
                    mNeedsRefresh[DEV_HRM] = false;
                } else {
                    mRetryCount[DEV_HRM]++;
                }
                if (!(nativeSensorSelectionSupported() && mSelectedAttempt[DEV_HRM]) &&
                        mRetryCount[DEV_HRM] >= MAX_RETRIES) {
                    mFailedRetryTick[DEV_HRM] = mTickCount + HRM_REFRESH_INTERVAL;
                }
            } else {
                mRetryCount[DEV_HRM] = 0;
                mNeedsRefresh[DEV_HRM] = false;
            }
            mLastRefreshTick[DEV_HRM] = mTickCount;
            forceDisconnectSlot(DEV_HRM);
            mPhase = PHASE_HRM_WAIT;
            mPhaseStartTick = mTickCount;
        }
    }

    private function beginFallbackAttempt(slot as Number) as Void {
        forceDisconnectSlot(slot);
        mSelectedAttempt[slot] = false;
        mFallbackAttempt[slot] = true;
        mFallbackPauseUntil[slot] = mTickCount + UNPAIR_WAIT;
        mScanPauseUntilTick = mFallbackPauseUntil[slot];
        mScanBackoff = SCAN_PAUSE;
        mPhaseStartTick = mTickCount;
    }

    function setSelectedSensor(slot as Number, result as BluetoothLowEnergy.ScanResult, name as String) as Void {
        if (slot < 0 || slot >= DEV_COUNT) { return; }
        var preservedSerial = matchesSelectedSensor(slot, result) ? mSelectedBleSerials[slot] : "";
        if (!saveSelectionRecord(slot, result, name, SECURITY_NEW_SELECTION)) { return; }
        mSelectedResults[slot] = result;
        mSelectedNames[slot] = name;
        mSelectedBleSerials[slot] = preservedSerial;
        mSelectionSecurity[slot] = SECURITY_NEW_SELECTION;
        mRejectSelectedUnsecured[slot] = false;
        restartSlotForSelectionChange(slot, true);
    }

    protected function matchesSelectedSensor(slot as Number, result as BluetoothLowEnergy.ScanResult) as Boolean {
        if (slot < 0 || slot >= DEV_COUNT || mSelectedResults[slot] == null || result == null) { return false; }
        try { return result.isSameDevice(mSelectedResults[slot] as BluetoothLowEnergy.ScanResult); } catch (ex) {}
        return false;
    }

    protected function isFallbackAttempt(slot as Number) as Boolean {
        return slot >= 0 && slot < DEV_COUNT && mFallbackAttempt[slot];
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
        restartSlotForSelectionChange(slot, false);
    }

    private function sameStoredResult(left as BluetoothLowEnergy.ScanResult?, right as BluetoothLowEnergy.ScanResult?) as Boolean {
        if (left == null || right == null) { return left == null && right == null; }
        try { return (left as BluetoothLowEnergy.ScanResult).isSameDevice(right as BluetoothLowEnergy.ScanResult); } catch (ex) {}
        return false;
    }

    private function restartSlotForSelectionChange(slot as Number, selected as Boolean) as Void {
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
        mSelectedAttempt[slot] = selected;
        mFallbackAttempt[slot] = false;
        mFallbackPauseUntil[slot] = 0;
        mBondRequested[slot] = false;
        mBondPending[slot] = false;
        mSecureStrategyActive[slot] = false;
        if (slot == DEV_DI2) { mDi2SerialPending = false; }
        if (mPhase == phaseForSlot(slot)) {
            mPhase = selected ? phaseForSlot(slot) : waitPhaseForSlot(slot);
            mPhaseStartTick = mTickCount;
        }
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
            if (!sameStoredResult(mSelectedResults[slot], nextResult)) {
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
        if (!slotWanted(slot)) { return false; }
        if ((slot == DEV_HRM || slot == DEV_PM) && mRetryCount[slot] >= MAX_RETRIES) {
            return mFailedRetryTick[slot] > 0 && mTickCount >= mFailedRetryTick[slot];
        }
        if (mLastRefreshTick[slot] == 0) { return true; }
        var interval = refreshInterval(slot);
        return (mTickCount - mLastRefreshTick[slot]) >= interval;
    }

    private function computeIdle() as Void {
        var slot = -1;
        if (slotWanted(DEV_HRM) && !requiresSensorSelection(DEV_HRM) && needsRefresh(DEV_HRM)) { slot = DEV_HRM; }
        else if (slotWanted(DEV_PM) && !requiresSensorSelection(DEV_PM) && needsRefresh(DEV_PM)) { slot = DEV_PM; }
        else if (slotWanted(DEV_DI2) && !requiresSensorSelection(DEV_DI2) && needsRefresh(DEV_DI2)) { slot = DEV_DI2; }
        if (slot < 0) { return; }
        mNeedsRefresh[slot] = true;
        mRetryCount[slot] = 0;
        mScanBackoff = SCAN_PAUSE;
        beginSamplePhase(slot);
    }

    private function sampleDone(slot as Number) as Boolean {
        return !slotCanSample(slot) || mBatteryRead[slot] ||
            mRetryCount[slot] >= MAX_RETRIES || !mNeedsRefresh[slot];
    }

    private function enterIdleIfDone() as Void {
        if (mWant[DEV_HRM] && !sampleDone(DEV_HRM)) {
            beginSamplePhase(DEV_HRM);
            return;
        }
        if (mWant[DEV_PM] && !sampleDone(DEV_PM)) {
            beginSamplePhase(DEV_PM);
            return;
        }
        if (slotWanted(DEV_DI2) && !sampleDone(DEV_DI2)) {
            beginSamplePhase(DEV_DI2);
            return;
        }
        goIdle();
    }

    private function goIdle() as Void {
        mPhase = PHASE_IDLE;
        mPhaseStartTick = mTickCount;
        mMgrState = MGR_IDLE;
        stopScanning();
    }

    private function requestScan() as Void {
        if (mMgrState == MGR_SCANNING) { return; }
        if (requiresSensorSelection(activeSlot())) { return; }
        if (mTickCount < mScanPauseUntilTick) { return; }
        startScanning();
    }

    private function stopScanning() as Void {

        mPendingPairSlot = -1;
        mPendingPairResult = null;
        mPendingPairName = "";
        if (mMgrState == MGR_SCANNING) {
            try { BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (ex) {}
            mMgrState = MGR_RUNNING;
        }
    }

    function setDi2NotNeeded() as Void {
        if (!mDi2Needed) { return; }
        mDi2Needed = false;
        if (mPhase == PHASE_DI2 && (mWant[DEV_HRM] || mWant[DEV_PM])) {
            forceDisconnectSlot(DEV_DI2);
            mPhase = PHASE_DI2_WAIT;
            mPhaseStartTick = mTickCount;
        }
    }

    private function forceDisconnectSlot(slot as Number) as Void {
        if (mDevices[slot] != null) {
            try { BluetoothLowEnergy.unpairDevice(mDevices[slot]); } catch (ex) {}
        }
        mDevices[slot] = null;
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
        if (slot == DEV_HRM || slot == DEV_PM) {
            if (mBestScanSlot == slot) { resetScanCandidate(); }
        }
        try { BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (ex) {}
    }

    private function activeSlot() as Number {
        if (mPhase == PHASE_HRM) { return DEV_HRM; }
        if (mPhase == PHASE_PM) { return DEV_PM; }
        if (mPhase == PHASE_DI2) { return DEV_DI2; }
        return -1;
    }

    private function registerProfile() as Void {
        try {
            BluetoothLowEnergy.registerProfile({
                :uuid => mBatterySvcUuid,
                :characteristics => [{ :uuid => mBatteryCharUuid }]
            });
        } catch (ex) {}

        try {
            BluetoothLowEnergy.registerProfile({
                :uuid => mDevInfoSvcUuid,
                :characteristics => [{ :uuid => mSerialCharUuid }]
            });
        } catch (ex) {}

        mProfileRegistered = true;
        if (!SensorBatteryPairingInfo.isNativeScanActive()) {
            BluetoothLowEnergy.setDelegate(self);
        } else {
            mNativePickerPaused = true;
        }
        if (mPhase == PHASE_IDLE) {
            mMgrState = MGR_IDLE;
            return;
        }
        if (!tryPairedDevices()) {
            startScanning();
        }
    }

    // Paired HRM/PM devices require a registered ANT identity match.
    // Di2 uses fresh advertisements and verifies identity by ANT ID or serial.
    private function pairedDeviceStrictMatch(slot as Number, name as String?) as Boolean {
        if (name == null || name.equals("")) { return false; }
        if (bleNameMatchesAnyGarminEntryStrict(slot, name)) {
            return true;
        }
        if (bleNameMatchesAnyGarminEntryIdOnly(slot, name)) {
            return true;
        }
        if (nameMatchesAnyAntId(slot, name)) {
            return true;
        }
        return false;
    }

    private function pairedDeviceAcceptable(slot as Number, device as BluetoothLowEnergy.Device) as Boolean {
        try {
            var n = device.getName();
            if (slot == DEV_HRM || slot == DEV_PM) {
                if (mLiveAntTarget[slot] > 0 && !nameMatchesLiveAntTarget(slot, n)) {
                    return false;
                }
                return pairedDeviceStrictMatch(slot, n);
            }
            if (slot == DEV_DI2) {
                return false;
            }
            return matchesSlotIdentity(slot, n);
        } catch (ex) {
            return false;
        }
    }

    private function tryClaimPaired(slot as Number, device as BluetoothLowEnergy.Device, typeSvc as BluetoothLowEnergy.Uuid?) as Boolean {
        // A paired Device alone cannot prove it is the saved BLE identity.
        // Native selections must pass the fresh ScanResult identity check.
        if (requiresSensorSelection(slot) || mSelectedResults[slot] != null) { return false; }
        if (!mWant[slot] || !needsDevice(slot)) { return false; }
        var battSvc = null;
        var typed = null;
        try { battSvc = device.getService(mBatterySvcUuid); } catch (ex) {}
        try { typed = typeSvc != null ? device.getService(typeSvc) : null; } catch (ex2) {}
        if (battSvc == null && typed == null) { return false; }
        if (!pairedDeviceAcceptable(slot, device)) { return false; }
        try {
            var n = device.getName();
            mDeviceName[slot] = n != null ? n : "(paired)";
        } catch (ex) {
            mDeviceName[slot] = "(paired)";
        }
        if (mPairingSlot == slot) {
            mPairingSlot = -1;
        }
        mDevices[slot] = device;
        mDevState[slot] = DS_SUBSCRIBING;
        markIdentityTrusted(slot);
        subscribeToServices(device, slot);
        return true;
    }

    private function tryPairedDevices() as Boolean {
        try {
            var paired = BluetoothLowEnergy.getPairedDevices();
            var dev = paired.next();
            while (dev != null) {
                try {
                    var device = dev as BluetoothLowEnergy.Device;
                    var target = activeSlot();
                    if (target == DEV_HRM && tryClaimPaired(DEV_HRM, device, null)) {
                        return true;
                    }
                    if (target == DEV_PM && tryClaimPaired(DEV_PM, device, mPmSvcUuid)) {
                        return true;
                    }
                    if (target == DEV_DI2 && tryClaimPaired(DEV_DI2, device, mShimanoBleUuid)) {
                        return true;
                    }
                    if (target == DEV_DI2 && tryClaimPaired(DEV_DI2, device, null)) {
                        return true;
                    }
                } catch (exDev) {}
                dev = paired.next();
            }
        } catch (ex) {
            mErrorMsg = "paired:" + ex.getErrorMessage();
        }
        return false;
    }

    private function startScanning() as Void {
        if (!mProfileRegistered) { return; }
        if (SensorBatteryPairingInfo.isNativeScanActive()) { return; }
        var slot = activeSlot();
        if (slot < 0 || requiresSensorSelection(slot)) { return; }

        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            mMgrState = MGR_SCANNING;
            mScanStartTick = mTickCount;
            resetScanCandidate();
            mPendingPairSlot = -1;
            mPendingPairResult = null;
            mPendingPairName = "";
            mScanDeviceCount = 0;
            mErrorBackoff = 30;
        } catch (ex) {
            mMgrState = MGR_ERROR;
            mErrorMsg = "scan:" + ex.getErrorMessage();
            mErrorRetryTick = mTickCount + mErrorBackoff;
        }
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
        if (requiresSensorSelection(slot)) { return; }
        if (mSelectedAttempt[slot] && !matchesSelectedSensor(slot, result)) { return; }
        if (mRejectSelectedUnsecured[slot]) { return; }
        if (name.equals("")) { name = mSelectedNames[slot]; }
        if (slot == DEV_DI2) {
            mDi2ScanName = name;
            mDeviceName[slot] = name;
        }
        var secureBond = false;
        try {
            secureBond = configureSecureBonding(slot);
        } catch (exSecurity) {
            restoreDefaultConnectionStrategy();
            mRejectSelectedUnsecured[slot] = true;
            recoverFailedPair(slot, "bond:" + exSecurity.getErrorMessage());
            return;
        }
        try {
            if (slot == DEV_DI2) {
                mDi2ProbeScanResult = result;
                mDi2ProbeIdMatch = matchesScanIdentity(DEV_DI2, result);
                mDi2SerialReadAttempts = 0;
            }
            var device = pairScanResult(result);
            if (secureBond) { restoreDefaultConnectionStrategy(); }
            if (device == null) {
                markOpenIfUnconfirmed(slot);
                recoverFailedPair(slot, "pair:no device");
                return;
            }
            if (!name.equals("")) { mDeviceName[slot] = name; }
            mDevices[slot] = device;
            mPairingSlot = slot;
            mDevState[slot] = DS_PAIRING;
            mPairStartTick = mTickCount;
            mScanBackoff = SCAN_PAUSE;
            try { BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (exOff) {}
            mMgrState = MGR_RUNNING;
            if (slot != DEV_DI2) {
                markIdentityTrusted(slot);
            }
        } catch (ex) {
            restoreDefaultConnectionStrategy();
            markOpenIfUnconfirmed(slot);
            recoverFailedPair(slot, "pair:" + ex.getErrorMessage());
        }
    }

    private function configureSecureBonding(slot as Number) as Boolean {
        if (!mSelectedAttempt[slot] || mSelectionSecurity[slot] != SECURITY_NEW_SELECTION) { return false; }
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

        mPairingSlot = -1;
        mDevices[slot] = null;
        mDevState[slot] = DS_DISCONNECTED;
        mIdentityTrusted[slot] = false;
        if (slot == DEV_HRM || slot == DEV_PM) { resetScanCandidate(); }
        if (slot == DEV_DI2) {
            mDi2ProbeScanResult = null;
            mDi2ProbeIdMatch = false;
        }
        mErrorMsg = message;
        mScanPauseUntilTick = mTickCount;
    }

    private function needsDevice(slot as Number) as Boolean {
        var st = mDevState[slot];
        return st == DS_IDLE || st == DS_DISCONNECTED;
    }

    private function scanHrmPmFlags(result as BluetoothLowEnergy.ScanResult) as Number {
        var flags = 0;
        try {
            var uuids = result.getServiceUuids();
            for (var item = uuids.next(); item != null; item = uuids.next()) {
                var uuid = item as BluetoothLowEnergy.Uuid;
                if (mHrmSvcUuid != null && uuid.equals(mHrmSvcUuid)) { flags = flags | (1 << DEV_HRM); }
                if (mPmSvcUuid != null && uuid.equals(mPmSvcUuid)) { flags = flags | (1 << DEV_PM); }
            }
        } catch (ex) {}
        return flags;
    }

    private function identifyDevice(result as BluetoothLowEnergy.ScanResult) as Number {
        if (slotWanted(DEV_DI2) && needsDevice(DEV_DI2)) {
            // An explicit picker selection is already a stronger identity
            // check than Shimano advertisement metadata, which can be absent
            // from a fresh advertisement for the same Di2.
            if (mSelectedAttempt[DEV_DI2] && matchesSelectedSensor(DEV_DI2, result)) {
                return DEV_DI2;
            }
            if (isShimanoScanResult(result)) { return DEV_DI2; }
        }
        var flags = scanHrmPmFlags(result);
        if ((flags & (1 << DEV_HRM)) != 0 && mWant[DEV_HRM] && needsDevice(DEV_HRM)) { return DEV_HRM; }
        if ((flags & (1 << DEV_PM)) != 0 && mWant[DEV_PM] && needsDevice(DEV_PM)) { return DEV_PM; }
        return -1;
    }

    function onScanStateChange(scanState as BluetoothLowEnergy.ScanState, status as BluetoothLowEnergy.Status) as Void {
        if (!mProfileRegistered) { return; }

        if (scanState != BluetoothLowEnergy.SCAN_STATE_SCANNING) {
            mPendingPairSlot = -1;
            mPendingPairResult = null;
            mPendingPairName = "";
        }
        if (scanState != BluetoothLowEnergy.SCAN_STATE_SCANNING && mMgrState == MGR_SCANNING) {
            mMgrState = MGR_RUNNING;
        }
        if (scanState == BluetoothLowEnergy.SCAN_STATE_SCANNING) {
            mLastScanHadRegisteredAntId[DEV_DI2] = false;
        }
        mDi2ProbeScanResult = null;
        mDi2ProbeIdMatch = false;
        mDi2SerialReadAttempts = 0;
        mDi2RejectedScans = [] as Array<BluetoothLowEnergy.ScanResult>;
    }

    private function isRejectedDevice(result as BluetoothLowEnergy.ScanResult) as Boolean {
        for (var j = 0; j < mDi2RejectedScans.size(); j++) {
            try {
                if (result.isSameDevice(mDi2RejectedScans[j])) {
                    return true;
                }
            } catch (exRej) {}
        }
        return false;
    }

    private function hasAntIds(slot as Number) as Boolean {
        return mCandIdCount[slot] > 0;
    }

    private function charIsDigitStr(s as String) as Boolean {
        // Avoid String.compareTo (API 5.0+) — Edge 530 is minApiLevel 3.3.0
        if (s == null || s.length() != 1) { return false; }
        return "0123456789".find(s) != null;
    }

    function clearCandidates(slot as Number) as Void {
        if (slot < 0 || slot >= DEV_COUNT) { return; }
        mCandIdCount[slot] = 0;
        mGarminNameCount[slot] = 0;
    }

    private function loadStoredDi2Serial() as Void {
        try {
            var v = Storage.getValue("bleDi2Serial");
            if (v instanceof Number && (v as Number) > 0) {
                addCandidateId(DEV_DI2, v as Number);
            }
        } catch (ex) {}
    }

    private function persistDi2Serial(serial as Number) as Void {
        if (serial <= 0) { return; }
        try {
            var prev = Storage.getValue("bleDi2Serial");
            if (prev instanceof Number && (prev as Number) == serial) {
                return;
            }
        } catch (ex0) {}
        try { Storage.setValue("bleDi2Serial", serial); } catch (ex) {}
    }

    private function addCandIdRaw(slot as Number, id as Number) as Void {
        if (id <= 0 || mCandIdCount[slot] >= MAX_CAND_IDS) { return; }
        var base = slot * MAX_CAND_IDS;
        for (var i = 0; i < mCandIdCount[slot]; i++) {
            if (mCandIds[base + i] == id) { return; }
        }
        mCandIds[base + mCandIdCount[slot]] = id;
        mCandIdCount[slot] = mCandIdCount[slot] + 1;
    }

    // Add ID plus 16-bit form BLE ads often embed (digit-run matcher covers truncated tails)
    function addCandidateId(slot as Number, id as Number) as Void {
        if (slot < 0 || slot >= DEV_COUNT || id <= 0) { return; }
        addCandIdRaw(slot, id);
        var id16 = id & 0xFFFF;
        if (id16 > 0 && id16 != id) { addCandIdRaw(slot, id16); }
    }

    // Garmin Sensors & Accessories entry — name for display only; id for match / name resolve
    function addGarminSensor(slot as Number, name as String, id as Number) as Void {
        if (slot < 0 || slot >= DEV_COUNT) { return; }
        if (name == null || name.equals("")) { return; }
        if (mGarminNameCount[slot] >= MAX_GARM_NAMES) { return; }
        var base = slot * MAX_GARM_NAMES;
        for (var i = 0; i < mGarminNameCount[slot]; i++) {
            if (mGarminNames[base + i].equals(name)) {
                if (id > 0 && mGarminIds[base + i] <= 0) {
                    mGarminIds[base + i] = id;
                }
                return;
            }
        }
        var idx = base + mGarminNameCount[slot];
        mGarminNames[idx] = name;
        mGarminIds[idx] = id > 0 ? id : 0;
        mGarminNameCount[slot] = mGarminNameCount[slot] + 1;
    }

    private function markIdentityTrusted(slot as Number) as Void {
        if (slot >= 0 && slot < DEV_COUNT) {
            mIdentityTrusted[slot] = true;
        }
    }

    private function pow10(n as Number) as Number {
        var v = 1;
        for (var i = 0; i < n; i++) {
            v = v * 10;
        }
        return v;
    }

    private function parseDigitRun(run as String) as Number {
        // Base 10 — avoid octal interpretation of leading zeros ("014117")
        var n = run.toNumberWithBase(10);
        if (n == null) { return -1; }
        return n as Number;
    }

    // True if BLE digit-run matches full/truncated ANT ID
    // e.g. name "HRM-Dual:014117" vs candidate 1014117
    private function digitRunMatchesId(run as String, id as Number) as Boolean {
        if (run.equals("") || id <= 0) { return false; }
        var idStr = id.toString();
        if (run.equals(idStr)) { return true; }

        var runLen = run.length();
        // Prefer whole digit-runs of at least 4 digits (avoids weak short matches)
        if (runLen < 4) { return false; }

        // Exact string suffix: "...1014117" ends with "014117"
        var idLen = idStr.length();
        if (idLen >= runLen) {
            var tail = idStr.substring(idLen - runLen, idLen);
            if (tail != null && tail.equals(run)) { return true; }
        }

        var runVal = parseDigitRun(run);
        if (runVal <= 0) { return false; }
        if (runVal == id) { return true; }

        // Numeric suffix with leading zeros: "014117" → 14117, 1014117 % 10^6 == 14117
        var mod = pow10(runLen);
        if (mod > 0 && (id % mod) == runVal) { return true; }

        // Significant digits only (strip leading zeros in the run)
        var sig = run;
        while (sig.length() > 1) {
            var first = sig.substring(0, 1);
            if (first == null || !first.equals("0")) { break; }
            var rest = sig.substring(1, sig.length());
            if (rest == null) { break; }
            sig = rest;
        }
        if (sig.length() >= 4 && !sig.equals(run)) {
            if (idStr.equals(sig)) { return true; }
            if (idLen >= sig.length()) {
                var tail2 = idStr.substring(idLen - sig.length(), idLen);
                if (tail2 != null && tail2.equals(sig)) { return true; }
            }
            var mod2 = pow10(sig.length());
            if (mod2 > 0 && (id % mod2) == runVal) { return true; }
        }
        return false;
    }

    // True if any digit-run in BLE name matches a candidate ANT ID (full or truncated)
    private function nameContainsAntId(name as String, id as Number) as Boolean {
        if (name.equals("") || id <= 0) { return false; }
        var nameLen = name.length();
        var i = 0;
        while (i < nameLen) {
            if (!charIsDigitStr(name.substring(i, i + 1))) {
                i++;
                continue;
            }
            var j = i + 1;
            while (j < nameLen && charIsDigitStr(name.substring(j, j + 1))) {
                j++;
            }
            var run = name.substring(i, j);
            if (run != null && digitRunMatchesId(run, id)) {
                return true;
            }
            i = j;
        }
        return false;
    }

    private function nameMatchesAnyAntId(slot as Number, name as String?) as Boolean {
        if (name == null || name.equals("")) { return false; }
        var base = slot * MAX_CAND_IDS;
        for (var i = 0; i < mCandIdCount[slot]; i++) {
            var id = mCandIds[base + i];
            if (id > 0 && nameContainsAntId(name, id)) {
                return true;
            }
        }
        return false;
    }

    // PM/HRM: ANT ID in BLE advertisement name. Di2 pairing uses fresh scans.
    private function matchesSlotIdentity(slot as Number, name as String?) as Boolean {
        if (slot == DEV_DI2) {
            return false;
        }
        if (hasAntIds(slot)) {
            return nameMatchesAnyAntId(slot, name);
        }
        if (slot == DEV_HRM || slot == DEV_PM) {
            return true;
        }
        var stored = mStoredName[slot];
        if (stored.equals("")) {
            return false;
        }
        return name != null && name.equals(stored);
    }

    // Garmin registered name or ANT id embedded in BLE ad name
    private function nameMatchesGarminEntry(slot as Number, name as String?) as Boolean {
        if (name == null || name.equals("") || mGarminNameCount[slot] <= 0) {
            return false;
        }
        var base = slot * MAX_GARM_NAMES;
        for (var i = 0; i < mGarminNameCount[slot]; i++) {
            var gName = mGarminNames[base + i];
            if (!gName.equals("") && name.equals(gName)) {
                return true;
            }
            var gid = mGarminIds[base + i];
            if (gid > 0 && nameContainsAntId(name, gid)) {
                return true;
            }
            var g16 = gid & 0xFFFF;
            if (g16 > 0 && g16 != gid && nameContainsAntId(name, g16)) {
                return true;
            }
        }
        return false;
    }

    private function matchesScanIdentity(slot as Number, result as BluetoothLowEnergy.ScanResult) as Boolean {
        var dn = scanBleNameFromResult(result);
        if (bleNameMatchesAnyGarminEntryStrict(slot, dn)) {
            return true;
        }
        if (bleNameMatchesAnyGarminEntryIdOnly(slot, dn)) {
            return true;
        }
        if (nameMatchesAnyAntId(slot, dn)) {
            return true;
        }
        return false;
    }

    function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        if (!mProfileRegistered) { return; }
        try {
            onScanResultInner(scanResults);
        } catch (ex) {
            mErrorMsg = "scanR:" + ex.getErrorMessage();
        }
    }

    private function onScanResultInner(scanResults as BluetoothLowEnergy.Iterator) as Void {
        if (mMgrState != MGR_SCANNING) { return; }
        var target = activeSlot();
        if (target == DEV_HRM || target == DEV_PM) {
            onHrmPmScanResults(target, scanResults);
            return;
        }
        var bestStrictResult = null;
        var bestStrictRssi = -999;
        var bestStrictEntry = -1;
        var bestIdResult = null;
        var bestIdRssi = -999;
        var bestIdEntry = -1;
        var bestSignalResult = null;
        var bestSignalRssi = -999;
        var bestSelectedResult = null;
        var bestSelectedRssi = -999;
        var batchHasRegAntId = false;

        for (var sr = scanResults.next(); sr != null; sr = scanResults.next()) {
            var result = sr as BluetoothLowEnergy.ScanResult;
            mScanDeviceCount++;

            var slot = identifyDevice(result);
            if (slot >= 0 && mSelectedAttempt[slot] && !matchesSelectedSensor(slot, result)) { slot = -1; }
            if (slot >= 0 && mRejectSelectedUnsecured[slot] && matchesSelectedSensor(slot, result)) { slot = -1; }
            if (slot >= 0) {
                var dn = scanBleNameFromResult(result);
                var explicitlySelected = mSelectedAttempt[slot] && matchesSelectedSensor(slot, result);
                if (slot == target && mPairingSlot < 0 && (explicitlySelected || !isRejectedDevice(result))) {
                    if (explicitlySelected) {
                        var selectedRssi = -999;
                        try { selectedRssi = result.getRssi(); } catch (exSelectedRssi) {}
                        if (bestSelectedResult == null || selectedRssi > bestSelectedRssi) {
                            bestSelectedRssi = selectedRssi;
                            bestSelectedResult = result;
                        }
                    }
                    if (bleNameContainsAnyRegisteredGarminAntId(slot, dn)) {
                        batchHasRegAntId = true;
                    }
                    var rssi = -999;
                    try { rssi = result.getRssi(); } catch (exRssi) {}
                    var matchInfo = bestEntryMatchForBleName(slot, dn);
                    var tier = matchInfo >> 2;
                    var entryIdx = (matchInfo & 0x03) - 1;
                    if (tier == MATCH_STRICT) {
                        if (isBetterScanMatch(slot, tier, rssi, entryIdx, MATCH_STRICT, bestStrictRssi, bestStrictEntry)) {
                            bestStrictRssi = rssi;
                            bestStrictEntry = entryIdx;
                            bestStrictResult = result;
                        }
                    } else if (tier == MATCH_ID) {
                        if (isBetterScanMatch(slot, tier, rssi, entryIdx, MATCH_ID, bestIdRssi, bestIdEntry)) {
                            bestIdRssi = rssi;
                            bestIdEntry = entryIdx;
                            bestIdResult = result;
                        }
                    } else if (isSignalTypeCandidate(slot, result)) {
                        if (rssi > bestSignalRssi) {
                            bestSignalRssi = rssi;
                            bestSignalResult = result;
                        }
                    }
                }
            }
        }

        if (target == DEV_DI2) {
            mLastScanHadRegisteredAntId[DEV_DI2] = batchHasRegAntId;
        }

        var bestResult = null;
        if (bestSelectedResult != null) {
            bestResult = bestSelectedResult;
        } else if (bestStrictResult != null) {
            bestResult = bestStrictResult;
        } else if (bestIdResult != null) {
            bestResult = bestIdResult;
        } else if (!batchHasRegAntId && allowSignalFallback(target)) {
            bestResult = bestSignalResult;
        }

        if (bestResult != null && mPairingSlot < 0 && mPendingPairSlot < 0) {
            mPendingPairSlot = target;
            mPendingPairResult = bestResult as BluetoothLowEnergy.ScanResult;
            mPendingPairName = scanBleNameFromResult(bestResult as BluetoothLowEnergy.ScanResult);
        }
    }

    protected function onHrmPmScanResults(target as Number, scanResults as BluetoothLowEnergy.Iterator) as Void {
        if (mPairingSlot >= 0 || !needsDevice(target)) { return; }
        var bestResult = null;
        var bestName = "";
        var bestTier = MATCH_NONE;
        var bestRssi = -999;
        for (var sr = scanResults.next(); sr != null; sr = scanResults.next()) {
            var result = sr as BluetoothLowEnergy.ScanResult;
            mScanDeviceCount++;
            var bleName = scanBleNameFromResult(result);
            var compatible = isSignalTypeCandidate(target, result);
            var selected = mSelectedAttempt[target] && matchesSelectedSensor(target, result);
            // A native picker selection already identifies this exact device.
            // Some HRMs and power meters omit 0x180D/0x1818 from advertisements,
            // so the selected result must remain eligible without that UUID.
            if (selected) { compatible = true; }
            if (mSelectedAttempt[target] && !selected) { compatible = false; }
            if (mRejectSelectedUnsecured[target] && matchesSelectedSensor(target, result)) { compatible = false; }
            var rejected = compatible && isRejectedDevice(result);
            var rssi = -999;
            try { rssi = result.getRssi(); } catch (exRssi) {  }
            var tier = compatible && !rejected ? (selected ? MATCH_STRICT : bestEntryMatchForBleName(target, bleName) >> 2) : MATCH_NONE;

            if (compatible && !rejected) {
                if (bestResult == null || isBetterHrmPmScanMatch(target, tier, rssi, bleName,
                        bestTier, bestRssi, bestName)) {
                    bestResult = result;
                    bestName = bleName.equals("") && selected ? mSelectedNames[target] : bleName;
                    bestTier = tier;
                    bestRssi = rssi;
                }
            }
        }
        if (bestResult == null || (bestTier == MATCH_NONE && !allowSignalFallback(target))) { return; }

        // As in the original search, rank only this callback's advertisements.
        // Replace the handoff with its freshest compatible winner before compute().
        mBestScanSeen = true;
        mBestScanSlot = target;
        mBestScanName = bestName;
        mBestScanTier = bestTier;
        mPendingPairSlot = target;
        mPendingPairResult = bestResult as BluetoothLowEnergy.ScanResult;
        mPendingPairName = scanBleNameFromResult(bestResult as BluetoothLowEnergy.ScanResult);
        if (mPendingPairName.equals("") && mSelectedAttempt[target] && matchesSelectedSensor(target,
                bestResult as BluetoothLowEnergy.ScanResult)) {
            mPendingPairName = mSelectedNames[target];
        }
    }

    function onConnectedStateChanged(device as BluetoothLowEnergy.Device, state as BluetoothLowEnergy.ConnectionState) as Void {
        if (!mProfileRegistered || mMgrState == MGR_OFF) {
            if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
                try { BluetoothLowEnergy.unpairDevice(device); } catch (ex) {}
            }
            return;
        }
        if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            var slot = mPairingSlot;
            if (slot < 0 || (mDevices[slot] != null && mDevices[slot] != device)) {
                try { BluetoothLowEnergy.unpairDevice(device); } catch (ex) {}
                return;
            }
            if (activeSlot() != slot || mTickCount - mPhaseStartTick >= sampleTimeout(slot)) {
                mPairingSlot = -1;
                mDevices[slot] = null;
                mDevState[slot] = DS_DISCONNECTED;
                try { BluetoothLowEnergy.unpairDevice(device); } catch (exLate) {}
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
                if (devName != null && !devName.equals("")) {
                    if (mDeviceName[slot].equals("")) { mDeviceName[slot] = devName; }
                    if (slot == DEV_DI2 && mDi2ScanName.equals("")) { mDi2ScanName = devName; }
                }
            } catch (ex) {}
            requestBondIfNeeded(device, slot);
            subscribeToServices(device, slot);
            return;
        }

        var slot = findDeviceSlot(device);
        if (slot < 0) {
            try { BluetoothLowEnergy.unpairDevice(device); } catch (ex) {}
            return;
        }
        if ((BluetoothLowEnergy has :CONNECTION_STATE_REJECTED) &&
                state == BluetoothLowEnergy.CONNECTION_STATE_REJECTED && mSelectedAttempt[slot]) {
            markSecurityBlocked(slot, "connection rejected");
        }
        if (mPairingSlot == slot) { mPairingSlot = -1; }
        if (state == BluetoothLowEnergy.CONNECTION_STATE_DISCONNECTED && activeSlot() == slot) {
            mErrorMsg = "conn:disconnected";
        }
        try { BluetoothLowEnergy.unpairDevice(device); } catch (ex) {}
        mDevices[slot] = null;
        mBatteryChars[slot] = null;
        mSerialChars[slot] = null;
        mDevState[slot] = DS_DISCONNECTED;
        mIdentityTrusted[slot] = false;
    }

    function onEncryptionStatus(device as BluetoothLowEnergy.Device, status as BluetoothLowEnergy.Status) as Void {
        if (!mProfileRegistered || mMgrState == MGR_OFF) { return; }
        var slot = findDeviceSlot(device);
        if (slot < 0 || !mSelectedAttempt[slot] || activeSlot() != slot ||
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
        if (!mSelectedAttempt[slot]) { return; }
        try {
            if ((device has :isBonded && device.isBonded()) || selectedIsBonded(slot)) { markBonded(slot); return; }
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
            if (mSelectedAttempt[slot]) {
                markIdentityTrusted(DEV_DI2);
                mDi2SerialPending = requestDi2SerialRead(device);
                requestBatteryRead(device, DEV_DI2);
                return;
            }
            if (requestDi2SerialRead(device)) { return; }
            if (mDi2ProbeIdMatch || di2ScanNameMatchesAnt()) {
                markIdentityTrusted(DEV_DI2);
                requestBatteryRead(device, DEV_DI2);
            } else {
                rejectDi2Probe();
            }
            return;
        }
        requestBatteryRead(device, slot);
    }

    private function requestBatteryRead(device as BluetoothLowEnergy.Device, slot as Number) as Void {
        try {
            var battSvc = device.getService(mBatterySvcUuid);
            if (battSvc != null) {
                var battChar = battSvc.getCharacteristic(mBatteryCharUuid);
                if (battChar != null) {
                    mBatteryChars[slot] = battChar;
                    try {
                        battChar.requestRead();
                    } catch (exRead) {
                        mErrorMsg = "read:request";
                    }
                } else {
                    mErrorMsg = "service:battery char missing";
                }
            } else {
                mErrorMsg = "service:battery missing";
            }
        } catch (ex) {
            mErrorMsg = "service:" + ex.getErrorMessage();
        }
        finishSubscribe();
    }

    private function di2ScanNameMatchesAnt() as Boolean {
        if (mDi2ScanName.equals("")) { return false; }
        return nameMatchesAnyAntId(DEV_DI2, mDi2ScanName) || nameMatchesGarminEntry(DEV_DI2, mDi2ScanName);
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

    private function serialMatchesDi2Candidates(serialStr as String) as Boolean {
        if (serialStr.equals("")) { return false; }
        if (!hasAntIds(DEV_DI2)) { return true; }
        var base = DEV_DI2 * MAX_CAND_IDS;
        for (var i = 0; i < mCandIdCount[DEV_DI2]; i++) {
            var id = mCandIds[base + i];
            if (id > 0 && nameContainsAntId(serialStr, id)) {
                return true;
            }
        }
        return false;
    }

    private function persistSerialFromString(serialStr as String) as Void {
        mDevSerial[DEV_DI2] = serialStr;
        var base = DEV_DI2 * MAX_CAND_IDS;
        for (var i = 0; i < mCandIdCount[DEV_DI2]; i++) {
            var id = mCandIds[base + i];
            if (id > 0 && nameContainsAntId(serialStr, id)) {
                persistDi2Serial(id);
                return;
            }
        }
        var n = parseDigitsToNumber(serialStr);
        if (n > 0) {
            addCandidateId(DEV_DI2, n);
            persistDi2Serial(n);
        }
    }

    private function parseDigitsToNumber(s as String) as Number {
        var acc = 0;
        var found = false;
        var len = s.length();
        for (var i = 0; i < len; i++) {
            var ch = s.substring(i, i + 1);
            if (ch != null && charIsDigitStr(ch)) {
                var digit = ch.toNumber();
                if (digit != null) {
                    found = true;
                    acc = acc * 10 + (digit as Number);
                }
            }
        }
        return found ? acc : 0;
    }

    private function requestDi2SerialRead(device as BluetoothLowEnergy.Device) as Boolean {
        try {
            var devInfoSvc = device.getService(mDevInfoSvcUuid);
            if (devInfoSvc == null) { return false; }
            var serialChar = devInfoSvc.getCharacteristic(mSerialCharUuid);
            if (serialChar == null) { return false; }
            mSerialChars[DEV_DI2] = serialChar;
            serialChar.requestRead();
            mDi2SerialReadAttempts++;
            mDi2SerialPending = true;
            return true;
        } catch (ex) {}
        return false;
    }

    private function addDi2RejectedScan(result as BluetoothLowEnergy.ScanResult) as Void {
        if (mDi2RejectedScans.size() >= DI2_REJECTED_SCAN_MAX) {
            for (var i = 1; i < DI2_REJECTED_SCAN_MAX; i++) {
                mDi2RejectedScans[i - 1] = mDi2RejectedScans[i];
            }
            mDi2RejectedScans[DI2_REJECTED_SCAN_MAX - 1] = result;
            return;
        }
        mDi2RejectedScans.add(result);
    }

    private function rejectDi2Probe() as Void {
        if (mDi2ProbeScanResult != null) {
            addDi2RejectedScan(mDi2ProbeScanResult);
        }
        mDi2ProbeScanResult = null;
        mDi2ProbeIdMatch = false;
        mDi2SerialReadAttempts = 0;
        mIdentityTrusted[DEV_DI2] = false;
        forceDisconnectSlot(DEV_DI2);
    }

    private function completeDi2SerialRead(serialStr as String) as Void {
        if (!serialMatchesDi2Candidates(serialStr)) {
            rejectDi2Probe();
            return;
        }
        persistSerialFromString(serialStr);
        mDi2ProbeScanResult = null;
        mDi2ProbeIdMatch = false;
        markIdentityTrusted(DEV_DI2);
        var device = mDevices[DEV_DI2];
        if (device != null) {
            requestBatteryRead(device, DEV_DI2);
        }
    }

    private function processDi2SerialRead(status as BluetoothLowEnergy.Status, value as Lang.ByteArray?) as Void {
        mDi2SerialPending = false;
        if (mSelectedAttempt[DEV_DI2]) {
            if (status == BluetoothLowEnergy.STATUS_SUCCESS && value != null && value.size() > 0) {
                var selectedSerial = serialStringFromValue(value);
                if (!selectedSerial.equals("")) {
                    mDevSerial[DEV_DI2] = selectedSerial;
                    mSelectedBleSerials[DEV_DI2] = selectedSerial;
                    var selectedResult = mSelectedResults[DEV_DI2];
                    if (selectedResult != null) {
                        BleBatteryStorage.updateSelectedBleSerial(DEV_DI2,
                            selectedResult as BluetoothLowEnergy.ScanResult, selectedSerial);
                    }
                }
            }
            return;
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS && value != null && value.size() > 0) {
            completeDi2SerialRead(serialStringFromValue(value));
            return;
        }
        var device = mDevices[DEV_DI2];
        if (device != null && mDi2SerialReadAttempts < DI2_SERIAL_READ_MAX && requestDi2SerialRead(device)) {
            return;
        }
        if (mDi2ProbeIdMatch || di2ScanNameMatchesAnt()) {
            markIdentityTrusted(DEV_DI2);
            if (device != null) {
                requestBatteryRead(device, DEV_DI2);
            }
            return;
        }
        rejectDi2Probe();
    }

    private function finishSubscribe() as Void {
        if (mSubscribingSlot >= 0) {
            mDevState[mSubscribingSlot] = DS_ACTIVE;
        }
        mMgrState = MGR_RUNNING;
        mSubscribingSlot = -1;
    }

    function onCharacteristicRead(char as BluetoothLowEnergy.Characteristic, status as BluetoothLowEnergy.Status, value as Lang.ByteArray) as Void {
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
                status == BluetoothLowEnergy.STATUS_GATT_INSUFFICIENT_AUTHENTICATION_FAIL && battSlot >= 0 && mSelectedAttempt[battSlot]) {
            markSecurityBlocked(battSlot, "BLE authentication failed");
            return;
        }
        if ((BluetoothLowEnergy has :STATUS_GATT_INSUFFICIENT_ENCRYPTION_FAIL) &&
                status == BluetoothLowEnergy.STATUS_GATT_INSUFFICIENT_ENCRYPTION_FAIL && battSlot >= 0 && mSelectedAttempt[battSlot]) {
            markSecurityBlocked(battSlot, "BLE encryption failed");
            return;
        }
        if (battSlot >= 0 && status != BluetoothLowEnergy.STATUS_SUCCESS) {
            mErrorMsg = "read:" + status.toString();
            return;
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS && value != null) {
            processValue(char, value);
        }
    }

    function onCharacteristicChanged(char as BluetoothLowEnergy.Characteristic, value as Lang.ByteArray) as Void {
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

    private function processBatteryValue(slot as Number, value as Lang.ByteArray) as Void {
        if (slot < 0 || slot >= DEV_COUNT || activeSlot() != slot ||
                mTickCount - mPhaseStartTick >= sampleTimeout(slot)) { return; }
        if (!isNameMatch(slot)) {
            return;
        }
        if (value.size() < 1) { return; }
        var pct = value[0] & 0xFF;
        if (pct > 100) { return; }
        mDevBatteryPct[slot] = pct;
        mBatteryRead[slot] = true;
        mBatterySourceName[slot] = mDeviceName[slot];
        if (mSelectedAttempt[slot] && mSelectionSecurity[slot] == SECURITY_ENROLLMENT_PENDING) {
            if (selectedIsBonded(slot)) { markBonded(slot); }
            else { markOpenIfUnconfirmed(slot); }
        }
        if (slot == DEV_HRM || slot == DEV_PM) {
            mBatterySourceName[slot] = mDeviceName[slot];
            mFallbackBattery[slot] = mLiveAntTarget[slot] > 0
                ? !nameMatchesLiveAntTarget(slot, mDeviceName[slot])
                : (bestEntryMatchForBleName(slot, mDeviceName[slot]) >> 2) < MATCH_ID;
        }
        if (slot != DEV_HRM) {
            mRetryCount[slot] = 0;
            mNeedsRefresh[slot] = false;
        }
        if (slot == DEV_DI2 && !mSensorsScanned && mStoredName[slot].equals("") && !mDeviceName[slot].equals("")) {
            storeDeviceName(slot, mDeviceName[slot]);
        }
    }

    private function storeDeviceName(slot as Number, name as String) as Void {
        if (slot != DEV_DI2) { return; }
        mStoredName[slot] = name;
        try { Storage.setValue("bleDi2Name", name); } catch (ex) {}
        checkAllNamesStored();
    }

    private function checkAllNamesStored() as Void {
        // PM/HRM identity comes from ANT IDs; only Di2 still needs a stored BLE name
        if (mWant[DEV_DI2] && mStoredName[DEV_DI2].equals("")) {
            return;
        }
        mSensorsScanned = true;
        try { Storage.setValue("bleSensorsScanned", true); } catch (ex) {}
    }

    private function isNameMatch(slot as Number) as Boolean {
        // Pairing identity is validated before reading; device names can be null or renamed.
        if (mIdentityTrusted[slot]) {
            return true;
        }
        if (slot == DEV_HRM || slot == DEV_PM) {
            markIdentityTrusted(slot);
            return true;
        }
        // Di2: verified via ANT serial (Device Info 0x2a25 or scan name id match)
        if (!mDevSerial[slot].equals("")) {
            markIdentityTrusted(slot);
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
    function isPmBleExhausted() as Boolean { return mRetryCount[DEV_PM] >= MAX_RETRIES; }
    function getScanDeviceCount() as Number { return mScanDeviceCount; }
    function getErrorMsg() as String { return mErrorMsg; }
    function getSelectionPrompt(slot as Number) as String {
        return requiresSensorSelection(slot) ? "Select BLE sensor" : "";
    }
    function getHrmDeviceName() as String { return mDeviceName[DEV_HRM]; }
    function getDi2DeviceName() as String { return mDeviceName[DEV_DI2]; }
    function getPmDeviceName() as String { return mDeviceName[DEV_PM]; }
    function getStoredDi2Name() as String { return mStoredName[DEV_DI2]; }
    // Di2 ads often have no name. Keep observed BLE identity separate from ANT candidates.
    function getDi2PairDebugLabel() as String {
        var attemptedName = mDi2ScanName;
        return !attemptedName.equals("") && !attemptedName.equals("(null)") ? attemptedName : "";
    }

    function getObservedBleSerial(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        return mDevSerial[slot];
    }

    function getSelectedSensorName(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        if (!mSelectedNames[slot].equals("")) { return mSelectedNames[slot]; }
        if (slot == DEV_DI2) {
            var serial = mSelectedBleSerials[slot];
            if (serial.equals("")) { serial = mDevSerial[slot]; }
            if (!serial.equals("")) { return "SN:DI2:" + serial; }
        }
        return "";
    }

    function getScanCandidateDebug(slot as Number) as String {
        if (!mBestScanSeen || mBestScanSlot != slot) { return ""; }
        return (mBestScanName.equals("") ? "(unnamed)" : mBestScanName) +
            (mBestScanTier >= MATCH_ID ? " ID" : " RSSI");
    }

    function getAntMatchDebug(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        var s = "";
        var base = slot * MAX_CAND_IDS;
        for (var i = 0; i < mCandIdCount[slot]; i++) {
            if (i > 0) { s = s + ","; }
            s = s + mCandIds[base + i].toString();
        }
        return s;
    }

    // Garmin names only (no id suffix — id formatting was crashing on device)
    function getGarminNamesDebug(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        var s = "";
        var base = slot * MAX_GARM_NAMES;
        for (var i = 0; i < mGarminNameCount[slot]; i++) {
            if (i > 0) { s = s + "|"; }
            s = s + mGarminNames[base + i];
        }
        return s;
    }

    // Display the source captured with the last successful battery read.
    function getPreferredDisplayName(slot as Number) as String {
        if (slot < 0 || slot >= DEV_COUNT) { return ""; }
        var sourceName = mBatterySourceName[slot];
        if (!sourceName.equals("")) {
            if (slot == DEV_DI2) { return sourceName; }
            if (mFallbackBattery[slot]) { return sourceName; }
            var sourceBase = slot * MAX_GARM_NAMES;
            for (var j = 0; j < mGarminNameCount[slot]; j++) {
                if (garminEntryIdMatchesBle(slot, j, sourceName)) {
                    return mGarminNames[sourceBase + j];
                }
            }
            return sourceName;
        }
        if (slot == DEV_DI2) { return ""; }
        var bleName = mDeviceName[slot];
        if (!bleName.equals("") && mGarminNameCount[slot] > 0) {
            var base = slot * MAX_GARM_NAMES;
            for (var i = 0; i < mGarminNameCount[slot]; i++) {
                if (garminEntryIdMatchesBle(slot, i, bleName)) {
                    return mGarminNames[base + i];
                }
            }
        }
        if (mGarminNameCount[slot] > 0) {
            return mGarminNames[slot * MAX_GARM_NAMES];
        }
        return bleName;
    }

    function resetForRescan() as Void {
        // Rescan is an explicit user request to forget current BLE choices and
        // ask Garmin to unpair bonded devices visible to this app.
        for (var slot = 0; slot < DEV_COUNT; slot++) {
            clearSelectionRecord(slot);
            mSelectedResults[slot] = null;
            mSelectedNames[slot] = "";
            mSelectedBleSerials[slot] = "";
            mSelectionSecurity[slot] = SECURITY_UNCONFIRMED;
        }
        unpairBondedDevicesVisibleToApp();

        mSensorsScanned = false;
        mDi2Needed = true;
        mTickCount = 0;
        mPairStartTick = 0;
        mPhaseStartTick = 0;
        mScanStartTick = 0;
        mScanPauseUntilTick = 0;
        mScanBackoff = SCAN_PAUSE;
        mErrorMsg = "";
        mErrorRetryTick = 0;
        mErrorBackoff = 30;
        mDi2RejectedScans = [] as Array<BluetoothLowEnergy.ScanResult>;
        for (var i = 0; i < DEV_COUNT; i++) {
            mStoredName[i] = "";
            mDeviceName[i] = "";
            mDevSerial[i] = "";
            clearCandidates(i);
            mIdentityTrusted[i] = false;
            mRetryCount[i] = 0;
            mNeedsRefresh[i] = true;
            mDevBatteryPct[i] = -1;
            mBatterySourceName[i] = "";
            mBatteryRead[i] = false;
            mLastRefreshTick[i] = 0;
            mFailedRetryTick[i] = 0;
            mFallbackBattery[i] = false;
            mSelectedAttempt[i] = false;
            mFallbackAttempt[i] = false;
            mFallbackPauseUntil[i] = 0;
            mBondRequested[i] = false;
            mBondPending[i] = false;
            mSecureStrategyActive[i] = false;
            mRejectSelectedUnsecured[i] = false;
            mLastScanHadRegisteredAntId[i] = false;
            mLiveAntTarget[i] = 0;
        }
        mPendingPairName = "";
        resetScanCandidate();
        // Stored identity is cleared by BleBatteryStorage before this runtime reset.
        stop();
        restoreDefaultConnectionStrategy();
        mPhase = bootPhase();
        start();
    }

    private function unpairBondedDevicesVisibleToApp() as Void {
        if (!(BluetoothLowEnergy has :getPairedDevices)) { return; }
        try {
            var bondedDevices = [] as Array<BluetoothLowEnergy.Device>;
            var paired = BluetoothLowEnergy.getPairedDevices();
            var item = paired.next();
            while (item != null) {
                try {
                    var device = item as BluetoothLowEnergy.Device;
                    if ((device has :isBonded) && device.isBonded()) {
                        bondedDevices.add(device);
                    }
                } catch (exDevice) {}
                item = paired.next();
            }
            for (var i = 0; i < bondedDevices.size(); i++) {
                try { BluetoothLowEnergy.unpairDevice(bondedDevices[i]); } catch (exUnpair) {}
            }
        } catch (ex) {}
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

    function getHrmStateString() as String {
        return getDevStateString(DEV_HRM);
    }

    function getPhaseString() as String {
        switch (mPhase) {
            case PHASE_HRM:      return "HRM";
            case PHASE_HRM_WAIT: return "H>P";
            case PHASE_PM:       return "PM";
            case PHASE_PM_WAIT:  return "P>D";
            case PHASE_DI2:      return "DI2";
            case PHASE_DI2_WAIT: return "D>H";
            case PHASE_IDLE:     return "IDLE";
        }
        return "?";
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
