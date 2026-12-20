using Toybox.Application.Properties;
using Toybox.Application.Storage;
using Toybox.Background;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;

// Runs in the background: glucose first, then IOB, then hands both back.
(:background)
class Fetcher extends System.ServiceDelegate {

    var mOut = {};
    var mStep = "";
    var mAcct = null;
    var mSid = null;
    var mRetried = false;

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() {
        if (Properties.getValue("bgSource") == 1) {
            startDexcom();
        } else {
            Communications.makeWebRequest(
                "http://127.0.0.1:17580/sgv.json",
                { "count" => "24", "brief_mode" => "Y" },
                {
                    :method => Communications.HTTP_REQUEST_METHOD_GET,
                    :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
                },
                method(:onXdrip));
        }
    }

    // ---- xDrip+ ----

    function onXdrip(code, data) {
        if (code == 200 && data instanceof Lang.Array) {
            keepReadings(data, "date", "sgv", "direction");
        } else {
            mOut["bgErr"] = code == 200 ? "NO READINGS" : code;
        }
        fetchIob();
    }

    // ---- Dexcom Share: account id, then session id, then readings ----

    function startDexcom() {
        var user = Properties.getValue("dexUser");
        var pass = Properties.getValue("dexPass");
        if (user == null || user.length() == 0 || pass == null || pass.length() == 0) {
            mOut["bgErr"] = "NO DEXCOM LOGIN";
            fetchIob();
            return;
        }
        // Dexcom locks accounts after repeated bad passwords, so give up after 3.
        var fails = Storage.getValue("dexFails");
        if (fails != null && fails >= 3) {
            mOut["bgErr"] = "DEXCOM LOGIN BAD";
            fetchIob();
            return;
        }
        mAcct = Storage.getValue("dexAcct");
        mSid = Storage.getValue("dexSid");
        if (mSid != null) {
            dexRead();
        } else if (mAcct != null) {
            dexLogin("session", true);
        } else {
            dexLogin("account", true);
        }
    }

    function dexUrl(path) {
        var host = Properties.getValue("dexUs") ? "share2" : "shareous1";
        return "https://" + host + ".dexcom.com/ShareWebServices/Services/" + path;
    }

    // Dexcom answers with a bare quoted string. Some Garmin phone app versions
    // only accept that as text, others only as JSON, so try text then JSON.
    function dexLogin(step, asText) {
        mStep = step;
        var body = {
            "password" => Properties.getValue("dexPass"),
            "applicationId" => "d89443d2-327c-4a6f-89e5-496bbb0317db"
        };
        var path;
        if (step.equals("account")) {
            body["accountName"] = Properties.getValue("dexUser");
            path = "General/AuthenticatePublisherAccount";
        } else {
            body["accountId"] = mAcct;
            path = "General/LoginPublisherAccountById";
        }
        Communications.makeWebRequest(dexUrl(path), body, {
            :method => Communications.HTTP_REQUEST_METHOD_POST,
            :headers => { "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
            :responseType => asText
                ? Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN
                : Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        }, asText ? method(:onDexLoginText) : method(:onDexLogin));
    }

    function onDexLoginText(code, data) {
        if (code == -400) {
            dexLogin(mStep, false);
        } else {
            onDexLogin(code, data);
        }
    }

    function onDexLogin(code, data) {
        var id = null;
        if (code == 200 && data instanceof Lang.String) {
            id = data.length() == 38 ? data.substring(1, 37) : data;
        }
        if (id == null || id.length() != 36 || id.substring(0, 8).equals("00000000")) {
            mOut["bgErr"] = code == 200 ? "DEXCOM LOGIN BAD" : code;
            if (code == 200 || code >= 400) {
                mOut["dexRejected"] = true;
            }
            fetchIob();
            return;
        }
        if (mStep.equals("account")) {
            mAcct = id;
            mOut["dexAcct"] = id;
            dexLogin("session", true);
        } else {
            mSid = id;
            mOut["dexSid"] = id;
            dexRead();
        }
    }

    function dexRead() {
        Communications.makeWebRequest(
            dexUrl("Publisher/ReadPublisherLatestGlucoseValues"),
            { "sessionId" => mSid, "minutes" => 120, "maxCount" => 24 },
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => { "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onDexRead));
    }

    function onDexRead(code, data) {
        if (code == 200 && data instanceof Lang.Array) {
            keepReadings(data, "ST", "Value", "Trend");
        } else if (code >= 400 && !mRetried) {
            // Session expired: log in again, once.
            mRetried = true;
            dexLogin(mAcct == null ? "account" : "session", true);
            return;
        } else {
            mOut["bgErr"] = code;
        }
        fetchIob();
    }

    // ---- Both sources end up as [trend, t0, v0, t1, v1, ...], newest first ----

    function keepReadings(list, timeKey, valueKey, trendKey) {
        var out = [0];
        for (var i = 0; i < list.size() && i < 24; i++) {
            var t = toSeconds(list[i][timeKey]);
            var v = list[i][valueKey];
            if (t != null && v != null) {
                if (out.size() == 1) {
                    out[0] = trendNumber(list[i][trendKey]);
                }
                out.add(t);
                out.add(v.toNumber());
            }
        }
        if (out.size() > 1) {
            mOut["bg"] = out;
        } else {
            mOut["bgErr"] = "NO READINGS";
        }
    }

    // Accepts milliseconds, or Dexcom's "Date(1656085432000)".
    function toSeconds(raw) {
        if (raw == null) {
            return null;
        }
        if (raw instanceof Lang.String) {
            var a = raw.find("(");
            if (a == null) {
                return null;
            }
            raw = raw.substring(a + 1, a + 14);
        }
        var ms = raw.toLong();
        return ms == null ? null : (ms / 1000).toNumber();
    }

    // 1 = double up ... 4 = flat ... 7 = double down, 0 = unknown
    function trendNumber(raw) {
        var names = ["DoubleUp", "SingleUp", "FortyFiveUp", "Flat",
            "FortyFiveDown", "SingleDown", "DoubleDown"];
        for (var i = 0; i < names.size(); i++) {
            if (names[i].equals(raw)) {
                return i + 1;
            }
        }
        return raw instanceof Lang.Number && raw >= 1 && raw <= 7 ? raw : 0;
    }

    // ---- Insulin on board, read only, from ControlX2 ----

    function fetchIob() {
        if (Properties.getValue("iobSource") != 1) {
            Background.exit(mOut);
            return;
        }
        Communications.makeWebRequest(
            "http://127.0.0.1:18282/api/pump/current",
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => { "Authorization" => Storage.getValue("cxAuth") },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onIob));
    }

    function onIob(code, data) {
        if (code == 200 && data instanceof Lang.Dictionary
                && data["iobUnits"] != null && data["lastMessageTime"] != null) {
            mOut["iob"] = [data["iobUnits"].toFloat(), data["lastMessageTime"]];
        }
        Background.exit(mOut);
    }
}
