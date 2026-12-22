import Toybox.Application;
import Toybox.Communications;
import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

//! One-shot sync: fetch the chain tips, publish them for the watch face, exit.
//! A watch face may only fetch every five minutes; an app may fetch at once.
//!
//! The app cannot see which network the watch face is set to, so it fetches
//! every network the backend follows, in one request, and publishes each as
//! its own complication. The watch face shows the one it is set to.
class BchSyncApp extends Application.AppBase {

    const TIPS_URL = "https://watch.9500.cash/v1/tips";
    //! Key in the answer => id of the complication that carries it.
    const NETWORKS = {"mainnet" => 0, "chipnet" => 1};
    //! Give up if the phone has not answered by then.
    const TIMEOUT_MS = 15000;
    //! How long a failure message stays up before returning to the watch face.
    const FAILURE_SHOWN_MS = 2500;

    private var _view as BchSyncView?;
    private var _timer as Timer.Timer?;
    private var _done as Boolean = false;

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        var view = new BchSyncView();
        _view = view;

        var timer = new Timer.Timer();
        timer.start(method(:onTimeout), TIMEOUT_MS, false);
        _timer = timer;

        Communications.makeWebRequest(
            TIPS_URL,
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onResponse)
        );
        return [view];
    }

    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        if (_done) {
            return;
        }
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
        if (published == 0) {
            fail("SYNC FAILED (" + code + ")");
            return;
        }
        _done = true;
        System.exit();
    }

    function onTimeout() as Void {
        if (!_done) {
            fail("SYNC TIMED OUT");
        }
    }

    function exitApp() as Void {
        System.exit();
    }

    //! One network's tip as "syncedAt,height,mtp,t0,...,t10": what the watch
    //! face expects. Null if the answer has no such tip.
    private function pack(data as Object?, syncedAt as Number) as String? {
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

    private function fail(message as String) as Void {
        _done = true;
        if (_view != null) {
            _view.message = message;
            WatchUi.requestUpdate();
        }
        if (_timer != null) {
            _timer.stop();
            _timer.start(method(:exitApp), FAILURE_SHOWN_MS, false);
        }
    }
}
