import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

//! Runs in the background every five minutes, the shortest interval Garmin
//! allows, and fetches the tip of the chosen network from the backend
//! through the phone.
(:background)
class SyncService extends System.ServiceDelegate {

    //! Indexed by network.
    const TIP_URLS = [
        "https://watch.9500.cash/v1/tip",
        "https://watch.9500.cash/v1/chipnet/tip"
    ];

    private var _net as Number = Networks.MAINNET;

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        _net = Networks.current();
        Communications.makeWebRequest(
            TIP_URLS[_net],
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onResponse)
        );
    }

    //! Hands a successful answer to the watch face, stamped with the time it
    //! was fetched and the network it is for. A failure hands over nothing,
    //! so the old data just ages.
    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        if (code == 200 && data instanceof Dictionary) {
            data.put("syncedAt", Time.now().value());
            data.put("net", _net);
            Background.exit(data as Dictionary<String, Number or Array<Number> >);
        } else {
            Background.exit(null);
        }
    }
}
