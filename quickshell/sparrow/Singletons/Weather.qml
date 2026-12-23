pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Live weather for the pill's hover glance, served by Open-Meteo with no API key.
 * Weather is opt-in by location: with no `Flags.weatherCity`, this singleton stays
 * unconfigured and makes no network request. A chosen city is geocoded over HTTPS;
 * resolved coordinates are cached against that exact city and forecasts refresh
 * every 20 minutes.
 *
 * Everything is async through `Process` + `curl`, mirroring how Sysmon and Devices
 * fetch, so startup never blocks on a slow or absent connection. Every JSON parse
 * is guarded: a partial body or network blip leaves the last good values in place
 * and `ready` simply stays false until the first clean fetch lands.
 *
 * Conditions map to Sparrow's vector weather icons via `glyphFor`, with
 * `labelFor` giving the short English word.
 */
Singleton {
    id: root

    readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/sparrow-shell"

    property int tempNow: 0
    property int codeNow: 0
    property int humidity: -1
    property bool isDay: true
    property string city: ""
    property var hourly: []
    property var daily: []
    property bool ready: false

    property real lat: 0
    property real lon: 0
    property bool located: false
    property int revision: 0
    property string phase: "unconfigured"
    property double lastUpdated: 0
    property double clock: Date.now()
    readonly property int refreshInterval: 1200000
    readonly property bool stale: ready && (phase === "offline"
        || clock - lastUpdated >= 2 * refreshInterval)
    readonly property bool configured: Flags.weatherCity.trim().length > 0

    /** Map a WMO weather code to the matching vector weather icon. */
    function glyphFor(code, day) {
        if (code === 0)
            return day ? "sun" : "moon";
        if (code <= 3)
            return "cloud";
        if (code === 45 || code === 48)
            return "cloud-fog";
        if (code >= 95)
            return "cloud-lightning";
        if ((code >= 71 && code <= 77) || code === 85 || code === 86)
            return "cloud-snow";
        if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82))
            return "cloud-rain";
        return "cloud";
    }

    /** Short english word for a WMO weather code, for labels and accessibility. */
    function labelFor(code) {
        if (code === 0)
            return "Clear";
        if (code <= 3)
            return "Cloudy";
        if (code === 45 || code === 48)
            return "Fog";
        if (code >= 95)
            return "Thunder";
        if ((code >= 71 && code <= 77) || code === 85 || code === 86)
            return "Snow";
        if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82))
            return "Rain";
        return "Cloudy";
    }

    /** Persist resolved coordinates so a restart skips the location round-trip. */
    function writeLoc() {
        locCache.setText(JSON.stringify({ query: Flags.weatherCity.trim().toLowerCase(),
            city: root.city, lat: root.lat, lon: root.lon }));
    }

    function fetchWeather() {
        if (!located || !configured || wxProc.running)
            return;
        wxProc.revision = root.revision;
        if (!ready)
            root.phase = "forecast";
        wxProc.running = true;
    }

    /** Only reuse a coordinate cache created for the currently configured city. */
    Component.onCompleted: {
        if (!root.configured)
            return;
        try {
            var c = JSON.parse(locCache.text());
            if (c && c.query === Flags.weatherCity.trim().toLowerCase()
                    && typeof c.lat === "number" && typeof c.lon === "number") {
                root.city = c.city || "";
                root.lat = c.lat;
                root.lon = c.lon;
                root.located = true;
                root.fetchWeather();
                return;
            }
        } catch (e) {}
        root.locate();
    }

    FileView {
        id: locCache
        path: root.cacheDir + "/weather-loc.json"
        blockLoading: true
        printErrors: false
    }

    function locate() {
        if (!configured || geoProc.running)
            return;
        geoProc.revision = root.revision;
        root.phase = "locating";
        geoProc.running = true;
    }

    function retry() {
        if (!configured)
            return;
        if (located)
            fetchWeather();
        else
            locate();
    }

    function locationChanged() {
        root.revision++;
        root.ready = false;
        root.located = false;
        root.city = "";
        root.humidity = -1;
        root.hourly = [];
        root.daily = [];
        root.lastUpdated = 0;
        root.phase = configured ? "locating" : "unconfigured";
        locate();
    }

    Connections {
        target: Flags
        function onWeatherCityChanged() { root.locationChanged(); }
    }

    Process {
        id: geoProc
        property int revision: -1
        command: ["curl", "-fsS", "--max-time", "8", "-G",
            "https://geocoding-api.open-meteo.com/v1/search",
            "--data-urlencode", "name=" + Flags.weatherCity.trim(),
            "--data-urlencode", "count=1"]
        stdout: StdioCollector { id: geoOutput }
        onExited: function(exitCode) {
            if (revision !== root.revision) {
                Qt.callLater(root.locate);
                return;
            }
            root.phase = "offline";
            if (exitCode !== 0)
                return;
            try {
                const response = JSON.parse(geoOutput.text);
                if (!response || response.error)
                    return;
                const results = response.results;
                if ((Array.isArray(results) && results.length === 0)
                        || (results === undefined && Number.isFinite(response.generationtime_ms))) {
                    root.phase = "notFound";
                    return;
                }
                const result = Array.isArray(results) ? results[0] : null;
                if (!result || !Number.isFinite(result.latitude) || !Number.isFinite(result.longitude))
                    return;
                root.city = result.name || Flags.weatherCity.trim();
                root.lat = result.latitude;
                root.lon = result.longitude;
                root.located = true;
                root.writeLoc();
                root.phase = "forecast";
                root.fetchWeather();
            } catch (error) {}
        }
    }

    Process {
        id: wxProc
        property int revision: -1
        command: ["curl", "-fsS", "--max-time", "10",
            "https://api.open-meteo.com/v1/forecast?latitude=" + root.lat
            + "&longitude=" + root.lon
            + "&current=temperature_2m,weather_code,is_day,relative_humidity_2m"
            + "&hourly=temperature_2m,weather_code&forecast_hours=24"
            + "&daily=weather_code,temperature_2m_max,relative_humidity_2m_mean&forecast_days=5&timezone=auto"]
        stdout: StdioCollector { id: forecastOutput }
        onExited: function(exitCode) {
            if (revision !== root.revision) {
                Qt.callLater(root.fetchWeather);
                return;
            }
            root.phase = "offline";
            if (exitCode !== 0)
                return;
            try {
                var d = JSON.parse(forecastOutput.text);
                var cur = d.current;
                if (d.error || !cur || !Number.isFinite(cur.temperature_2m)
                        || !Number.isInteger(cur.weather_code))
                    return;
                var rows = [];
                var h = d.hourly;
                if (h && h.time && h.temperature_2m && h.weather_code) {
                    var n = Math.min(h.time.length, h.temperature_2m.length, h.weather_code.length);
                    for (var i = 0; i < n; i++) {
                        if (typeof h.time[i] !== "string" || !Number.isFinite(h.temperature_2m[i])
                                || !Number.isInteger(h.weather_code[i]))
                            continue;
                        rows.push({
                            hour: h.time[i].slice(11, 13),
                            temp: Math.round(h.temperature_2m[i]),
                            code: h.weather_code[i]
                        });
                    }
                }
                var days = [];
                var dd = d.daily;
                if (dd && dd.time && dd.weather_code && dd.temperature_2m_max) {
                    var dn = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
                    var m = Math.min(dd.time.length, dd.weather_code.length, dd.temperature_2m_max.length);
                    for (var j = 0; j < m; j++) {
                        const dayIndex = new Date(dd.time[j] + "T12:00:00").getDay();
                        if (!Number.isFinite(dayIndex) || !Number.isInteger(dd.weather_code[j])
                                || !Number.isFinite(dd.temperature_2m_max[j]))
                            continue;
                        const rh = dd.relative_humidity_2m_mean?.[j];
                        days.push({
                            day: dn[dayIndex],
                            code: dd.weather_code[j],
                            temp: Math.round(dd.temperature_2m_max[j]),
                            rh: Number.isFinite(rh) && rh >= 0 && rh <= 100 ? Math.round(rh) : -1
                        });
                    }
                }
                root.tempNow = Math.round(cur.temperature_2m);
                root.codeNow = cur.weather_code;
                const humidity = cur.relative_humidity_2m;
                root.humidity = Number.isFinite(humidity) && humidity >= 0 && humidity <= 100
                    ? Math.round(humidity) : -1;
                root.isDay = cur.is_day === 1;
                root.hourly = rows;
                root.daily = days;
                root.lastUpdated = Date.now();
                root.clock = root.lastUpdated;
                root.ready = true;
                root.phase = "ready";
            } catch (error) {}
        }
    }

    Timer {
        interval: 60000
        running: root.ready
        repeat: true
        onTriggered: root.clock = Date.now()
    }

    Timer {
        interval: root.refreshInterval
        running: root.located
        repeat: true
        onTriggered: root.fetchWeather()
    }
}
