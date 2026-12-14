import Toybox.Activity;
import Toybox.Ant;
import Toybox.AntPlus;
import Toybox.Application.Properties;
import Toybox.BluetoothLowEnergy;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

class SensorBatteryView extends WatchUi.DataField {

    hidden var mShiftingListener as MyShiftingListener?;
    hidden var mShifting as AntPlus.Shifting?;

    hidden var mLightNetworkListener as MyLightNetworkListener?;
    hidden var mLightNetwork as AntPlus.LightNetwork?;

    hidden var mBikeRadarListener as MyBikeRadarListener?;
    hidden var mBikeRadar as AntPlus.BikeRadar?;

    hidden var mBikePowerListener as MyBikePowerListener?;
    hidden var mBikePower as AntPlus.BikePower?;

    hidden var mBikeCadenceListener as MyBikeCadenceListener?;
    hidden var mBikeCadence as AntPlus.BikeCadence?;

    hidden var mBikeSpeedListener as MyBikeSpeedListener?;
    hidden var mBikeSpeed as AntPlus.BikeSpeed?;

    hidden var mBleMgr as BleBatteryManager?;
    hidden var mBleMgrStarted as Boolean = false;

    // PM left/right batteries (from AntPlus.BikePower)

    // Shifting component batteries (pre-formatted per component; reused buffer)
    private var mShiftDisplayParts as Array<String>;
    private var mShiftPartsCount as Number;
    private var mShiftPartsColor as Graphics.ColorValue;
    private var mShiftResolvedText as String;
    private var mShiftResolvedName as String;
    private var mShiftResolvedColor as Graphics.ColorValue;
    private var mShiftResolvedFromAnt as Boolean;

    // Reused onUpdate row buffers (avoid [] each paint)
    private var mRowSortKeys as Array<Number>;
    private var mRowTexts as Array<String>;
    private var mRowColors as Array<Graphics.ColorValue>;
    private var mRowCount as Number;
    private var mFontLadder as Array<Graphics.FontType>;
    private var mFontXL as WatchUi.FontResource?;
    private var mScrollStartTick as Number;
    private var mLayoutSignature as String;
    private var mInCompute as Boolean;
    private var mInOnUpdate as Boolean;
    private var mComputeStageError as String;

    // Rear light battery (polled from radar Device, same device as light)
    private var mVariaBatteryStatus as AntPlus.BatteryStatusValue;
    private var mVariaVoltage as Float or Null;

    // Front light battery (from light network listener)
    private var mFrontLightBatteryStatus as AntPlus.BatteryStatusValue;
    private var mFrontLightVoltage as Float or Null;

    // Cadence sensor battery
    private var mCadenceBatteryStatus as AntPlus.BatteryStatusValue;
    private var mCadenceVoltage as Float or Null;

    // Speed sensor battery
    private var mSpeedBatteryStatus as AntPlus.BatteryStatusValue;
    private var mSpeedVoltage as Float or Null;

    // HR battery (from BLE)
    private var mHrBatteryPercent as Number;

    // PM battery (from BLE)
    private var mPmBleBatteryPercent as Number;

    // Head unit battery
    private var mDeviceBattery as Float;
    private var mDeviceCharging as Boolean;


    // Estimation tracking indices
    // User settings
    private const TITLE_TEXT = "Sensors";
    private var showPmBattery as Boolean = true;
    private var showShiftingBattery as Boolean = true;
    private var showVaria as Boolean = true;
    private var showVariaMode as Boolean = true;
    private var showFrontLight as Boolean = true;
    private var showFrontLightMode as Boolean = true;
    private var showHrm as Boolean = true;
    private var showCadence as Boolean = true;
    private var showSpeed as Boolean = true;
    private var showDeviceBattery as Boolean = true;
    private var debugMode as Boolean = false;
    private var textZoom as Number = 0;

    // Sort positions (1-8)
    private var pmPosition as Number = 1;
    private var shifterPosition as Number = 2;
    private var rearPosition as Number = 3;
    private var frontPosition as Number = 4;
    private var hrmPosition as Number = 5;
    private var cadencePosition as Number = 6;
    private var speedPosition as Number = 7;
    private var devicePosition as Number = 8;

    function initialize() {
        DataField.initialize();

        mShiftDisplayParts = [] as Array<String>;
        mShiftPartsCount = 0;
        mShiftPartsColor = Graphics.COLOR_LT_GRAY;
        mShiftResolvedText = "--";
        mShiftResolvedName = "Shifting";
        mShiftResolvedColor = Graphics.COLOR_LT_GRAY;
        mShiftResolvedFromAnt = false;
        mRowSortKeys = [] as Array<Number>;
        mRowTexts = [] as Array<String>;
        mRowColors = [] as Array<Graphics.ColorValue>;
        mRowCount = 0;
        mScrollStartTick = System.getTimer();
        mLayoutSignature = "";
        mInCompute = false;
        mInOnUpdate = false;
        mComputeStageError = "";
        mFontXL = null;
        mFontLadder = [
            Graphics.FONT_XTINY,
            Graphics.FONT_TINY,
            Graphics.FONT_SMALL,
            Graphics.FONT_MEDIUM,
            Graphics.FONT_LARGE
        ] as Array<Graphics.FontType>;
        mVariaBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mVariaVoltage = null;
        mFrontLightBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mFrontLightVoltage = null;
        mCadenceBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mCadenceVoltage = null;
        mSpeedBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mSpeedVoltage = null;
        mHrBatteryPercent = -1;
        mPmBleBatteryPercent = -1;
        mDeviceBattery = 0.0;
        mDeviceCharging = false;

        try {
            mShiftingListener = new MyShiftingListener();
            mLightNetworkListener = new MyLightNetworkListener();
            mBikeRadarListener = new MyBikeRadarListener();
            mBikePowerListener = new MyBikePowerListener();
            mBikeCadenceListener = new MyBikeCadenceListener();
            mBikeSpeedListener = new MyBikeSpeedListener();
            loadSettings();
        } catch (ex) {
            // Survive initialization failures on devices with limited API support
        }
    }

    public function loadSettings() as Void {
        showPmBattery = getBoolProp("showPmBattery", false);
        showShiftingBattery = getBoolProp("showShiftingBattery", true);
        showVaria = getBoolProp("showVaria", true);
        showVariaMode = getBoolProp("showVariaMode", true);
        showFrontLight = getBoolProp("showFrontLight", true);
        showFrontLightMode = getBoolProp("showFrontLightMode", true);
        showHrm = getBoolProp("showHrm", true);
        showCadence = getBoolProp("showCadence", true);
        showSpeed = getBoolProp("showSpeed", true);
        showDeviceBattery = getBoolProp("showDeviceBattery", true);
        debugMode = getBoolProp("debugMode", false);
        BleScanTrace.enabled = debugMode;
        textZoom = getNumberProp("textZoom", 0);
        if (textZoom < -2) { textZoom = -2; }
        if (textZoom > 2) { textZoom = 2; }
        pmPosition = getNumberProp("pmPosition", 1);
        shifterPosition = getNumberProp("shifterPosition", 2);
        rearPosition = getNumberProp("rearPosition", 3);
        frontPosition = getNumberProp("frontPosition", 4);
        hrmPosition = getNumberProp("hrmPosition", 5);
        cadencePosition = getNumberProp("cadencePosition", 6);
        speedPosition = getNumberProp("speedPosition", 7);
        devicePosition = getNumberProp("devicePosition", 8);

        syncSensorLifecycle();
    }

    private function getBoolProp(key as String, fallback as Boolean) as Boolean {
        var val = Properties.getValue(key);
        if (val instanceof Boolean) { return val as Boolean; }
        return fallback;
    }

    private function getStringProp(key as String, fallback as String) as String {
        var val = Properties.getValue(key);
        if (val instanceof String) { return val as String; }
        return fallback;
    }

    private function getNumberProp(key as String, fallback as Number) as Number {
        var val = Properties.getValue(key);
        if (val instanceof Number) { return val as Number; }
        return fallback;
    }

