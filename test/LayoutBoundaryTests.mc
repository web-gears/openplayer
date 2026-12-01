import Toybox.Test;
import Toybox.Lang;
import Toybox.Math;
import ScaleHelper;

(:test)
class LayoutBoundaryTests {

    // Tier 1: Test DonateQrView vertical budget & circular chord across 240px/416px round & 240x280 rect
    (:test)
    static function testDonateQrViewBudgetMath(logger as Test.Logger) as Boolean {
        var dims = [
            [240, 240, true],
            [416, 416, true],
            [240, 280, false]
        ];

        for (var i = 0; i < dims.size(); i++) {
            var cfg = dims[i] as Array;
            var w = cfg[0] as Number;
            var h = cfg[1] as Number;
            var isRound = cfg[2] as Boolean;
            var minDim = w < h ? w : h;

            var titleH = (19 * w) / 240;
            var urlH = (12 * w) / 240;
            var titleY = ((isRound ? 22 : 12) * w) / 240;
            var descGap = (10 * w) / 240;
            if (descGap < 8) { descGap = 8; }
            var qrY = titleY + titleH + descGap;

            var bottomLimit = h - (((isRound ? 28 : 16) * w) / 240);
            var urlGap = (10 * w) / 240;
            if (urlGap < 8) { urlGap = 8; }

            var maxQrH = bottomLimit - urlH - urlGap - qrY;
            var targetQr = (minDim * 56) / 100;
            var qrSize = targetQr < maxQrH ? targetQr : maxQrH;

            // 1. Descender buffer between title baseline and QR top must be >= 20px at 240px baseline
            var titleToQrDelta = qrY - titleY;
            var minDelta = (20 * w) / 240;
            Test.assertMessage(titleToQrDelta >= minDelta, "Donate title descender buffer too small: " + titleToQrDelta);

            // 2. QR size must remain generously scannable (>= 45% of screen width)
            Test.assertMessage(qrSize >= (minDim * 45) / 100, "Donate QR too small: " + qrSize);

            // 3. URL bottom must fit comfortably inside screen height
            var urlBottom = qrY + qrSize + urlGap + urlH;
            Test.assertMessage(urlBottom <= bottomLimit + 1, "Donate URL overflows bottom safe margin: " + urlBottom);

            // 4. Circular chord at QR corners must enclose qrSize
            if (isRound) {
                var r = w / 2.0;
                var dyTop = (r - qrY.toFloat()).abs();
                var chordTop = 2.0 * Math.sqrt((r * r) - (dyTop * dyTop));
                Test.assertMessage(chordTop >= qrSize.toFloat(), "Circular chord clips Donate QR top: " + chordTop + " < " + qrSize);

                var qrBot = qrY + qrSize;
                var dyBot = (r - qrBot.toFloat()).abs();
                var chordBot = 2.0 * Math.sqrt((r * r) - (dyBot * dyBot));
                Test.assertMessage(chordBot >= qrSize.toFloat(), "Circular chord clips Donate QR bottom: " + chordBot + " < " + qrSize);
            }
        }

        return true;
    }

    // Tier 1: Test QrPairingView vertical budget & circular chord clearance across form factors
    (:test)
    static function testQrPairingViewBudgetMath(logger as Test.Logger) as Boolean {
        var dims = [
            [240, 240, true],
            [416, 416, true],
            [240, 280, false]
        ];

        for (var i = 0; i < dims.size(); i++) {
            var cfg = dims[i] as Array;
            var w = cfg[0] as Number;
            var h = cfg[1] as Number;
            var isRound = cfg[2] as Boolean;
            var minDim = w < h ? w : h;

            var titleH = (19 * w) / 240;
            var codeH = (26 * w) / 240;
            var remH = (12 * w) / 240;

            var titleY = ((isRound ? 18 : 10) * w) / 240;
            var bottomLimit = h - (((isRound ? 24 : 14) * w) / 240);
            var remY = bottomLimit - remH;
            var codeGap = (4 * w) / 240;
            if (codeGap < 3) { codeGap = 3; }
            var codeY = remY - codeGap - codeH;

            var qrGapTop = (8 * w) / 240;
            if (qrGapTop < 6) { qrGapTop = 6; }
            var qrGapBot = (8 * w) / 240;
            if (qrGapBot < 6) { qrGapBot = 6; }

            var errReserve = remH + 4;
            var qrTop = titleY + titleH + qrGapTop;
            var maxQrH = codeY - errReserve - qrGapBot - qrTop;
            var targetQr = (minDim * 42) / 100;
            var qrSize = targetQr < maxQrH ? targetQr : maxQrH;

            Test.assertMessage(qrTop - titleY >= (20 * w) / 240, "QR pairing title collides with QR bitmap");
            Test.assertMessage(qrSize >= (minDim * 32) / 100, "QR pairing bitmap too small even with error banner: " + qrSize);
            Test.assertMessage(qrTop + qrSize + qrGapBot <= codeY - errReserve + 1, "QR pairing bitmap overlaps error/code");
            Test.assertMessage(codeY + codeH + codeGap <= remY + 1, "QR code overlaps countdown timer");

            if (isRound) {
                var r = w / 2.0;
                var dyTitle = (r - titleY.toFloat()).abs();
                var chordTitle = 2.0 * Math.sqrt((r * r) - (dyTitle * dyTitle));
                Test.assertMessage(chordTitle >= (90.0 * w) / 240.0, "Circular chord at QR title too narrow: " + chordTitle);
            }
        }

        return true;
    }

