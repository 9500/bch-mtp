import Toybox.Application;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

//! Runs in the background, where a watch face is allowed to talk to the
//! phone. It is woken in two ways:
//!
//! - by its timer (see SyncSchedule), to fetch the tips from the backend;
//! - by a message from the phone app, which carries the tips itself and
//!   arrives seconds after a new block.
(:background)
class SyncService extends System.ServiceDelegate {

    const TIPS_URL = "https://watch.9500.cash/v1/tips";

    //! The latest of the phone messages taken in this run.
    private var _newest as Object? = null;

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        // First of all, so the next run is set even if this one is cut short.
        SyncSchedule.arm(true);
        Communications.makeWebRequest(
            TIPS_URL,
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onResponse)
        );
    }

    //! Hands a successful answer to the watch face, stamped with the time it
    //! was fetched. A failure hands over nothing, so the old data just ages.
    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        if (code == 200 && data instanceof Dictionary) {
            Handoff.give(Time.now().value(), data);
        } else {
            Background.exit(null);
        }
    }

    //! A message from the phone app: {"t" => when it was sent, "tips" => the
    //! same thing the backend answers}.
    function onPhoneAppMessage(msg as Communications.PhoneAppMessage) as Void {
        _newest = msg.data;
        // The watch keeps the messages it could not deliver, for instance
        // while another watch face was on, and wakes this service once per
        // message, oldest first. Take all that are waiting and keep the
        // latest, so the watch face is not left that many blocks behind.
        try {
            if (Communications has :registerForPhoneAppMessages) {
                // Called at once for each waiting message.
                Communications.registerForPhoneAppMessages(method(:onWaitingMessage));
            }
        } catch (e) {
            // Carry on with the one message.
        }
        SyncSchedule.armIfMissed();

        var data = _newest;
        if (data instanceof Dictionary) {
            var sentAt = data["t"];
            var tips = data["tips"];
            if (sentAt instanceof Number && tips instanceof Dictionary) {
                // Never later than the watch's own clock, so the data cannot
                // look fresher than it is.
                var now = Time.now().value();
                Handoff.give((sentAt < now) ? sentAt : now, tips);
                return;
            }
        }
        Background.exit(null);
    }

    function onWaitingMessage(msg as Communications.PhoneAppMessage) as Void {
        if (sentAt(msg.data) > sentAt(_newest)) {
            _newest = msg.data;
        }
    }

    //! When a phone message was sent, or 0 if it is not one of ours.
    private function sentAt(data as Object?) as Number {
        if (data instanceof Dictionary) {
            var t = data["t"];
            if (t instanceof Number) {
                return t;
            }
        }
        return 0;
    }
}

//! Passes a sync result from the background service to the watch face.
//!
//! It goes both through Garmin's own hand-over (Background.exit, which
//! reaches the watch face at once) and through storage, which the watch face
//! checks as it draws (see ChainStore): after a watch restart Garmin's
//! hand-over has been seen to stay silent for a quarter of an hour while the
//! service kept running.
(:background)
module Handoff {

    const DATA_KEY = "handoff";
    //! Counts the hand-overs, so the watch face can tell a new one from the
    //! one it has already taken without reading the data itself.
    const COUNT_KEY = "handoffCount";

    //! Called by the background service, which ends here. `tips` is the
    //! backend's answer: {"mainnet" => tip, "chipnet" => tip}.
    function give(syncedAt as Number, tips as Dictionary) as Void {
        var data = {"syncedAt" => syncedAt, "tips" => tips};
        try {
            var count = Application.Storage.getValue(COUNT_KEY);
            Application.Storage.setValue(DATA_KEY, data as Dictionary<String, Number or Dictionary>);
            Application.Storage.setValue(COUNT_KEY, (count instanceof Number) ? count + 1 : 1);
        } catch (e) {
            // Garmin's hand-over alone.
        }
        Background.exit(data as Dictionary<String, Number or Dictionary>);
    }
}