    private function syncSensorLifecycle() as Void {
        if (Toybox.AntPlus has :BikePower) {
            if (showPmBattery && mBikePower == null && mBikePowerListener != null) {
                try {
                    mBikePower = new AntPlus.BikePower(mBikePowerListener);
                } catch (ex) {
                    mBikePower = null;
                }
            } else if (!showPmBattery) {
                mBikePower = null;
            }
        }

        if (Toybox.AntPlus has :Shifting) {
            if (showShiftingBattery && mShifting == null && mShiftingListener != null) {
                try {
                    mShifting = new AntPlus.Shifting(mShiftingListener);
                } catch (ex) {
                    mShifting = null;
                }
            } else if (!showShiftingBattery) {
                mShifting = null;
            }
        }

        var needBle = showShiftingBattery || showHrm || showPmBattery;
        if (needBle && mBleMgr == null) {
            try {
                mBleMgr = new BleBatteryManager(showShiftingBattery, showHrm, showPmBattery);
                // Native BLE profile registration is deferred until the first
                // activity compute tick. This keeps view construction safe in
                // Test Explorer and while settings are opened before activity.
                mBleMgrStarted = false;
            } catch (ex) {
                mBleMgr = null;
                mBleMgrStarted = false;
            }
        } else if (needBle && mBleMgr != null) {
            mBleMgr.configure(showShiftingBattery, showHrm, showPmBattery);
        } else if (!needBle && mBleMgr != null) {
            if (mBleMgrStarted) { mBleMgr.stop(); }
            mBleMgr = null;
            mBleMgrStarted = false;
        }

        if (showVaria || showFrontLight) {
            if (Toybox.AntPlus has :LightNetwork) {
                if (mLightNetwork == null && mLightNetworkListener != null) {
                    try {
                        mLightNetwork = new AntPlus.LightNetwork(mLightNetworkListener);
                    } catch (ex) {
                        mLightNetwork = null;
                    }
                }
            }
            if (Toybox.AntPlus has :BikeRadar) {
                if (mBikeRadar == null && mBikeRadarListener != null) {
                    try {
                        mBikeRadar = new AntPlus.BikeRadar(mBikeRadarListener);
                    } catch (ex) {
                        mBikeRadar = null;
                    }
                }
            }
        } else {
            mLightNetwork = null;
            mBikeRadar = null;
        }

        if (Toybox.AntPlus has :BikeCadence) {
            if (showCadence && mBikeCadence == null && mBikeCadenceListener != null) {
                try {
                    mBikeCadence = new AntPlus.BikeCadence(mBikeCadenceListener);
                } catch (ex) {
                    mBikeCadence = null;
                }
            } else if (!showCadence) {
                mBikeCadence = null;
            }
        }

        if (Toybox.AntPlus has :BikeSpeed) {
            if (showSpeed && mBikeSpeed == null && mBikeSpeedListener != null) {
                try {
                    mBikeSpeed = new AntPlus.BikeSpeed(mBikeSpeedListener);
                } catch (ex) {
                    mBikeSpeed = null;
                }
            } else if (!showSpeed) {
                mBikeSpeed = null;
            }
        }
    }

    function onLayout(dc as Dc) as Void {
        View.setLayout(Rez.Layouts.MainLayout(dc));
        if (dc.getWidth() < 400) {
            return;
        }
        if (mFontXL == null) {
            mFontXL = WatchUi.loadResource(Rez.Fonts.customFontXL) as WatchUi.FontResource;
        }
        mFontLadder = [
            Graphics.FONT_XTINY,
            Graphics.FONT_TINY,
            Graphics.FONT_SMALL,
            Graphics.FONT_MEDIUM,
            Graphics.FONT_LARGE,
            mFontXL as WatchUi.FontResource
        ] as Array<Graphics.FontType>;
    }

    function onShow() as Void {
        // Garmin may dismiss settings without invoking the root menu's Back handler.
        if (BleSensorSelection.isScanActive()) { getApp().finishSettings(); }
    }

    function pauseBleForSettings() as Void {
        if (mBleMgr != null && mBleMgrStarted) { mBleMgr.pauseForSettingsScan(); }
    }

    function resumeBleAfterSettings() as Void {
        if (mBleMgr != null) {
            mBleMgr.settingsSelectionChanged();
            // A redraw may happen before the next activity compute tick.
            mHrBatteryPercent = mBleMgr.shouldDisplayBleBattery(1) ? mBleMgr.getHrmBatteryPercent() : -1;
            mPmBleBatteryPercent = mBleMgr.shouldDisplayBleBattery(2) ? mBleMgr.getPmBatteryPercent() : -1;
            resolveShiftingBattery();
        }
    }

    function refreshBleSensor(slot as Number) as Number {
        if (mBleMgr == null) { return BatteryRefreshResult.UNAVAILABLE; }
        return mBleMgr.refreshSelectedSensor(slot);
    }

    function refreshAllBleSensors() as Array<Number> {
        if (mBleMgr == null) { return BatteryRefreshResult.unavailableCounts(); }
        return mBleMgr.refreshAllSelectedSensors();
    }

    function stopBleForApp() as Void {
        if (mBleMgr != null) {
            if (mBleMgrStarted) { mBleMgr.stop(); }
            mBleMgr = null;
            mBleMgrStarted = false;
        }
    }

    function compute(info as Activity.Info) as Void {
        // ANT callbacks can request a redraw while a data-field tick is still
        // polling device status. Ignore nested ticks rather than growing the
        // Monkey C stack through another polling/render cycle.
        if (mInCompute) { return; }
        mInCompute = true;
        mComputeStageError = "";
        // Keep each poll failure local so one sensor family cannot suppress
        // battery updates from the later stages.
        try { computeAntBatteries(); } catch (exAnt) { mComputeStageError = "ANT"; }
        try { computeBleBatteries(); } catch (exBle) { mComputeStageError = "BLE"; }
        try { computeLightAndDeviceBatteries(); } catch (exLight) { mComputeStageError = "Light"; }
        try { resolveShiftingBattery(); } catch (exShift) { mComputeStageError = "Shift"; }
        mInCompute = false;
    }

    private function computeAntBatteries() as Void {
        refreshShiftingConnection();
        mShiftPartsCount = 0;
        mShiftPartsColor = Graphics.COLOR_LT_GRAY;
        if (mBikeCadenceListener == null || !mBikeCadenceListener.isConnected()) {
            mCadenceBatteryStatus = AntPlus.BATT_STATUS_INVALID;
            mCadenceVoltage = null;
        }
        if (mBikeCadence != null && mBikeCadenceListener != null && mBikeCadenceListener.isConnected()) {
            try {
                var cad = mBikeCadence as AntPlus.BikeCadence;
                var cadIds = cad.getComponentIdentifiers();
                if (cadIds != null && cadIds.size() > 0) {
                    var cadBatt = cad.getBatteryStatus(cadIds[0]);
                    if (cadBatt != null && cadBatt.batteryStatus != null) {
                        mCadenceBatteryStatus = cadBatt.batteryStatus;
                        if (cadBatt.batteryVoltage != null) { mCadenceVoltage = cadBatt.batteryVoltage as Float; }
                    }
                }
            } catch (ex) {}
        }

        if (mBikeSpeedListener == null || !mBikeSpeedListener.isConnected()) {
            mSpeedBatteryStatus = AntPlus.BATT_STATUS_INVALID;
            mSpeedVoltage = null;
        }
        if (mBikeSpeed != null && mBikeSpeedListener != null && mBikeSpeedListener.isConnected()) {
            try {
                var spd = mBikeSpeed as AntPlus.BikeSpeed;
                var spdIds = spd.getComponentIdentifiers();
                if (spdIds != null && spdIds.size() > 0) {
                    var spdBatt = spd.getBatteryStatus(spdIds[0]);
                    if (spdBatt != null && spdBatt.batteryStatus != null) {
                        mSpeedBatteryStatus = spdBatt.batteryStatus;
                        if (spdBatt.batteryVoltage != null) { mSpeedVoltage = spdBatt.batteryVoltage as Float; }
                    }
                }
            } catch (ex) {}
        }
        if (mShifting != null && mShiftingListener != null && mShiftingListener.isConnected()) {
            try {
                var shift = mShifting as AntPlus.Shifting;
                var sIds = shift.getComponentIdentifiers();
                var partsCount = 0;
                var worst = AntPlus.BATT_STATUS_INVALID;
                if (sIds != null) {
                    for (var i = 0; i < sIds.size() && i < 6; i++) {
                        var batt = shift.getBatteryStatus(sIds[i]);
                        if (batt != null && batt.batteryStatus != null && batt.batteryStatus != AntPlus.BATT_STATUS_INVALID) {
                            var pct = batteryStatusToString(batt.batteryStatus);
                            var label = shiftComponentLabel(sIds[i]);
                            setShiftPart(partsCount, label + pct);
                            partsCount++;
                            worst = worstBatteryStatus(worst, batt.batteryStatus);
                        }
                    }
                }
                if (partsCount == 0) {
                    for (var i = 0; i < 8; i++) {
                        var batt = shift.getBatteryStatus(i);
                        if (batt != null && batt.batteryStatus != null && batt.batteryStatus != AntPlus.BATT_STATUS_INVALID) {
                            var pct = batteryStatusToString(batt.batteryStatus);
                            var label = shiftComponentLabel(i);
                            setShiftPart(partsCount, label + pct);
                            partsCount++;
                            worst = worstBatteryStatus(worst, batt.batteryStatus);
                        }
                    }
                }
                if (partsCount > 0) {
                    mShiftPartsCount = partsCount;
                    mShiftPartsColor = batteryStatusToColor(worst);
                }
            } catch (ex) {
            }
        }

    }

    private function refreshShiftingConnection() as Void {
        if (mShifting == null || mShiftingListener == null) { return; }
        try {
            mShiftingListener.expireIfSilent();
            // A data field can start after Garmin has already connected; poll for the device number.
            var state = mShifting.getDeviceState();
            if (state != null) { mShiftingListener.applyDeviceNumber(state.deviceNumber); }
        } catch (exState) { mComputeStageError = "Shift state"; }
    }

