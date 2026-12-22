import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

//! Runs in the background every five minutes, the shortest interval Garmin
//! allows, and fetches the chain tip from the backend through the phone.
(:background)
class SyncService extends System.ServiceDelegate {

    const TIP_URL = "https://watch.9500.cash/v1/tip";

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        Communications.makeWebRequest(
            TIP_URL,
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
            data.put("syncedAt", Time.now().value());
            Background.exit(data as Dictionary<String, Number or Array<Number> >);
        } else {
            Background.exit(null);
        }
    }
}
