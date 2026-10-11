import Toybox.Application;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.WatchUi;

class SensorBatteryApp extends Application.AppBase {

    private var mView as SensorBatteryView?;

    function initialize() {
        AppBase.initialize();
        // Clear a scan marker left behind if the app was terminated mid-scan.
        SensorBatteryPairingInfo.setNativeScanActive(false);
        mView = null;
    }

    function getInitialView() {
        mView = new SensorBatteryView();
        return [ mView ];
    }

    function getSensorDelegate() {
        if (!(Sensor has :SensorDelegate) || !(Sensor has :notifyScanComplete)) { return null; }
        try {
            return new SensorBatteryPairingDelegate();
        } catch (ex) {}
        return null;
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
