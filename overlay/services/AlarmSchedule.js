.pragma library

// Alarms are checked once a minute. A laptop that slept, or a busy shell, can skip minutes, so
// look at every minute since the last check, but not further back than this: an alarm that
// rings long after its time only confuses.
var CATCH_UP_MINUTES = 10;

// When the clock shows this time on this day. Of the two on a night in autumn it is the first; where a night in
// spring has none, as much later as was skipped. Qt and other engines choose differently here.
function moment(year, month, day, hour, minute) {
    var at = new Date(year, month, day, hour, minute).getTime();
    var shown = new Date(at);
    var early = hour * 60 + minute - shown.getHours() * 60 - shown.getMinutes();
    if (early < -720) early += 1440;
    if (early > 0) return at + early * 60000;
    for (var shift = 60; early === 0 && shift >= 30; shift -= 30) {
        var before = new Date(at - shift * 60000);
        if (before.getHours() === hour && before.getMinutes() === minute) return before.getTime();
    }
    return at;
}

// The enabled alarms due in the minutes after `lastMinute` up to `now`, newest first.
// Minutes count from the epoch. `lastMinute` < 0: only the current minute.
function due(alarms, lastMinute, now) {
    var current = Math.floor(now / 60000);
    var first = lastMinute < 0 || lastMinute > current ? current : Math.max(lastMinute + 1, current - CATCH_UP_MINUTES);
    var today = new Date(now);
    var found = [];
    for (var back = 0; back < 2; back++) {
        // Its weekday at noon: there are midnights that do not exist.
        var day = new Date(today.getFullYear(), today.getMonth(), today.getDate() - back, 12);
        for (var i = 0; i < alarms.length; i++) {
            var a = alarms[i];
            if (!a || !a.enabled) continue;
            var days = a.repeatDays || [];
            if (days.length > 0 && days.indexOf(day.getDay()) === -1) continue;
            // A snooze knows its minute.
            if (a.at && back > 0) continue;
            var minute = a.at || Math.floor(moment(day.getFullYear(), day.getMonth(), day.getDate(), a.hour, a.minute) / 60000);
            if (minute >= first && minute <= current) found.push({ alarm: a, minute: minute });
        }
    }
    return found.sort(function(x, y) { return y.minute - x.minute }).map(function(x) { return x.alarm });
}

// Milliseconds until just after the next full minute.
function untilNextMinute(now) {
    return 60000 - now % 60000 + 50;
}

// "7:30", "07.30", "730", "7", "7:30 PM" or "7 p. m." as [hour, minute]; null for anything else.
function parseTime(text) {
    const m = /^\s*(\d{1,2})\s*[:.h ]?\s*(\d{2})?\s*(?:([ap])\.?\s*m\.?)?\s*$/i.exec(text)
    if (!m || m[3] && (m[1] < 1 || m[1] > 12)) return null
    const hour = m[3] ? m[1] % 12 + (/p/i.test(m[3]) ? 12 : 0) : Number(m[1]), minute = Number(m[2] || 0)
    return hour < 24 && minute < 60 ? [hour, minute] : null
}

// A time that can be typed again as it is shown: "19:30", or "7:30 PM" for a clock with 12 hours.
function timeText(hour, minute, twelve) {
    const minutes = ":" + String(minute).padStart(2, "0")
    return twelve ? (hour % 12 || 12) + minutes + (hour < 12 ? " AM" : " PM") : String(hour).padStart(2, "0") + minutes
}
