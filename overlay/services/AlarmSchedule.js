.pragma library

// Alarms are checked once a minute. A laptop that slept, or a busy shell, can skip minutes, so
// look at every minute since the last check, but not further back than this: an alarm that
// rings long after its time only confuses.
var CATCH_UP_MINUTES = 10;

// The enabled alarms due in the minutes after `lastMinute` up to `now`, newest first.
// Minutes count from the epoch. `lastMinute` < 0: only the current minute.
function due(alarms, lastMinute, now) {
    var current = Math.floor(now / 60000);
    var found = [];
    var first = lastMinute < 0 || lastMinute > current ? current : Math.max(lastMinute + 1, current - CATCH_UP_MINUTES);
    for (var minute = current; minute >= first; minute--) {
        var at = new Date(minute * 60000);
        for (var i = 0; i < alarms.length; i++) {
            var a = alarms[i];
            if (!a || !a.enabled || a.hour !== at.getHours() || a.minute !== at.getMinutes()) continue;
            var days = a.repeatDays || [];
            if (days.length > 0 && days.indexOf(at.getDay()) === -1) continue;
            if (found.indexOf(a) === -1) found.push(a);
        }
    }
    return found;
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
