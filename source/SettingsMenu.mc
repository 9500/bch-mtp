import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

//! Property key => the labels of its values, in value order.
const SETTING_OPTIONS = {
    "Network" => ["Mainnet", "Chipnet"],
    "MainValue" => ["Median time past", "Block height"],
    "OfflineFallback" => ["Clock takes over", "Unix time"],
    "Extras" => ["Off", "In the sync line", "Under the clock"]
};

function settingLabel(key as String) as String {
    var labels = SETTING_OPTIONS[key] as Array<String>;
    return labels[Properties.getValue(key) as Number];
}

class SettingsMenu extends WatchUi.Menu2 {

    function initialize() {
        Menu2.initialize({:title => "BCH MTP"});
        addItem(new WatchUi.MenuItem("Network", settingLabel("Network"), "Network", null));
        addItem(new WatchUi.MenuItem("Main value", settingLabel("MainValue"), "MainValue", null));
        addItem(new WatchUi.MenuItem("When sync is down", settingLabel("OfflineFallback"), "OfflineFallback", null));
        addItem(new WatchUi.MenuItem("Battery, notifications", settingLabel("Extras"), "Extras", null));
    }
}

//! Each press moves the selected setting to its next value.
class SettingsMenuDelegate extends WatchUi.Menu2InputDelegate {

    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as MenuItem) as Void {
        var key = item.getId() as String;
        var count = (SETTING_OPTIONS[key] as Array<String>).size();
        Properties.setValue(key, ((Properties.getValue(key) as Number) + 1) % count);
        item.setSubLabel(settingLabel(key));
    }
}
