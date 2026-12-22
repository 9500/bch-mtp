import Toybox.Complications;
import Toybox.Lang;
import Toybox.WatchUi;

//! Picks up the chain tips published by the companion "BCH Sync" app.
//!
//! The sync app fetches the tips and publishes them as complications (the
//! one way Garmin lets an app hand data to a watch face), one per network.
//! It does so every five minutes from a background timer of its own, and at
//! once when the user opens it: a watch face may only fetch every five
//! minutes, but an app may fetch whenever it likes.
//!
//! It also publishes when its timer last ran. The watch face times its own
//! fetch by that (see SyncSchedule).
class SyncAppLink {

    //! Indexed by network. Must match the complications' long labels in the
    //! sync app.
    const TIP_LABELS = ["BCH chain tip", "BCH chipnet tip"];

    //! Must match the long label of the sync app's timer complication.
    const TIMER_LABEL = "BCH sync timer";

    private var _tipIds as Array<Complications.Id?> = [null, null];
    private var _timerId as Complications.Id? = null;
    //! The value last read for each network, so it is unpacked only once.
    private var _seen as Array<String?> = [null, null];
    //! The timer run last read, so it is stored only once.
    private var _timerRanAt as Number = 0;

    //! Subscribes to the sync app's data and reads what is already published.
    function start() as Void {
        Complications.registerComplicationChangeCallback(method(:onChanged));
        findComplications();
        for (var net = 0; net < Networks.COUNT; net++) {
            subscribe(_tipIds[net]);
        }
        subscribe(_timerId);
        refresh();
    }

    //! Reads everything the sync app has published. The watch face also
    //! calls this now and then: a change is not always announced.
    function refresh() as Void {
        for (var net = 0; net < Networks.COUNT; net++) {
            var id = _tipIds[net];
            if (id != null) {
                try {
                    read(net, id);
                } catch (e) {
                    _tipIds[net] = null;    // the sync app was uninstalled
                }
            }
        }
        var timerId = _timerId;
        if (timerId != null) {
            try {
                readTimer(timerId);
            } catch (e) {
                _timerId = null;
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

    //! One of the sync app's values changed. It publishes them together,
    //! so read them all.
    function onChanged(id as Complications.Id) as Void {
        var ours = id.equals(_timerId);
        for (var net = 0; net < Networks.COUNT; net++) {
            ours = ours || id.equals(_tipIds[net]);
        }
        if (ours) {
            refresh();
        }
    }

    private function subscribe(id as Complications.Id?) as Void {
        if (id != null) {
            try {
                Complications.subscribeToUpdates(id);
            } catch (e) {
                // No free subscription: refresh() still reads the value.
            }
        }
    }

    //! Looks up the sync app's complications. They stay null if the app is
    //! not installed.
    private function findComplications() as Void {
        var all = Complications.getComplications();
        var c = all.next();
        while (c != null) {
            if (c.getType() == Complications.COMPLICATION_TYPE_INVALID) {
                for (var net = 0; net < Networks.COUNT; net++) {
                    if (TIP_LABELS[net].equals(c.longLabel)) {
                        _tipIds[net] = c.complicationId;
                    }
                }
                if (TIMER_LABEL.equals(c.longLabel)) {
                    _timerId = c.complicationId;
                }
            }
            c = all.next();
        }
    }

    private function read(net as Number, id as Complications.Id) as Void {
        var value = Complications.getComplication(id).value;
        if (value instanceof String && !value.equals(_seen[net])) {
            _seen[net] = value;
            var data = unpack(value);
            if (data != null) {
                ChainStore.save(net, data);     // ignored unless newer than what we have
                WatchUi.requestUpdate();
            }
        }
    }

    private function readTimer(id as Complications.Id) as Void {
        var ranAt = Complications.getComplication(id).value;
        if (ranAt instanceof Number && ranAt != _timerRanAt) {
            _timerRanAt = ranAt;
            SyncSchedule.setPartner(ranAt);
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
