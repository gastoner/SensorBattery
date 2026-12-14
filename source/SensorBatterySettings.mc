import Toybox.Application.Storage;
import Toybox.BluetoothLowEnergy;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Sensor;
import Toybox.WatchUi;

class BleSensorIdleDelegate extends BluetoothLowEnergy.BleDelegate {
    function initialize() { BleDelegate.initialize(); }
}

module AntBleAssociation {
    const MFR_CAMPAGNOLO = 100;
    const MFR_SRAM = 268;
    const MFR_SHIMANO = 575;
    function key(slot as Number) as String {
        return slot == 1 ? "antBleLinkHrm" : (slot == 2 ? "antBleLinkPm" : "antBleLinkDi2");
    }
    // Checked loading is used by settings so access errors cannot look like an
    // absent link. Activity callers retain the non-throwing load() contract.
    function loadChecked(slot as Number) as Lang.Dictionary? {
        return checkedRecord(Storage.getValue(key(slot)));
    }
    function checkedRecord(value as Storage.ValueType) as Lang.Dictionary? {
        if (value == null) { return null; }
        if (value instanceof Lang.Dictionary && value["version"] == 1 &&
                value["antSerial"] instanceof Number && value["antSerial"] > 0) {
            return value as Lang.Dictionary;
        }
        throw new Lang.InvalidValueException("Invalid ANT link");
    }
    function load(slot as Number) as Lang.Dictionary? {
        try { return loadChecked(slot); } catch (ex) {}
        return null;
    }
    function savedMetadataMatches(record as Lang.Dictionary?, antSerial as Number,
            name as String, manufacturerId as Number) as Boolean {
        if (record == null || record["version"] != 1 || record["antSerial"] != antSerial ||
                record["manufacturerId"] != manufacturerId) { return false; }
        var savedName = record["name"];
        return savedName instanceof String && (savedName as String).equals(name);
    }
    function sameBleIdentity(left as Lang.Object?, right as Lang.Object?) as Boolean {
        if (left == null || right == null) { return left == null && right == null; }
        if (!(left instanceof BluetoothLowEnergy.ScanResult) ||
                !(right instanceof BluetoothLowEnergy.ScanResult)) { return false; }
        try {
            return (left as BluetoothLowEnergy.ScanResult).isSameDevice(
                right as BluetoothLowEnergy.ScanResult);
        } catch (ex) { return false; }
    }
    function save(slot as Number, antSerial as Number, name as String,
            manufacturerId as Number) as Boolean {
        return (new AntBleAssociationWriter()).save(slot, antSerial, name, manufacturerId);
    }
    function clear(slot as Number) as Void {
        try { Storage.deleteValue(key(slot)); } catch (ex) {}
    }
    function isLinkedRecord(record as Lang.Dictionary?, selected as Lang.Dictionary?) as Boolean {
        return record != null && selected != null && record["bleResult"] != null &&
            sameBleIdentity(record["bleResult"], selected["result"]);
    }
    function recordName(record as Lang.Dictionary?) as String {
        if (record == null) { return "Not linked"; }
        var name = record["name"];
        return name instanceof String && !(name as String).equals("")
            ? name as String : "ANT sensor";
    }
    function linkSubtitle(record as Lang.Dictionary?, linked as Boolean) as String {
        if (record == null) { return "Not linked"; }
        var name = recordName(record);
        return linked ? name : name + " · Relink ANT+ sensor";
    }
    function settingsSubtitle(slot as Number) as String {
        try {
            var record = loadChecked(slot);
            if (record == null) { return "Not linked"; }
            var selected = BleBatteryStorage.loadSelected(slot);
            return linkSubtitle(record, isLinkedRecord(record, selected));
        } catch (ex) { return "Could not load ANT link"; }
    }
}

// Allocated only for a user-initiated link save. Overridable native boundaries
// exercise rollback without touching the watch's persistent selections.
class AntBleAssociationWriter {
    function initialize() {}
    protected function readLink(slot as Number) as Storage.ValueType {
        return Storage.getValue(AntBleAssociation.key(slot));
    }
    protected function writeLink(slot as Number, value as Storage.ValueType) as Void {
        Storage.setValue(AntBleAssociation.key(slot), value);
    }
    protected function deleteLink(slot as Number) as Void {
        Storage.deleteValue(AntBleAssociation.key(slot));
    }
    protected function readSelection(slot as Number) as Lang.Dictionary? {
        return BleBatteryStorage.loadSelected(slot);
    }
    function save(slot as Number, antSerial as Number, name as String,
            manufacturerId as Number) as Boolean {
        if (antSerial <= 0) { return false; }
        var previous = null;
        var wrote = false;
        try {
            // Retain the original record until every readback field matches.
            previous = readLink(slot);
            var selected = readSelection(slot);
            var bleResult = selected != null ? selected["result"] : null;
            wrote = true;
            writeLink(slot, { "version" => 1, "antSerial" => antSerial,
                "name" => name, "bleResult" => bleResult, "manufacturerId" => manufacturerId });
            var saved = AntBleAssociation.checkedRecord(readLink(slot));
            if (AntBleAssociation.savedMetadataMatches(saved, antSerial, name, manufacturerId) &&
                    AntBleAssociation.sameBleIdentity(saved["bleResult"], bleResult)) { return true; }
        } catch (ex) {}
        if (wrote) {
            try {
                if (previous == null) { deleteLink(slot); }
                else { writeLink(slot, previous); }
            } catch (rollbackError) {}
        }
        return false;
    }
}

module AntSensorIdentity {
    function matchesRegisteredDevice(registeredAntSerial as Number, liveDeviceNumber as Number) as Boolean {
        return registeredAntSerial > 0 && liveDeviceNumber > 0 &&
            registeredAntSerial == liveDeviceNumber;
    }
}

