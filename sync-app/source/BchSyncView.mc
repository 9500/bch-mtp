import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

//! The only screen: one line, up for the second or two the sync takes.
class BchSyncView extends WatchUi.View {

    var message as String = "SYNCING";

    function initialize() {
        View.initialize();
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var cx = dc.getWidth() / 2;
        var cy = dc.getHeight() / 2;
        var just = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(0x00FFAA, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy - 16, Graphics.FONT_XTINY, "BCH", just);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy + 8, Graphics.FONT_TINY, message, just);
    }
}
