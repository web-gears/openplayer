import Toybox.Graphics;
import Toybox.WatchUi;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import ScaleHelper;

class QrPairingView extends WatchUi.View {
    static const POLL_INTERVAL_SECONDS = 3;

    private var _sessionId as String;
    private var _timeoutSeconds as Number;
    private var _remainingSeconds as Number;
    private var _startTime as Number;
    private var _errorMessage as String = "";
    private var _qrCodeBitmap as Graphics.BitmapType?;
    private var _tickTimer as Timer.Timer? = null;
    private var _pollCallback as (Method() as Void)? = null;
    private var _pollElapsedTicks as Number = 0;

    function initialize(sessionId as String, timeoutSeconds as Number, startTime as Number) {
        View.initialize();
        _sessionId = sessionId;
        _timeoutSeconds = timeoutSeconds;
        _startTime = startTime;
        var elapsed = (System.getTimer() - startTime) / 1000;
        _remainingSeconds = timeoutSeconds - elapsed;
        if (_remainingSeconds < 0) {
            _remainingSeconds = 0;
        }
    }

    function getRemainingSeconds() as Number {
        return _remainingSeconds;
    }

    function onLayout(dc as Dc) as Void {}

    function onShow() as Void {
        if (_qrCodeBitmap == null) {
            _qrCodeBitmap = WatchUi.loadResource($.Rez.Drawables.DisposableFormQrCode) as Graphics.BitmapType?;
        }
        startTimer();
    }

    function onHide() as Void {
        stopTimer();
        _qrCodeBitmap = null;
    }

    function setPollCallback(cb as (Method() as Void)?) as Void {
        _pollCallback = cb;
    }

    function startTimer() as Void {
        stopTimer();
        _pollElapsedTicks = 0;
        _tickTimer = new Timer.Timer();
        (_tickTimer as Timer.Timer).start(method(:onTick), 1000, true);
    }

    function stopTimer() as Void {
        if (_tickTimer != null) {
            (_tickTimer as Timer.Timer).stop();
            _tickTimer = null;
        }
    }

    function onTick() as Void {
        var elapsed = (System.getTimer() - _startTime) / 1000;
        _remainingSeconds = _timeoutSeconds - elapsed;
        if (_remainingSeconds <= 0) {
            _remainingSeconds = 0;
            stopTimer();
        } else if (_pollCallback != null) {
            _pollElapsedTicks = _pollElapsedTicks + 1;
            if (_pollElapsedTicks >= POLL_INTERVAL_SECONDS) {
                _pollElapsedTicks = 0;
                (_pollCallback as Method() as Void).invoke();
            }
        }
        WatchUi.requestUpdate();
    }

    function isTimedOut() as Boolean {
        return _remainingSeconds <= 0;
    }

    function setError(msg as String) as Void {
        _errorMessage = msg;
    }

    static function formatSessionId(sessionId as String) as String {
        var result = "";
        for (var i = 0; i < sessionId.length(); i++) {
            var ch = sessionId.substring(i, i + 1);
            if (ch.equals("0")) {
                result = result + "\u00D8";
            } else {
                result = result + ch;
            }
        }
        return result;
    }

    static function formatRemainingText(remainingSeconds as Number, remFormat as String) as String {
        var mins = remainingSeconds / 60;
        var secs = remainingSeconds % 60;
        var timeStr = mins + ":" + (secs < 10 ? "0" + secs : secs.toString());
        var remText = Lang.format(remFormat, [timeStr]);
        var legacyIdx = remText.find("{0}");
        if (legacyIdx != null) {
            remText = remText.substring(0, legacyIdx) + timeStr + remText.substring(legacyIdx + 3, remText.length());
        }
        return remText;
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        var w = dc.getWidth();
        var h = dc.getHeight();
        var minDim = w < h ? w : h;

        var titleFont = Graphics.FONT_SMALL;
        var codeFont = Graphics.FONT_MEDIUM;
        var remFont = Graphics.FONT_XTINY;

        var titleH = Graphics.getFontHeight(titleFont);
        var codeH = Graphics.getFontHeight(codeFont);
        var remH = Graphics.getFontHeight(remFont);

        var titleY = ScaleHelper.topSafe(dc, 10, 18);
        var bottomLimit = ScaleHelper.bottomSafe(dc, 14, 24);
        var remY = bottomLimit - remH;
        var codeGap = ScaleHelper.scale(dc, 4);
        if (codeGap < 3) { codeGap = 3; }
        var codeY = remY - codeGap - codeH;

        var qrGapTop = ScaleHelper.scale(dc, 8);
        if (qrGapTop < 6) { qrGapTop = 6; }
        var qrGapBot = ScaleHelper.scale(dc, 8);
        if (qrGapBot < 6) { qrGapBot = 6; }

        var errReserve = _errorMessage.length() > 0 ? (remH + 4) : 0;
        var qrTop = titleY + titleH + qrGapTop;
        var maxQrH = codeY - errReserve - qrGapBot - qrTop;
        var targetQr = (minDim * 42) / 100;
        var qrSize = targetQr < maxQrH ? targetQr : maxQrH;
        if (qrSize < 44) { qrSize = 44; }

        dc.drawText(w / 2, titleY, titleFont, UiHelper.loadStr($.Rez.Strings.wizardQrTitle), Graphics.TEXT_JUSTIFY_CENTER);

        if (_qrCodeBitmap == null) {
            _qrCodeBitmap = WatchUi.loadResource($.Rez.Drawables.DisposableFormQrCode) as Graphics.BitmapType?;
        }
        if (_qrCodeBitmap != null) {
            ScaleHelper.drawCenteredScaledBitmap(dc, _qrCodeBitmap, qrSize, qrSize, qrTop);
        }

        if (_errorMessage.length() > 0) {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_BLACK);
            dc.drawText(w / 2, codeY - remH - 3, remFont, _errorMessage, Graphics.TEXT_JUSTIFY_CENTER);
        }

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.drawText(w / 2, codeY, codeFont, formatSessionId(_sessionId), Graphics.TEXT_JUSTIFY_CENTER);

        if (_remainingSeconds <= 0) {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_BLACK);
            dc.drawText(w / 2, remY, remFont, UiHelper.loadStr($.Rez.Strings.wizardTimeout), Graphics.TEXT_JUSTIFY_CENTER);
        } else {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
            var remText = formatRemainingText(_remainingSeconds, UiHelper.loadStr($.Rez.Strings.wizardTimeRemaining));
            dc.drawText(w / 2, remY, remFont, remText, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }
}

class QrPairingDelegate extends WatchUi.BehaviorDelegate {
    private var _flow as SettingsWizardFlow;
    private var _view as QrPairingView;

    function initialize(flow as SettingsWizardFlow, view as QrPairingView) {
        BehaviorDelegate.initialize();
        _flow = flow;
        _view = view;
    }

    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        var key = evt.getKey();
        if (key == WatchUi.KEY_ENTER) { return onSelect(); }
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) { return onBack(); }
        return false;
    }

    function onSelect() as Lang.Boolean {
        _flow.fetchQrResult(_view);
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        return onSelect();
    }

    function onBack() as Lang.Boolean {
        _view.stopTimer();
        _flow.onBackFromQr();
        return true;
    }
}
