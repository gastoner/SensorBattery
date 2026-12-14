import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.WatchUi;

class SensorBatteryApp extends Application.AppBase {

    private var mView as SensorBatteryView?;
    private var mSettingsScanner as BleSensorSettingsScanner?;
    private var mIdleBleDelegate as BleSensorIdleDelegate?;

    function initialize() {
        AppBase.initialize();
        SensorBatteryDebug.log("app START diagnostic=4");
        // Discard the retired scan-debug page without touching sensor selections.
        try { Storage.deleteValue("bleScanDebugRows"); } catch (exRows) {}
        try { Storage.deleteValue("bleScanDebugRan"); } catch (exRan) {}
        // Di2 no longer has an ANT link; drop a stale one so it cannot override the serial label.
        try { Storage.deleteValue(AntBleAssociation.key(0)); } catch (exDi2Link) {}
        // Retired automatic-matching state; selections live in BleBatteryStorage.
        try { Storage.deleteValue("bleDi2Name"); } catch (exDi2Name) {}
        try { Storage.deleteValue("bleDi2Serial"); } catch (exDi2Serial) {}
        try { Storage.deleteValue("bleSensorsScanned"); } catch (exScanned) {}
        // Clear a scan marker left behind if the app was terminated mid-scan.
        BleSensorSelection.setScanActive(false);
        BleSensorSelection.resetEntries();
        BleScanTrace.clear();
        try { Storage.deleteValue("bleNativePickerScanning"); } catch (exMarker) {}
        mSettingsScanner = null;
        mIdleBleDelegate = null;
        mView = null;
    }

    function getInitialView() {
        mView = new SensorBatteryView();
        return [ mView ];
    }

    function getSettingsView() {
        // Release active BLE device/characteristic references before Garmin
        // allocates the settings menu on memory-limited devices such as Edge 530.
        pauseBleForSettings();
        BleSensorSelection.setScanActive(true);
        return [new BleSensorSettingsMenu(), new BleSensorSettingsDelegate()];
    }

    function setSettingsScanner(scanner as BleSensorSettingsScanner?) as Void {
        mSettingsScanner = scanner;
    }

    function finishSettings() as Void {
        BleScanTrace.step("settings:finish");
        // Stop this scan before another one can own the radio, then release its ScanResults.
        if (mSettingsScanner != null) {
            mSettingsScanner.stop();
            mSettingsScanner = null;
        }
        BleSensorSelection.setScanActive(false);
        // Up to LIMIT ScanResults would otherwise stay resident through the activity.
        BleSensorSelection.resetEntries();
        resumeBleAfterSettings();
    }

    function pauseBleForSettings() as Void {
        if (mView != null) { mView.pauseBleForSettings(); }
    }

    function resumeBleAfterSettings() as Void {
        if (mView != null) {
            mView.resumeBleAfterSettings();
        } else {
            try {
                if (mIdleBleDelegate == null) { mIdleBleDelegate = new BleSensorIdleDelegate(); }
                BluetoothLowEnergy.setDelegate(mIdleBleDelegate as BleSensorIdleDelegate);
            } catch (ex) {}
        }
    }

    function refreshBleSensor(slot as Number) as Number {
        if (mView == null) { return BatteryRefreshResult.UNAVAILABLE; }
        return mView.refreshBleSensor(slot);
    }

    function refreshAllBleSensors() as Array<Number> {
        if (mView == null) { return BatteryRefreshResult.unavailableCounts(); }
        return mView.refreshAllBleSensors();
    }

    function onStop(state as Lang.Dictionary?) as Void {
        BleScanTrace.step("app:stop");
        if (mSettingsScanner != null) { mSettingsScanner.stop(); mSettingsScanner = null; }
        try { BleSensorSelection.setScanActive(false); } catch (ex) {}
        BleSensorSelection.resetEntries();
        if (mView != null) { mView.stopBleForApp(); }
    }

    function onSettingsChanged() as Void {
        if (mView != null) {
            mView.loadSettings();
        }
        WatchUi.requestUpdate();
    }

}

function getApp() as SensorBatteryApp {
    return Application.getApp() as SensorBatteryApp;
}
