using Toybox.Activity;
using Toybox.ActivityMonitor;
using Toybox.Application.Properties;
using Toybox.Application.Storage;
using Toybox.Graphics;
using Toybox.Lang;
using Toybox.Math;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.WatchUi;

// A real emoji behind a dotted one-hour comet. The face is chosen from the
// current glucose value and where it's heading; each mood has a milder and a
// stronger face, and the sharper the move the stronger the face.
class EmojiView extends WatchUi.WatchFace {

    const VERSION = "v1.4";

    const LATE = 12;   // a reading greys out when this late (minutes)
    const OLD = 20;    // and disappears when this old

    const GREEN = 0x55FFAA;
    const YELLOW = 0xFFFF00;
    const RED = 0xFF5555;
    const BLUE = 0x55AAFF;
    const GREY = 0xAAAAAA;
    const DIM = 0x555555;

    var mLow = 70;
    var mHigh = 180;
    var mGraphLow = 40;
    var mGraphHigh = 270;

    function initialize() {
        WatchFace.initialize();
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var now = Time.now().value();
        var bg = Storage.getValue("bg");
        mLow = Properties.getValue("low");
        mHigh = Properties.getValue("high");

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        var age = bg != null ? minutesSince(bg[1], now) : null;
        var fresh = age != null && age < OLD;

        if (bg != null && fresh) {
            var iobVal = 0.0;
            var iobRaw = Storage.getValue("iob");
            if (iobRaw != null) {
                var iobAge = minutesSince(isoToSeconds(iobRaw[1]), now);
                if (iobAge != null && iobAge < OLD) {
                    iobVal = iobRaw[0];
                }
            }
            var s = classify(bg, iobVal);
            if (s >= 0) {
                var vi = variantFor(bg, s);
                // Double up: mind blown, but not when bouncing back out of a low.
                if (bg[0] == 1) {
                    var fromLow = bg[2] < mLow;
                    var cnt = (bg.size() - 1) / 2;
                    if (cnt > 4) { cnt = 4; }
                    for (var i = 0; i < cnt; i++) {
                        if (bg[2 + 2 * i] < mLow) { fromLow = true; }
                    }
                    if (!fromLow) { s = 9; vi = 0; }
                }
                drawEmoji(dc, w, h, s, vi);
                drawComet(dc, w, h, bg, now, rangeColour(bg[2]));
            }
        }

        text(dc, w / 2, h * 0.045, VERSION, h * 0.07, w * 0.2, DIM);
        drawBattery(dc, w, h);
        drawDate(dc, w, h);
        drawTimeAndGlucose(dc, w, h, bg, age, fresh);
        if (fresh) {
            drawDetails(dc, w, h, bg, age, now);
        } else {
            text(dc, w / 2, h * 0.6, problemText(age), h * 0.1, w * 0.9, YELLOW);
        }
        drawBody(dc, w, h);
    }

    // ---- the face ----

    function drawEmoji(dc, w, h, s, v) {
        var ids = stateBitmaps();
        var bmp = WatchUi.loadResource(ids[s][v]);
        var bw = bmp.getWidth();
        var bh = bmp.getHeight();
        dc.drawBitmap((w - bw) / 2, (h * 0.50 - bh / 2).toNumber(), bmp);
    }

    function stateBitmaps() {
        return [
            [Rez.Drawables.chill0, Rez.Drawables.chill1],
            [Rez.Drawables.cool0, Rez.Drawables.cool1],
            [Rez.Drawables.excited0, Rez.Drawables.excited1],
            [Rez.Drawables.proud0, Rez.Drawables.proud1],
            [Rez.Drawables.worried0, Rez.Drawables.worried1],
            [Rez.Drawables.scared0, Rez.Drawables.scared1],
            [Rez.Drawables.anxious0, Rez.Drawables.anxious1],
            [Rez.Drawables.sick0, Rez.Drawables.sick1],
            [Rez.Drawables.relieved0, Rez.Drawables.relieved1],
            [Rez.Drawables.shocked0, Rez.Drawables.shocked1]
        ];
    }

