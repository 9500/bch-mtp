import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

//! Draws the watch face. Positions are tuned for the 260 x 260 fenix 7 screen.
class BchMtpView extends WatchUi.WatchFace {

    // The fenix 7 screen shows 64 colours: each channel is 00, 55, AA or FF.
    private const C_BG = 0x000000;
    private const C_FG = 0xFFFFFF;
    private const C_DIM = 0xAAAAAA;
    private const C_FAINT = 0x555555;
    private const C_BCH = 0x00FFAA;     // nearest bright match to Bitcoin Cash green
    private const C_CHIPNET = 0x55AAFF; // the accent turns blue on the test network
    private const C_WARN = 0xFFAA00;
    private const C_BAD = 0xFF5500;

    //! Minutes without a sync before the data is flagged, then replaced.
    private const STALE_MIN = 10;
    private const OFFLINE_MIN = 30;

    private const SYNC_OK = 0;
    private const SYNC_STALE = 1;
    private const SYNC_DOWN = 2;

    //! Half the width of the block ruler, and the least distance between two
    //! of its ticks, in pixels.
    private const RULER_HALF = 90;
    private const TICK_GAP = 4;

    //! Seconds between two looks at the syncing (see checkSync).
    private const SYNC_CHECK_SECONDS = 20;

    private var _cx as Number = 130;
    //! Network tag and accent colour: "BCH" in green, or "CHIPNET" in blue.
    private var _tag as String = "BCH";
    private var _accent as Number = C_BCH;
    private var _syncApp as SyncAppLink = new SyncAppLink();
    private var _syncCheckedAt as Number = 0;

    function initialize() {
        WatchFace.initialize();
        _syncApp.start();
    }

    //! Runs the sync app. False if it is not installed.
    function launchSync() as Boolean {
        return _syncApp.launch();
    }

    function onUpdate(dc as Dc) as Void {
        _cx = dc.getWidth() / 2;
        dc.setColor(C_FG, C_BG);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }

        var now = Time.now().value();
        if (now - _syncCheckedAt >= SYNC_CHECK_SECONDS || now < _syncCheckedAt) {
            _syncCheckedAt = now;
            checkSync();
        }
        var net = Networks.current();
        var state = ChainStore.get(net);
        _tag = (net == Networks.CHIPNET) ? "CHIPNET" : "BCH";
        _accent = (net == Networks.CHIPNET) ? C_CHIPNET : C_BCH;
        var heightIsMain = setting("MainValue") == 1;

        if (state == null) {
            drawClockFallback(dc, null, 0, heightIsMain);
            return;
        }
        var ageMin = (now - state.syncedAt) / 60;
        if (ageMin < 0) {
            ageMin = 0;     // the watch clock was set back since the sync
        }

