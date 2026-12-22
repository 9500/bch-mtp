import Toybox.Complications;
import Toybox.Lang;
import Toybox.WatchUi;

//! Picks up the chain tip published by the companion "BCH Sync" app.
//!
//! A watch face may only fetch every five minutes, but an app may fetch at
//! once. The sync app fetches, publishes the result as a complication (the
//! one way Garmin lets an app hand data to a watch face) and exits. The watch
//! face restarts when the app exits, and reads the value here.
class ManualSync {

    //! Must match the complication's long label in the sync app.
    const TIP_LABEL = "BCH chain tip";

    private var _tipId as Complications.Id?;

    //! Subscribes to the sync app's data and reads what is already published.
    function start() as Void {
        Complications.registerComplicationChangeCallback(method(:onChanged));
        var id = findTip();
        _tipId = id;
        if (id != null) {
            try {
                Complications.subscribeToUpdates(id);
                read(id);
            } catch (e) {
                // Sync app removed, or no free subscription: carry on without it.
            }
        }
    }

    //! Leaves the watch face for the sync app. False if it is not installed.
    function launch() as Boolean {
        var id = _tipId;
        if (id == null) {
            return false;
        }
        try {
            Complications.exitTo(id);
            return true;
        } catch (e) {
            return false;
        }
    }

    function onChanged(id as Complications.Id) as Void {
        if (id.equals(_tipId)) {
            try {
                read(id);
            } catch (e) {
                _tipId = null;  // the sync app was uninstalled
            }
        }
    }

    //! The sync app's complication, or null if the app is not installed.
    private function findTip() as Complications.Id? {
        var all = Complications.getComplications();
        var c = all.next();
        while (c != null) {
            if (c.getType() == Complications.COMPLICATION_TYPE_INVALID && TIP_LABEL.equals(c.longLabel)) {
                return c.complicationId;
            }
            c = all.next();
        }
        return null;
    }

    private function read(id as Complications.Id) as Void {
        var value = Complications.getComplication(id).value;
        if (value instanceof String) {
            var data = unpack(value);
            if (data != null) {
                ChainStore.save(data);      // ignored unless newer than what we have
                WatchUi.requestUpdate();
            }
        }
    }

    //! "syncedAt,height,mtp,t0,...,t10" => the same shape the backend sync stores.
    private function unpack(value as String) as Dictionary? {
        var numbers = [] as Array<Number>;
        var rest = value;
        while (true) {
            var comma = rest.find(",");
            var n = ((comma == null) ? rest : rest.substring(0, comma) as String).toNumber();
            if (n == null) {
                return null;
            }
            numbers.add(n);
            if (comma == null) {
                break;
            }
            rest = rest.substring(comma + 1, rest.length()) as String;
        }
        if (numbers.size() < 4) {
            return null;
        }
        return {
            "syncedAt" => numbers[0],
            "height" => numbers[1],
            "mtp" => numbers[2],
            "times" => numbers.slice(3, null)
        };
    }
}
