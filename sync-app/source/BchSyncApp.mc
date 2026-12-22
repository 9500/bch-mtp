import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

//! Keeps the watch face supplied with chain tips, in two ways.
//!
//! Opened by the user, it is a one-shot sync: fetch the tips, publish them
//! for the watch face, exit. A watch face may only fetch every five minutes;
//! an app may fetch at once.
//!
//! It also has a background timer (see TimerSync) that does the same every
//! five minutes without being opened.
//!
//! The app cannot see which network the watch face is set to, so it fetches
//! every network the backend follows, in one request, and publishes each as
//! its own complication. The watch face shows the one it is set to.
(:background)
class BchSyncApp extends Application.AppBase {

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

        Publisher.startTimer();
        Publisher.fetch(method(:onResponse));
        return [view];
    }

    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        if (_done) {
            return;
        }
        var published = Publisher.publish(code, data);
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

    function getServiceDelegate() as [System.ServiceDelegate] {
        return [new TimerSync()];
    }

    //! Called in the background when the app is installed or updated: starts
    //! the timer without the app having to be opened first.
    function onAppInstall() as Void {
        Publisher.startTimer();
    }

    function onAppUpdate() as Void {
        Publisher.startTimer();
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
