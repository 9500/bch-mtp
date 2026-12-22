import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

(:background)
class BchMtpApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        // The view comes first: it reads the sync app's timer, which the
        // schedule goes by.
        var view = new BchMtpView();
        SyncSchedule.arm(false);
        listenForPhone();
        return [view, new BchMtpDelegate(view)];
    }

    function getServiceDelegate() as [System.ServiceDelegate] {
        return [new SyncService()];
    }

    //! Called on the watch face side with whatever the sync handed over.
    function onBackgroundData(data as Application.PersistableType) as Void {
        if (ChainStore.takeHandoff(data)) {
            WatchUi.requestUpdate();
        }
    }

    //! Asks to be woken by messages from the phone app. Done afresh on every
    //! start: installing a new build drops the registration, and registering
    //! over an old one has been seen to do nothing.
    private function listenForPhone() as Void {
        try {
            if (Background has :registerForPhoneAppMessageEvent) {
                Background.deletePhoneAppMessageEvent();
                Background.registerForPhoneAppMessageEvent();
            }
        } catch (e) {
            // The timer still syncs.
        }
    }

    //! On-watch settings, reached from the watch face's Customize menu.
    function getSettingsView() as [Views] or [Views, InputDelegates] or Null {
        return [new SettingsMenu(), new SettingsMenuDelegate()];
    }

    function onSettingsChanged() as Void {
        WatchUi.requestUpdate();
    }
}