class BleAntSensorMenu extends WatchUi.Menu2 {
    private var mSlot as Number;
    private var mPage as Number = 0;
    private var mEntries as Array<Lang.Dictionary> = [] as Array<Lang.Dictionary>;
    private var mLoadFailed as Boolean = false;
    private function alreadyContains(serial as Number) as Boolean {
        for (var i = 0; i < mEntries.size(); i++) { if (mEntries[i]["serial"] == serial) { return true; } }
        return false;
    }
    function initialize(slot as Number) {
        // Only HRM and PM have ANT links; Di2 has none (see BleSensorCategoryMenu).
        Menu2.initialize({ :title => slot == 1 ? "ANT+ HRM" : "ANT+ PM" });
        mSlot = slot;
        var type = slot == 1 ? Sensor.SENSOR_HEARTRATE : Sensor.SENSOR_BIKEPOWER;
        var loadFailed = false;
        try {
            var sensors = Sensor.getRegisteredSensors(type);
            for (var sensor = sensors.next(); sensor != null; sensor = sensors.next()) {
                try {
                    if (sensor.technology != Sensor.SENSOR_TECHNOLOGY_ANT) { continue; }
                    var data = sensor.data;
                    var serial = data != null && data.hasKey(:antSerialNumber) &&
                        data[:antSerialNumber] instanceof Number
                        ? data[:antSerialNumber] as Number : 0;
                    if (serial <= 0 || alreadyContains(serial)) { continue; }
                    var name = "ANT #" + serial.format("%d");
                    try {
                        if (sensor.name instanceof String && !sensor.name.equals("")) { name = sensor.name; }
                    } catch (nameError) {}
                    var manufacturerId = 0;
                    try {
                        if (sensor.manufacturerId instanceof Number) { manufacturerId = sensor.manufacturerId; }
                    } catch (manufacturerError) {}
                    mEntries.add({ "serial" => serial, "name" => name, "manufacturerId" => manufacturerId });
                    if (mEntries.size() >= BleSensorSelection.LIMIT) { break; }
                } catch (entryError) {}
            }
        } catch (ex) { loadFailed = true; }
        mLoadFailed = loadFailed;
        refreshPage();
    }
    private function clearRows() as Void {
        while (getItem(0) != null) { deleteItem(0); }
    }
    function refreshPage() as Void {
        clearRows();
        var linked = null;
        var linkedValid = false;
        var linkLoadFailed = false;
        try {
            linked = AntBleAssociation.loadChecked(mSlot);
            linkedValid = AntBleAssociation.isLinkedRecord(linked, BleBatteryStorage.loadSelected(mSlot));
        } catch (ex) { linkLoadFailed = true; }
        if (linkedValid) {
            addItem(new WatchUi.MenuItem(Rez.Strings.bleUnlinkAnt,
                AntBleAssociation.recordName(linked), :unlink, {}));
        } else {
            var staleLink = linked != null;
            var subtitle = linkLoadFailed ? "Could not load ANT link" :
                (staleLink ? AntBleAssociation.recordName(linked) : "Choose a paired sensor below");
            addItem(new WatchUi.MenuItem(staleLink ? Rez.Strings.bleRelinkAnt : Rez.Strings.bleNoAntLink,
                subtitle, :noLink, {}));
        }

        var pages = BleSettingsMenuModel.antPageCount(mEntries.size());
        if (mPage >= pages) { mPage = pages - 1; }
        var start = mPage * BleSettingsMenuModel.ANT_PAGE_SIZE;
        var end = start + BleSettingsMenuModel.ANT_PAGE_SIZE;
        if (end > mEntries.size()) { end = mEntries.size(); }
        for (var i = start; i < end; i++) {
            var entry = mEntries[i];
            var serial = entry["serial"] as Number;
            var chosen = linkedValid && linked != null && linked["antSerial"] == serial;
            var label = entry["name"] as String;
            if (nameAppearsMoreThanOnce(label) || label.equals("ANT #" + serial.format("%d"))) {
                label += " · #" + serial.format("%d");
            }
            var subtitle = chosen ? "Linked" : "";
            addItem(new WatchUi.MenuItem(label, subtitle, i, {}));
        }
        if (mEntries.size() == 0) {
            addItem(new WatchUi.MenuItem(mLoadFailed ? "Could not load sensors" : "No paired sensors", "", :empty, {}));
        } else {
            if (mPage > 0) { addItem(new WatchUi.MenuItem(Rez.Strings.blePreviousPage, (mPage + 1).format("%d") + " of " + pages.format("%d"), :previous, {})); }
            if (mPage + 1 < pages) { addItem(new WatchUi.MenuItem(Rez.Strings.bleNextPage, (mPage + 1).format("%d") + " of " + pages.format("%d"), :next, {})); }
        }
    }
    function showSaveError() as Void {
        var item = getItem(0);
        if (item != null) { item.setSubLabel("Could not save ANT link"); }
        WatchUi.requestUpdate();
    }
    private function nameAppearsMoreThanOnce(name as String) as Boolean {
        var count = 0;
        for (var i = 0; i < mEntries.size(); i++) { if ((mEntries[i]["name"] as String).equals(name)) { count++; } }
        return count > 1;
    }
    function previousPage() as Void { if (mPage > 0) { mPage--; refreshPage(); } }
    function nextPage() as Void { if (mPage + 1 < BleSettingsMenuModel.antPageCount(mEntries.size())) { mPage++; refreshPage(); } }
    function entryAt(index as Number) as Lang.Dictionary? {
        return index >= 0 && index < mEntries.size() ? mEntries[index] : null;
    }
}

