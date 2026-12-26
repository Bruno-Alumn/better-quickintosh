.pragma library

// Alarms are checked once a minute. A laptop that slept, or a busy shell, can skip minutes, so
// look at every minute since the last check, but not further back than this: an alarm that
// rings long after its time only confuses.
var CATCH_UP_MINUTES = 10;

// The enabled alarms due in the minutes after `lastMinute` up to `now`, newest first.
// Minutes count from the epoch. `lastMinute` < 0: only the current minute.
function due(alarms, lastMinute, now) {
    var current = Math.floor(now / 60000);
    var first = lastMinute < 0 || lastMinute > current ? current : Math.max(lastMinute + 1, current - CATCH_UP_MINUTES);
    var today = new Date(now);
    var found = [];
    // The moment of each day's alarm: when the clocks change, an hour comes twice or not at all.
    for (var back = 0; back < 2; back++) {
        for (var i = 0; i < alarms.length; i++) {
            var a = alarms[i];
            if (!a || !a.enabled) continue;
            var days = a.repeatDays || [];
            if (days.length > 0 && days.indexOf(new Date(today.getFullYear(), today.getMonth(), today.getDate() - back).getDay()) === -1) continue;
            var minute = Math.floor(new Date(today.getFullYear(), today.getMonth(), today.getDate() - back, a.hour, a.minute).getTime() / 60000);
            if (minute >= first && minute <= current) found.push({ alarm: a, minute: minute });
        }
    }
    return found.sort(function(x, y) { return y.minute - x.minute }).map(function(x) { return x.alarm });
}

// Milliseconds until just after the next full minute.
function untilNextMinute(now) {
    return 60000 - now % 60000 + 50;
}

// "7:30", "07.30", "730" or "7" as [hour, minute]; null for anything else.
function parseTime(text) {
    const m = /^\s*(\d{1,2})\s*[:.h ]?\s*(\d{2})?\s*$/.exec(text)
    if (!m) return null
    const hour = Number(m[1]), minute = Number(m[2] || 0)
    return hour < 24 && minute < 60 ? [hour, minute] : null
}