        if (ageMin < OFFLINE_MIN) {
            drawChainFace(dc, now, state, ageMin, heightIsMain);
        } else if (setting("OfflineFallback") == 1) {
            drawUnixFallback(dc, now, state, ageMin);
        } else {
            drawClockFallback(dc, state, ageMin, heightIsMain);
        }
    }

    //! Looks after the syncing from the watch face's side: takes what the
    //! background service or the sync app has brought without announcing
    //! it, and sets the next background run again if it went missing.
    private function checkSync() as Void {
        try {
            ChainStore.takeStoredHandoff();
            _syncApp.refresh();
            SyncSchedule.armIfMissed();
        } catch (e) {
            // Drawing the face matters more.
        }
    }

    // ---- The three faces ---------------------------------------------------

    //! Normal face: chain value is the hero, clock is small on top.
    private function drawChainFace(dc as Dc, now as Number, state as ChainState, ageMin as Number, heightIsMain as Boolean) as Void {
        var stale = ageMin >= STALE_MIN;
        var heroColor = stale ? C_DIM : C_FG;

        drawText(dc, _cx, 38, Graphics.FONT_XTINY, dateString(), C_DIM, Graphics.TEXT_JUSTIFY_CENTER);
        drawText(dc, _cx, 63, Graphics.FONT_LARGE, clockString(), C_FG, Graphics.TEXT_JUSTIFY_CENTER);

        if (heightIsMain) {
            drawLabel(dc, 98, " BLOCK HEIGHT");
            drawGrouped(dc, 130, Graphics.FONT_NUMBER_MEDIUM, state.height.toString(), 8, heroColor);
        } else {
            drawLabel(dc, 98, " MTP " + utcString(state.mtp));
            drawGrouped(dc, 130, Graphics.FONT_NUMBER_MILD, state.mtp.toString(), 4, heroColor);
        }

        drawBlockStrip(dc, 168, now, state);

        if (heightIsMain) {
            drawPair(dc, 190, "MTP", grouped(state.mtp, " "), heroColor);
        } else {
            drawPair(dc, 190, "BLOCK", grouped(state.height, ","), heroColor);
        }

        drawSyncStatus(dc, 217, ageMin, stale ? SYNC_STALE : SYNC_OK);
    }

    //! Fallback A: the clock becomes the hero, the last known value is demoted.
    //! Also shown, without a value, until the first sync arrives.
    private function drawClockFallback(dc as Dc, state as ChainState?, ageMin as Number, heightIsMain as Boolean) as Void {
        drawText(dc, _cx, 42, Graphics.FONT_XTINY, dateString(), C_DIM, Graphics.TEXT_JUSTIFY_CENTER);
        drawText(dc, _cx, 92, Graphics.FONT_NUMBER_THAI_HOT, clockString(), C_FG, Graphics.TEXT_JUSTIFY_CENTER);

        dc.setColor(C_FAINT, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(_cx - 70, 138, _cx + 70, 138);

        if (state == null) {
            drawLabel(dc, 162, " WAITING FOR FIRST SYNC");
            return;
        }
        if (heightIsMain) {
            drawLabel(dc, 155, " LAST KNOWN BLOCK");
            drawGrouped(dc, 180, Graphics.FONT_MEDIUM, state.height.toString(), 5, C_DIM);
        } else {
            drawLabel(dc, 155, " LAST KNOWN MTP");
            drawGrouped(dc, 180, Graphics.FONT_MEDIUM, state.mtp.toString(), 5, C_DIM);
        }

        drawSyncStatus(dc, 210, ageMin, SYNC_DOWN);
    }

    //! Fallback B: same layout, but the hero is the watch's own Unix time.
    private function drawUnixFallback(dc as Dc, now as Number, state as ChainState, ageMin as Number) as Void {
        drawText(dc, _cx, 38, Graphics.FONT_XTINY, dateString(), C_DIM, Graphics.TEXT_JUSTIFY_CENTER);
        drawText(dc, _cx, 63, Graphics.FONT_LARGE, clockString(), C_FG, Graphics.TEXT_JUSTIFY_CENTER);

        drawText(dc, _cx, 98, Graphics.FONT_XTINY, "UNIX TIME, NOT CHAIN TIME", C_WARN, Graphics.TEXT_JUSTIFY_CENTER);
        drawGrouped(dc, 130, Graphics.FONT_NUMBER_MILD, now.toString(), 4, C_FG);

        drawLabel(dc, 165, " LAST KNOWN MTP");
        drawGrouped(dc, 187, Graphics.FONT_TINY, state.mtp.toString(), 4, C_DIM);

        drawSyncStatus(dc, 217, ageMin, SYNC_DOWN);
    }

    // ---- Pieces -------------------------------------------------------------

    //! The last 11 blocks on a time ruler, by timestamp. The median block,
    //! whose timestamp is the MTP, is the tall coloured tick, always in the
    //! middle, with the five earlier blocks on its left and the five later
    //! ones on its right.
    //!
    //! The right half runs from the MTP to "now", so the latest block touches
    //! the end only when it has just arrived. The left half has the same
    //! scale whenever the earlier blocks fit in it. When they do not, it is
    //! compressed, in steps of 1.5x, 2x, 3x, 4x and so on, so the earliest
    //! block lands in the outer part of the half, not always on its end.
    //!
    //! The dotted stretch is the time since the last sync, which is unknown.
    private function drawBlockStrip(dc as Dc, baseY as Number, now as Number, state as ChainState) as Void {
        var times = state.blockTimes;
        var n = times.size();
        if (n == 0) {
            return;
        }
        var mid = n / 2;
        var median = times[mid];
        var xMin = _cx - RULER_HALF;
        var xNow = _cx + RULER_HALF;

        // Block timestamps can run ahead of the watch clock.
        var rightSpan = ((times[n - 1] > now) ? times[n - 1] : now) - median;
        if (rightSpan < 1) {
            rightSpan = 1;
        }
        // The left half covers rightSpan * step / 2 seconds.
        var leftSpan = median - times[0];
        var step = 2;
        while (leftSpan.toLong() * 2 > rightSpan.toLong() * step) {
            step = ((step & (step - 1)) == 0) ? step * 3 / 2 : step * 4 / 3;
        }

        var xSync = _cx + rulerOffset(state.syncedAt - median, rightSpan, 1);
        dc.setColor(C_FAINT, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(xMin, baseY, xSync - xMin, 1);
        for (var x = xSync + 2; x < xNow - 2; x += 4) {
            dc.fillRectangle(x, baseY, 2, 1);
        }

        // From the median outwards, keeping the ticks apart and on the ruler.
        dc.setColor(C_DIM, Graphics.COLOR_TRANSPARENT);
        var x = _cx;
        for (var i = mid - 1; i >= 0; i--) {
            var wanted = _cx - rulerOffset((median - times[i]) * 2, rightSpan, step);
            x = (wanted < x - TICK_GAP) ? wanted : x - TICK_GAP;
            if (x < xMin + i * TICK_GAP) {
                x = xMin + i * TICK_GAP;
            }
            dc.fillRectangle(x - 1, baseY - 7, 2, 8);
        }
        x = _cx;
        for (var i = mid + 1; i < n; i++) {
            var wanted = _cx + rulerOffset(times[i] - median, rightSpan, 1);
            x = (wanted > x + TICK_GAP) ? wanted : x + TICK_GAP;
            if (x > xNow - (n - 1 - i) * TICK_GAP) {
                x = xNow - (n - 1 - i) * TICK_GAP;
            }
            dc.fillRectangle(x - 1, baseY - 7, 2, 8);
        }

        dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(_cx - 1, baseY - 13, 3, 14);

        // "Now" marker.
        dc.setColor(C_FG, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[xNow - 4, baseY - 12], [xNow + 4, baseY - 12], [xNow, baseY - 5]]);
        dc.fillRectangle(xNow, baseY - 5, 1, 6);
    }

    //! Pixels from the middle of the ruler for `seconds`, on a half that
    //! covers `span * scale` seconds. Never beyond the end of the half.
    private function rulerOffset(seconds as Number, span as Number, scale as Number) as Number {
        if (seconds <= 0) {
            return 0;
        }
        var offset = seconds.toLong() * RULER_HALF / (span.toLong() * scale);
        return (offset > RULER_HALF) ? RULER_HALF : offset.toNumber();
    }

    //! Sync indicator: quiet when fine, amber when stale, orange when down.
    private function drawSyncStatus(dc as Dc, cy as Number, ageMin as Number, level as Number) as Void {
        var label;
        var color;
        if (level == SYNC_OK) {
            color = C_DIM;
            label = (ageMin < 1) ? "SYNCED JUST NOW" : ("SYNCED " + ageMin + " MIN AGO");
        } else if (level == SYNC_STALE) {
            color = C_WARN;
            label = "STALE " + ageString(ageMin);
        } else {
            color = C_BAD;
            label = "NO SYNC " + ageString(ageMin);
        }

        var font = Graphics.FONT_XTINY;
        var iconW = 11;
        var gap = 6;
        var x = _cx - (iconW + gap + dc.getTextWidthInPixels(label, font)) / 2;
        var ix = x + iconW / 2;

        if (level == SYNC_OK) {
            dc.setColor(_accent, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(ix, cy, 3);
        } else if (level == SYNC_STALE) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon([[ix, cy - 6], [ix + 6, cy + 5], [ix - 6, cy + 5]]);
        } else {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawCircle(ix, cy, 5);
            dc.drawLine(ix - 4, cy + 4, ix + 4, cy - 4);
            dc.setPenWidth(1);
        }
        drawText(dc, x + iconW + gap, cy, font, label, color, Graphics.TEXT_JUSTIFY_LEFT);
    }

    //! The network tag in its colour followed by a grey caption, centred as
    //! one line.
    private function drawLabel(dc as Dc, cy as Number, caption as String) as Void {
        var font = Graphics.FONT_XTINY;
        var tag = _tag;
        var tagW = dc.getTextWidthInPixels(tag, font);
        var x = _cx - (tagW + dc.getTextWidthInPixels(caption, font)) / 2;
        drawText(dc, x, cy, font, tag, _accent, Graphics.TEXT_JUSTIFY_LEFT);
        drawText(dc, x + tagW, cy, font, caption, C_DIM, Graphics.TEXT_JUSTIFY_LEFT);
    }

    //! Small grey caption with a brighter value beside it, centred as one line.
    private function drawPair(dc as Dc, cy as Number, caption as String, value as String, valueColor as Number) as Void {
        var capFont = Graphics.FONT_XTINY;
        var valFont = Graphics.FONT_TINY;
        var gap = 7;
        var capW = dc.getTextWidthInPixels(caption, capFont);
        var x = _cx - (capW + gap + dc.getTextWidthInPixels(value, valFont)) / 2;
        drawText(dc, x, cy + 2, capFont, caption, C_DIM, Graphics.TEXT_JUSTIFY_LEFT);
        drawText(dc, x + capW + gap, cy, valFont, value, valueColor, Graphics.TEXT_JUSTIFY_LEFT);
    }

    //! Digits in groups of three with a small gap, centred on the screen.
    //! Digits are the same width in every system font, so nothing shifts
    //! when the value changes.
    private function drawGrouped(dc as Dc, cy as Number, font as FontDefinition, digits as String, gap as Number, color as Number) as Void {
        var digitW = dc.getTextWidthInPixels("0", font);
        var n = digits.length();
        var groups = (n + 2) / 3;
        var x = _cx - (n * digitW + (groups - 1) * gap) / 2;
        var pos = 0;
        var len = n - (groups - 1) * 3;
        while (pos < n) {
            drawText(dc, x, cy, font, digits.substring(pos, pos + len) as String, color, Graphics.TEXT_JUSTIFY_LEFT);
            x += len * digitW + gap;
            pos += len;
            len = 3;
        }
    }

    private function drawText(dc as Dc, x as Number, cy as Number, font as FontDefinition, text as String, color as Number, justify as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, cy, font, text, justify | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ---- Formatting ---------------------------------------------------------

    private function clockString() as String {
        var t = System.getClockTime();
        if (System.getDeviceSettings().is24Hour) {
            return t.hour.format("%02d") + ":" + t.min.format("%02d");
        }
        var h = t.hour % 12;
        return ((h == 0) ? 12 : h).format("%d") + ":" + t.min.format("%02d");
    }

    private function dateString() as String {
        var d = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        return (d.day_of_week as String).toUpper() + " " + d.day + " " + (d.month as String).toUpper();
    }

    private function utcString(unixTime as Number) as String {
        var u = Gregorian.utcInfo(new Time.Moment(unixTime), Time.FORMAT_SHORT);
        return u.hour.format("%02d") + ":" + u.min.format("%02d") + ":" + u.sec.format("%02d") + " UTC";
    }

    private function ageString(minutes as Number) as String {
        if (minutes < 60) {
            return minutes + " MIN";
        }
        return (minutes / 60) + "H " + (minutes % 60) + "M";
    }

    //! Digits in groups of three, joined by `separator`.
    private function grouped(value as Number, separator as String) as String {
        var s = value.toString();
        var out = "";
        var n = s.length();
        for (var i = 0; i < n; i++) {
            if (i > 0 && (n - i) % 3 == 0) {
                out += separator;
            }
            out += s.substring(i, i + 1);
        }
        return out;
    }

    private function setting(key as String) as Number {
        return Properties.getValue(key) as Number;
    }
}
