import Toybox.Complications;
import Toybox.Lang;
import Toybox.WatchUi;

//! Picks up the chain tips published by the companion "BCH Sync" app.
//!
//! A watch face may only fetch every five minutes, but an app may fetch at
//! once. The sync app fetches, publishes the result as complications (the
//! one way Garmin lets an app hand data to a watch face), one per network,
//! and exits. The watch face restarts when the app exits, and reads the
//! values here.
class ManualSync {

    //! Indexed by network. Must match the complications' long labels in the
    //! sync app.
    const TIP_LABELS = ["BCH chain tip", "BCH chipnet tip"];

    private var _tipIds as Array<Complications.Id?> = [null, null];

    //! Subscribes to the sync app's data and reads what is already published.
    function start() as Void {
        Complications.registerComplicationChangeCallback(method(:onChanged));
        findTips();
        for (var net = 0; net < Networks.COUNT; net++) {
            var id = _tipIds[net];
            if (id != null) {
                try {
                    Complications.subscribeToUpdates(id);
                    read(net, id);
                } catch (e) {
                    // Sync app removed, or no free subscription: carry on without it.
                }
            }
        }
    }

    //! Leaves the watch face for the sync app. False if it is not installed.
    function launch() as Boolean {
        for (var net = 0; net < Networks.COUNT; net++) {
            var id = _tipIds[net];
            if (id != null) {
                try {
                    Complications.exitTo(id);
                    return true;
                } catch (e) {
                    // Try the other one.
                }
            }
        }
        return false;
    }

    function onChanged(id as Complications.Id) as Void {
        for (var net = 0; net < Networks.COUNT; net++) {
            if (id.equals(_tipIds[net])) {
                try {
                    read(net, id);
                } catch (e) {
                    _tipIds[net] = null;    // the sync app was uninstalled
                }
            }
        }
    }

    //! Looks up the sync app's complications. They stay null if the app is
    //! not installed.
    private function findTips() as Void {
        var all = Complications.getComplications();
        var c = all.next();
        while (c != null) {
            if (c.getType() == Complications.COMPLICATION_TYPE_INVALID) {
                for (var net = 0; net < Networks.COUNT; net++) {
                    if (TIP_LABELS[net].equals(c.longLabel)) {
                        _tipIds[net] = c.complicationId;
                    }
                }
            }
            c = all.next();
        }
    }

    private function read(net as Number, id as Complications.Id) as Void {
        var value = Complications.getComplication(id).value;
        if (value instanceof String) {
            var data = unpack(value);
            if (data != null) {
                ChainStore.save(net, data);     // ignored unless newer than what we have
                WatchUi.requestUpdate();
            }
        }
    }

    //! "syncedAt,height,mtp,t0,...,t10" => the same shape the backend sync
    //! stores.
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
