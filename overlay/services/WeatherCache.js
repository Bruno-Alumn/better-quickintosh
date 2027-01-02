.pragma library

var HOUR = 3600000;
// The forecast covers 7 days; after two it says too little about now.
var MAX_AGE = 48 * HOUR;

// An open-meteo answer fetched at `at` (ms), as it reads at `now`. Null when it is unusable.
// Within the first hour these are the measured values, later the forecast for this hour.
// The answer is in degrees Celsius; what comes out is in `fahrenheit`, if that is true.
function view(json, at, now, fahrenheit) {
    var degrees = function (celsius) { return fahrenheit ? celsius * 9 / 5 + 32 : celsius; };
    if (!json || !json.current || !(now - at < MAX_AGE) || at - now > HOUR) return null;
    var c = json.current, stale = now - at >= HOUR;
    var result = {
        temp: degrees(c.temperature_2m), feelsLike: degrees(c.apparent_temperature), humidity: c.relative_humidity_2m,
        wind: c.wind_speed_10m, code: c.weather_code, isDay: c.is_day !== 0,
        hourly: [], forecast: [], sunrise: "", sunset: ""
    };
    // Times in the answer are local to the place, without an offset.
    var local = new Date(now + (Number(json.utc_offset_seconds) || 0) * 1000).toISOString();
    var h = json.hourly;
    if (h && h.time) {
        var start = -1;
        for (var i = 0; i < h.time.length && start < 0; i++)
            if (h.time[i].substring(0, 13) === local.substring(0, 13)) start = i;
        if (stale) {
            if (start < 0) return null;
            result.temp = result.feelsLike = degrees(h.temperature_2m[start]);
            result.code = h.weather_code[start];
            result.isDay = h.is_day[start] !== 0;
        }
        for (var j = Math.max(0, start); j < h.time.length && result.hourly.length < 6; j++)
            result.hourly.push({ time: h.time[j], temp: Math.round(degrees(h.temperature_2m[j])), code: h.weather_code[j], isDay: h.is_day[j] !== 0 });
    }
    var d = json.daily;
    if (d && d.time) {
        var today = local.substring(0, 10);
        for (var k = 0; k < d.time.length; k++) {
            if (d.time[k] < today) continue;
            if (!result.forecast.length) {
                if (d.sunrise && d.sunrise[k]) result.sunrise = d.sunrise[k].split("T")[1];
                if (d.sunset && d.sunset[k]) result.sunset = d.sunset[k].split("T")[1];
            }
            result.forecast.push({ date: d.time[k], code: d.weather_code[k], tempMax: Math.round(degrees(d.temperature_2m_max[k])), tempMin: Math.round(degrees(d.temperature_2m_min[k])) });
        }
    }
    return result;
}