    private function computeBleBatteries() as Void {
        if (mBleMgr != null) {
            if (!mBleMgrStarted) {
                mBleMgrStarted = true;
                try { mBleMgr.start(); } catch (exStart) {}
            }
            var shiftManufacturer = 0;
            if (mShiftingListener != null && mShiftingListener.isConnected()) {
                shiftManufacturer = mShiftingListener.getManufacturerId();
                if (shiftManufacturer <= 0 && mShifting != null) {
                    try {
                        var manufacturerInfo = mShifting.getManufacturerInfo(0);
                        if (manufacturerInfo != null && manufacturerInfo.manufacturerId instanceof Number) {
                            shiftManufacturer = manufacturerInfo.manufacturerId as Number;
                        }
                    } catch (exMfr) {}
                }
            }
            mBleMgr.setShiftingManufacturer(shiftManufacturer);
            mBleMgr.compute();
        }

        if (mBleMgr != null) {
            var hrmPct = mBleMgr.shouldDisplayBleBattery(1) ? mBleMgr.getHrmBatteryPercent() : -1;
            mHrBatteryPercent = hrmPct;
            var pmBlePct = mBleMgr.shouldDisplayBleBattery(2) ? mBleMgr.getPmBatteryPercent() : -1;
            mPmBleBatteryPercent = pmBlePct;
        } else {
            mHrBatteryPercent = -1;
            mPmBleBatteryPercent = -1;
        }
    }

    private function computeLightAndDeviceBatteries() as Void {
        mVariaBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mVariaVoltage = null;
        mFrontLightBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mFrontLightVoltage = null;
        if (mBikeRadar != null && mBikeRadarListener != null && mBikeRadarListener.isConnected()) {
            try {
                var radar = mBikeRadar as AntPlus.BikeRadar;
                var radarIds = radar.getComponentIdentifiers();
                if (radarIds != null && radarIds.size() > 0) {
                    var batt = radar.getBatteryStatus(radarIds[0]);
                    if (batt != null && batt.batteryStatus != null) {
                        mVariaBatteryStatus = batt.batteryStatus;
                        if (batt.batteryVoltage != null) {
                            mVariaVoltage = batt.batteryVoltage as Float;
                        }
                    }
                }
                if (mVariaBatteryStatus == AntPlus.BATT_STATUS_INVALID) {
                    var batt = radar.getBatteryStatus(0);
                    if (batt != null && batt.batteryStatus != null) {
                        mVariaBatteryStatus = batt.batteryStatus;
                        if (batt.batteryVoltage != null) {
                            mVariaVoltage = batt.batteryVoltage as Float;
                        }
                    }
                }
            } catch (ex) {
            }
        }

        if (mLightNetwork != null && mLightNetworkListener != null) {
            var ln = mLightNetwork as AntPlus.LightNetwork;
            try {
                var networkState = ln.getNetworkState();
                var bikeLights = ln.getBikeLights();
                mLightNetworkListener.syncNetworkSnapshot(
                    networkState == AntPlus.LIGHT_NETWORK_STATE_FORMED, bikeLights);
            } catch (exMembership) {}
        }
        if (mLightNetwork != null && mLightNetworkListener != null && mLightNetworkListener.isNetworkFormed()) {
            var ln = mLightNetwork as AntPlus.LightNetwork;
            if (mVariaBatteryStatus == AntPlus.BATT_STATUS_INVALID && mLightNetworkListener.hasRearLight()) {
                var rearIdx = mLightNetworkListener.getRearIndex();
                if (rearIdx != null) {
                    try {
                        var batt = ln.getBatteryStatus(rearIdx);
                        if (batt != null && batt.batteryStatus != null) {
                            mVariaBatteryStatus = batt.batteryStatus;
                            if (batt.batteryVoltage != null) {
                                mVariaVoltage = batt.batteryVoltage as Float;
                            }
                        }
                    } catch (ex) {
                    }
                }
            }
            var frontIdx = mLightNetworkListener.getFrontIndex();
            if (frontIdx != null) {
                try {
                    var batt = ln.getBatteryStatus(frontIdx);
                    if (batt != null && batt.batteryStatus != null) {
                        mFrontLightBatteryStatus = batt.batteryStatus;
                        if (batt.batteryVoltage != null) {
                            mFrontLightVoltage = batt.batteryVoltage as Float;
                        }
                    }
                } catch (ex) {
                }
            }
        }

        var stats = System.getSystemStats();
        mDeviceBattery = stats.battery;
        if (stats has :charging) {
            mDeviceCharging = stats.charging;
        }
    }