    // Tier 1: Test slashed-zero session ID formatting
    (:test)
    static function testQrSlashedZeroFormatting(logger as Test.Logger) as Boolean {
        var formatted = QrPairingView.formatSessionId("A0B01C");
        Test.assertEqualMessage(formatted, "A\u00D8B\u00D81C", "Zeros in session ID must render as slashed zero");

        var noZeros = QrPairingView.formatSessionId("XYZ987");
        Test.assertEqualMessage(noZeros, "XYZ987", "Non-zero session ID should remain unchanged");
        return true;
    }

    // Tier 1: Test ScaleHelper string splitting
    (:test)
    static function testScaleHelperUtils(logger as Test.Logger) as Boolean {
        var str = "One Two Three Four";
        var parts = ScaleHelper.splitString(str, " ");
        Test.assertEqualMessage(parts.size(), 4, "splitString failed to split 4 words");
        Test.assertEqualMessage(parts[0], "One", "splitString first word mismatch");
        Test.assertEqualMessage(parts[3], "Four", "splitString last word mismatch");

        var single = ScaleHelper.splitString("SingleWord", " ");
        Test.assertEqualMessage(single.size(), 1, "splitString should return 1 element if delimiter absent");

        return true;
    }

    // Tier 1: Test time remaining template formatting ($1$ vs {0})
    (:test)
    static function testTimeRemainingFormatting(logger as Test.Logger) as Boolean {
        Test.assertEqualMessage(
            QrPairingView.formatRemainingText(272, "$1$ remaining"),
            "4:32 remaining",
            "Lang.format failed with $1$"
        );
        Test.assertEqualMessage(
            QrPairingView.formatRemainingText(272, "$1$ залишилось"),
            "4:32 залишилось",
            "Lang.format failed for Ukrainian template"
        );
        Test.assertEqualMessage(
            QrPairingView.formatRemainingText(65, "{0} remaining"),
            "1:05 remaining",
            "Legacy {0} fallback replacement failed"
        );
        return true;
    }

    // Tier 1: Test formatConfirmTitle without '?' and splitString edge cases
    (:test)
    static function testConfirmTitleAndSplitStringEdgeCases(logger as Test.Logger) as Boolean {
        Test.assertEqualMessage(
            UiHelper.formatConfirmTitle("Clear", "5"),
            "Clear (5)",
            "Detail without trailing '?' should append parenthesized detail"
        );
        Test.assertEqualMessage(
            UiHelper.formatConfirmTitle("Delete item", null),
            "Delete item",
            "Null detail without '?' should keep original prompt"
        );

        var emptyParts = ScaleHelper.splitString("", ",");
        Test.assertEqualMessage(emptyParts.size(), 0, "splitString on empty string should return empty array");

        var multiDelim = ScaleHelper.splitString("alpha::beta::gamma", "::");
        Test.assertEqualMessage(multiDelim.size(), 3, "splitString should split multi-char delimiter");
        Test.assertEqualMessage(multiDelim[0], "alpha", "First segment mismatch");
        Test.assertEqualMessage(multiDelim[1], "beta", "Middle segment mismatch");
        Test.assertEqualMessage(multiDelim[2], "gamma", "Last segment mismatch");

        return true;
    }
}
