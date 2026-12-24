.pragma library

// Sunrise and sunset from a place and a date, computed here: no network.
// The usual sunrise equation (accurate to a minute or two away from the poles).

var RAD = Math.PI / 180;
var DAY = 86400000;
var J2000 = 946728000000; // 2000-01-01 12:00 UTC

function _day(noonIndex, lat, lon) {
    var solar = noonIndex - lon / 360;
    var m = (357.5291 + 0.98560028 * solar) % 360;
    var center = 1.9148 * Math.sin(m * RAD) + 0.02 * Math.sin(2 * m * RAD) + 0.0003 * Math.sin(3 * m * RAD);
    var ecliptic = (m + center + 180 + 102.9372) % 360;
    var transit = solar + 0.0053 * Math.sin(m * RAD) - 0.0069 * Math.sin(2 * ecliptic * RAD);
    var sinDec = Math.sin(ecliptic * RAD) * Math.sin(23.4397 * RAD);
    var cosDec = Math.cos(Math.asin(sinDec));
    var cosHour = (Math.sin(-0.833 * RAD) - Math.sin(lat * RAD) * sinDec) / (Math.cos(lat * RAD) * cosDec);
    if (cosHour > 1) return { polar: "night" };
    if (cosHour < -1) return { polar: "day" };
    var half = Math.acos(cosHour) / RAD / 360;
    return { polar: "", rise: J2000 + (transit - half) * DAY, set: J2000 + (transit + half) * DAY };
}

// Whether the sun is down at `now` (ms) and when that changes next (ms).
function phase(now, lat, lon) {
    var today = Math.round((now - J2000) / DAY + lon / 360);
    var events = [];
    for (var i = -1; i <= 2; i++) {
        var d = _day(today + i, lat, lon);
        if (d.polar) {
            if (i === 0) return { night: d.polar === "night", next: now + DAY / 4 };
            continue;
        }
        events.push({ at: d.rise, night: false }, { at: d.set, night: true });
    }
    events.sort(function(a, b) { return a.at - b.at; });
    var night = !events[0].night;
    for (var j = 0; j < events.length; j++) {
        if (events[j].at > now) return { night: night, next: events[j].at };
        night = events[j].night;
    }
    return { night: night, next: now + DAY / 4 };
}

// Used when no place is known: 19:00 to 07:00 local time, as automatic appearance does.
function clockPhase(now) {
    var d = new Date(now);
    var h = d.getHours();
    var night = h >= 19 || h < 7;
    d.setHours(night ? 7 : 19, 0, 0, 0);
    if (d.getTime() <= now) d.setDate(d.getDate() + 1);
    return { night: night, next: d.getTime() };
}

function _angle(text, degreeDigits) {
    var sign = text.charAt(0) === "-" ? -1 : 1;
    var digits = text.slice(1);
    var rest = digits.slice(degreeDigits);
    return sign * (Number(digits.slice(0, degreeDigits)) + Number(rest.slice(0, 2)) / 60 + Number(rest.slice(2) || 0) / 3600);
}

// Coordinates of a time zone's main city, from the text of zone.tab or zone1970.tab.
// `zone` may be the path /etc/localtime points to.
function zonePlace(table, zone) {
    var name = String(zone || "").trim().replace(/^.*\/zoneinfo\//, "").replace(/^(posix|right)\//, "");
    if (!name) return null;
    var lines = String(table || "").split("\n");
    for (var i = 0; i < lines.length; i++) {
        if (lines[i].charAt(0) === "#") continue;
        var fields = lines[i].split("\t");
        if (fields.length < 3 || fields[2].trim() !== name) continue;
        var m = fields[1].match(/^([+-]\d{4}(?:\d{2})?)([+-]\d{5}(?:\d{2})?)$/);
        return m ? { lat: _angle(m[1], 2), lon: _angle(m[2], 3) } : null;
    }
    return null;
}

// "40.4,-3.7" as WeatherState keeps it.
function parsePlace(text) {
    var m = String(text || "").match(/^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$/);
    if (!m) return null;
    var lat = Number(m[1]), lon = Number(m[2]);
    return Math.abs(lat) <= 90 && Math.abs(lon) <= 180 ? { lat: lat, lon: lon } : null;
}