    function onUpdate(dc as Dc) as Void {
        if (mInOnUpdate) { return; }
        mInOnUpdate = true;
        try {
            dc.clearClip();
            var width = dc.getWidth();
            var height = dc.getHeight();
            var obscurityFlags = getObscurityFlags();

            dc.setColor(Graphics.COLOR_TRANSPARENT, Graphics.COLOR_WHITE);
            dc.clear();
            buildRows();
            drawRows(dc, width, height, obscurityFlags);
        } catch (ex) {
            try {
                dc.clearClip();
                var width = dc.getWidth();
                var height = dc.getHeight();
                dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_WHITE);
                dc.drawText(width / 2, height / 2, Graphics.FONT_SMALL, "Error", Graphics.TEXT_JUSTIFY_CENTER);
            } catch (exDraw) {}
        }
        mInOnUpdate = false;
    }

    private function buildRows() as Void {

        // Reuse member row buffers
        mRowCount = 0;

        if (debugMode && mBleMgr != null) { addBleStatusRows(); }

        if (showPmBattery && debugMode) {
            var dbg = buildPmDebugText();
            addRow(pmPosition * 10, dbg, Graphics.COLOR_DK_BLUE);
        } else if (showPmBattery) {
            var pmLabel = "PM";
            if (mBleMgr != null) {
                var n = categorySensorDisplayName(2);
                if (!n.equals("")) { pmLabel = n; }
            }
            var blePreferred = mBleMgr != null && mBleMgr.shouldDisplayBleBattery(2);
            if (mPmBleBatteryPercent >= 0 && blePreferred) {
                var pmText = pmLabel + ": " + mPmBleBatteryPercent.format("%d") + "%";
                var pmColor = percentToColor(mPmBleBatteryPercent);
                addRow(pmPosition * 10, pmText, pmColor);
            } else {
                addRow(pmPosition * 10,
                    mBleMgr != null && !mBleMgr.getSelectionPrompt(2).equals("")
                        ? categorySelectionPrompt("PM", 2) : pmLabel + ": --", Graphics.COLOR_LT_GRAY);
            }
        }

        if (showShiftingBattery) {
            if (debugMode) {
                var dbgRows = buildShiftDebugRows();
                for (var r = 0; r < dbgRows.size(); r++) {
                    addRow(shifterPosition * 10 + r, dbgRows[r] as String, Graphics.COLOR_DK_BLUE);
                }
                if (mShiftResolvedFromAnt) {
                    addRow(shifterPosition * 10 + dbgRows.size(),
                        mShiftResolvedName + ": " + mShiftResolvedText, mShiftResolvedColor);
                }
            } else {
                var shiftText = mShiftResolvedName + ": " + mShiftResolvedText;
                addRow(shifterPosition * 10 + 1, shiftText, mShiftResolvedColor);
            }
        }

        if (showVaria) {
            if (debugMode) {
                var dbg = buildRearDebugText();
                addRow(rearPosition * 10 + 3, dbg, batteryDebugColor(mVariaBatteryStatus));
            } else {
                var variaPct = batteryStatusToString(mVariaBatteryStatus);
                var variaText = "R. Light: " + variaPct;
                if (mBikeRadarListener != null && mBikeRadarListener.hasThreat()) {
                    variaText = variaText + "  " + mBikeRadarListener.getStatus();
                }
                if (showVariaMode && mLightNetworkListener != null) {
                    var mode = mLightNetworkListener.getRearLightMode();
                    if (!mode.equals("--")) {
                        variaText = variaText + "  " + mode;
                    }
                }
                addRow(rearPosition * 10 + 3, variaText, batteryStatusToColor(mVariaBatteryStatus));
            }
        }

        if (showFrontLight) {
            if (debugMode) {
                var dbg = buildFrontDebugText();
                addRow(frontPosition * 10 + 4, dbg, batteryDebugColor(mFrontLightBatteryStatus));
            } else {
                var frontPct = batteryStatusToString(mFrontLightBatteryStatus);
                var frontText = "F. Light: " + frontPct;
                if (showFrontLightMode && mLightNetworkListener != null) {
                    var fMode = mLightNetworkListener.getFrontLightMode();
                    if (!fMode.equals("--")) {
                        frontText = frontText + "  " + fMode;
                    }
                }
                addRow(frontPosition * 10 + 4, frontText, batteryStatusToColor(mFrontLightBatteryStatus));
            }
        }

        if (showHrm && !debugMode) {
            // In debug, HRM BLE state is on the Shift block's "HRM:" row only
            var hrmLabel = "HR";
            if (mBleMgr != null) {
                var n = categorySensorDisplayName(1);
                if (!n.equals("")) { hrmLabel = n; }
            }
            var hrmText = mBleMgr != null && !mBleMgr.getSelectionPrompt(1).equals("")
                ? categorySelectionPrompt("HRM", 1) : hrmLabel + ": --";
            var hrmColor = Graphics.COLOR_LT_GRAY as Graphics.ColorValue;
            if (mHrBatteryPercent >= 0) {
                var hrmPctVal = mHrBatteryPercent;
                // Keep showing the last successful reading while a refresh is pending or fails.
                var currentBleHrm = mBleMgr != null && mBleMgr.shouldDisplayBleBattery(1);
                var source = mBleMgr != null ? mBleMgr.getBleSourceName(1) : "";
                // The battery value comes from BLE, but when this BLE sensor is
                // linked to a Garmin ANT sensor, identify it by the ANT custom name.
                if (mBleMgr != null && mBleMgr.getLinkedAntName(1).equals("") && !source.equals("")) { hrmLabel = source; }
                if (currentBleHrm) {
                    hrmText = hrmLabel + ": " + mHrBatteryPercent.format("%d") + "%";
                    hrmColor = percentToColor(hrmPctVal);
                }
            }
            addRow(hrmPosition * 10 + 5, hrmText, hrmColor);
        }

        if (showDeviceBattery) {
            var devText = "Device: " + mDeviceBattery.format("%.0f") + "%";
            if (mDeviceCharging) {
                devText = devText + "+";
            }
            // Keep the BLE diagnostic section immediately above Device in debug mode.
            addRow(debugMode ? 950 : devicePosition * 10 + 6, devText, percentToColor(mDeviceBattery));
        }

        if (debugMode && !mComputeStageError.equals("")) {
            addRow(899, "Update stage failed: " + mComputeStageError, Graphics.COLOR_RED);
        }

        if (showCadence) {
            if (debugMode) {
                var dbg = buildCadenceDebugText();
                addRow(cadencePosition * 10 + 7, dbg, batteryDebugColor(mCadenceBatteryStatus));
            } else {
                var cadText = "Cadence: --";
                var cadColor = Graphics.COLOR_LT_GRAY as Graphics.ColorValue;
                if (mCadenceBatteryStatus != AntPlus.BATT_STATUS_INVALID) {
                    cadText = "Cadence: " + batteryStatusToString(mCadenceBatteryStatus);
                    cadColor = batteryStatusToColor(mCadenceBatteryStatus);
                }
                addRow(cadencePosition * 10 + 7, cadText, cadColor);
            }
        }

        if (showSpeed) {
            if (debugMode) {
                var dbg = buildSpeedDebugText();
                addRow(speedPosition * 10 + 8, dbg, batteryDebugColor(mSpeedBatteryStatus));
            } else {
                var spdText = "Speed: --";
                var spdColor = Graphics.COLOR_LT_GRAY as Graphics.ColorValue;
                if (mSpeedBatteryStatus != AntPlus.BATT_STATUS_INVALID) {
                    spdText = "Speed: " + batteryStatusToString(mSpeedBatteryStatus);
                    spdColor = batteryStatusToColor(mSpeedBatteryStatus);
                }
                addRow(speedPosition * 10 + 8, spdText, spdColor);
            }
        }

        // Insertion sort by sortKeys (active prefix only)
        for (var i = 1; i < mRowCount; i++) {
            var key = mRowSortKeys[i];
            var txt = mRowTexts[i];
            var col = mRowColors[i];
            var j = i - 1;
            while (j >= 0 && mRowSortKeys[j] > key) {
                mRowSortKeys[j + 1] = mRowSortKeys[j];
                mRowTexts[j + 1] = mRowTexts[j];
                mRowColors[j + 1] = mRowColors[j];
                j--;
            }
            mRowSortKeys[j + 1] = key;
            mRowTexts[j + 1] = txt;
            mRowColors[j + 1] = col;
        }
        for (var unused = mRowCount; unused < mRowTexts.size(); unused++) {
            mRowTexts[unused] = "";
        }

    }

    private function drawRows(dc as Dc, width as Number, height as Number,
            obscurityFlags as Number) as Void {

        var titleFont = (width >= 400) ? Graphics.FONT_MEDIUM : Graphics.FONT_SMALL;
        var titleHeight = dc.getFontHeight(titleFont);
        var rowTop = titleHeight + 6;
        var availableHeight = height - rowTop;
        var initialRowHeight = mRowCount > 0 ? availableHeight / mRowCount : availableHeight;
        var fontIdx = pickFontIndex(initialRowHeight, width);
        if (fontIdx >= mFontLadder.size()) { fontIdx = mFontLadder.size() - 1; }
        var font = mFontLadder[fontIdx];
        var fontHeight = dc.getFontHeight(font);
        titleFont = font;
        titleHeight = fontHeight;
        rowTop = titleHeight + 6;
        availableHeight = height - rowTop;
        var rowCapacity = TextOverflow.rowCapacity(availableHeight, fontHeight);
        while (mRowCount > 0 && rowCapacity < mRowCount && fontIdx > 0) {
            fontIdx--;
            font = mFontLadder[fontIdx];
            fontHeight = dc.getFontHeight(font);
            titleFont = font;
            titleHeight = fontHeight;
            rowTop = titleHeight + 6;
            availableHeight = height - rowTop;
            rowCapacity = TextOverflow.rowCapacity(availableHeight, fontHeight);
        }
        var titleWidth = safeTextWidth(width, height, rowTop / 2, obscurityFlags);
        if (titleWidth < 1) { titleWidth = 1; }
        var rowOrder = "";
        for (var i = 0; i < mRowCount; i++) { rowOrder += mRowSortKeys[i].format("%d") + ","; }
        var signature = width.format("%d") + ":" + height.format("%d") + ":" +
            obscurityFlags.format("%d") + ":" + textZoom.format("%d") + ":" + fontIdx.format("%d") + ":" +
            TITLE_TEXT + ":" + rowOrder;
        var now = System.getTimer();
        if (!signature.equals(mLayoutSignature) || now < mScrollStartTick) {
            mLayoutSignature = signature;
            mScrollStartTick = now;
        }
        var elapsed = now - mScrollStartTick;

        // Keep every row in a fixed vertical slot; only overflowing text moves horizontally.
        var titleLeft = (width - titleWidth) / 2;
        var titleOverflow = dc.getTextWidthInPixels(TITLE_TEXT, titleFont) - titleWidth;
        if (titleOverflow < 0) { titleOverflow = 0; }
        var titleOffset = TextOverflow.scrollOffset(elapsed, titleOverflow);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.setClip(titleLeft, 0, titleWidth, rowTop);
        try {
            var titleX = titleOverflow > 0 ? titleLeft - titleOffset : titleLeft + titleWidth / 2;
            var titleJustify = titleOverflow > 0 ? Graphics.TEXT_JUSTIFY_LEFT : Graphics.TEXT_JUSTIFY_CENTER;
            titleJustify = titleJustify | Graphics.TEXT_JUSTIFY_VCENTER;
            dc.drawText(titleX, rowTop / 2, titleFont, TITLE_TEXT, titleJustify);
        } catch (exTitle) {}
        dc.clearClip();

        for (var i = 0; i < mRowCount; i++) {
            var y = rowTop + ((i * availableHeight) / mRowCount).toNumber();
            var nextY = rowTop + (((i + 1) * availableHeight) / mRowCount).toNumber();
            var bandHeight = i == mRowCount - 1 ? height - y : nextY - y;
            var bandColor = mRowColors[i];
            dc.setColor(bandColor, bandColor);
            dc.fillRectangle(0, y, width, bandHeight);

            var rowWidth = safeTextWidth(width, height, y + bandHeight / 2, obscurityFlags);
            var rowLeft = (width - rowWidth) / 2;
            var text = mRowTexts[i] as String;
            var rowTextWidth = dc.getTextWidthInPixels(text, font);
            var overflow = rowTextWidth - rowWidth;
            if (overflow < 0) { overflow = 0; }
            var offset = TextOverflow.scrollOffset(elapsed, overflow);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.setClip(rowLeft, y, rowWidth, bandHeight);
            try {
                var textY = y + bandHeight / 2;
                var justify = overflow > 0 ? Graphics.TEXT_JUSTIFY_LEFT : Graphics.TEXT_JUSTIFY_CENTER;
                justify = justify | Graphics.TEXT_JUSTIFY_VCENTER;
                var textX = overflow > 0 ? rowLeft - offset : width / 2;
                dc.drawText(textX, textY, font, text, justify);
            } catch (exRow) {}
            dc.clearClip();
        }
    }

    private function safeTextWidth(width as Number, height as Number, centerY as Number,
            obscurityFlags as Number) as Number {
        if (obscurityFlags == 0) { return width - 8; }
        var halfHeight = height / 2.0f;
        if (halfHeight <= 0) { return width - 8; }
        var verticalPosition = (centerY - halfHeight) / halfHeight;
        if (verticalPosition < -0.92f) { verticalPosition = -0.92f; }
        if (verticalPosition > 0.92f) { verticalPosition = 0.92f; }
        var chord = (width * Math.sqrt(1.0f - (verticalPosition * verticalPosition))).toNumber();
        var safeWidth = chord - 8;
        return safeWidth > 1 ? safeWidth : 1;
    }

    hidden function categorySelectionPrompt(category as String, slot as Number) as String {
        if (mBleMgr == null) { return category + ": Select BLE sensor"; }
        var prompt = mBleMgr.getSelectionPrompt(slot);
        if (prompt.equals("")) { return ""; }
        return category + ": " + prompt;
    }

    hidden function formatBleDebugSuffix(slot as Number, bleName as String) as String {
        if (mBleMgr == null) { return ""; }
        var name = bleName.equals("") ? mBleMgr.getSelectedSensorName(slot) : bleName;
        return name.equals("") ? "" : " · " + name;
    }

    hidden function buildPmDebugText() as String {
        var text = "PM:";
        if (mBikePower == null) {
            text = text + " Off";
        } else {
            text = text + (mBikePowerListener != null && mBikePowerListener.isConnected() ? " Conn" : " Search");
            try {
                var bp = mBikePower as AntPlus.BikePower;
                var ids = bp.getComponentIdentifiers();
                if (ids != null && ids.size() > 0) {
                    text = text + " x" + ids.size();
                } else {
                    text = text + " NoIds";
                }
            } catch (ex) {
                text = text + " Err";
            }
        }
        var blePct = mBleMgr != null && mBleMgr.shouldDisplayBleBattery(2)
            ? mBleMgr.getPmBatteryPercent() : -1;
        text = text + " BLE:" + (blePct >= 0 ? blePct.format("%d") + "%" : "--");
        return text;
    }

    hidden function buildShiftDebugRows() as Array {
        var rows = [] as Array;

        var antText = "ANT:";
        if (mShifting == null) {
            antText = antText + " Off";
        } else {
            antText = antText + (mShiftingListener != null && mShiftingListener.isConnected() ? " Conn" : " Search");
            try {
                var shift = mShifting as AntPlus.Shifting;
                var sIds = shift.getComponentIdentifiers();
                if (sIds != null && sIds.size() > 0) {
                    antText = antText + " x" + sIds.size();
                } else {
                    antText = antText + " NoIds";
                }
            } catch (ex) {}
            if (mShiftingListener != null) {
                antText = antText + " rx" + mShiftingListener.getRawMsgCount();
            }
        }
        rows.add(antText);

        return rows;
    }

    hidden function addBleStatusRows() as Void {
        addRow(900, mBleMgr.getBleOverview(), Graphics.COLOR_DK_BLUE);
        var queue = mBleMgr.getQueueDebugString();
        if (!queue.equals("")) { addRow(901, "Q: " + queue, Graphics.COLOR_DK_BLUE); }
        for (var i = 0; i < 3; i++) {
            var slot = i == 0 ? 1 : (i == 1 ? 2 : 0);
            var label = slot == 1 ? "HRM" : (slot == 2 ? "PM" : "Di2");
            var value = mBleMgr.shouldDisplayBleBattery(slot) ?
                (slot == 1 ? mBleMgr.getHrmBatteryPercent() :
                    (slot == 2 ? mBleMgr.getPmBatteryPercent() : mBleMgr.getDi2BatteryPercent())) : -1;
            var sensorName = mBleMgr.hasSelectedSensor(slot) ? mBleMgr.getDebugSensorName(slot) : "";
            var text = formatBleDebugSensorLine(label, mBleMgr.getDevStateString(slot),
                mBleMgr.getSampleStatus(slot), sensorName, mBleMgr.getAntLinkStatus(slot));
            var color = value >= 0 ? percentToColor(value) : Graphics.COLOR_DK_BLUE;
            addRow(902 + i * 2, text, color);
            var batteryText = "Battery: " + (value >= 0 ? value.format("%d") + "%" : "--");
            var scanDebug = mBleMgr.getScanDebug(slot);
            if (!scanDebug.equals("")) { batteryText += " · " + scanDebug; }
            addRow(903 + i * 2, batteryText, color);
        }
        var trace = BleScanTrace.last();
        if (!trace.equals("")) { addRow(908, "Trace: " + trace, Graphics.COLOR_DK_BLUE); }
    }

    hidden function formatBleDebugSensorLine(label as String, state as String,
        status as String, sensorName as String, linkName as String) as String {
        var text = label + ": " + state;
        if (!status.equals(state)) { text += " · " + status; }
        if (!sensorName.equals("")) { text += " · " + sensorName; }
        return text + " · L:" + linkName;
    }

    hidden function categorySensorDisplayName(slot as Number) as String {
        if (mBleMgr == null) { return ""; }
        // Di2 has no ANT link; its BLE serial is the identity shown.
        var linkedName = slot == 0 ? "" : mBleMgr.getLinkedAntName(slot);
        return linkedName.equals("") ? mBleMgr.getPreferredDisplayName(slot) : linkedName;
    }

    hidden function buildRearDebugText() as String {
        var text = "R.Light:";
        if (mBikeRadar == null && mLightNetwork == null) {
            return text + " Off";
        }
        if (mBikeRadar != null) {
            text = text + " Rdr:" + (mBikeRadarListener != null && mBikeRadarListener.isConnected() ? "Conn" : "Search");
        }
        if (mLightNetwork != null) {
            text = text + " LN:" + (mLightNetworkListener != null && mLightNetworkListener.isNetworkFormed() ? "Formed" : "Search");
            if (mLightNetworkListener != null && mLightNetworkListener.hasRearLight()) {
                text = text + " rIdx:" + (mLightNetworkListener.getRearIndex() != null ? mLightNetworkListener.getRearIndex().format("%d") : "?");
            }
        }
        text = text + " " + batteryStatusToDbg(mVariaBatteryStatus);
        if (mVariaVoltage != null) {
            text = text + "/" + (mVariaVoltage as Float).format("%.1f") + "V";
        }
        return text;
    }

    hidden function buildFrontDebugText() as String {
        var text = "F.Light:";
        if (mLightNetwork == null) {
            return text + " Off";
        }
        text = text + " LN:" + (mLightNetworkListener != null && mLightNetworkListener.isNetworkFormed() ? "Formed" : "Search");
        if (mLightNetworkListener != null && mLightNetworkListener.hasFrontLight()) {
            text = text + " fIdx:" + (mLightNetworkListener.getFrontIndex() != null ? mLightNetworkListener.getFrontIndex().format("%d") : "?");
        }
        if (mLightNetworkListener != null) {
            text = text + " m:" + mLightNetworkListener.getFrontLightMode();
        }
        text = text + " " + batteryStatusToDbg(mFrontLightBatteryStatus);
        if (mFrontLightVoltage != null) {
            text = text + "/" + (mFrontLightVoltage as Float).format("%.1f") + "V";
        }
        return text;
    }

    hidden function buildCadenceDebugText() as String {
        var text = "Cad:";
        if (mBikeCadence == null) {
            return text + " Off";
        }
        text = text + (mBikeCadenceListener != null && mBikeCadenceListener.isConnected() ? " Conn" : " Search");
        try {
            var cad = mBikeCadence as AntPlus.BikeCadence;
            var ids = cad.getComponentIdentifiers();
            text = text + " id" + (ids != null ? ids.size() : 0);
        } catch (ex) { text = text + " id?"; }
        text = text + " " + batteryStatusToDbg(mCadenceBatteryStatus);
        if (mCadenceVoltage != null) {
            text = text + "/" + (mCadenceVoltage as Float).format("%.2f") + "V";
        }
        return text;
    }

    hidden function buildSpeedDebugText() as String {
        var text = "Spd:";
        if (mBikeSpeed == null) {
            return text + " Off";
        }
        text = text + (mBikeSpeedListener != null && mBikeSpeedListener.isConnected() ? " Conn" : " Search");
        try {
            var spd = mBikeSpeed as AntPlus.BikeSpeed;
            var ids = spd.getComponentIdentifiers();
            text = text + " id" + (ids != null ? ids.size() : 0);
        } catch (ex) { text = text + " id?"; }
        text = text + " " + batteryStatusToDbg(mSpeedBatteryStatus);
        if (mSpeedVoltage != null) {
            text = text + "/" + (mSpeedVoltage as Float).format("%.2f") + "V";
        }
        return text;
    }

    hidden function rawStatusToAntPlus(raw as Number) as AntPlus.BatteryStatusValue {
        switch (raw) {
            case 1: return AntPlus.BATT_STATUS_NEW;
            case 2: return AntPlus.BATT_STATUS_GOOD;
            case 3: return AntPlus.BATT_STATUS_OK;
            case 4: return AntPlus.BATT_STATUS_LOW;
            case 5: return AntPlus.BATT_STATUS_CRITICAL;
            default: return AntPlus.BATT_STATUS_INVALID;
        }
    }

    hidden function batteryStatusToDbg(status as AntPlus.BatteryStatusValue) as String {
        var pct = batteryStatusToPercent(status);
        return pct < 0 ? "--" : pct.format("%d") + "%";
    }

    hidden function setShiftPart(idx as Number, text as String) as Void {
        if (idx < mShiftDisplayParts.size()) {
            mShiftDisplayParts[idx] = text;
        } else {
            mShiftDisplayParts.add(text);
        }
    }

    hidden function addRow(key as Number, text as String, color as Graphics.ColorValue) as Void {
        if (mRowCount < mRowSortKeys.size()) {
            mRowSortKeys[mRowCount] = key;
            mRowTexts[mRowCount] = text;
            mRowColors[mRowCount] = color;
        } else {
            mRowSortKeys.add(key);
            mRowTexts.add(text);
            mRowColors.add(color);
        }
        mRowCount = mRowCount + 1;
    }

    hidden function pickFontIndex(rowHeight as Number, screenWidth as Number) as Number {
        var idx = FontZoom.rowBaseline(rowHeight, screenWidth);
        var maxIdx = (screenWidth >= 400) ? 5 : 4;
        return FontZoom.rowIndex(idx, textZoom, maxIdx);
    }

    hidden function shiftComponentLabel(id as Number) as String {
        switch (id) {
            case 0: return "";
            case 1: return "FD";
            case 2: return "RD";
            case 3: return "L";
            case 4: return "R";
            case 5: return "";
            case 6: return "L";
            case 7: return "R";
            case 8: return "E";
            default: return id.format("%d");
        }
    }

    hidden function shiftBatteryIdLabel(battId as Number, total as Number) as String {
        if (total <= 1) { return ""; }
        switch (battId) {
            case 0: return "M";
            case 1: return "L";
            case 2: return "R";
            default: return battId.format("%d");
        }
    }

    hidden function buildRawShiftParts(count as Number, listener as MyShiftingListener) as String {
        var text = "";
        var total = listener.getRawBatteryTotal();
        for (var i = 0; i < count && i < 4; i++) {
            var v = listener.getRawBatteryVoltage(i);
            var s = listener.getRawBatteryStatus(i);
            var rawStatus = rawStatusToAntPlus(s);
            if (v < 0.5f && batteryStatusToPercent(rawStatus) < 0) { continue; }
            if (!text.equals("")) { text = text + "/"; }
            var label = shiftBatteryIdLabel(i, total);
            text = text + label;
            if (batteryStatusToPercent(rawStatus) >= 0) {
                text = text + batteryStatusToString(rawStatus);
            } else if (v > 0.5f) {
                text = text + v.format("%.1f") + "V";
            }
        }
        if (text.equals("")) { text = "--"; }
        return text;
    }

    hidden function batteryStatusSeverity(status as AntPlus.BatteryStatusValue) as Number {
        switch (status) {
            case AntPlus.BATT_STATUS_CRITICAL: return 5;
            case AntPlus.BATT_STATUS_LOW: return 4;
            case AntPlus.BATT_STATUS_OK: return 3;
            case AntPlus.BATT_STATUS_GOOD: return 2;
            case AntPlus.BATT_STATUS_NEW: return 1;
            default: return 0;
        }
    }

    hidden function worstBatteryStatus(left as AntPlus.BatteryStatusValue, right as AntPlus.BatteryStatusValue) as AntPlus.BatteryStatusValue {
        if (batteryStatusSeverity(left) >= batteryStatusSeverity(right)) {
            return left;
        }
        return right;
    }

    hidden function batteryStatusToString(status as AntPlus.BatteryStatusValue) as String {
        var pct = batteryStatusToPercent(status);
        return pct < 0 ? "--" : pct.format("%d") + "%";
    }

    hidden function batteryStatusToColor(status as AntPlus.BatteryStatusValue) as Graphics.ColorValue {
        return percentToColor(batteryStatusToPercent(status));
    }

    private function batteryDebugColor(status as AntPlus.BatteryStatusValue) as Graphics.ColorValue {
        return batteryStatusToPercent(status) < 0 ? Graphics.COLOR_DK_BLUE : batteryStatusToColor(status);
    }

    hidden function percentToColor(pct as Number or Float) as Graphics.ColorValue {
        if (pct < 0) { return Graphics.COLOR_LT_GRAY; }
        if (pct >= 50) { return Graphics.COLOR_DK_GREEN; }
        if (pct >= 25) { return Graphics.COLOR_ORANGE; }
        if (pct >= 10) { return Graphics.COLOR_RED; }
        return Graphics.COLOR_DK_RED;
    }

    hidden function batteryStatusToPercent(status as AntPlus.BatteryStatusValue) as Number {
        switch (status) {
            case AntPlus.BATT_STATUS_NEW: return 100;
            case AntPlus.BATT_STATUS_GOOD: return 75;
            case AntPlus.BATT_STATUS_OK: return 50;
            case AntPlus.BATT_STATUS_LOW: return 25;
            case AntPlus.BATT_STATUS_CRITICAL: return 10;
            default: return -1;
        }
    }

    private function resolveShiftingBattery() as Void {
        mShiftResolvedText = "--";
        mShiftResolvedName = (mBleMgr != null && mBleMgr.hasSelectedSensor(0)) ||
            (mBleMgr != null && mBleMgr.getShiftingManufacturer() == AntBleAssociation.MFR_SHIMANO) ? bleShiftingSourceName() : "Shifting";
        mShiftResolvedColor = Graphics.COLOR_LT_GRAY;
        mShiftResolvedFromAnt = false;

        var manufacturer = mBleMgr != null ? mBleMgr.getShiftingManufacturer() : 0;
        var antOnly = manufacturer == AntBleAssociation.MFR_SRAM || manufacturer == AntBleAssociation.MFR_CAMPAGNOLO;
        var blePct = mBleMgr != null ? mBleMgr.getDi2BatteryPercent() : -1;
        var blePreferred = !antOnly && mBleMgr != null && mBleMgr.shouldDisplayBleBattery(0);

        if (blePreferred && blePct >= 0) {
            mShiftResolvedText = blePct.format("%d") + "%";
            mShiftResolvedColor = percentToColor(blePct);
            mShiftResolvedName = bleShiftingSourceName();
            return;
        }

        if (mShiftPartsCount > 0) {
            var text = "";
            for (var i = 0; i < mShiftPartsCount; i++) {
                if (i > 0) { text += "/"; }
                text += mShiftDisplayParts[i];
            }
            mShiftResolvedText = text;
            mShiftResolvedColor = mShiftPartsColor;
            mShiftResolvedName = activeAntShiftingName();
            mShiftResolvedFromAnt = true;
            return;
        }

        if (mShiftingListener != null && mShiftingListener.isConnected()) {
            var count = mShiftingListener.getRawBatteryCount();
            if (count > 0) {
                var rawText = buildRawShiftParts(count, mShiftingListener);
                if (!rawText.equals("--")) {
                    mShiftResolvedText = rawText;
                    mShiftResolvedColor = rawShiftColor(count, mShiftingListener);
                    mShiftResolvedName = activeAntShiftingName();
                    mShiftResolvedFromAnt = true;
                    return;
                }
            }
            var antStatus = mShiftingListener.getBatteryStatus();
            if (batteryStatusToPercent(antStatus) >= 0) {
                mShiftResolvedText = batteryStatusToString(antStatus);
                mShiftResolvedColor = batteryStatusToColor(antStatus);
                mShiftResolvedName = activeAntShiftingName();
                mShiftResolvedFromAnt = true;
                return;
            }
        }

    }

    private function rawShiftColor(count as Number, listener as MyShiftingListener) as Graphics.ColorValue {
        var lowest = 101;
        for (var i = 0; i < count && i < 4; i++) {
            var pct = batteryStatusToPercent(rawStatusToAntPlus(listener.getRawBatteryStatus(i)));
            if (pct >= 0 && pct < lowest) { lowest = pct; }
        }
        return lowest > 100 ? Graphics.COLOR_LT_GRAY : percentToColor(lowest);
    }

    private function activeAntShiftingName() as String {
        if (mShiftingListener == null || !mShiftingListener.isConnected()) { return "Shifting"; }
        return mBleMgr != null && mBleMgr.getShiftingManufacturer() == AntBleAssociation.MFR_SHIMANO ? "DI2" : "Shifting";
    }

    private function bleShiftingSourceName() as String {
        // Prefer the linked Garmin sensor's custom name for the displayed row.
        // The successful battery source remains available separately in debug.
        var linked = categorySensorDisplayName(0);
        if (!linked.equals("")) {
            if ((mBleMgr != null && mBleMgr.getShiftingManufacturer() == AntBleAssociation.MFR_SHIMANO) && linked.find("DI2:") != 0) {
                return "DI2:" + linked;
            }
            return linked;
        }
        if (mBleMgr != null) {
            var source = mBleMgr.getBleSourceName(0);
            if (!source.equals("")) { return source.find("DI2:") == 0 ? source : "DI2:" + source; }
            var selected = mBleMgr.getPreferredDisplayName(0);
            if (!selected.equals("")) { return selected.find("DI2:") == 0 ? selected : "DI2:" + selected; }
        }
        return "Di2";
    }


}

