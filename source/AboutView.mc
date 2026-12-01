import Toybox.Graphics;
import Toybox.WatchUi;
import Toybox.Lang;
import ScaleHelper;

module AboutView {
    const APP_VERSION = "3.0.1";

    function pushAboutMenu() as Void {
        var menu = new AboutMenu();
        WatchUi.pushView(menu, new AboutMenuDelegate(), WatchUi.SLIDE_IMMEDIATE);
    }
}

class AboutMenu extends WatchUi.Menu2 {
    function initialize() {
        Menu2.initialize({:title => UiHelper.loadStr($.Rez.Strings.labelAbout)});
        addItem(new WatchUi.MenuItem("OpenPlayer", "v" + AboutView.APP_VERSION, :version, null));
        addItem(new WatchUi.MenuItem(UiHelper.loadStr($.Rez.Strings.labelDeveloper), "© webgears.org", :developer, null));
        addItem(new WatchUi.IconMenuItem(
            UiHelper.loadStr($.Rez.Strings.labelSupportDev),
            UiHelper.loadStr($.Rez.Strings.labelShowQr),
            :donate,
            new NavIconDrawable(:qr),
            null
        ));
    }
}

class AboutMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        if (item.getId() == :donate) {
            WatchUi.pushView(new DonateQrView(), new DonateQrDelegate(), WatchUi.SLIDE_IMMEDIATE);
        }
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }
}

//! Spacious single-purpose QR screen (~56% screen diameter) opened from AboutMenu.
class DonateQrView extends WatchUi.View {
    private var _qrCodeBitmap as Graphics.BitmapType?;
    private var _cachedSupportLabel as String?;

    function initialize() {
        View.initialize();
        _cachedSupportLabel = UiHelper.loadStr($.Rez.Strings.labelSupportDev);
    }

    function onLayout(dc as Dc) as Void {}

    function onShow() as Void {
        if (_qrCodeBitmap == null) {
            _qrCodeBitmap = WatchUi.loadResource($.Rez.Drawables.CoffeeQrCode) as Graphics.BitmapType?;
        }
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        var w = dc.getWidth();
        var h = dc.getHeight();
        var minDim = w < h ? w : h;

        var titleFont = Graphics.FONT_SMALL;
        var urlFont = Graphics.FONT_XTINY;
        var titleH = Graphics.getFontHeight(titleFont);
        var urlH = Graphics.getFontHeight(urlFont);

        var titleY = ScaleHelper.topSafe(dc, 12, 22);
        var descenderGap = ScaleHelper.scale(dc, 10);
        if (descenderGap < 8) { descenderGap = 8; }
        var qrY = titleY + titleH + descenderGap;

        var bottomLimit = ScaleHelper.bottomSafe(dc, 16, 28);
        var urlGap = ScaleHelper.scale(dc, 10);
        if (urlGap < 8) { urlGap = 8; }
        var maxQrH = bottomLimit - urlH - urlGap - qrY;
        var targetQr = (minDim * 56) / 100;
        var qrSize = targetQr < maxQrH ? targetQr : maxQrH;
        if (qrSize < 48) { qrSize = 48; }

        var titleStr = _cachedSupportLabel != null ? _cachedSupportLabel : "Support";
        dc.drawText(w / 2, titleY, titleFont, titleStr, Graphics.TEXT_JUSTIFY_CENTER);

        if (_qrCodeBitmap == null) {
            _qrCodeBitmap = WatchUi.loadResource($.Rez.Drawables.CoffeeQrCode) as Graphics.BitmapType?;
        }
        if (_qrCodeBitmap != null) {
            ScaleHelper.drawCenteredScaledBitmap(dc, _qrCodeBitmap, qrSize, qrSize, qrY);
        }

        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
        dc.drawText(w / 2, qrY + qrSize + urlGap, urlFont, "t.ly/W-7jv", Graphics.TEXT_JUSTIFY_CENTER);
    }

    function onHide() as Void {
        _qrCodeBitmap = null;
    }
}

class DonateQrDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        var key = evt.getKey();
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP || key == WatchUi.KEY_ENTER) {
            return onBack();
        }
        return false;
    }

    function onBack() as Lang.Boolean {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        return true;
    }

    function onSelect() as Lang.Boolean {
        return onBack();
    }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        return onBack();
    }
}
