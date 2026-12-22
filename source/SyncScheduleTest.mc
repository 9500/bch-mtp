import Toybox.Lang;
import Toybox.Test;

// Unit tests, built only with `monkeyc --unit-test` and run with
// `monkeydo bin/bchmtp.prg fenix7 -t`.

//! Without the sync app, the watch face runs as soon as Garmin allows.
(:test)
function testNextRunAlone(logger as Logger) as Boolean {
    Test.assertEqual(SyncSchedule.nextRun(1000, null, null), 1000);    // never ran
    Test.assertEqual(SyncSchedule.nextRun(1000, 900, null), 1200);     // ran 100 s ago
    Test.assertEqual(SyncSchedule.nextRun(1000, 100, null), 1000);     // ran long ago
    return true;
}

//! With the sync app's timer running at 1000, 1300, 1600..., the halfway
//! points are 1150, 1450, 1750...
(:test)
function testNextRunHalfway(logger as Logger) as Boolean {
    Test.assertEqual(SyncSchedule.nextRun(1040, null, 1000), 1150);    // waits for the halfway point
    Test.assertEqual(SyncSchedule.nextRun(1180, null, 1000), 1180);    // just past it: runs at once
    Test.assertEqual(SyncSchedule.nextRun(1250, null, 1000), 1450);    // too far past: waits for the next
    return true;
}

//! From its own run, the next one is five minutes on, still halfway.
(:test)
function testNextRunKeepsRhythm(logger as Logger) as Boolean {
    Test.assertEqual(SyncSchedule.nextRun(1150, 1150, 1000), 1450);
    Test.assertEqual(SyncSchedule.nextRun(1450, 1450, 1300), 1750);
    // A run that started 5 s late stays 5 s late: it cannot be brought forward.
    Test.assertEqual(SyncSchedule.nextRun(1455, 1455, 1300), 1755);
    // One that started 70 s late skips to the following halfway point.
    Test.assertEqual(SyncSchedule.nextRun(1520, 1520, 1300), 2050);
    // The sync app's timer drifting later takes the watch face with it.
    Test.assertEqual(SyncSchedule.nextRun(1450, 1450, 1320), 1770);
    return true;
}