class MyShiftingListener extends AntPlus.ShiftingListener {
    private const COMMON_BATTERY_PAGE = 0x52;
    private const MAX_BATTERIES = 4;
    // Device-state callbacks proved unreliable (Edge reports CLOSED while data
    // flows), so shifting counts as connected while broadcasts keep arriving.
    private const BROADCAST_TIMEOUT_MS = 10000;

    private var mBatteryStatus as AntPlus.BatteryStatusValue;
    private var mLastBroadcastMs as Number;
    private var mManufacturerId as Number;
    private var mDeviceNumber as Number;
    private var mSerialNumber as Number;
    private var mRawMsgCount as Number;

    private var mRawBattVoltages as Array<Float>;
    private var mRawBattStatuses as Array<Number>;
    private var mRawBattCount as Number;
    private var mRawBattTotal as Number;

    function initialize() {
        ShiftingListener.initialize();
        mBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mLastBroadcastMs = 0;
        mManufacturerId = 0;
        mDeviceNumber = 0;
        mSerialNumber = 0;
        mRawMsgCount = 0;

        mRawBattVoltages = new Array<Float>[MAX_BATTERIES];
        mRawBattStatuses = new Array<Number>[MAX_BATTERIES];
        mRawBattCount = 0;
        mRawBattTotal = 0;
        for (var i = 0; i < MAX_BATTERIES; i++) {
            mRawBattVoltages[i] = -1.0f;
            mRawBattStatuses[i] = -1;
        }
    }

