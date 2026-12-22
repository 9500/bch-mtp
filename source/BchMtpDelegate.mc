import Toybox.Lang;
import Toybox.WatchUi;

//! Touch and hold on the watch face runs the "BCH Sync" app, if installed.
//! Launched this way, the app is expected to return here when it exits,
//! instead of to the activity list.
class BchMtpDelegate extends WatchUi.WatchFaceDelegate {

    private var _view as BchMtpView;

    function initialize(view as BchMtpView) {
        WatchFaceDelegate.initialize();
        _view = view;
    }

    function onPress(clickEvent as ClickEvent) as Boolean {
        return _view.launchSync();
    }
}
