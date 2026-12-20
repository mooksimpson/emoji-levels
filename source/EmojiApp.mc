using Toybox.Application;
using Toybox.Application.Properties;
using Toybox.Application.Storage;
using Toybox.Background;
using Toybox.StringUtil;
using Toybox.Time;
using Toybox.WatchUi;

// Starts the face, asks the watch to run Fetcher every 5 minutes (the fastest
// Garmin allows), and stores whatever comes back.
(:background)
class EmojiApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() {
        prepareLogins();
        Background.registerForTemporalEvent(new Time.Duration(300));
        return [new EmojiView()];
    }

    function getServiceDelegate() {
        return [new Fetcher()];
    }

    function onSettingsChanged() {
        prepareLogins();
        WatchUi.requestUpdate();
    }

    // If a source or login changed, forget everything fetched with the old one.
    function prepareLogins() {
        var bgKey = setting("bgSource") + "|" + setting("dexUser")
            + "|" + setting("dexPass") + "|" + setting("dexUs");
        var bgHash = bgKey.hashCode();
        if (Storage.getValue("bgHash") != bgHash) {
            Storage.setValue("bgHash", bgHash);
            Storage.deleteValue("bg");
            Storage.deleteValue("bgErr");
            Storage.deleteValue("dexAcct");
            Storage.deleteValue("dexSid");
            Storage.setValue("dexFails", 0);
        }
        var login = setting("cxUser") + ":" + setting("cxPass");
        Storage.setValue("cxAuth", "Basic " + StringUtil.encodeBase64(login));
        if (Properties.getValue("iobSource") != 1) {
            Storage.deleteValue("iob");
            Storage.deleteValue("iobHist");
        }
    }

    // A blank text setting can come back as null.
    function setting(name) {
        var v = Properties.getValue(name);
        return v == null ? "" : v.toString();
    }

    function onBackgroundData(data) {
        if (data == null) {
            return;
        }
        if (data["bg"] != null) {
            Storage.setValue("bg", data["bg"]);
            Storage.deleteValue("bgErr");
        } else if (data["bgErr"] != null) {
            Storage.setValue("bgErr", data["bgErr"]);
        }
        if (data["iob"] != null) {
            Storage.setValue("iob", data["iob"]);
            var nowS = Time.now().value();
            var hist = Storage.getValue("iobHist");
            var merged = [nowS, data["iob"][0]];
            if (hist != null) {
                for (var i = 0; i + 1 < hist.size(); i += 2) {
                    if (nowS - hist[i] <= 10800) {   // keep last 3 hours
                        merged.add(hist[i]);
                        merged.add(hist[i + 1]);
                    }
                }
            }
            Storage.setValue("iobHist", merged);
        }
        if (data["dexAcct"] != null) {
            Storage.setValue("dexAcct", data["dexAcct"]);
        }
        if (data["dexSid"] != null) {
            Storage.setValue("dexSid", data["dexSid"]);
            Storage.setValue("dexFails", 0);
        }
        if (data["dexRejected"] != null) {
            var fails = Storage.getValue("dexFails");
            Storage.setValue("dexFails", (fails == null ? 0 : fails) + 1);
            Storage.deleteValue("dexAcct");
            Storage.deleteValue("dexSid");
        }
        WatchUi.requestUpdate();
    }
}
