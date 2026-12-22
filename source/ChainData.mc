import Toybox.Application;
import Toybox.Lang;

//! What the watch knows about the chain, as of its last successful sync.
class ChainState {
    //! Height of the chain tip.
    var height as Number;
    //! Median time past: the median timestamp of the last 11 blocks.
    var mtp as Number;
    //! Timestamps of the last 11 blocks, oldest first.
    var blockTimes as Array<Number>;
    //! Unix time, by the watch's clock, of the sync that fetched this.
    var syncedAt as Number;

    function initialize(height as Number, mtp as Number, blockTimes as Array<Number>, syncedAt as Number) {
        self.height = height;
        self.mtp = mtp;
        self.blockTimes = blockTimes;
        self.syncedAt = syncedAt;
    }
}

//! Keeps the last synced chain state, in memory and across restarts.
module ChainStore {

    const STORAGE_KEY = "chain";

    var cached as ChainState? = null;
    var loaded as Boolean = false;

    //! The last synced state, or null if the watch has never synced.
    function get() as ChainState? {
        if (!loaded) {
            cached = parse(Application.Storage.getValue(STORAGE_KEY));
            loaded = true;
        }
        return cached;
    }

    //! Accepts a sync result. Malformed data, or data older than what is
    //! already held, is ignored, so the previous state stays and simply ages.
    function save(data as Dictionary) as Void {
        var state = parse(data);
        var current = get();
        if (state != null && (current == null || state.syncedAt > current.syncedAt)) {
            Application.Storage.setValue(STORAGE_KEY, data as Dictionary<String, Number or Array<Number> >);
            cached = state;
        }
    }

    function parse(data as Object?) as ChainState? {
        if (!(data instanceof Dictionary)) {
            return null;
        }
        var height = data["height"];
        var mtp = data["mtp"];
        var times = data["times"];
        var syncedAt = data["syncedAt"];
        if (!(height instanceof Number) || !(mtp instanceof Number) || !(syncedAt instanceof Number) || !(times instanceof Array)) {
            return null;
        }
        for (var i = 0; i < times.size(); i++) {
            if (!(times[i] instanceof Number)) {
                return null;
            }
        }
        return new ChainState(height, mtp, times as Array<Number>, syncedAt);
    }
}