    // state index: 0 chill, 1 cool, 2 excited, 3 proud, 4 worried, 5 scared,
    // 6 anxious, 7 sick, 8 relieved (back in range after a high).
    // Thresholds in mg/dL; slope is change per 5 minutes.
    function classify(bg, iob) {
        var n = (bg.size() - 1) / 2;
        if (n < 1) {
            return -1;
        }
        var v = bg[2];
        var slope = n >= 2 ? v - bg[4] : 0;
        var i30 = n - 1 > 6 ? 6 : n - 1;
        var move30 = v - bg[2 + 2 * i30];
        var lim = n < 8 ? n : 8;
        var minL = v;
        var maxL = v;
        for (var i = 0; i < lim; i++) {
            var x = bg[2 + 2 * i];
            minL = x < minL ? x : minL;
            maxL = x > maxL ? x : maxL;
        }
        var recentLow = false;
        var rl = n < 4 ? n : 4;
        for (var i = 0; i < rl; i++) {
            if (bg[2 + 2 * i] < 70) {
                recentLow = true;
            }
        }
        var spread = maxL - minL;
        var aSlope = slope < 0 ? -slope : slope;
        var aMove = move30 < 0 ? -move30 : move30;

        var fast = bg[0] == 7 || slope <= -9;  // falling fast: double-down arrow or steep drop
        // The more insulin on board, the higher the level at which a fall is worrying.
        var worryFloor = 84 + (iob * 16).toNumber();
        if (worryFloor > 200) {
            worryFloor = 200;
        }

        // Already under range
        if (v < 70) {
            return slope <= -5 ? 5 : 6;
        }
        // Falling, or dropping fast on a double-down arrow
        if (slope < 0 || fast) {
            if (v < worryFloor) {
                // heading toward a low with insulin still working
                return (fast || v < 90) ? 5 : 4;
            }
            if (v > 180) {
                // high and coming down is good: excited if hard, relieved if easing
                return fast ? 2 : 8;
            }
            // mid-range easing down, nothing to worry about
            return 0;
        }
        // Rising or steady
        if (recentLow && slope >= 4) {
            return 2;
        }
        if (v > 216 && minL > 180) {
            return 7;
        }
        if (v > 180) {
            return 4;
        }
        if (v > 144 && slope >= 2) {
            return 4;
        }
        if (aSlope <= 2 && spread <= 13) {
            return 1;
        }
        if (aMove >= 14 && aSlope <= 3) {
            return 3;
        }
        return 0;
    }

    // 0 = milder face, 1 = stronger face.
    function variantFor(bg, s) {
        var n = (bg.size() - 1) / 2;
        var v = bg[2];
        var slope = n >= 2 ? v - bg[4] : 0;
        var lim = n < 8 ? n : 8;
        var minL = v;
        var maxL = v;
        for (var i = 0; i < lim; i++) {
            var x = bg[2 + 2 * i];
            minL = x < minL ? x : minL;
            maxL = x > maxL ? x : maxL;
        }
        var i30 = n - 1 > 6 ? 6 : n - 1;
        var move30 = v - bg[2 + 2 * i30];
        var aSlope = slope < 0 ? -slope : slope;

        if (s == 5) { return slope <= -9 ? 1 : 0; }
        if (s == 6) { return minL <= 59 ? 1 : 0; }
        if (s == 7) { return v >= 261 ? 1 : 0; }
        if (s == 4) { return v >= 207 ? 1 : 0; }
        if (s == 2) { return slope >= 7 ? 1 : 0; }
        if (s == 3) { return move30 >= 27 ? 1 : 0; }
        if (s == 0) { return aSlope <= 4 ? 1 : 0; }
        if (s == 1) { return (maxL - minL) <= 4 ? 1 : 0; }
        if (s == 8) { return slope <= -7 ? 1 : 0; }
        return 0;
    }

    // ---- the comet ----