    function onShiftingUpdate(data as AntPlus.ShiftingStatus) as Void {
        markBroadcast();
        if (data != null) {
            WatchUi.requestUpdate();
        }
    }

    function onBatteryStatusUpdate(data as AntPlus.BatteryStatus) as Void {
        if (data != null && data.batteryStatus != null) {
            mBatteryStatus = data.batteryStatus;
            WatchUi.requestUpdate();
        }
    }

    function onMessage(msg as Ant.Message) as Void {
        var payload = msg.getPayload();
        if (Ant.MSG_ID_BROADCAST_DATA == msg.messageId) {
            mRawMsgCount++;
            markBroadcast();
            // DeviceState.deviceNumber can stay null for shifting; the broadcast carries it too.
            var msgDeviceNumber = msg.deviceNumber;
            if (mDeviceNumber <= 0 && msgDeviceNumber != null && msgDeviceNumber > 0) {
                mDeviceNumber = msgDeviceNumber;
            }
            var pageNum = (payload[0] & 0x7F);
            // Common page 80: manufacturer ID in bytes 4-5 (getManufacturerInfo can stay null).
            if (pageNum == 0x50 && payload.size() >= 6) {
                var manufacturerId = (payload[4] & 0xFF) | ((payload[5] & 0xFF) << 8);
                if (manufacturerId > 0 && manufacturerId != 0xFFFF) { mManufacturerId = manufacturerId; }
            }
            // Common page 81 — 32-bit serial (often usable as match ID)
            if (pageNum == 0x51 && payload.size() >= 8) {
                var sn = (payload[4] & 0xFF)
                    | ((payload[5] & 0xFF) << 8)
                    | ((payload[6] & 0xFF) << 16)
                    | ((payload[7] & 0xFF) << 24);
                if (sn > 0) {
                    mSerialNumber = sn;
                }
            }
            if (pageNum == COMMON_BATTERY_PAGE) {
                var battId = ((payload[2] >> 4) & 0x0F);
                var numBatt = (payload[2] & 0x0F);
                var fracVolt = (payload[6] & 0xFF);
                var coarseVolt = (payload[7] & 0x0F);
                var v = coarseVolt.toFloat() + (fracVolt.toFloat() / 256.0f);
                var statusBits = ((payload[7] >> 4) & 0x07);

                switch (statusBits) {
                    case 1: mBatteryStatus = AntPlus.BATT_STATUS_NEW; break;
                    case 2: mBatteryStatus = AntPlus.BATT_STATUS_GOOD; break;
                    case 3: mBatteryStatus = AntPlus.BATT_STATUS_OK; break;
                    case 4: mBatteryStatus = AntPlus.BATT_STATUS_LOW; break;
                    case 5: mBatteryStatus = AntPlus.BATT_STATUS_CRITICAL; break;
                    default: mBatteryStatus = AntPlus.BATT_STATUS_INVALID; break;
                }

                if (battId < MAX_BATTERIES) {
                    if (v > 0.5f) { mRawBattVoltages[battId] = v; }
                    mRawBattStatuses[battId] = statusBits;
                    if (battId >= mRawBattCount) { mRawBattCount = battId + 1; }
                    mRawBattTotal = (numBatt > 0) ? numBatt : mRawBattCount;
                }
            }
        }
    }

