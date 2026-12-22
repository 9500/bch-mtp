import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.Time;

//! When the watch face's background sync runs next.
//!
//! Garmin does not let an app run its background timer more often than every
//! five minutes. The sync app has a timer of its own with the same limit, so
//! the watch face runs halfway between two runs of that one: together they
//! bring a fresh tip every two and a half minutes. Without the sync app the
//! watch face just runs every five minutes.
(:background)
module SyncSchedule {

    //! Garmin's minimum between two runs, in seconds.
    const PERIOD = 300;
    //! How far past the halfway point a run may be and still count as on
    //! time. A run can only be put off, never brought forward, so one that
    //! is later than this waits for the next halfway point instead.
    const SLACK = 30;
    //! A one-time registration this long overdue will not run any more.
    const MISSED = 60;
    //! Storage key: Unix time of the sync app's last timer run.
    const PARTNER_KEY = "syncAppTimer";

    //! Registers the next run. `runningNow` is true when called from the
    //! timer's own background run.
    function arm(runningNow as Boolean) as Void {
        var now = Time.now().value();
        var lastRun = Background.getLastTemporalEventTime();
        var last = (lastRun != null) ? lastRun.value() : null;
        if (runningNow && (last == null || last > now || now - last > MISSED)) {
            last = now;     // the time of this run is not reported
        }
        try {
            Background.registerForTemporalEvent(new Time.Moment(nextRun(now, last, partner(now))));
        } catch (e) {
            // Refused as too soon: let Garmin pick the earliest time itself.
            Background.registerForTemporalEvent(new Time.Duration(PERIOD));
        }
    }

    //! Registers the next run if none is pending. Each run registers the
    //! next one, so a single run that never happens would end the syncing.
    function armIfMissed() as Void {
        var registered = Background.getTemporalEventRegisteredTime();
        if (registered == null
                || (registered instanceof Time.Moment && registered.value() < Time.now().value() - MISSED)) {
            arm(false);
        }
    }

    //! Notes when the sync app's timer last ran.
    function setPartner(ranAt as Number) as Void {
        Application.Storage.setValue(PARTNER_KEY, ranAt);
    }

    //! When the sync app's timer last ran, or null if it does not seem to be
    //! running.
    function partner(now as Number) as Number? {
        var ranAt = Application.Storage.getValue(PARTNER_KEY);
        if (ranAt instanceof Number && ranAt <= now && now - ranAt < 3 * PERIOD) {
            return ranAt;
        }
        return null;
    }

    //! The time of the next run: the earliest moment Garmin allows or, when
    //! the sync app's timer is running, the first halfway point between two
    //! of its runs that is not more than SLACK before that moment.
    function nextRun(now as Number, last as Number?, partner as Number?) as Number {
        var earliest = now;
        if (last != null && last + PERIOD > now) {
            earliest = last + PERIOD;
        }
        if (partner == null) {
            return earliest;
        }
        var halfway = partner + PERIOD / 2;
        var behind = earliest - SLACK - halfway;
        if (behind > 0) {
            halfway += ((behind + PERIOD - 1) / PERIOD) * PERIOD;
        }
        return (halfway > earliest) ? halfway : earliest;
    }
}
