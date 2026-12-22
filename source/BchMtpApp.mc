import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

(:background)
class BchMtpApp extends Application.AppBase {

    //! Garmin does not allow a shorter interval than five minutes.
    const SYNC_INTERVAL_SECONDS = 300;

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        Background.registerForTemporalEvent(new Time.Duration(SYNC_INTERVAL_SECONDS));
        var view = new BchMtpView();
        return [view, new BchMtpDelegate(view)];
    }

    function getServiceDelegate() as [System.ServiceDelegate] {
        return [new SyncService()];
    }

    //! Called on the watch face side with whatever the sync handed over.
    function onBackgroundData(data as Application.PersistableType) as Void {
        if (data instanceof Dictionary) {
            // The sync says which network it fetched: the setting may have
            // changed while it was running.
            ChainStore.save(Networks.valid(data["net"]), data);
            WatchUi.requestUpdate();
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
