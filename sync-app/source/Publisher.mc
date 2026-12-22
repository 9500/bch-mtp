import Toybox.Background;
import Toybox.Communications;
import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

//! Fetching the chain tips and publishing them for the watch face. Shared by
//! the app itself (a sync at once, when the user starts it) and its
//! background timer (a sync every five minutes).
(:background)
module Publisher {

    const TIPS_URL = "https://watch.9500.cash/v1/tips";
    //! Key in the answer => id of the complication that carries it.
    const NETWORKS = {"mainnet" => 0, "chipnet" => 1};
    //! Id of the complication that says when the background timer last ran.
    const TIMER_ID = 2;
    //! Garmin does not allow a shorter interval than five minutes.
    const TIMER_SECONDS = 300;

    //! Starts the five-minute background timer, unless it is already
    //! running: registering again would restart its rhythm.
    function startTimer() as Void {
        if (Background.getTemporalEventRegisteredTime() == null) {
            Background.registerForTemporalEvent(new Time.Duration(TIMER_SECONDS));
        }
    }

    function fetch(callback as Method(code as Number, data as Dictionary or String or Null) as Void) as Void {
        Communications.makeWebRequest(
            TIPS_URL,
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            callback
        );
    }

    //! Publishes each network's tip from the backend's answer, stamped with
    //! the current time. Returns how many it published.
    function publish(code as Number, data as Dictionary or String or Null) as Number {
        var published = 0;
        if (code == 200 && data instanceof Dictionary) {
            var now = Time.now().value();
            var names = NETWORKS.keys();
            for (var i = 0; i < names.size(); i++) {
                var packed = pack(data[names[i]], now);
                if (packed != null) {
                    Complications.updateComplication(NETWORKS[names[i]] as Number, {:value => packed});
                    published++;
                }
            }
        }
        return published;
    }

    //! One network's tip as "syncedAt,height,mtp,t0,...,t10": what the watch
    //! face expects. Null if the answer has no such tip.
    function pack(data as Object?, syncedAt as Number) as String? {
        if (!(data instanceof Dictionary)) {
            return null;
        }
        var height = data["height"];
        var mtp = data["mtp"];
        var times = data["times"];
        if (!(height instanceof Number) || !(mtp instanceof Number) || !(times instanceof Array)) {
            return null;
        }
        var out = syncedAt + "," + height + "," + mtp;
        for (var i = 0; i < times.size(); i++) {
            if (!(times[i] instanceof Number)) {
                return null;
            }
            out += "," + times[i];
        }
        return out;
    }
}

//! The background timer: every five minutes, fetch the tips and publish
//! them, whether or not the app is open. The watch face has a timer of its
//! own with the same limit, and runs it halfway between two runs of this
//! one, so together they bring a fresh tip every two and a half minutes.
(:background)
class TimerSync extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        try {
            // Tells the watch face when this timer runs.
            Complications.updateComplication(Publisher.TIMER_ID, {:value => Time.now().value()});
        } catch (e) {
            // The sync itself is still worth doing.
        }
        Publisher.fetch(method(:onResponse));
    }

    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        Publisher.publish(code, data);
        // The watch face is told of the new values only if this service
        // stays alive for a moment after publishing them: ending right away
        // drops the notice, and the watch face shows the values up to a
        // minute late. One more request, whose answer does not matter,
        // gives it that moment.
        Publisher.fetch(method(:onNoticeSent));
    }

    function onNoticeSent(code as Number, data as Dictionary or String or Null) as Void {
        Background.exit(null);
    }
}
