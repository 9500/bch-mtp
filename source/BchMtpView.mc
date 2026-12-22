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

    //! Where the battery level and the notification count go (the "Extras"
    //! setting): nowhere; into the sync line, as symbols with numbers that
    //! take the place of its text; or around the clock, as a bar under it
    //! and a badge beside it.
    private const EXTRAS_OFF = 0;
    private const EXTRAS_SYNC_LINE = 1;
    private const EXTRAS_UNDER_CLOCK = 2;

    //! Battery percentages from which the battery turns amber, then orange.
    private const BATTERY_LOW = 20;
    private const BATTERY_CRITICAL = 10;

    //! The extras are laid out on the ink of the text, not on its box, so
    //! that gaps and centring are exact. In FONT_XTINY on the fenix 7 a
    //! digit is 8 wide and 12 high, and with TEXT_JUSTIFY_VCENTER its ink
    //! runs from 5 above the given height to 6 below it. The symbols are
    //! 10 high, from 4 above to 5 below, which leaves one row of the digits
    //! showing above and below them.
    //!
    //! Gaps on the sync line: between a symbol and its number, and between
    //! two groups.
    private const PAIR_GAP = 4;
    private const GROUP_GAP = 12;
    private const BATTERY_W = 19;
    private const MAIL_W = 14;

    //! The notification badge: a circle 18 across, which puts 3 rows above
    //! and below a digit and 5 columns on each side of it. Longer numbers
    //! stretch it to a pill with the same 5 columns at each end.
    private const BADGE_SIZE = 18;
    private const BADGE_PAD = 5;
    //! Gap between the clock (or the date) and the badge beside it.
    private const BADGE_GAP = 6;

    //! Empty columns to the right of each digit, 0 to 9, in FONT_LARGE on
    //! the fenix 7 (see clockInk).
    private const LARGE_RIGHT = [2, 5, 1, 2, 1, 1, 1, 1, 2, 2] as Array<Number>;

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
        drawSmallClockExtras(dc);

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
        // The clock is too wide here for a badge beside it, and the line
        // under it is already there: the battery fills that line and the
        // badge goes beside the date.
        drawBigClockExtras(dc);

        if (state == null) {
            drawLabel(dc, 162, " WAITING FOR FIRST SYNC");
            drawSyncLineExtrasAlone(dc, 210);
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
        drawSmallClockExtras(dc);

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
    //! With the extras in the sync line, the battery and the notifications
    //! take the place of the text, and the icon alone tells the sync state.
    private function drawSyncStatus(dc as Dc, cy as Number, ageMin as Number, level as Number) as Void {
        var color = C_DIM;
        if (level == SYNC_STALE) {
            color = C_WARN;
        } else if (level == SYNC_DOWN) {
            color = C_BAD;
        }

        if (setting("Extras") == EXTRAS_SYNC_LINE) {
            // The dot is 9 across, the two warning icons 13.
            var half = (level == SYNC_OK) ? 4 : 6;
            var battery = batteryPercent();
            var count = notificationCount();
            var iconW = 2 * half + 1;
            var left = _cx - (iconW + GROUP_GAP + numbersWidth(dc, battery, count)) / 2;
            drawSyncIcon(dc, left + half, cy, level, color);
            drawNumbers(dc, left + iconW + GROUP_GAP, cy, battery, count);
            return;
        }

        var label;
        if (level == SYNC_OK) {
            label = (ageMin < 1) ? "SYNCED JUST NOW" : ("SYNCED " + ageMin + " MIN AGO");
        } else if (level == SYNC_STALE) {
            label = "STALE " + ageString(ageMin);
        } else {
            label = "NO SYNC " + ageString(ageMin);
        }
        var font = Graphics.FONT_XTINY;
        var iconW = 11;
        var gap = 6;
        var x = _cx - (iconW + gap + dc.getTextWidthInPixels(label, font)) / 2;
        drawSyncIcon(dc, x + iconW / 2, cy, level, color);
        drawText(dc, x + iconW + gap, cy, font, label, color, Graphics.TEXT_JUSTIFY_LEFT);
    }

    //! A dot in the network's colour, an amber triangle or an orange
    //! "no entry" sign, centred on (ix, cy).
    private function drawSyncIcon(dc as Dc, ix as Number, cy as Number, level as Number, color as Number) as Void {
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
    }

    //! The sync line's extras where there is no sync line yet, centred at
    //! the height `cy` it would have.
    private function drawSyncLineExtrasAlone(dc as Dc, cy as Number) as Void {
        if (setting("Extras") != EXTRAS_SYNC_LINE) {
            return;
        }
        var battery = batteryPercent();
        var count = notificationCount();
        drawNumbers(dc, _cx - numbersWidth(dc, battery, count) / 2, cy, battery, count);
    }

    //! Battery symbol and percentage, then an envelope and the number of
    //! notifications, with the first ink at `x`. No envelope when there
    //! are none.
    private function drawNumbers(dc as Dc, x as Number, cy as Number, battery as Number, count as Number) as Void {
        var font = Graphics.FONT_XTINY;
        var percent = battery + "%";

        // Battery: a 17 x 10 outline with its terminal on the right, and a
        // filling, 13 wide when full, one pixel inside the outline.
        dc.setColor(C_DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, cy - 4, 17, 10, 2);
        dc.fillRectangle(x + 17, cy - 1, 2, 4);
        var filled = (battery * 13 + 50) / 100;
        if (filled < 1) {
            filled = 1;
        }
        dc.setColor(batteryColor(battery, C_FG), Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x + 2, cy - 2, filled, 6);
        x += BATTERY_W + PAIR_GAP;
        drawText(dc, x - inkStart(percent), cy, font, percent, batteryColor(battery, C_DIM), Graphics.TEXT_JUSTIFY_LEFT);
        x += inkWidth(dc, percent);

        if (count > 0) {
            // Envelope: a 14 x 10 outline, its flap two diagonals that meet
            // in the middle.
            var label = countString(count);
            x += GROUP_GAP;
            dc.setColor(C_DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawRectangle(x, cy - 4, MAIL_W, 10);
            dc.drawLine(x + 2, cy - 3, x + 6, cy + 1);
            dc.drawLine(x + 11, cy - 3, x + 7, cy + 1);
            x += MAIL_W + PAIR_GAP;
            drawText(dc, x - inkStart(label), cy, font, label, C_FG, Graphics.TEXT_JUSTIFY_LEFT);
        }
    }

    //! From the first ink drawNumbers draws to the last.
    private function numbersWidth(dc as Dc, battery as Number, count as Number) as Number {
        var width = BATTERY_W + PAIR_GAP + inkWidth(dc, battery + "%");
        if (count > 0) {
            width += GROUP_GAP + MAIL_W + PAIR_GAP + inkWidth(dc, countString(count));
        }
        return width;
    }

    //! The extras around the small clock: the battery as a bar exactly as
    //! wide as the clock's digits, 5 rows under them, and the notification
    //! badge beside the clock, raised like a superscript.
    private function drawSmallClockExtras(dc as Dc) as Void {
        if (setting("Extras") != EXTRAS_UNDER_CLOCK) {
            return;
        }
        var ink = clockInk(dc, clockString());
        drawBatteryBar(dc, ink[0], 82, ink[1] - ink[0] + 1);
        drawBadge(dc, ink[1] + 1 + BADGE_GAP, 57);
    }

    //! The same where the clock is the large element. The clock is too
    //! wide there for a badge beside it, and it already has a line under
    //! it: the battery fills that line, and the badge goes beside the date.
    private function drawBigClockExtras(dc as Dc) as Void {
        if (setting("Extras") != EXTRAS_UNDER_CLOCK) {
            return;
        }
        drawBatteryBar(dc, _cx - 70, 138, 141);
        var date = dateString();
        var dateW = dc.getTextWidthInPixels(date, Graphics.FONT_XTINY);
        drawBadge(dc, _cx - dateW / 2 + dateW + BADGE_GAP, 42);
    }

    //! Battery as a bar in the style of the block ruler: a faint line `w`
    //! long from `x`, at height `y`, thickened over the charged part.
    private function drawBatteryBar(dc as Dc, x as Number, y as Number, w as Number) as Void {
        var battery = batteryPercent();
        dc.setColor(C_FAINT, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, w, 1);
        var filled = (battery * w + 50) / 100;
        if (filled < 2) {
            filled = 2;     // an empty battery still shows where the bar starts
        }
        dc.setColor(batteryColor(battery, C_FG), Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y - 1, filled, 3);
    }

    //! The number of notifications, black on a white badge whose left edge
    //! is at `x`, for text at height `cy`. Nothing when there are none.
    private function drawBadge(dc as Dc, x as Number, cy as Number) as Void {
        var count = notificationCount();
        if (count <= 0) {
            return;
        }
        var label = countString(count);
        var ink = inkWidth(dc, label);
        var w = ink + 2 * BADGE_PAD;
        if (w < BADGE_SIZE) {
            w = BADGE_SIZE;
        }
        // The digits' ink is rows cy - 5 to cy + 6: the badge takes three
        // more on each side.
        dc.setColor(C_FG, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x, cy - 8, w, BADGE_SIZE, BADGE_SIZE / 2);
        drawText(dc, x + (w - ink) / 2 - inkStart(label), cy, Graphics.FONT_XTINY, label, C_BG, Graphics.TEXT_JUSTIFY_LEFT);
    }

    //! First and last column of the ink of the small clock, which is drawn
    //! centred in FONT_LARGE. Each digit there has one empty column on its
    //! left (two for "1") and those of LARGE_RIGHT on its right.
    private function clockInk(dc as Dc, clock as String) as Array<Number> {
        var w = dc.getTextWidthInPixels(clock, Graphics.FONT_LARGE);
        var x = _cx - w / 2;
        var n = clock.length();
        var first = (clock.substring(0, 1) as String).toNumber();
        var last = (clock.substring(n - 1, n) as String).toNumber();
        var left = (first == 1) ? 2 : 1;
        var right = (last != null && last >= 0 && last <= 9) ? LARGE_RIGHT[last] : 1;
        return [x + left, x + w - 1 - right];
    }

    //! Width of the ink of `text`, digits with "%" or "+", in FONT_XTINY.
    private function inkWidth(dc as Dc, text as String) as Number {
        return dc.getTextWidthInPixels(text, Graphics.FONT_XTINY) - inkStart(text) - inkEnd(text);
    }

    //! Empty columns before the ink of `text` in FONT_XTINY on the fenix 7.
    //! Digits and "%" fill their width, except "1", which has one empty
    //! column before it and two after; "+" has one after.
    private function inkStart(text as String) as Number {
        return (text.substring(0, 1) as String).equals("1") ? 1 : 0;
    }

    //! Empty columns after the ink of `text` (see inkStart).
    private function inkEnd(text as String) as Number {
        var n = text.length();
        var last = text.substring(n - 1, n) as String;
        if (last.equals("1")) {
            return 2;
        }
        return last.equals("+") ? 1 : 0;
    }

    //! `normal` while the battery is fine, else the warning colours.
    private function batteryColor(battery as Number, normal as Number) as Number {
        if (battery <= BATTERY_CRITICAL) {
            return C_BAD;
        }
        return (battery <= BATTERY_LOW) ? C_WARN : normal;
    }

    //! Battery charge, 0 to 100.
    private function batteryPercent() as Number {
        var percent = (System.getSystemStats().battery + 0.5).toNumber();
        if (percent < 0) {
            return 0;
        }
        return (percent > 100) ? 100 : percent;
    }

    //! Notifications waiting on the watch.
    private function notificationCount() as Number {
        var count = System.getDeviceSettings().notificationCount;
        return (count == null || count < 0) ? 0 : count;
    }

    private function countString(count as Number) as String {
        return (count > 99) ? "99+" : count.toString();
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