    function onDeviceStateUpdate(data as AntPlus.DeviceState) as Void {
        if (data != null) {
            applyDeviceNumber(data.deviceNumber);
            WatchUi.requestUpdate();
        }
    }

    // Device state only supplies the device number; connection comes from broadcasts.
    function applyDeviceNumber(deviceNumber as Number?) as Void {
        if (deviceNumber == null || deviceNumber <= 0) { return; }
        if (mDeviceNumber > 0 && mDeviceNumber != deviceNumber) { clearIdentityAndBattery(); }
        mDeviceNumber = deviceNumber;
    }

    protected function nowMs() as Number { return System.getTimer(); }

    private function markBroadcast() as Void {
        var now = nowMs();
        mLastBroadcastMs = now == 0 ? 1 : now;
    }

    // Called from compute: after the timeout, drop data a different shifter must not inherit.
    function expireIfSilent() as Void {
        if (mLastBroadcastMs != 0 && !isConnected()) {
            mLastBroadcastMs = 0;
            clearIdentityAndBattery();
        }
    }

    private function clearIdentityAndBattery() as Void {
        clearBatteryData();
        mSerialNumber = 0;
        mManufacturerId = 0;
    }

    private function clearBatteryData() as Void {
        mBatteryStatus = AntPlus.BATT_STATUS_INVALID;
        mRawBattCount = 0;
        mRawBattTotal = 0;
        for (var i = 0; i < MAX_BATTERIES; i++) {
            mRawBattVoltages[i] = -1.0f;
            mRawBattStatuses[i] = -1;
        }
    }

    public function isConnected() as Boolean {
        return mLastBroadcastMs != 0 && nowMs() - mLastBroadcastMs < BROADCAST_TIMEOUT_MS;
    }

    public function getManufacturerId() as Number {
        return mManufacturerId;
    }

    public function getDeviceNumber() as Number {
        return mDeviceNumber;
    }

    public function getSerialNumber() as Number {
        return mSerialNumber;
    }

    public function getBatteryStatus() as AntPlus.BatteryStatusValue {
        return mBatteryStatus;
    }

    public function getRawMsgCount() as Number { return mRawMsgCount; }
    public function getRawBatteryCount() as Number { return mRawBattCount; }
    public function getRawBatteryTotal() as Number { return mRawBattTotal; }
    public function getRawBatteryVoltage(idx as Number) as Float { return (idx < MAX_BATTERIES) ? mRawBattVoltages[idx] : -1.0f; }
    public function getRawBatteryStatus(idx as Number) as Number { return (idx < MAX_BATTERIES) ? mRawBattStatuses[idx] : -1; }

}

class MyBikeRadarListener extends AntPlus.BikeRadarListener {
    private var mThreatCount as Number;
    private var mIsConnected as Boolean;

    function initialize() {
        BikeRadarListener.initialize();
        mThreatCount = 0;
        mIsConnected = false;
    }

    function onTrackingUpdate(data as AntPlus.BikeRadarUpdate) as Void {
        mIsConnected = true;
        if (data != null && data has :threats && data.threats != null) {
            mThreatCount = data.threats.size();
            WatchUi.requestUpdate();
        }
    }

    function onDeviceStateUpdate(data as AntPlus.DeviceState) as Void {
        if (data != null && data.state != null) {
            if (data.state == AntPlus.DEVICE_STATE_DEAD || data.state == AntPlus.DEVICE_STATE_CLOSED ||
                    data.state == AntPlus.DEVICE_STATE_SEARCHING) {
                mIsConnected = false;
                mThreatCount = 0;
            } else if (data.state == AntPlus.DEVICE_STATE_TRACKING) {
                mIsConnected = true;
            }
            WatchUi.requestUpdate();
        }
    }

    public function isConnected() as Boolean {
        return mIsConnected;
    }

    public function hasThreat() as Boolean {
        return mIsConnected && mThreatCount > 0;
    }

    public function getStatus() as String {
        return mThreatCount.format("%d") + " Car" + (mThreatCount > 1 ? "s" : "");
    }
}

class MyLightNetworkListener extends AntPlus.LightNetworkListener {
    private var mRearMode as Number or Null;
    private var mFrontMode as Number or Null;
    private var mRearIndex as Number or Null;
    private var mFrontIndex as Number or Null;
    private var mHasRear as Boolean;
    private var mHasFront as Boolean;
    private var mNetworkFormed as Boolean;

