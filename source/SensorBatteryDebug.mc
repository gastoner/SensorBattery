import Toybox.System;
import Toybox.Lang;
import Toybox.BluetoothLowEnergy;

// Garmin captures println in GARMIN/APPS/LOGS/<installed PRG basename>.txt.
module SensorBatteryDebug {
    function log(message as String) as Void {
        System.println("SB t=" + System.getTimer() + "ms " + message);
    }

    function connection(label as String, device as BluetoothLowEnergy.Device?) as Void {
        var text = label;
        if (device == null) { log(text + " device=null"); return; }
        try { text += " name=" + device.getName(); } catch (exName) { text += " name=unavailable"; }
        try { text += " connected=" + device.isConnected(); } catch (exConnected) { text += " connected=unavailable"; }
        try {
            if (device has :isBonded) { text += " bonded=" + device.isBonded(); }
            else { text += " bonded=unsupported"; }
        } catch (exBond) { text += " bonded=unavailable"; }
        log(text);
    }

    function radio() as Void {
        try { log("radio availableConnections=" + BluetoothLowEnergy.getAvailableConnectionCount()); }
        catch (ex) { log("radio query error=" + ex.getErrorMessage()); }
        log("capabilities secureStrategy=" + (BluetoothLowEnergy has :setConnectionStrategy) +
            " bondedDevices=" + (BluetoothLowEnergy has :getBondedDevices));
    }

    // Only app-visible devices are exposed by this API, not Garmin's ANT sensor list.
    function paired(label as String, tracked as BluetoothLowEnergy.Device?) as Void {
        log("paired snapshot " + label);
        try {
            var devices = BluetoothLowEnergy.getPairedDevices();
            var count = 0;
            for (var item = devices.next(); item != null; item = devices.next()) {
                if (count >= 4) { log("paired snapshot truncated"); break; }
                var device = item as BluetoothLowEnergy.Device;
                connection("paired index=" + count + " tracked=" + (tracked != null && tracked == device), device);
                count++;
            }
            log("paired snapshot listed=" + count);
        } catch (ex) { log("paired query error=" + ex.getErrorMessage()); }
    }

    function scan(result as BluetoothLowEnergy.ScanResult, slot as Number) as Void {
        try {
            var text = "scan result name=" + result.getDeviceName() + " slot=" + slot + " uuids=";
            var uuids = result.getServiceUuids();
            for (var uuid = uuids.next(); uuid != null; uuid = uuids.next()) {
                text += uuid.toString() + " ";
            }
            log(text);
        } catch (ex) { log("scan detail error=" + ex.getErrorMessage()); }
    }

    // Capture only the selected pairing candidate, with a bounded raw payload.
    function advertisement(result as BluetoothLowEnergy.ScanResult) as Void {
        try { log("advertisement rssi=" + result.getRssi() + " appearance=" + result.getAppearance()); }
        catch (exInfo) { log("advertisement info error=" + exInfo.getErrorMessage()); }
        try {
            var raw = result.getRawData();
            var count = raw.size() > 64 ? 64 : raw.size();
            var text = "advertisement bytes=" + raw.size() + " raw=";
            for (var i = 0; i < count; i++) { text += (raw[i] & 0xFF).format("%02X"); }
            if (raw.size() > count) { text += " truncated"; }
            log(text);
        } catch (exRaw) { log("advertisement raw error=" + exRaw.getErrorMessage()); }
    }
}