    function drawComet(dc, w, h, bg, now, colour) {
        var top = h * 0.50;
        var bottom = h * 0.80;
        var left = w * 0.12;
        var right = w * 0.88;
        fitGraph(bg, now);

        // Blue insulin-on-board line. Only the personal IOB build records iobHist,
        // so in the public build there's no data and nothing is drawn.
        var hist = Storage.getValue("iobHist");
        if (hist != null && hist.size() >= 4) {
            var maxI = 0.5;
            for (var j = 0; j + 1 < hist.size(); j += 2) {
                if (now - hist[j] <= 3600 && hist[j + 1] > maxI) {
                    maxI = hist[j + 1];
                }
            }
            var ix = [];
            var iy = [];
            var hn = hist.size() / 2;
            for (var k = hn - 1; k >= 0; k--) {
                var iago = now - hist[k * 2];
                if (iago < 0) { iago = 0; }
                if (iago > 3600) { continue; }
                ix.add(right - (right - left) * iago / 3600.0);
                iy.add(bottom - (bottom - top) * hist[k * 2 + 1] / maxI);
            }
            if (ix.size() >= 2) {
                dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(3);
                for (var i = 0; i + 1 < ix.size(); i++) {
                    dc.drawLine(ix[i], iy[i], ix[i + 1], iy[i + 1]);
                }
                dc.setPenWidth(1);
            }
        }

        var xs = [];
        var ys = [];
        var n = (bg.size() - 1) / 2;
        for (var i = n - 1; i >= 0; i--) {
            var ago = now - bg[1 + i * 2];
            if (ago < 0) {
                ago = 0;
            }
            if (ago > 3600) {
                continue;
            }
            xs.add(right - (right - left) * ago / 3600.0);
            ys.add(graphY(bg[2 + i * 2], top, bottom));
        }
        var m = xs.size();
        if (m == 0) {
            return;
        }

        for (var i = 0; i + 1 < m; i++) {
            dottedSeg(dc, w, xs[i], ys[i], xs[i + 1], ys[i + 1]);
        }

        var hx = xs[m - 1];
        var hy = ys[m - 1];
        // Walk back along the drawn line by a fixed distance so the tail apex
        // always sits on the path, whichever way the line is going.
        var tipLen = w * 0.11;
        var tx = xs[0];
        var ty = ys[0];
        var remain = tipLen;
        for (var i = m - 1; i > 0; i--) {
            var sx = xs[i] - xs[i - 1];
            var sy = ys[i] - ys[i - 1];
            var sl = Math.sqrt(sx * sx + sy * sy);
            if (sl >= remain) {
                var t = remain / sl;
                tx = xs[i] - sx * t;
                ty = ys[i] - sy * t;
                break;
            }
            remain -= sl;
        }
        var dx = hx - tx;
        var dy = hy - ty;
        var len = Math.sqrt(dx * dx + dy * dy);
        if (len < 0.001) {
            len = 1.0;
        }
        var px = -dy / len * (w * 0.015);
        var py = dx / len * (w * 0.015);
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([
            [hx + px, hy + py],
            [hx - px, hy - py],
            [tx, ty]
        ]);
        dc.fillCircle(hx, hy, w * 0.021);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(hx, hy, w * 0.012);
    }

