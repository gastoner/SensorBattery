import Toybox.Application.Storage;
import Toybox.Lang;
import Toybox.Test;

(:test)
function antLinkReadbackVerifiesAllMetadata(logger as Test.Logger) as Boolean {
    var number = 48192;
    var record = { "version" => 1, "antSerial" => number,
        "name" => "My PM " + number.format("%d"), "manufacturerId" => 123 };
    Test.assert(AntBleAssociation.savedMetadataMatches(record, 48192, "My PM 48192", 123));
    Test.assert(!AntBleAssociation.savedMetadataMatches(record, 48193, "My PM 48192", 123));
    Test.assert(!AntBleAssociation.savedMetadataMatches(record, 48192, "Other PM", 123));
    Test.assert(!AntBleAssociation.savedMetadataMatches(record, 48192, "My PM 48192", 575));
    Test.assert(!AntBleAssociation.savedMetadataMatches(null, 48192, "My PM 48192", 123));
    record["name"] = null;
    Test.assert(!AntBleAssociation.savedMetadataMatches(record, 48192, "My PM 48192", 123));
    return true;
}

(:test)
function antLinkSubtitleRetainsSavedNameWithoutLiveSensor(logger as Test.Logger) as Boolean {
    // Independent records simulate loading settings again; this is not a
    // hardware ScanResult serialization or persistent-store integration test.
    var first = { "version" => 1, "antSerial" => 48192, "name" => "My Di2" };
    var restarted = { "version" => 1, "antSerial" => 48192, "name" => "My " + "Di2" };
    Test.assertEqual(AntBleAssociation.linkSubtitle(first, true), "My Di2");
    Test.assertEqual(AntBleAssociation.linkSubtitle(restarted, true), "My Di2");
    Test.assertEqual(AntBleAssociation.linkSubtitle(restarted, false), "My Di2 · Relink ANT+ sensor");
    Test.assertEqual(AntBleAssociation.linkSubtitle(null, false), "Not linked");
    restarted["name"] = "";
    Test.assertEqual(AntBleAssociation.recordName(restarted), "ANT sensor");
    restarted["name"] = null;
    Test.assertEqual(AntBleAssociation.recordName(restarted), "ANT sensor");
    return true;
}

(:test)
function antLinkIdentityRejectsNamesAndMissingSelection(logger as Test.Logger) as Boolean {
    Test.assert(AntBleAssociation.sameBleIdentity(null, null));
    Test.assert(!AntBleAssociation.sameBleIdentity("Same name", "Same name"));
    var record = { "version" => 1, "antSerial" => 48192, "name" => "My PM", "bleResult" => null };
    Test.assert(!AntBleAssociation.isLinkedRecord(record, null));
    Test.assert(!AntBleAssociation.isLinkedRecord(record, { "result" => null }));
    Test.assert(!AntBleAssociation.isLinkedRecord(null, { "result" => null }));
    return true;
}

(:test)
class AntLinkStoreProbe extends AntBleAssociationWriter {
    var value as Storage.ValueType;
    var mode as String;
    var reads as Number = 0;
    var writes as Number = 0;
    var deletes as Number = 0;
    function initialize(previous as Storage.ValueType, failureMode as String) {
        AntBleAssociationWriter.initialize();
        value = previous;
        mode = failureMode;
    }
    protected function readSelection(slot as Number) as Lang.Dictionary? { return null; }
    protected function readLink(slot as Number) as Storage.ValueType {
        reads++;
        if (mode.equals("initial-read-error") && reads == 1) {
            throw new Lang.InvalidValueException("Store unavailable");
        }
        if (reads == 2 && !mode.equals("write-error") && !mode.equals("success")) {
            return { "version" => 1, "antSerial" => 48192,
                "name" => mode.equals("name") ? "Wrong name" : "New PM",
                "manufacturerId" => mode.equals("manufacturer") ? 575 : 123,
                "bleResult" => mode.equals("identity") ? "Not a ScanResult" : null };
        }
        return value;
    }
    protected function writeLink(slot as Number, next as Storage.ValueType) as Void {
        writes++;
        value = next;
        if (mode.equals("write-error") && writes == 1) {
            // Model a backend that changes its value before surfacing an error.
            throw new Lang.InvalidValueException("Write failed");
        }
    }
    protected function deleteLink(slot as Number) as Void { deletes++; value = null; }
}

(:test)
function antLinkFailedReadbackRestoresPreviousAssociation(logger as Test.Logger) as Boolean {
    var previous = { "version" => 1, "antSerial" => 111,
        "name" => "Previous PM", "manufacturerId" => 12, "bleResult" => null };
    var modes = ["name", "manufacturer", "identity"];
    for (var i = 0; i < modes.size(); i++) {
        var store = new AntLinkStoreProbe(previous, modes[i]);
        Test.assert(!store.save(2, 48192, "New PM", 123));
        Test.assertEqual(store.writes, 2);
        Test.assertEqual(store.deletes, 0);
        Test.assert(AntBleAssociation.savedMetadataMatches(store.value as Lang.Dictionary,
            111, "Previous PM", 12));
    }
    return true;
}

(:test)
function antLinkFailedInitialSaveRemovesUnverifiedRecord(logger as Test.Logger) as Boolean {
    var store = new AntLinkStoreProbe(null, "name");
    Test.assert(!store.save(2, 48192, "New PM", 123));
    Test.assertEqual(store.writes, 1);
    Test.assertEqual(store.deletes, 1);
    Test.assert(store.value == null);
    return true;
}

(:test)
function antLinkWriteExceptionRestoresOriginalRecord(logger as Test.Logger) as Boolean {
    var previous = { "version" => 1, "antSerial" => 111,
        "name" => "Previous PM", "manufacturerId" => 12, "bleResult" => null };
    var store = new AntLinkStoreProbe(previous, "write-error");
    Test.assert(!store.save(2, 48192, "New PM", 123));
    Test.assertEqual(store.writes, 2);
    Test.assert(AntBleAssociation.savedMetadataMatches(store.value as Lang.Dictionary,
        111, "Previous PM", 12));
    return true;
}

(:test)
function antLinkReadErrorNeverMutatesExistingStore(logger as Test.Logger) as Boolean {
    var store = new AntLinkStoreProbe(null, "initial-read-error");
    Test.assert(!store.save(2, 48192, "New PM", 123));
    Test.assertEqual(store.writes, 0);
    Test.assertEqual(store.deletes, 0);
    return true;
}

(:test)
function antLinkSuccessfulSavePreservesAllAssociationMetadata(logger as Test.Logger) as Boolean {
    var store = new AntLinkStoreProbe(null, "success");
    Test.assert(store.save(2, 48192, "New " + "PM", 123));
    Test.assertEqual(store.writes, 1);
    Test.assertEqual(store.deletes, 0);
    Test.assert(AntBleAssociation.savedMetadataMatches(store.value as Lang.Dictionary,
        48192, "New PM", 123));
    return true;
}