class BleAntSensorDelegate extends WatchUi.Menu2InputDelegate {
    private var mSlot as Number;
    private var mMenu as BleAntSensorMenu;
    private var mCategoryMenu as BleSensorCategoryMenu;
    function initialize(slot as Number, menu as BleAntSensorMenu, categoryMenu as BleSensorCategoryMenu) {
        Menu2InputDelegate.initialize(); mSlot = slot; mMenu = menu; mCategoryMenu = categoryMenu;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :noLink || id == :empty) { return; }
        if (id == :unlink) {
            AntBleAssociation.clear(mSlot);
            mMenu.refreshPage();
            mCategoryMenu.refreshSelection();
            WatchUi.requestUpdate();
            return;
        }
        if (id == :previous) { mMenu.previousPage(); return; }
        if (id == :next) { mMenu.nextPage(); return; }
        if (id instanceof Lang.Dictionary) {
            saveEntry(id as Lang.Dictionary);
        } else if (id instanceof Number) {
            var entry = mMenu.entryAt(id as Number);
            if (entry != null) { saveEntry(entry as Lang.Dictionary); }
        }
    }
    private function saveEntry(id as Lang.Dictionary) as Void {
        var serial = id["serial"];
        var name = id["name"] instanceof String ? id["name"] as String : "ANT sensor";
        var manufacturerId = id["manufacturerId"] instanceof Number ? id["manufacturerId"] as Number : 0;
        if (serial instanceof Number && AntBleAssociation.save(mSlot, serial as Number, name, manufacturerId)) {
            mMenu.refreshPage();
            mCategoryMenu.refreshSelection();
            WatchUi.requestUpdate();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else {
            mMenu.showSaveError();
        }
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

// Debug breadcrumb: the last settings/scan lifecycle step survives an app crash on device.
module BleScanTrace {
    const KEY = "sbScanTrace";
    var enabled as Boolean = false;
    function step(value as String) as Void {
        SensorBatteryDebug.log(value);
        if (!enabled) { return; }
        try { Storage.setValue(KEY, value); } catch (ex) {}
    }
    function clear() as Void {
        try { Storage.deleteValue(KEY); } catch (ex) {}
    }
    function last() as String {
        try {
            var value = Storage.getValue(KEY);
            if (value instanceof String) { return value as String; }
        } catch (ex) {}
        return "";
    }
}

module BleSensorSelection {
    var mSaveError as String = "Could not save sensor";
    function saveError() as String { return mSaveError; }
    const LIMIT = 16;
    var mEntries as Array<Lang.Dictionary> = [];
    function loadEntries() as Array<Lang.Dictionary> {
        return mEntries;
    }
    function resetEntries() as Void { mEntries = [] as Array<Lang.Dictionary>; }
    function entryAt(index as Number) as Lang.Dictionary? {
        return index >= 0 && index < mEntries.size() ? mEntries[index] : null;
    }
    function selectEntry(slot as Number, index as Number) as Boolean {
        mSaveError = "Result expired. Scan again.";
        var record = entryAt(index);
        return record != null && record["slot"] == slot && select(slot, record as Lang.Dictionary);
    }
    function selectedName(slot as Number) as String {
        try { return recordLabel(slot, BleBatteryStorage.loadSelected(slot)); } catch (ex) {}
        return "Could not load selection";
    }
    function countForSlot(slot as Number) as Number {
        var count = 0;
        for (var i = 0; i < mEntries.size(); i++) {
            if (mEntries[i]["slot"] == slot) { count++; }
        }
        return count;
    }
    function setScanActive(active as Boolean) as Void {
        Storage.setValue("bleSettingsScanning", active);
    }
    // Only one settings scanner may own the radio at a time.
    var mActiveScanner as Lang.Object? = null;
    function beginScanner(scanner as Lang.Object) as Boolean {
        if (mActiveScanner != null && mActiveScanner != scanner) { return false; }
        mActiveScanner = scanner;
        return true;
    }
    function endScanner(scanner as Lang.Object) as Void {
        if (mActiveScanner == scanner) { mActiveScanner = null; }
    }
    function ownsScanner(scanner as Lang.Object) as Boolean {
        return mActiveScanner == scanner;
    }
    function isScanActive() as Boolean {
        try { return Storage.getValue("bleSettingsScanning") == true; } catch (ex) {}
        return false;
    }
    function category(slot as Number) as String {
        return slot == 1 ? "HRM" : (slot == 2 ? "PM" : "Di2");
    }
    function nameOf(result as BluetoothLowEnergy.ScanResult) as String {
        try {
            var name = result.getDeviceName();
            if (name != null) { return name; }
        } catch (ex) {}
        return "";
    }
    function recordLabel(slot as Number, record as Lang.Dictionary?) as String {
        if (record == null) { return "No BLE sensor selected"; }
        var name = record["name"];
        if (name instanceof String && !name.equals("")) { return name; }
        var serial = record["bleSerial"];
        if (slot == 0 && serial instanceof String && !serial.equals("")) { return "DI2:" + serial; }
        return "Unnamed " + category(slot);
    }

    function select(slot as Number, record as Lang.Dictionary) as Boolean {
        mSaveError = "Invalid BLE result. Scan again.";
        var result = record["result"];
        var name = record["name"];
        if (!(result instanceof BluetoothLowEnergy.ScanResult) || !(name instanceof String)) { return false; }
        var previous = null;
        try { previous = BleBatteryStorage.loadSelected(slot); } catch (exLoad) { mSaveError = "Could not read selection storage"; return false; }
        var same = false;
        if (previous != null) {
            try { same = (result as BluetoothLowEnergy.ScanResult).isSameDevice(previous["result"]); } catch (exMatch) {}
        }
        var security = same
            ? BleBatteryStorage.selectionSecurity(previous as Lang.Dictionary)
            : BleBatteryStorage.SECURITY_NEW_SELECTION;
        if (!BleBatteryStorage.saveSelected(slot, result as BluetoothLowEnergy.ScanResult,
                name as String, security)) { mSaveError = "Could not write selection storage"; return false; }
        var saved = null;
        try { saved = BleBatteryStorage.loadSelected(slot); } catch (exVerify) {
            mSaveError = "Could not read back saved sensor";
            restoreSelection(slot, previous);
            return false;
        }
        mSaveError = saved == null ? "Saved sensor record is invalid" :
            (!sameIdentity(result as BluetoothLowEnergy.ScanResult, saved["result"]) ?
                "Saved BLE identity did not match" : "Saved sensor details did not match");
        if (saved == null || !sameIdentity(result as BluetoothLowEnergy.ScanResult, saved["result"]) ||
                !savedMetadataMatches(saved, name as String, security)) {
            // Restore the prior app choice if storage accepted a write but the
            // readback did not verify. Never clear the Garmin-managed bond.
            restoreSelection(slot, previous);
            return false;
        }
        if (!same) { AntBleAssociation.clear(slot); }
        getApp().resumeBleAfterSettings();
        return true;
    }

    function savedMetadataMatches(saved as Lang.Dictionary, name as String, security as Number) as Boolean {
        var savedName = saved["name"];
        return savedName instanceof String && (savedName as String).equals(name) &&
            BleBatteryStorage.selectionSecurity(saved) == security;
    }

    function restoreSelection(slot as Number, previous as Lang.Dictionary?) as Void {
        if (previous != null) {
            var oldResult = previous["result"];
            var oldName = previous["name"];
            if (oldResult instanceof BluetoothLowEnergy.ScanResult && oldName instanceof String) {
                BleBatteryStorage.saveSelected(slot, oldResult as BluetoothLowEnergy.ScanResult,
                    oldName as String, BleBatteryStorage.selectionSecurity(previous as Lang.Dictionary));
            }
        } else {
            BleBatteryStorage.clearSelected(slot);
        }
    }

    function sameIdentity(left as BluetoothLowEnergy.ScanResult,
            right as BluetoothLowEnergy.ScanResult?) as Boolean {
        if (right == null) { return false; }
        try { return left.isSameDevice(right as BluetoothLowEnergy.ScanResult); } catch (ex) {}
        return false;
    }
}

module BleSettingsMenuModel {
    function releaseRows(menu as WatchUi.Menu2) as Void {
        while (menu.getItem(0) != null) { menu.deleteItem(0); }
    }
    const BLE_PAGE_SIZE = 2;
    const ANT_PAGE_SIZE = 4;
    function blePageCount(count as Number) as Number {
        return count <= 0 ? 1 : (count + BLE_PAGE_SIZE - 1) / BLE_PAGE_SIZE;
    }
    function bleRowsOnPage(count as Number, page as Number) as Number {
        var remaining = count - page * BLE_PAGE_SIZE;
        return remaining <= 0 ? 0 : (remaining > BLE_PAGE_SIZE ? BLE_PAGE_SIZE : remaining);
    }
    function antPageCount(count as Number) as Number {
        return count <= 0 ? 1 : (count + ANT_PAGE_SIZE - 1) / ANT_PAGE_SIZE;
    }
    function antRowsOnPage(count as Number, page as Number) as Number {
        var remaining = count - page * ANT_PAGE_SIZE;
        return remaining <= 0 ? 0 : (remaining > ANT_PAGE_SIZE ? ANT_PAGE_SIZE : remaining);
    }
    function identityTail(name as String) as String {
        return name.length() <= 6 ? name : name.substring(name.length() - 6, name.length());
    }
    function slotForMainMenuIndex(index as Number) as Number {
        return index == 0 ? 1 : (index == 1 ? 2 : 0);
    }
}

module BleSettingsText {
    function wrap(dc as Graphics.Dc, text as String, font as Graphics.FontType,
            maxWidth as Number) as Array<String> {
        var lines = [] as Array<String>;
        var line = "";
        for (var i = 0; i < text.length(); i++) {
            var ch = text.substring(i, i + 1);
            if (ch.equals(" ") && line.equals("")) { continue; }
            var candidate = line + ch;
            if (!line.equals("") && dc.getTextWidthInPixels(candidate, font) > maxWidth) {
                lines.add(line);
                line = ch.equals(" ") ? "" : ch;
            } else {
                line = candidate;
            }
        }
        if (!line.equals("")) { lines.add(line); }
        return lines;
    }
}

module BatteryRefreshFeedback {
    function single(result as Number) as String {
        if (result == BatteryRefreshResult.QUEUED) { return "Refresh queued — return to activity"; }
        if (result == BatteryRefreshResult.ALREADY_QUEUED) { return "Already queued"; }
        if (result == BatteryRefreshResult.RUNNING) { return "Refresh already running"; }
        if (result == BatteryRefreshResult.NO_SELECTION) { return "Select a BLE sensor first"; }
        if (result == BatteryRefreshResult.DISABLED) { return "Enable this category first"; }
        if (result == BatteryRefreshResult.BLOCKED) { return "Reselect sensor to retry"; }
        return "Open the activity field first";
    }
    function all(counts as Array<Number>) as String {
        if (counts[BatteryRefreshResult.UNAVAILABLE] == 3) { return single(BatteryRefreshResult.UNAVAILABLE); }
        var queued = counts[BatteryRefreshResult.QUEUED];
        var pending = counts[BatteryRefreshResult.ALREADY_QUEUED];
        var running = counts[BatteryRefreshResult.RUNNING];
        var skipped = counts[BatteryRefreshResult.NO_SELECTION] + counts[BatteryRefreshResult.DISABLED] +
            counts[BatteryRefreshResult.BLOCKED] + counts[BatteryRefreshResult.UNAVAILABLE];
        var text = queued.format("%d") + " queued";
        if (pending > 0) { text += ", " + pending.format("%d") + " already queued"; }
        if (running > 0) { text += ", " + running.format("%d") + " running"; }
        if (skipped > 0) { text += ", " + skipped.format("%d") + " skipped"; }
        if (queued + pending + running > 0) { text += " — Return to activity"; }
        else { text += " — Check category settings"; }
        return text;
    }
}

class BleSensorSettingsMenu extends WatchUi.Menu2 {
    function initialize() {
        Menu2.initialize({ :title => Rez.Strings.bleSettingsTitle });
    }
    private function populate() as Void {
        addItem(new WatchUi.MenuItem(Rez.Strings.bleScanAll, Rez.Strings.bleDiscover, :scan, {}));
        for (var index = 0; index < 3; index++) {
            var slot = BleSettingsMenuModel.slotForMainMenuIndex(index);
            var label = BleSensorSelection.category(slot);
            addItem(new WatchUi.MenuItem(label, Rez.Strings.bleNoSelection, slot, {}));
        }
        addItem(new WatchUi.MenuItem(Rez.Strings.bleRefreshAll, "Saved BLE sensors; return to activity", :refreshAll, {}));
        addItem(new WatchUi.MenuItem(Rez.Strings.bleForgetAll, Rez.Strings.bleAppSelectionsOnly, :forgetAll, {}));
    }
    function onHide() as Void { BleSettingsMenuModel.releaseRows(self); }
    function onShow() as Void {
        if (getItem(0) == null) { populate(); }
        for (var index = 0; index < 3; index++) {
            var slot = BleSettingsMenuModel.slotForMainMenuIndex(index);
            var label = "Could not load selection";
            try { label = BleSensorSelection.selectedName(slot); } catch (ex) {}
            var item = getItem(index + 1);
            if (item != null) { item.setSubLabel(label); }
        }
    }
}

class BleSensorSettingsDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :scan) {
            try {
                var scan = new BleSensorScanView();
                WatchUi.pushView(scan, new BleSensorScanInput(scan), WatchUi.SLIDE_UP);
            } catch (exScanView) {
                item.setSubLabel("Could not open scan screen");
                WatchUi.requestUpdate();
            }
        } else if (id == :refreshAll) {
            item.setSubLabel(BatteryRefreshFeedback.all(getApp().refreshAllBleSensors()));
            WatchUi.requestUpdate();
        } else if (id == :forgetAll) {
            var view = new BleForgetAllView();
            WatchUi.pushView(view, new BleForgetAllInput(view), WatchUi.SLIDE_UP);
        } else if (id instanceof Number) {
            try {
                var menu = new BleSensorCategoryMenu(id);
                WatchUi.pushView(menu, new BleSensorCategoryInput(id, menu), WatchUi.SLIDE_UP);
            } catch (ex) {
                item.setSubLabel("Could not open category");
                WatchUi.requestUpdate();
            }
        }
    }
    function onBack() as Void {
        getApp().finishSettings();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

class BleForgetAllView extends WatchUi.View {
    private var mError as String = "";
    private var mHeight as Number = 1;
    function initialize() { View.initialize(); }
    function confirm() as Void {
        var failed = false;
        for (var slot = 0; slot < 3; slot++) {
            try {
                if (!BleBatteryStorage.clearSelected(slot) || BleBatteryStorage.loadSelected(slot) != null) {
                    failed = true;
                    continue;
                }
                AntBleAssociation.clear(slot);
            } catch (ex) { failed = true; }
        }
        getApp().resumeBleAfterSettings();
        if (failed) {
            mError = "Could not forget all sensors";
            WatchUi.requestUpdate();
            return;
        }
        BleSensorSelection.resetEntries();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
    function tapAt(y as Number) as Void { if (y >= mHeight * 2 / 3) { confirm(); } }
    function screenHeight() as Number { return mHeight; }
    function onUpdate(dc as Graphics.Dc) as Void {
        mHeight = dc.getHeight();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK); dc.clear();
        dc.drawText(dc.getWidth()/2, dc.getHeight()/3, Graphics.FONT_SMALL,
            mError.equals("") ? "Forget app sensor selections?" : mError, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(dc.getWidth()/2, dc.getHeight()*2/3, Graphics.FONT_XTINY,
            "Select to confirm", Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(dc.getWidth()/2, dc.getHeight()*2/3 + 16, Graphics.FONT_XTINY,
            "Garmin bonds are unchanged", Graphics.TEXT_JUSTIFY_CENTER);
    }
}

class BleForgetAllInput extends WatchUi.BehaviorDelegate {
    private var mView as BleForgetAllView;
    function initialize(view as BleForgetAllView) { BehaviorDelegate.initialize(); mView = view; }
    function onSelect() as Boolean { mView.confirm(); return true; }
    function onTap(event as WatchUi.ClickEvent) as Boolean {
        var coords = event.getCoordinates(); mView.tapAt(coords[1]); return true;
    }
    function onBack() as Boolean { WatchUi.popView(WatchUi.SLIDE_DOWN); return true; }
}

// One delegate per scan: an obsolete delegate cannot append to a later scan.
class BleSensorSettingsScanner extends BluetoothLowEnergy.BleDelegate {
    var entries as Array<Lang.Dictionary> = [];
    var active as Boolean = false;
    var error as String = "";
    var limited as Boolean = false;
    var received as Number = 0;
    private var mReleased as Boolean = true;
    private var mUuids as Array<BluetoothLowEnergy.Uuid> = [];
    private var mSaved as Array<Lang.Dictionary?> = [];

    function initialize() {
        BleDelegate.initialize();
        mUuids = [
            BluetoothLowEnergy.stringToUuid("000018ef-5348-494d-414e-4f5f424c4500"),
            BluetoothLowEnergy.stringToUuid("0000180d-0000-1000-8000-00805f9b34fb"),
            BluetoothLowEnergy.stringToUuid("00001818-0000-1000-8000-00805f9b34fb"),
            BluetoothLowEnergy.stringToUuid("000018ff-5348-494d-414e-4f5f424c4500")
        ];
        for (var slot = 0; slot < 3; slot++) {
            var record = null;
            try { record = BleBatteryStorage.loadSelected(slot); } catch (ex) {}
            mSaved.add(record);
        }
        entries = BleSensorSelection.loadEntries();
    }
    function start() as Void {
        if (active) { return; }
        BleScanTrace.step("scan:start");
        if (!BleSensorSelection.beginScanner(self)) {
            // A previous scan still owns the radio; do not stack a second one.
            error = "Another scan is running";
            return;
        }
        mReleased = false;
        try {
            getApp().pauseBleForSettings();
            BleSensorSelection.setScanActive(true);
            active = true;
            BluetoothLowEnergy.setDelegate(self);
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } catch (ex) {
            error = "Could not start BLE scan";
            stop();
        }
    }
    function stop() as Void {
        if (mReleased) { return; }
        BleScanTrace.step("scan:stop");
        SensorBatteryDebug.log("scan summary received=" + received + " accepted=" + entries.size() + " limited=" + limited + " error=" + error);
        mReleased = true;
        if (active && BleSensorSelection.ownsScanner(self)) {
            active = false;
            try { BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF); } catch (ex) {}
        }
        active = false;
        BleSensorSelection.endScanner(self);
        mSaved = [] as Array<Lang.Dictionary?>;
        mUuids = [] as Array<BluetoothLowEnergy.Uuid>;
        // The main settings menu owns BLE until settings closes. Keep the
        // battery manager paused while users browse or select a result.
    }
    private function classify(result as BluetoothLowEnergy.ScanResult) as Number {
        if (mUuids.size() < 3 || mSaved.size() < 3) { return -1; }
        if (BleScanUtils.hasService(result, mUuids[1])) { return 1; }
        if (BleScanUtils.hasService(result, mUuids[2])) { return 2; }
        if (BleScanUtils.hasService(result, mUuids[0]) || BleScanUtils.hasService(result, mUuids[3]) ||
                BleScanUtils.hasManufacturerData(result, 1098)) { return 0; }
        try { if (result.getAppearance() == 0x0340) { return 1; } } catch (ex) {}
        for (var slot = 0; slot < 3; slot++) {
            var saved = mSaved[slot];
            if (saved != null) {
                try { if (result.isSameDevice(saved["result"])) { return slot; } } catch (exIdentity) {}
            }
        }
        return -1;
    }
    function onScanResults(results as BluetoothLowEnergy.Iterator) as Void {
        if (!active) { return; }
        try {
            for (var item = results.next(); item != null; item = results.next()) {
                if (!active) { return; }
                try {
                    var result = item as BluetoothLowEnergy.ScanResult;
                    received++;
                    var name = BleSensorSelection.nameOf(result);
                    var index = -1;
                    for (var i = 0; i < entries.size(); i++) {
                        if (result.isSameDevice(entries[i]["result"])) { index = i; break; }
                    }
                    if (index >= 0) {
                        var updatedSlot = classify(result);
                        if (updatedSlot >= 0) { entries[index]["slot"] = updatedSlot; }
                        entries[index]["result"] = result;
                        if (!name.equals("")) { entries[index]["name"] = name; }
                        else {
                            var existingSlot = entries[index]["slot"] as Number;
                            var savedNameRecord = mSaved[existingSlot];
                            if (existingSlot != 0 && savedNameRecord != null &&
                                    result.isSameDevice(savedNameRecord["result"])) {
                                var savedName = savedNameRecord["name"];
                                if (savedName instanceof String && !savedName.equals("")) { entries[index]["name"] = savedName; }
                            }
                        }
                        if (entries[index]["slot"] == 0) {
                            var savedDi2 = mSaved[0];
                            if (savedDi2 != null && result.isSameDevice(savedDi2["result"]) && savedDi2["bleSerial"] instanceof String) {
                                entries[index]["bleSerial"] = savedDi2["bleSerial"];
                            }
                        }
                        continue;
                    }
                    var slot = classify(result);
                    // Bound advertisement logging on busy radios, including rejected devices.
                    if (received <= 32) { SensorBatteryDebug.scan(result, slot); }
                    if (slot < 0) { continue; }
                    // Arrival order is not proximity order: when full, replace the
                    // weakest unsaved entry so the list keeps the closest sensors.
                    var replace = -1;
                    if (entries.size() >= BleSensorSelection.LIMIT) {
                        limited = true;
                        replace = weakestReplaceable(result.getRssi());
                        if (replace < 0) { continue; }
                    }
                    var serial = "";
                    var saved = mSaved[slot];
                    if (slot != 0 && name.equals("") && saved != null &&
                            result.isSameDevice(saved["result"]) && saved["name"] instanceof String) {
                        name = saved["name"];
                    }
                    if (slot == 0 && saved != null && result.isSameDevice(saved["result"]) &&
                            saved["bleSerial"] instanceof String) { serial = saved["bleSerial"]; }
                    var entry = { "result" => result, "name" => name, "slot" => slot, "bleSerial" => serial };
                    if (replace >= 0) { entries[replace] = entry; } else { entries.add(entry); }
                } catch (exResult) {}
            }
        } catch (exIterator) {
            error = "Could not read BLE scan";
            stop();
        }
    }
    private function weakestReplaceable(rssi as Number) as Number {
        var weakest = -1;
        for (var i = 0; i < entries.size(); i++) {
            var existing = entries[i]["result"] as BluetoothLowEnergy.ScanResult;
            var saved = mSaved[entries[i]["slot"] as Number];
            if (saved != null && existing.isSameDevice(saved["result"])) { continue; }
            if (weakest < 0 || existing.getRssi() <
                    (entries[weakest]["result"] as BluetoothLowEnergy.ScanResult).getRssi()) { weakest = i; }
        }
        return weakest >= 0 &&
            (entries[weakest]["result"] as BluetoothLowEnergy.ScanResult).getRssi() < rssi ? weakest : -1;
    }
    function onScanStateChange(state as BluetoothLowEnergy.ScanState, status as BluetoothLowEnergy.Status) as Void {
        if (!active) { return; }
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) { error = "BLE scan failed"; stop(); }
        else if (state != BluetoothLowEnergy.SCAN_STATE_SCANNING) { stop(); }
    }
}

class BleSensorScanView extends WatchUi.View {
    private var mScanner as BleSensorSettingsScanner?;
    private var mError as String = "";
    private var mVisible as Boolean = false;
    private var mDone as Boolean = false;
    private var mHeight as Number = 1;
    private var mWidth as Number = 1;
    private var mButtonLeft as Number = 0;
    private var mButtonRight as Number = 0;
    private var mButtonTop as Number = 0;
    private var mButtonBottom as Number = 0;
    private var mStarted as Number = 0;
    function initialize() { View.initialize(); }
    function onShow() as Void {
        mVisible = true;
        mDone = false;
        mError = "";
        mStarted = System.getTimer();
        BleScanTrace.step("scan:show");
        try {
            // A re-show (double Select) must not leave the previous scanner running.
            if (mScanner != null) { mScanner.stop(); mScanner = null; }
            mScanner = new BleSensorSettingsScanner();
            getApp().setSettingsScanner(mScanner);
            mScanner.start();
            if (!mScanner.active) { mDone = true; }
        } catch (ex) {
            mError = "Could not start scan";
            if (mScanner != null) { mScanner.stop(); }
            mDone = true;
            WatchUi.requestUpdate();
        }
    }
    function onHide() as Void {
        mVisible = false;
        BleScanTrace.step("scan:leave");
        if (mScanner != null) { mScanner.stop(); }
        getApp().setSettingsScanner(null);
    }
    // Data-field settings cannot use Timer; compute is suspended too.
    // Redraws drive the same bounded elapsed-time check as the earlier screen.
    function finish() as Void {
        if (mDone || !mVisible) { return; }
        mDone = true;
        if (mScanner != null) { mScanner.stop(); }
        WatchUi.requestUpdate();
    }
    function activate() as Void {
        onHide();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
    function tapAt(x as Number, y as Number) as Void {
        if (x >= mButtonLeft && x <= mButtonRight && y >= mButtonTop && y <= mButtonBottom) { activate(); }
    }
    function getScreenWidth() as Number { return mWidth; }
    function getScreenHeight() as Number { return mHeight; }
    function onUpdate(dc as Graphics.Dc) as Void {
        mHeight = dc.getHeight();
        mWidth = dc.getWidth();
        if (!mDone && mScanner != null &&
                (!mScanner.active || System.getTimer() - mStarted >= 10000)) { finish(); }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(dc.getWidth()/2, dc.getHeight()/4, Graphics.FONT_SMALL,
            mDone ? WatchUi.loadResource(Rez.Strings.bleScanComplete) as String : "Scanning BLE...", Graphics.TEXT_JUSTIFY_CENTER);
        var count = mScanner == null ? 0 : mScanner.entries.size();
        var received = mScanner == null ? 0 : mScanner.received;
        dc.drawText(dc.getWidth()/2, dc.getHeight()*2/5, Graphics.FONT_SMALL,
            "Sensors found: " + count, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(dc.getWidth()/2, dc.getHeight()/2, Graphics.FONT_XTINY,
            "BLE results seen: " + received, Graphics.TEXT_JUSTIFY_CENTER);
        var scanError = mError;
        if (scanError.equals("") && mScanner != null) { scanError = mScanner.error; }
        if (!scanError.equals("")) {
            var errorLines = BleSettingsText.wrap(dc, scanError, Graphics.FONT_XTINY, dc.getWidth() - 32);
            for (var i = 0; i < errorLines.size() && i < 2; i++) {
                dc.drawText(dc.getWidth()/2, dc.getHeight()*3/5 + i * (dc.getFontHeight(Graphics.FONT_XTINY) + 2),
                    Graphics.FONT_XTINY, errorLines[i], Graphics.TEXT_JUSTIFY_CENTER);
            }
        } else if (mDone) {
            dc.drawText(dc.getWidth()/2, dc.getHeight()*3/5, Graphics.FONT_XTINY,
                WatchUi.loadResource(Rez.Strings.bleChooseCategory) as String, Graphics.TEXT_JUSTIFY_CENTER);
        }
        var buttonHeight = dc.getFontHeight(Graphics.FONT_SMALL) + 12;
        var buttonWidth = dc.getWidth() - 40;
        if (buttonWidth > 180) { buttonWidth = 180; }
        var radius = (dc.getHeight() < dc.getWidth() ? dc.getHeight() : dc.getWidth()) / 2.0f - 4;
        var centerY = dc.getHeight() - 8 - buttonHeight / 2;
        var topDelta = dc.getHeight() / 2.0f - (centerY - buttonHeight / 2);
        var bottomDelta = dc.getHeight() / 2.0f - (centerY + buttonHeight / 2);
        // Avoid Float.abs() here: some older CIQ runtimes resolve the method
        // dynamically and throw Symbol Not Found while the scan view renders.
        var topDistance = topDelta < 0 ? -topDelta : topDelta;
        var bottomDistance = bottomDelta < 0 ? -bottomDelta : bottomDelta;
        var edgeDistance = topDistance > bottomDistance ? topDistance : bottomDistance;
        if (edgeDistance >= radius) { edgeDistance = radius - 1; }
        var roundWidth = (2 * Math.sqrt(radius * radius - edgeDistance * edgeDistance)).toNumber() - 8;
        if (buttonWidth > roundWidth) { buttonWidth = roundWidth; }
        if (buttonWidth < 40) { buttonWidth = 40; }
        mButtonLeft = (dc.getWidth() - buttonWidth) / 2;
        mButtonRight = mButtonLeft + buttonWidth;
        mButtonTop = dc.getHeight() - buttonHeight - 8;
        mButtonBottom = mButtonTop + buttonHeight;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.drawRectangle(mButtonLeft, mButtonTop, buttonWidth, buttonHeight);
        dc.drawText(dc.getWidth()/2, mButtonTop + 6, Graphics.FONT_SMALL,
            WatchUi.loadResource(mDone ? Rez.Strings.bleOk : Rez.Strings.bleCancel) as String, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(dc.getWidth()/2, dc.getHeight()*7/10, Graphics.FONT_XTINY,
            mDone ? "Press Select or tap OK" : "Press Select or tap Cancel", Graphics.TEXT_JUSTIFY_CENTER);
        if (mVisible && !mDone) { WatchUi.requestUpdate(); }
    }
}
class BleSensorScanInput extends WatchUi.BehaviorDelegate {
    private var mView as BleSensorScanView;
    function initialize(view as BleSensorScanView) { BehaviorDelegate.initialize(); mView = view; }
    function onSelect() as Boolean { mView.activate(); return true; }
    function onTap(clickEvent as WatchUi.ClickEvent) as Boolean {
        var coords = clickEvent.getCoordinates();
        mView.tapAt(coords[0], coords[1]);
        return true;
    }
    function onBack() as Boolean { mView.activate(); return true; }
}

class BleSensorCategoryMenu extends WatchUi.Menu2 {
    private var mSlot as Number;
    private var mPage as Number = 0;
    function initialize(slot as Number) {
        Menu2.initialize({ :title => slot == 2 ? "PM" : (slot == 1 ? "HRM" : "Di2") });
        mSlot = slot;
    }
    private function populate() as Void {
        addItem(new WatchUi.MenuItem(Rez.Strings.bleSelectedSensor, Rez.Strings.bleNoSelection, :selected, {}));
        // Garmin exposes no ANT identity for a natively paired Di2, so Di2 has no ANT link.
        if (mSlot != 0) { addItem(new WatchUi.MenuItem(Rez.Strings.bleLinkAnt, "", :ant, {})); }
        addItem(new WatchUi.MenuItem(Rez.Strings.bleRefreshBattery, Rez.Strings.bleQueueRead, :refresh, {}));
        addItem(new WatchUi.MenuItem(Rez.Strings.bleForgetSensor, Rez.Strings.bleAppSelectionsOnly, :forget, {}));
        refreshSelection();
        appendResults();
    }
    private function appendResults() as Void {
        var matching = BleSensorSelection.countForSlot(mSlot);
        var pages = BleSettingsMenuModel.blePageCount(matching);
        if (mPage >= pages) { mPage = pages - 1; }
        if (matching == 0) {
            addItem(new WatchUi.MenuItem(Rez.Strings.bleNoSensorsFound, Rez.Strings.bleScanFromMain, :empty, {}));
            return;
        }
        var start = mPage * BleSettingsMenuModel.BLE_PAGE_SIZE;
        var end = start + BleSettingsMenuModel.BLE_PAGE_SIZE;
        if (end > matching) { end = matching; }
        var currentSelected = null;
        var selectionError = false;
        try { currentSelected = BleBatteryStorage.loadSelected(mSlot); } catch (ex) { selectionError = true; }
        var entries = BleSensorSelection.loadEntries();
        var ordinal = 0;
        for (var i = 0; i < entries.size(); i++) {
            var record = entries[i];
            if (record["slot"] != mSlot) { continue; }
            if (ordinal < start || ordinal >= end) { ordinal++; continue; }
            var result = record["result"];
            if (!(result instanceof BluetoothLowEnergy.ScanResult)) { ordinal++; continue; }
            var label = BleSensorSelection.recordLabel(mSlot, record);
            if ((record["name"] as String).equals("") && (record["bleSerial"] as String).equals("")) {
                label += " #" + (i + 1);
            }
            var chosen = currentSelected != null && BleSensorSelection.sameIdentity(
                result as BluetoothLowEnergy.ScanResult, currentSelected["result"]);
            var subtitle = selectionError ? "Could not load selection" : (chosen ? "Selected" : "");
            var tail = BleSettingsMenuModel.identityTail(label);
            if (chosen) { subtitle = tail.equals(label) ? "Selected" : "Selected · " + tail; }
            else if (!tail.equals(label)) { subtitle = tail; }
            addItem(new WatchUi.MenuItem(label, subtitle, i, {}));
            ordinal++;
        }
        if (pages > 1) {
            addItem(new WatchUi.MenuItem(Rez.Strings.bleMoreSensors, (mPage + 1).format("%d") + " of " + pages.format("%d"), :next, {}));
        }
    }
    function refreshPage() as Void {
        BleSettingsMenuModel.releaseRows(self);
        populate();
    }
    function nextPage() as Void {
        mPage = (mPage + 1) % BleSettingsMenuModel.blePageCount(BleSensorSelection.countForSlot(mSlot));
        refreshPage();
    }
    function refreshSelection() as Void {
        var selectedItem = getItem(0);
        if (selectedItem != null) {
            var label = "Could not load selection";
            try { label = BleSensorSelection.selectedName(mSlot); } catch (ex) {}
            selectedItem.setSubLabel(label);
        }
        var antIndex = findItemById(:ant);
        var ant = antIndex >= 0 ? getItem(antIndex) : null;
        if (ant != null) {
            var status = AntBleAssociation.settingsSubtitle(mSlot);
            ant.setSubLabel(status);
        }
        var forgetIndex = findItemById(:forget);
        var forget = forgetIndex >= 0 ? getItem(forgetIndex) : null;
        if (forget != null) {
            var forgetStatus = "Could not load selection";
            try {
                forgetStatus = BleBatteryStorage.loadSelected(mSlot) == null || mSlot == 0
                    ? Rez.Strings.bleAppSelectionsOnly : Rez.Strings.bleRemoveSelectionAndLink;
            } catch (exStorage) {}
            forget.setSubLabel(forgetStatus);
        }
    }
    function onHide() as Void { BleSettingsMenuModel.releaseRows(self); }
    function onShow() as Void {
        // populate() already refreshes the selection rows.
        if (getItem(0) == null) { populate(); } else { refreshSelection(); }
    }
}

class BleSensorCategoryInput extends WatchUi.Menu2InputDelegate {
    private var mSlot as Number;
    private var mMenu as BleSensorCategoryMenu;
    function initialize(slot as Number, menu as BleSensorCategoryMenu) {
        Menu2InputDelegate.initialize(); mSlot = slot; mMenu = menu;
    }
    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :selected) {
            return;
        } else if (id == :forget) {
            var confirmation = new BleForgetSensorView(mSlot);
            WatchUi.pushView(confirmation, new BleForgetSensorInput(confirmation), WatchUi.SLIDE_UP);
        } else if (id == :next) {
            mMenu.nextPage();
        } else if (id instanceof Number) {
            BleSettingsMenuModel.releaseRows(mMenu);
            var saved = BleSensorSelection.selectEntry(mSlot, id as Number);
            mMenu.refreshPage();
            if (!saved) {
                var resultIndex = mMenu.findItemById(id);
                var resultItem = resultIndex >= 0 ? mMenu.getItem(resultIndex) : null;
                if (resultItem != null) { resultItem.setSubLabel(BleSensorSelection.saveError()); }
            }
            WatchUi.requestUpdate();
        } else if (id == :ant) {
            var antMenu = new BleAntSensorMenu(mSlot);
            WatchUi.pushView(antMenu, new BleAntSensorDelegate(mSlot, antMenu, mMenu), WatchUi.SLIDE_UP);
        } else if (id == :refresh) {
            item.setSubLabel(BatteryRefreshFeedback.single(getApp().refreshBleSensor(mSlot)));
            WatchUi.requestUpdate();
        }
    }
    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

class BleForgetSensorView extends WatchUi.View {
    private var mSlot as Number;
    private var mHeight as Number = 1;
    private var mError as Boolean = false;
    function initialize(slot as Number) { View.initialize(); mSlot = slot; }
    function confirm() as Void {
        try {
            if (BleBatteryStorage.loadSelected(mSlot) == null || !BleBatteryStorage.clearSelected(mSlot) ||
                    BleBatteryStorage.loadSelected(mSlot) != null) { mError = true; WatchUi.requestUpdate(); return; }
            AntBleAssociation.clear(mSlot);
            getApp().resumeBleAfterSettings();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } catch (ex) { mError = true; WatchUi.requestUpdate(); }
    }
    function getHeight() as Number { return mHeight; }
    function onUpdate(dc as Graphics.Dc) as Void {
        mHeight = dc.getHeight(); dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK); dc.clear();
        dc.drawText(dc.getWidth()/2, dc.getHeight()/3, Graphics.FONT_SMALL,
            mError ? "Could not forget sensor" : "Forget selected sensor?", Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(dc.getWidth()/2, dc.getHeight()*2/3, Graphics.FONT_XTINY,
            "Select: forget · Back: cancel", Graphics.TEXT_JUSTIFY_CENTER);
    }
}
class BleForgetSensorInput extends WatchUi.BehaviorDelegate {
    private var mView as BleForgetSensorView;
    function initialize(view as BleForgetSensorView) { BehaviorDelegate.initialize(); mView = view; }
    function onSelect() as Boolean { mView.confirm(); return true; }
    function onTap(event as WatchUi.ClickEvent) as Boolean {
        if (event.getCoordinates()[1] >= mView.getHeight() * 2 / 3) { mView.confirm(); }
        return true;
    }
    function onBack() as Boolean { WatchUi.popView(WatchUi.SLIDE_DOWN); return true; }
}