    // Dots along one segment: a dark dot under a white dot, so it reads on the face.
    function dottedSeg(dc, w, x1, y1, x2, y2) {
        var dx = x2 - x1;
        var dy = y2 - y1;
        var len = Math.sqrt(dx * dx + dy * dy);
        var step = w * 0.02;
        var cnt = (len / step).toNumber();
        if (cnt < 1) {
            cnt = 1;
        }
        var shadow = w * 0.013;
        var dot = w * 0.0085;
        for (var i = 0; i <= cnt; i++) {
            var t = i.toFloat() / cnt;
            var x = x1 + dx * t;
            var y = y1 + dy * t;
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, y, shadow);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, y, dot);
        }
    }

    // ---- numbers ----

    function drawDate(dc, w, h) {
        var d = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var label = d.day.format("%d") + "/" + d.month.format("%d");
        dc.setColor(GREY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w * 0.60, h * 0.11, pickFont(dc, label, h * 0.05, w * 0.3), label,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawBattery(dc, w, h) {
        var y = h * 0.11;
        var level = System.getSystemStats().battery;
        var bw = w * 0.1;
        var bh = w * 0.05;
        var x = w / 2 - bw / 2;
        dc.setPenWidth(2);
        dc.setColor(GREY, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(x, y - bh / 2, bw, bh);
        dc.fillRectangle(x + bw, y - bh / 5, w * 0.012, bh * 0.4);
        dc.setColor(level <= 15 ? RED : Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x + 3, y - bh / 2 + 3, (bw - 6) * level / 100.0, bh - 6);
    }

    // Time and glucose side by side, with a big trend arrow next to the number.
    function drawTimeAndGlucose(dc, w, h, bg, age, fresh) {
        var y = h * 0.225;
        var clock = clockText();
        if (!fresh) {
            text(dc, w / 2, y, clock, h * 0.26, w * 0.8, Graphics.COLOR_WHITE);
            return;
        }
        var label = glucoseText(bg[2]);
        var gap = w * 0.05;
        var font = pickFont(dc, clock + label, h * 0.24, w * 0.58);
        var cw = dc.getTextWidthInPixels(clock, font);
        var lw = dc.getTextWidthInPixels(label, font);
        var ar = w * 0.1;
        var total = cw + gap + lw + gap + ar;
        var x = (w - total) / 2;
        var align = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, clock, align);
        dc.setColor(age < LATE ? rangeColour(bg[2]) : GREY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + cw + gap, y, font, label, align);
        if (bg[0] > 0 && age < LATE) {
            dc.setColor(rangeColour(bg[2]), Graphics.COLOR_TRANSPARENT);
            drawArrow(dc, x + cw + gap + lw + gap + ar / 2, y, w * 0.045, bg[0]);
        }
    }

    function drawDetails(dc, w, h, bg, age, now) {
        var y = h * 0.345;
        var withIob = Properties.getValue("iobSource") == 1;
        var msg = deltaText(bg) + "  " + age + "m";
        if (withIob) {
            var iob = Storage.getValue("iob");
            var iobAge = iob == null ? null : minutesSince(isoToSeconds(iob[1]), now);
            if (iobAge != null && iobAge < OLD) {
                msg = msg + "   IOB " + iob[0].format("%.2f");
            }
        }
        textEmph(dc, w / 2, y, msg, h * 0.08, w * 0.7);
    }

    function drawBody(dc, w, h) {
        var y = h * 0.87;
        var hr = null;
        var info = Activity.getActivityInfo();
        if (info != null) {
            hr = info.currentHeartRate;
        }
        var steps = ActivityMonitor.getInfo().steps;
        var r = w * 0.016;

        var x = w * 0.28;
        dc.setColor(RED, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x - r * 0.9, y - r * 0.5, r);
        dc.fillCircle(x + r * 0.9, y - r * 0.5, r);
        dc.fillPolygon([[x - r * 1.85, y], [x + r * 1.85, y], [x, y + r * 2.1]]);
        textEmph(dc, w * 0.4, y, hr == null ? "--" : hr.toString(), h * 0.09, w * 0.14);

        x = w * 0.57;
        dc.setColor(GREEN, Graphics.COLOR_TRANSPARENT);
        dc.fillEllipse(x - r, y + r * 0.6, r * 0.75, r * 1.4);
        dc.fillEllipse(x + r, y - r * 0.6, r * 0.75, r * 1.4);
        textEmph(dc, w * 0.72, y, steps == null ? "--" : steps.toString(), h * 0.09, w * 0.2);
    }

    function drawArrow(dc, cx, cy, r, trend) {
        var degrees = [-90, -90, -45, 0, 45, 90, 90][trend - 1];
        var a = degrees * Math.PI / 180.0;
        if (trend == 1 || trend == 7) {
            arrowShape(dc, cx - r * 0.75, cy, r, a);
            arrowShape(dc, cx + r * 0.75, cy, r, a);
        } else {
            arrowShape(dc, cx, cy, r, a);
        }
    }

    function arrowShape(dc, cx, cy, r, a) {
        var shape = [[1.0, 0.0], [0.1, -0.75], [0.1, -0.22], [-1.0, -0.22],
            [-1.0, 0.22], [0.1, 0.22], [0.1, 0.75]];
        var c = Math.cos(a);
        var s = Math.sin(a);
        var pts = [];
        for (var i = 0; i < shape.size(); i++) {
            var px = shape[i][0] * r;
            var py = shape[i][1] * r;
            pts.add([cx + px * c - py * s, cy + px * s + py * c]);
        }
        dc.fillPolygon(pts);
    }

    // ---- helpers (shared shape with Larva Glucose) ----

    // Thicker white text with a black outline, for readability over the emoji.
    function textEmph(dc, x, y, label, maxHeight, maxWidth) {
        var f = pickFont(dc, label, maxHeight, maxWidth);
        var a = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        for (var ox = -2; ox <= 2; ox += 2) {
            for (var oy = -2; oy <= 2; oy += 2) {
                dc.drawText(x + ox, y + oy, f, label, a);
            }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x - 1, y, f, label, a);
        dc.drawText(x + 1, y, f, label, a);
        dc.drawText(x, y, f, label, a);
    }

    function text(dc, x, y, label, maxHeight, maxWidth, colour) {
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, pickFont(dc, label, maxHeight, maxWidth), label,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function pickFont(dc, label, maxHeight, maxWidth) {
        var fonts = [Graphics.FONT_NUMBER_THAI_HOT, Graphics.FONT_NUMBER_HOT,
            Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_NUMBER_MILD, Graphics.FONT_LARGE,
            Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY];
        var digitFirst = label.length() > 0 && "0123456789".find(label.substring(0, 1)) != null;
        var start = digitFirst && label.find(" ") == null ? 0 : 4;
        for (var i = start; i < fonts.size(); i++) {
            if (dc.getFontHeight(fonts[i]) <= maxHeight
                    && dc.getTextWidthInPixels(label, fonts[i]) <= maxWidth) {
                return fonts[i];
            }
        }
        return Graphics.FONT_XTINY;
    }

    function fitGraph(bg, now) {
        var lo = bg[2];
        var hi = bg[2];
        for (var i = 1; i + 1 < bg.size(); i += 2) {
            if (now - bg[i] <= 3600) {
                var v = bg[i + 1];
                lo = v < lo ? v : lo;
                hi = v > hi ? v : hi;
            }
        }
        if (hi - lo < 54) {
            lo = (lo + hi - 54) / 2;
            hi = lo + 54;
        }
        mGraphLow = lo;
        mGraphHigh = hi;
    }

    function graphY(v, top, bottom) {
        return bottom - (bottom - top) * (v - mGraphLow) / (mGraphHigh - mGraphLow).toFloat();
    }

    function rangeColour(v) {
        return v < mLow ? RED : (v > mHigh ? YELLOW : GREEN);
    }

    function glucoseText(v) {
        if (Properties.getValue("mmol")) {
            return (v / 18.0182).format("%.1f");
        }
        return v.format("%d");
    }

    function deltaText(bg) {
        for (var i = 3; i + 1 < bg.size(); i += 2) {
            var gap = bg[1] - bg[i];
            if (gap >= 240) {
                if (gap > 660) {
                    break;
                }
                var d = (bg[2] - bg[i + 1]) * 300.0 / gap;
                if (Properties.getValue("mmol")) {
                    return (d / 18.0182).format("%+.1f");
                }
                return d.format("%+.0f");
            }
        }
        return "";
    }

    function clockText() {
        var t = System.getClockTime();
        return timeText(t.hour, t.min);
    }

    function timeText(hr, m) {
        if (!System.getDeviceSettings().is24Hour) {
            hr = hr % 12;
            if (hr == 0) {
                hr = 12;
            }
        }
        return hr + ":" + m.format("%02d");
    }

    function minutesSince(seconds, now) {
        if (seconds == null || seconds > now + 300) {
            return null;
        }
        return seconds > now ? 0 : (now - seconds) / 60;
    }

    function isoToSeconds(s) {
        if (s == null || s.length() < 19) {
            return null;
        }
        return Gregorian.moment({
            :year => s.substring(0, 4).toNumber(),
            :month => s.substring(5, 7).toNumber(),
            :day => s.substring(8, 10).toNumber(),
            :hour => s.substring(11, 13).toNumber(),
            :minute => s.substring(14, 16).toNumber(),
            :second => s.substring(17, 19).toNumber()
        }).value();
    }

    function problemText(age) {
        var err = Storage.getValue("bgErr");
        if (err == null) {
            return age == null ? "WAITING FOR DATA" : "LAST " + age + " MIN AGO";
        }
        if (err instanceof Lang.String) {
            return err;
        }
        if (err == -104) {
            return "PHONE NOT CONNECTED";
        }
        if (err == -300 || err == -2) {
            return "PHONE TIMED OUT";
        }
        return "ERROR " + err;
    }
}
