import Toybox.WatchUi;
import Toybox.Graphics;
import Toybox.Lang;

module UiHelper {
    //! Shows a native toast only on API 4.0+ devices that support WatchUi.showToast.
    function safeShowToast(msg as String) as Void {
        if (WatchUi has :showToast) {
            WatchUi.showToast(msg, null);
        }
    }

    //! Loads a localized string resource as String.
    function loadStr(resId as Lang.ResourceId) as String {
        return WatchUi.loadResource(resId) as String;
    }

    //! Formats a confirmation title with optional detail in parentheses before a trailing question mark.
    function formatConfirmTitle(prompt as String, detail as String?) as String {
        if (detail == null || detail.length() == 0) {
            return prompt;
        }
        var len = prompt.length();
        if (len > 0) {
            var tail = prompt.substring(len - 1, len);
            if (tail != null && tail.equals("?")) {
                var stem = prompt.substring(0, len - 1);
                if (stem != null) {
                    return stem + " (" + detail + ")?";
                }
            }
        }
        return prompt + " (" + detail + ")";
    }

    //! Pushes a native 2-item WatchUi.Menu2 confirmation dialog (No default / Yes).
    function pushConfirm(prompt as String, detail as String?, onConfirm as (Method() as Void)) as Void {
        var menu = new WatchUi.Menu2({:title => formatConfirmTitle(prompt, detail)});
        menu.addItem(new WatchUi.MenuItem(
            loadStr($.Rez.Strings.labelNo),
            null,
            :cancel,
            null
        ));
        menu.addItem(new WatchUi.MenuItem(
            loadStr($.Rez.Strings.labelYes),
            null,
            :confirm,
            null
        ));
        WatchUi.pushView(
            menu,
            new OpenPlayerConfirmDelegate(onConfirm),
            WatchUi.SLIDE_IMMEDIATE
        );
    }

    //! Replaces the root-hosted screen safely without WatchUi.switchToView on native Menu2/ProgressBar.
    function replaceAtRoot(view as WatchUi.Views, delegate as WatchUi.InputDelegates) as Void {
        if (getApp().isRootActive()) {
            WatchUi.pushView(view, delegate, WatchUi.SLIDE_IMMEDIATE);
            return;
        }
        getApp().setPendingRootScreen(view, delegate);
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }

    //! Replaces the current top view on the stack via popView + pushView instead of switchToView.
    function replaceTopMenu(view as WatchUi.Views, delegate as WatchUi.InputDelegates) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        WatchUi.pushView(view, delegate, WatchUi.SLIDE_IMMEDIATE);
    }

    //! Pushes or replaces the current view with a new view/delegate pair.
    function showScreen(
        view as WatchUi.Views,
        delegate as WatchUi.InputDelegates,
        replaceCurrent as Boolean,
        atRoot as Boolean
    ) as Void {
        if (!replaceCurrent) {
            WatchUi.pushView(view, delegate, WatchUi.SLIDE_IMMEDIATE);
        } else if (atRoot) {
            replaceAtRoot(view, delegate);
        } else {
            replaceTopMenu(view, delegate);
        }
    }
}

class OpenPlayerConfirmDelegate extends WatchUi.Menu2InputDelegate {
    private var _onConfirm as (Method() as Void)?;

