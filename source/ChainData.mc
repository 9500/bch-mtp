import Toybox.Application;
import Toybox.Lang;

//! The chains the watch face can follow. The values are those of the
//! "Network" setting, and index the per-network tables.
(:background)
module Networks {

    const MAINNET = 0;
    const CHIPNET = 1;
    const COUNT = 2;
    //! What the backend calls them.
    const NAMES = ["mainnet", "chipnet"];

    //! The network picked in the settings.
    function current() as Number {
        return valid(Properties.getValue("Network"));
    }

    //! `value` if it names a network, otherwise mainnet.
    function valid(value as Object?) as Number {
        return (value instanceof Number && value == CHIPNET) ? CHIPNET : MAINNET;
    }
}

//! What the watch knows about a chain, as of its last successful sync.
class ChainState {
    //! Height of the chain tip.
    var height as Number;
    //! Median time past: the median timestamp of the last 11 blocks.
    var mtp as Number;
    //! Timestamps of the last 11 blocks, sorted, earliest first. Blocks need
    //! not be in time order on the chain; the middle one here is the MTP.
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

//! Keeps the last synced state of each network, in memory and across
//! restarts, so switching network shows what was last known about it.
module ChainStore {

    const STORAGE_KEYS = ["chain", "chain-chipnet"];
    //! Timestamp of the Bitcoin genesis block. No block is older, so a sync
    //! result with an earlier block time is not one.
    const EARLIEST_BLOCK_TIME = 1231006505;

    var cached as Array<ChainState?> = [null, null];
    var loaded as Array<Boolean> = [false, false];
    //! Count of the last hand-over taken from storage.
    var takenHandoff as Number? = null;

    //! The last synced state of a network, or null if it has never synced.
    function get(net as Number) as ChainState? {
        if (!loaded[net]) {
            cached[net] = parse(Application.Storage.getValue(STORAGE_KEYS[net]));
            loaded[net] = true;
        }
        return cached[net];
    }

    //! Accepts a sync result. Malformed data, or data older than what is
    //! already held, is ignored, so the previous state stays and simply ages.
    function save(net as Number, data as Dictionary) as Void {
        var state = parse(data);
        var current = get(net);
        if (state != null && (current == null || state.syncedAt > current.syncedAt)) {
            Application.Storage.setValue(STORAGE_KEYS[net], data as Dictionary<String, Number or Array<Number> >);
            cached[net] = state;
        }
    }

    //! Takes a sync result that the background service left in storage and
    //! that has not been taken yet. True if there was one.
    function takeStoredHandoff() as Boolean {
        var count = Application.Storage.getValue(Handoff.COUNT_KEY);
        if (!(count instanceof Number) || count.equals(takenHandoff)) {
            return false;
        }
        takenHandoff = count;
        return takeHandoff(Application.Storage.getValue(Handoff.DATA_KEY));
    }

    //! Accepts a sync result as the background service hands it over (see
    //! Handoff): {"syncedAt" => time, "tips" => {"mainnet" => tip, ...}}.
    //! True if it held a tip. Taking the same one twice does no harm.
    function takeHandoff(data as Object?) as Boolean {
        if (!(data instanceof Dictionary)) {
            return false;
        }
        var syncedAt = data["syncedAt"];
        var tips = data["tips"];
        if (!(syncedAt instanceof Number) || !(tips instanceof Dictionary)) {
            return false;
        }
        var found = false;
        for (var net = 0; net < Networks.COUNT; net++) {
            var tip = tips[Networks.NAMES[net]];
            if (tip instanceof Dictionary) {
                tip.put("syncedAt", syncedAt);
                save(net, tip);
                found = true;
            }
        }
        return found;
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
        // Insertion sort into a copy: the list is short and nearly sorted.
        var sorted = [] as Array<Number>;
        for (var i = 0; i < times.size(); i++) {
            var t = times[i];
            if (!(t instanceof Number) || t < EARLIEST_BLOCK_TIME) {
                return null;
            }
            var at = sorted.size();
            sorted.add(t);
            while (at > 0 && sorted[at - 1] > t) {
                sorted[at] = sorted[at - 1];
                at--;
            }
            sorted[at] = t;
        }
        return new ChainState(height, mtp, sorted, syncedAt);
    }
}
