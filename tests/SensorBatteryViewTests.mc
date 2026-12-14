import Toybox.Ant;
import Toybox.AntPlus;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

(:test)
class ShiftingListenerProbe extends MyShiftingListener {
    var now as Number = 1000;
    function initialize() { MyShiftingListener.initialize(); }
    protected function nowMs() as Number { return now; }
    function broadcast(page as Number, b4 as Number, b5 as Number) as Void {
        var msg = new Ant.Message();
        msg.messageId = Ant.MSG_ID_BROADCAST_DATA;
        var payload = [0, 0xFF, 0xFF, 0, 0, 0, 0, 0] as Array<Number>;
        payload[0] = page;
        payload[4] = b4;
        payload[5] = b5;
        msg.setPayload(payload);
        onMessage(msg);
    }
}

(:test)
function shiftingConnectedWhileBroadcastsArriveWithinTimeout(logger as Test.Logger) as Boolean {
    var listener = new ShiftingListenerProbe();
    Test.assert(!listener.isConnected());
    // Device state alone (Edge reports CLOSED/0 for a native Di2) never connects.
    listener.applyDeviceNumber(0);
    Test.assert(!listener.isConnected());
    listener.broadcast(0x01, 0, 0);
    Test.assert(listener.isConnected());
    listener.now += 9999;
    Test.assert(listener.isConnected());
    listener.now += 1;
    Test.assert(!listener.isConnected());
    listener.broadcast(0x01, 0, 0);
    Test.assert(listener.isConnected());
    return true;
}

(:test)
function shiftingManufacturerFromPage80ClearsOnTimeout(logger as Test.Logger) as Boolean {
    var listener = new ShiftingListenerProbe();
    // SRAM = 268 = 0x010C, little-endian in bytes 4-5.
    listener.broadcast(0x50, 0x0C, 0x01);
    Test.assertEqual(listener.getManufacturerId(), AntBleAssociation.MFR_SRAM);
    listener.broadcast(0x50, 0xFF, 0xFF);
    Test.assertEqual(listener.getManufacturerId(), AntBleAssociation.MFR_SRAM);
    listener.expireIfSilent();
    Test.assertEqual(listener.getManufacturerId(), AntBleAssociation.MFR_SRAM);
    listener.now += 10000;
    listener.expireIfSilent();
    Test.assert(!listener.isConnected());
    Test.assertEqual(listener.getManufacturerId(), 0);
    Test.assertEqual(listener.getBatteryStatus(), AntPlus.BATT_STATUS_INVALID);
    return true;
}

(:test)
function shiftingDeviceNumberChangeDropsPreviousIdentity(logger as Test.Logger) as Boolean {
    var listener = new ShiftingListenerProbe();
    listener.applyDeviceNumber(321);
    listener.broadcast(0x50, 0x3F, 0x02); // Shimano = 575 = 0x023F
    Test.assertEqual(listener.getManufacturerId(), AntBleAssociation.MFR_SHIMANO);
    listener.applyDeviceNumber(null);
    Test.assertEqual(listener.getDeviceNumber(), 321);
    listener.applyDeviceNumber(322);
    Test.assertEqual(listener.getDeviceNumber(), 322);
    Test.assertEqual(listener.getManufacturerId(), 0);
    return true;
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
    Test.assertEqual(view.colorForPercent(0.0f), Graphics.COLOR_DK_RED);
    Test.assertEqual(view.colorForPercent(9.9f), Graphics.COLOR_DK_RED);
    Test.assertEqual(view.colorForPercent(10.0f), Graphics.COLOR_RED);
    Test.assertEqual(view.colorForPercent(24.9f), Graphics.COLOR_RED);
    Test.assertEqual(view.colorForPercent(25.0f), Graphics.COLOR_ORANGE);
    Test.assertEqual(view.colorForPercent(49.9f), Graphics.COLOR_ORANGE);
    Test.assertEqual(view.colorForPercent(50.0f), Graphics.COLOR_DK_GREEN);
    Test.assertEqual(view.colorForPercent(73.0f), Graphics.COLOR_DK_GREEN);
    Test.assertEqual(view.colorForPercent(100.0f), Graphics.COLOR_DK_GREEN);
    Test.assertEqual(view.colorForPercent(-1), Graphics.COLOR_LT_GRAY);
    Test.assertEqual(view.colorForPercent(0), Graphics.COLOR_DK_RED);
    Test.assertEqual(view.colorForPercent(9), Graphics.COLOR_DK_RED);
    Test.assertEqual(view.colorForPercent(10), Graphics.COLOR_RED);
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
    function bleDebugSensorLine(label as String, state as String, status as String,
        sensorName as String, linkName as String) as String {
        return formatBleDebugSensorLine(label, state, status, sensorName, linkName);
    }
}

(:test)
function selectedAndAttemptedBleNamesRemainSeparate(logger as Test.Logger) as Boolean {
    var view = new SensorLabelViewProbe();
    Test.assertEqual(view.selectionPrompt("HRM", 1), "HRM: Select BLE sensor");
    Test.assertEqual(view.selectionPrompt("PM", 2), "PM: Select BLE sensor");
    Test.assertEqual(view.selectionPrompt("Di2", 0), "Di2: Select BLE sensor");

    var suffix = view.debugSuffix(2, "Assioma current attempt");
    Test.assert(suffix.find("S:") == null);
    Test.assert(suffix.find("SEL:") == null);
    Test.assert(suffix.find("Assioma current attempt") != null);
    Test.assert(suffix.find("P:") == null);
    Test.assert(suffix.find("SN:") == null);
    Test.assert(suffix.find("P:BLE-42") == null);
    Test.assert(suffix.find("SN:Assioma current attempt") == null);

    var debugLine = view.bleDebugSensorLine("HRM", "PAIR", "READ battery",
        "Polar H10", "My chest strap");
    Test.assert(debugLine.find("HRM:") == 0);
    Test.assert(debugLine.find("Polar H10 · L:My chest strap") != null);
    Test.assertEqual(view.bleDebugSensorLine("Di2", "PAIR", "PAIR", "DI2:123", "Not linked"),
        "Di2: PAIR · DI2:123 · L:Not linked");
    return true;
}

(:test)
function rearLightModeSurvivesMissingBatteryIdentifierAndClearsOnDisconnect(logger as Test.Logger) as Boolean {
    var listener = new MyLightNetworkListener();
    listener.onLightNetworkStateUpdate(AntPlus.LIGHT_NETWORK_STATE_FORMED);
    listener.updateLight(AntPlus.LIGHT_TYPE_TAILLIGHT, AntPlus.LIGHT_MODE_AUTO, null);
    Test.assert(listener.isNetworkFormed());
    Test.assert(listener.hasRearLight());
    Test.assertEqual(listener.getRearLightMode(), "Auto");
    listener.syncNetworkSnapshot(true, [AntPlus.LIGHT_NETWORK_STATE_FORMED] as Array<AntPlus.LightNetworkState>);
    Test.assertEqual(listener.getRearIndex(), 0);

    // A network transition, not an incomplete battery-component list, ends
    // the light session and clears its current mode.
    listener.onLightNetworkStateUpdate(AntPlus.LIGHT_NETWORK_STATE_NOT_FORMED);
    Test.assert(!listener.isNetworkFormed());
    Test.assert(!listener.hasRearLight());
    Test.assertEqual(listener.getRearLightMode(), "--");
    return true;
}