    function initialize(onConfirm as (Method() as Void)?) {
        Menu2InputDelegate.initialize();
        _onConfirm = onConfirm;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        if (item.getId() == :confirm && _onConfirm != null) {
            _onConfirm.invoke();
        }
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

//! Procedural vector icon drawable for action Menu2 rows (zero PNG assets, scales to any DPI).
class NavIconDrawable extends WatchUi.Drawable {
    private var _kind as Symbol;

    function initialize(kind as Symbol) {
        Drawable.initialize({});
        _kind = kind;
    }

    function draw(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var cy = h / 2;
        var s = w < h ? w : h;
        var r = (s * 34) / 100;
        if (r < 5) { r = 5; }

        dc.setColor(Graphics.COLOR_TRANSPARENT, Graphics.COLOR_TRANSPARENT);
        var pen = 1;
        if (dc has :setPenWidth) {
            pen = s / 12;
            if (pen < 2) { pen = 2; }
            dc.setPenWidth(pen);
        }

        if (_kind == :sync) {
            dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
            var sr = (s * 30) / 100;
            if (sr < 5) { sr = 5; }
            var a = (sr * 45) / 100;
            if (a < 3) { a = 3; }
            var tipOff = sr / 8;
            if (tipOff < 1) { tipOff = 1; }
            dc.drawArc(cx, cy, sr, Graphics.ARC_COUNTER_CLOCKWISE, 20, 150);
            dc.drawArc(cx, cy, sr, Graphics.ARC_COUNTER_CLOCKWISE, 200, 330);
            dc.fillPolygon([
                [cx + sr, cy + tipOff],
                [cx + sr - a, cy - a],
                [cx + sr + a, cy - a]
            ]);
            dc.fillPolygon([
                [cx - sr, cy - tipOff],
                [cx - sr - a, cy + a],
                [cx - sr + a, cy + a]
            ]);
        } else if (_kind == :options || _kind == :settings) {
            var rowStep = (r * 72) / 100;
            if (rowStep < 4) { rowStep = 4; }
            var knobR = (r * 28) / 100;
            if (knobR < 3) { knobR = 3; }
            var y1 = cy - rowStep;
            var y2 = cy;
            var y3 = cy + rowStep;

            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(cx - r, y1, cx + r, y1);
            dc.drawLine(cx - r, y2, cx + r, y2);
            dc.drawLine(cx - r, y3, cx + r, y3);

            dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx - (r * 38) / 100, y1, knobR);
            dc.fillCircle(cx + (r * 38) / 100, y2, knobR);
            dc.fillCircle(cx - (r * 15) / 100, y3, knobR);
        } else if (_kind == :clear || _kind == :trash) {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            var half = (r * 75) / 100;
            var topY = cy - half;
            var botY = cy + half;
            dc.drawLine(cx - half, topY, cx + half, topY);
            dc.drawLine(cx - half / 2, topY - pen - 1, cx + half / 2, topY - pen - 1);
            dc.drawRectangle(cx - (half * 70) / 100, topY, (half * 140) / 100, botY - topY);
        } else if (_kind == :qr) {
            var box = (r * 75) / 100;
            if (box < 3) { box = 3; }
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawRectangle(cx - r, cy - r, box, box);
            dc.drawRectangle(cx + r - box, cy - r, box, box);
            dc.drawRectangle(cx - r, cy + r - box, box, box);
            dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(cx + 1, cy + 1, box, box);
        } else if (_kind == :phone) {
            dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
            var pw = (r * 110) / 100;
            var ph = (r * 170) / 100;
            dc.drawRectangle(cx - pw / 2, cy - ph / 2, pw, ph);
            dc.fillCircle(cx, cy + ph / 2 - 3, 2);
        } else {
            // :about / info circle
            dc.setColor(Graphics.COLOR_BLUE, Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(cx, cy, r);
            dc.fillCircle(cx, cy - r / 2, 2);
            dc.drawLine(cx, cy - 1, cx, cy + r / 2);
        }

        if (dc has :setPenWidth) {
            dc.setPenWidth(1);
        }
    }
}

//! Lightweight root host View so native Menu2 views are never returned directly
//! from getInitialView/getPlaybackConfigurationView/getSyncConfigurationView on CIQ 3.1 devices.
class RootLauncherView extends WatchUi.View {
    private var _entryMode as Symbol;
    private var _launched as Boolean = false;

    function initialize(entryMode as Symbol) {
        View.initialize();
        _entryMode = entryMode;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
    }

    function onShow() as Void {
        getApp().setRootActive(true);

        var pending = getApp().consumePendingRootScreen();
        if (pending != null) {
            getApp().setRootActive(false);
            WatchUi.pushView(pending[0], pending[1], WatchUi.SLIDE_IMMEDIATE);
            return;
        }

        if (getApp().consumeRootReload()) {
            getApp().setRootActive(false);
            OpenPlayerPlaybackMenu.pushRoot();
            return;
        }

        if (_launched) {
            getApp().setRootActive(false);
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            return;
        }
        _launched = true;
        getApp().setRootActive(false);

        var storage = new StorageManager();
        if (_entryMode == :playback) {
            OpenPlayerPlaybackMenu.pushRoot();
            return;
        }

        if (_entryMode == :sync) {
            if (!storage.isConfigured()) {
                SettingsWizardFlow.openChoice(false, true);
                return;
            }
            var syncToken = storage.getAuthToken();
            if (syncToken == null || syncToken.length() == 0) {
                SettingsWizardFlow.openGcm(false, true);
                return;
            }
            SyncFlowController.openSync(false, false, true);
            return;
        }

        // :initial
        var token = storage.getAuthToken();
        if (token != null && token.length() > 0) {
            OpenPlayerPlaybackMenu.pushRoot();
        } else if (storage.isConfigured()) {
            SettingsWizardFlow.openGcm(false, true);
        } else {
            SettingsWizardFlow.openChoice(false, true);
        }
    }

    function onHide() as Void {
        getApp().setRootActive(false);
    }
}

class RootLauncherDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }
}