    function initialize() {
        LightNetworkListener.initialize();
        mRearMode = null;
        mFrontMode = null;
        mRearIndex = null;
        mFrontIndex = null;
        mHasRear = false;
        mHasFront = false;
        mNetworkFormed = false;
    }

    function onBikeLightUpdate(data as AntPlus.BikeLight) as Void {
        if (!(data has :type)) { return; }
        var type = data.type as Number;
        var mode = (data has :mode && data.mode instanceof Number) ? data.mode as Number : null;
        var lightIdx = (data has :identifier && data.identifier instanceof Number)
            ? data.identifier as Number : null;
        updateLight(type, mode, lightIdx);
    }

    function updateLight(type as Number, mode as Number or Null,
            lightIdx as Number or Null) as Void {
        if (type == AntPlus.LIGHT_TYPE_HEADLIGHT) {
            mHasFront = true;
            mFrontMode = mode;
            if (lightIdx != null) { mFrontIndex = lightIdx; }
        } else if (type == AntPlus.LIGHT_TYPE_TAILLIGHT) {
            mHasRear = true;
            mRearMode = mode;
            if (lightIdx != null) { mRearIndex = lightIdx; }
        } else {
            return;
        }
        WatchUi.requestUpdate();
    }

    function syncNetworkSnapshot(formed as Boolean,
            lights as Array<AntPlus.LightNetworkState>?) as Void {
        if (!formed) {
            resetLights();
            return;
        }
        mNetworkFormed = true;
        if (lights == null) { return; }
        // The published SDK types this as an array of LightNetworkState enum
        // values, not BikeLight records. It can confirm an empty network, but
        // it cannot safely associate individual entries with front/rear IDs.
        if (lights.size() == 0) {
            resetLights();
            mNetworkFormed = true;
            return;
        }
        // CommonData.identifier is null for a single-component ANT profile.
        // A one-entry light network plus exactly one typed BikeLight update
        // makes component zero the unambiguous battery lookup slot.
        if (lights.size() == 1 && mRearIndex == null && mFrontIndex == null) {
            if (mHasRear && !mHasFront) { mRearIndex = 0; }
            else if (mHasFront && !mHasRear) { mFrontIndex = 0; }
        }
    }

    private function resetLights() as Void {
        mHasRear = false; mHasFront = false;
        mRearIndex = null; mFrontIndex = null;
        mRearMode = null; mFrontMode = null;
        mNetworkFormed = false;
    }

    function onLightNetworkStateUpdate(data as AntPlus.LightNetworkState) as Void {
        if (data == AntPlus.LIGHT_NETWORK_STATE_FORMED) {
            mNetworkFormed = true;
        } else if (data == AntPlus.LIGHT_NETWORK_STATE_NOT_FORMED) {
            resetLights();
        } else {
            mNetworkFormed = false;
        }
        WatchUi.requestUpdate();
    }

    public function isNetworkFormed() as Boolean {
        return mNetworkFormed;
    }

    public function hasRearLight() as Boolean {
        return mNetworkFormed && mHasRear;
    }

    public function hasFrontLight() as Boolean {
        return mNetworkFormed && mHasFront;
    }

    public function getRearIndex() as Number or Null {
        return mRearIndex;
    }

    public function getFrontIndex() as Number or Null {
        return mFrontIndex;
    }

    hidden function modeToString(m as Number or Null) as String {
        if (m == null) { return "--"; }
        switch (m) {
            case AntPlus.LIGHT_MODE_OFF: return "Off";
            case AntPlus.LIGHT_MODE_ST_81_100: return "High";
            case AntPlus.LIGHT_MODE_ST_61_80: return "Med-Hi";
            case AntPlus.LIGHT_MODE_ST_41_60: return "Medium";
            case AntPlus.LIGHT_MODE_ST_21_40: return "Med-Lo";
            case AntPlus.LIGHT_MODE_ST_0_20: return "Low";
            case AntPlus.LIGHT_MODE_SLOW_FLASH: return "SlowFlash";
            case AntPlus.LIGHT_MODE_FAST_FLASH: return "FastFlash";
            case AntPlus.LIGHT_MODE_RANDOM_FLASH: return "RndFlash";
            case AntPlus.LIGHT_MODE_AUTO: return "Auto";
            case AntPlus.LIGHT_MODE_SIGNAL_LEFT_SC: return "SigL-SC";
            case AntPlus.LIGHT_MODE_SIGNAL_LEFT: return "SigLeft";
            case AntPlus.LIGHT_MODE_SIGNAL_RIGHT_SC: return "SigR-SC";
            case AntPlus.LIGHT_MODE_SIGNAL_RIGHT: return "SigRight";
            case AntPlus.LIGHT_MODE_HAZARD: return "Hazard";
            default: return "M" + m.format("%d");
        }
    }

    public function getRearLightMode() as String {
        return modeToString(mRearMode);
    }

    public function getFrontLightMode() as String {
        return modeToString(mFrontMode);
    }
}

class MyBikePowerListener extends AntPlus.BikePowerListener {
    private var mIsConnected as Boolean;
    private var mDeviceNumber as Number;
    private var mSerialNumber as Number;

    function initialize() {
        BikePowerListener.initialize();
        mIsConnected = false;
        mDeviceNumber = 0;
        mSerialNumber = 0;
    }

    function onBikePowerUpdate(data as AntPlus.BikePowerData) as Void {
        mIsConnected = true;
    }

    function onBatteryStatusUpdate(data as AntPlus.BatteryStatus) as Void {
        mIsConnected = true;
    }

    function onMessage(msg as Ant.Message) as Void {
        if (msg == null || msg.messageId != Ant.MSG_ID_BROADCAST_DATA) { return; }
        var payload = msg.getPayload();
        if (payload != null && payload.size() >= 8 && (payload[0] & 0x7F) == 0x51) {
            var serial = (payload[4] & 0xFF)
                | ((payload[5] & 0xFF) << 8)
                | ((payload[6] & 0xFF) << 16)
                | ((payload[7] & 0xFF) << 24);
            if (serial > 0) { mSerialNumber = serial; }
        }
    }

    function onDeviceStateUpdate(data as AntPlus.DeviceState) as Void {
        if (data != null && data.state != null) {
            if (data.deviceNumber != null && (data.deviceNumber as Number) > 0) {
                var newDeviceNumber = data.deviceNumber as Number;
                if (mDeviceNumber > 0 && mDeviceNumber != newDeviceNumber) { mSerialNumber = 0; }
                mDeviceNumber = newDeviceNumber;
            }
            if (data.state == AntPlus.DEVICE_STATE_DEAD || data.state == AntPlus.DEVICE_STATE_CLOSED ||
                    data.state == AntPlus.DEVICE_STATE_SEARCHING) {
                mIsConnected = false;
                if (data.state == AntPlus.DEVICE_STATE_SEARCHING) { mSerialNumber = 0; }
            } else if (data.state == AntPlus.DEVICE_STATE_TRACKING) {
                mIsConnected = true;
            }
        }
    }

    public function isConnected() as Boolean {
        return mIsConnected;
    }

    public function getDeviceNumber() as Number {
        return mDeviceNumber;
    }

    public function getSerialNumber() as Number {
        return mSerialNumber;
    }
}

class MyBikeCadenceListener extends AntPlus.BikeCadenceListener {
    private var mIsConnected as Boolean;

    function initialize() {
        BikeCadenceListener.initialize();
        mIsConnected = false;
    }

    function onBikeCadenceUpdate(data as AntPlus.BikeCadenceInfo) as Void {
        mIsConnected = true;
    }

    function onDeviceStateUpdate(data as AntPlus.DeviceState) as Void {
        if (data != null && data.state != null) {
            if (data.state == AntPlus.DEVICE_STATE_DEAD || data.state == AntPlus.DEVICE_STATE_CLOSED ||
                    data.state == AntPlus.DEVICE_STATE_SEARCHING) {
                mIsConnected = false;
            } else if (data.state == AntPlus.DEVICE_STATE_TRACKING) {
                mIsConnected = true;
            }
        }
    }

    public function isConnected() as Boolean { return mIsConnected; }
}

class MyBikeSpeedListener extends AntPlus.BikeSpeedListener {
    private var mIsConnected as Boolean;

    function initialize() {
        BikeSpeedListener.initialize();
        mIsConnected = false;
    }

    function onBikeSpeedUpdate(data as AntPlus.BikeSpeedInfo) as Void {
        mIsConnected = true;
    }

    function onDeviceStateUpdate(data as AntPlus.DeviceState) as Void {
        if (data != null && data.state != null) {
            if (data.state == AntPlus.DEVICE_STATE_DEAD || data.state == AntPlus.DEVICE_STATE_CLOSED ||
                    data.state == AntPlus.DEVICE_STATE_SEARCHING) {
                mIsConnected = false;
            } else if (data.state == AntPlus.DEVICE_STATE_TRACKING) {
                mIsConnected = true;
            }
        }
    }

    public function isConnected() as Boolean { return mIsConnected; }
}
