pragma Singleton

import Quickshell
import Quickshell.Io
import qs.services as Native
import QtQuick

Singleton {
    id: root

    property var items: []
    property int seq: 1

    signal due(var item)

    property var ringing: null
    property var queue: []

    function ring(r) {
        if (root.ringing === null)
            root.ringing = r;
        else
            root.queue = root.queue.concat([r]);
    }

    // `open`: it has rung, and nobody has answered yet. It rings again after a restart.
    function answered(r) {
        if (!r || !root.items.some(x => x.id === r.id && x.open)) return;
        root.items = root.items.map(x => x.id === r.id ? Object.assign({}, x, { open: false }) : x);
        root.persist();
    }

    function nextRing() {
        root.answered(root.ringing);
        const q = root.queue.slice();
        root.ringing = q.length > 0 ? q.shift() : null;
        root.queue = q;
    }

    function finishRing() {
        if (root.ringing)
            root.finish(root.ringing.id);
        root.nextRing();
    }

    function snoozeRing(minutes) {
        if (root.ringing)
            root.snooze(root.ringing.id, minutes);
        root.nextRing();
    }

    readonly property var pending: root.items.filter(r => !r.fired && !r.done)

    property double now: Date.now()
    readonly property var soon: {
        let best = null;
        for (const r of root.pending) {
            if (r.at - root.now > 3600000)
                continue;
            if (!best || r.at < best.at)
                best = r;
        }
        return best;
    }

    function dayKey(d) {
        return d.getFullYear() + "-" + (d.getMonth() + 1) + "-" + d.getDate();
    }

    function onDay(date) {
        const k = root.dayKey(date);
        return root.items.filter(r => root.dayKey(new Date(r.at)) === k)
                         .sort((a, b) => a.at - b.at);
    }

    readonly property var perDay: {
        const m = {};
        for (const r of root.items) {
            if (r.done)
                continue;
            const k = root.dayKey(new Date(r.at));
            m[k] = (m[k] || 0) + 1;
        }
        return m;
    }

    function add(text, baseDay) {
        const p = root.parse(text, baseDay);
        if (!p)
            return null;
        root.now = Date.now();
        const r = { id: root.seq++, title: p.title, at: p.at, done: false, fired: p.at <= Date.now() };
        root.items = root.items.concat([r]).sort((a, b) => a.at - b.at);
        root.persist();
        return r;
    }

    function remove(id) {
        root.items = root.items.filter(r => r.id !== id);
        root.persist();
    }

    function toggle(id) {
        root.now = Date.now();
        root.items = root.items.map(r => r.id === id ? Object.assign({}, r, { done: !r.done }) : r);
        root.persist();
    }

    function finish(id) {
        root.items = root.items.map(r => r.id === id ? Object.assign({}, r, { done: true, fired: true }) : r);
        root.persist();
    }

    function snooze(id, minutes) {
        root.now = Date.now();
        const at = root.now + minutes * 60000;
        root.items = root.items.map(r => r.id === id
            ? Object.assign({}, r, { at: at, fired: false, done: false }) : r)
            .sort((a, b) => a.at - b.at);
        root.persist();
    }

    // Until the next one is due or less than an hour away; half a minute at most, for sleep and a clock that is set.
    function untilNext() {
        const now = Math.max(root.now, Date.now());
        let wait = 30000;
        for (const r of root.pending)
            for (const left of [r.at - now, r.at - 3600000 - now])
                if (left > -1000) wait = Math.min(wait, Math.max(250, left));
        return wait;
    }

    Timer {
        interval: root.untilNext()
        repeat: true
        running: root.pending.length > 0
        onTriggered: {
            root.now = Date.now();
            root.check(false);
        }
    }

    function check(boot) {
        const now = Date.now();
        let fire = [], missed = [];
        let changed = false;
        const next = root.items.map(r => {
            if (r.fired && !(boot && r.open) || r.done || r.at > now)
                return r;
            changed = true;
            const late = now - r.at;
            if (!boot || late < 12 * 3600000)
                fire.push(r);
            else
                missed.push(r);
            return Object.assign({}, r, { fired: true, open: !missed.includes(r) });
        });
        if (!changed)
            return;
        root.items = next;
        root.persist();
        if (missed.length > 0)
            Quickshell.execDetached(["notify-send", "-a", "Reminders", Native.I18n.tr("Missed while the computer was off"),
                missed.map(r => r.title + " · " + Native.I18n.date(new Date(r.at), "d MMM " + Native.ShellConfig.timeFormat)).join("\n")]);
        for (const r of fire) {
            root.ring(r);
            root.due(r);
        }
    }

    readonly property var weekdaysRu: ["воскресень", "понедельник", "вторник", "сред", "четверг", "пятниц", "суббот"]
    readonly property var weekdaysEn: ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    readonly property var monthsEn: ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    readonly property var monthsRu: ["январ", "феврал", "март", "апрел", "ма", "июн", "июл", "август", "сентябр", "октябр", "ноябр", "декабр"]

    function parse(raw, baseDay) {
        let s = " " + String(raw || "").trim() + " ";
        if (s.trim() === "")
            return null;

        const now = new Date();
        const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        let day = baseDay ? new Date(baseDay.getFullYear(), baseDay.getMonth(), baseDay.getDate()) : today;
        let dateSet = false;
        let h = -1, mi = 0;
        let rel = -1, relDays = 0;
        // No such day (31.02, 14.25): it is part of the name.
        const dayOf = (y, mo, d) => {
            const at = new Date(y, mo, d);
            return at.getMonth() === mo && at.getDate() === d ? at : null;
        };
        // The next time this date comes, unless the year is given.
        const next = (year, mo, d) => {
            if (year)
                return dayOf(year, mo, d);
            for (let y = today.getFullYear(); y < today.getFullYear() + 9; y++) { // 29 February
                const at = dayOf(y, mo, d);
                if (at && at >= today)
                    return at;
            }
            return null;
        };

        const cut = (re) => {
            const m = s.match(re);
            if (m)
                s = s.replace(re, " ");
            return m;
        };

        // "in 1 hour 30 minutes" is 90 minutes
        s = s.replace(/(\s(?:через|in)\s+)(\d+)\s*(?:час(?:а|ов)?|ч|h|hours?|hrs?)\s+(?:and\s+|и\s+)?(\d+)\s*(?:минут[уы]?|мин\.?|м|m|mins?|minutes?)(?=\s)/i,
                      (all, start, hours, minutes) => start + (Number(hours) * 60 + Number(minutes)) + " min");
        let m = cut(/\s(?:через|in)\s+(\d+(?:[.,]\d+)?)?\s*(минут[уы]?|мин\.?|м|m|mins?|minutes?|час(?:а|ов)?|ч|h|hours?|hrs?|д(?:ня|ней|ень)|days?|d|недел[юиь]|weeks?|w)(?=\s)/i);
        if (m) {
            const n = m[1] ? parseFloat(m[1].replace(",", ".")) : 1;
            const u = m[2].toLowerCase();
            const weeks = /^(нед|w)/.test(u) ? 7 : 1;
            const unit = /^(м|m|мин)/.test(u) ? 60000 : /^(ч|h|час)/.test(u) ? 3600000 : 86400000 * weeks;
            // A day is not always 24 hours.
            relDays = unit >= 86400000 && n % 1 === 0 ? n * weeks : 0;
            rel = relDays > 0
                ? new Date(now.getFullYear(), now.getMonth(), now.getDate() + relDays, now.getHours(), now.getMinutes(), now.getSeconds()).getTime() - now.getTime()
                : n * unit;
        } else if (cut(/\s(?:через\s+полчаса|in\s+half\s+an\s+hour)(?=\s)/i)) {
            rel = 1800000;
        }

        const evening = /\stonight(?=\s)/i.test(s);
        const saidToday = /\s(?:сегодня|today|tonight)(?=\s)/i.test(s);
        if (cut(/\s(?:послезавтра|day after tomorrow)(?=\s)/i)) {
            day = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 2); dateSet = true;
        } else if (cut(/\s(?:завтра|tomorrow)(?=\s)/i)) {
            day = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1); dateSet = true;
        } else if (cut(/\s(?:сегодня|today|tonight)(?=\s)/i)) {
            day = today; dateSet = true;
        }

        if (!dateSet) {
            // "5 марта 2028", "5 March", "March 5th". "3 marbles" is no date, nor is "if 2 may join".
            const ru = "январ[ья]|феврал[ья]|марта?|апрел[ья]|ма[йя]|июн[ья]|июл[ья]|августа?|сентябр[ья]|октябр[ья]|ноябр[ья]|декабр[ья]";
            const en = "jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?";
            const dates = [
                [new RegExp("\\s(\\d{1,2})\\s+(" + ru + ")(?:\\s+(20\\d\\d)(?:\\s*г(?:ода|\\.)?)?)?(?=[\\s,])", "gi"), 1, 2],
                [new RegExp("\\s(?:on\\s+)?(?:the\\s+)?(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?(" + en + ")\\.?(?:,?\\s+(20\\d\\d))?(?=[\\s,])", "gi"), 1, 2],
                [new RegExp("\\s(?:on\\s+)?(" + en + ")\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s+(20\\d\\d))?(?=[\\s,])", "gi"), 2, 1]
            ];
            for (const [pattern, dayAt, monthAt] of dates) {
                let hit;
                while (!dateSet && (hit = pattern.exec(s)) !== null) {
                    const word = hit[monthAt].toLowerCase(), after = s.slice(hit.index + hit[0].length);
                    if (hit[monthAt] === "may" && !/\bon\b|\bof\b|\d(?:st|nd|rd|th)\b|20\d\d/i.test(hit[0]) && !/^\s*(?:$|,|@|at\s|\d{1,2}(?::|\s*[ap]m))/i.test(after))
                        continue;
                    const en = root.monthsEn.indexOf(word.slice(0, 3));
                    const found = next(parseInt(hit[3] || 0), en >= 0 ? en : root.monthsRu.findIndex(p => word.startsWith(p)), parseInt(hit[dayAt]));
                    if (!found)
                        continue;
                    day = found;
                    dateSet = true;
                    s = s.slice(0, hit.index) + " " + after;
                }
            }
        }
        if (!dateSet) {
            m = s.match(/\s(?:on\s+)?(\d{1,2})([./])(\d{1,2})(?:[./](\d{4}|\d{2}))?(?=\s)/);
            // "1.5 l of milk" is no date, "01.05" is.
            if (m && (m[2] === "/" || m[4] || m[3].length === 2)) {
                let y = m[4] ? parseInt(m[4]) : 0;
                if (y > 0 && y < 100)
                    y += 2000;
                const first = parseInt(m[1]), second = parseInt(m[3]);
                // Day first; 12/25 can only be the other way round. A number with a point is no date then.
                const at = second <= 12 ? next(y, second - 1, first) : m[2] === "/" && first <= 12 ? next(y, first - 1, second) : null;
                if (at) {
                    day = at;
                    dateSet = true;
                    s = s.replace(m[0], () => " ");
                }
            }
        }

        {
            const wd = s.toLowerCase().match(/\s(?:в|во|on)?\s*(понедельник|вторник|среду|среда|четверг|пятницу|пятница|субботу|суббота|воскресенье|monday|tuesday|wednesday|thursday|friday|saturday|sunday)(?=\s)/i);
            if (wd) {
                const w = wd[1].toLowerCase();
                let idx = root.weekdaysEn.indexOf(w);
                if (idx < 0)
                    idx = root.weekdaysRu.findIndex(p => w.startsWith(p));
                // "Monday March 8": the date says which one.
                if (idx >= 0 && (!dateSet || idx === day.getDay())) {
                    if (!dateSet)
                        day = new Date(today.getFullYear(), today.getMonth(), today.getDate() + ((idx - today.getDay() + 6) % 7 + 1));
                    dateSet = true;
                    s = s.replace(new RegExp("\\s(?:в|во|on)?\\s*" + wd[1] + "(?=\\s)", "i"), " ");
                }
            }
        }

        m = cut(/\s(?:в|at|@)?\s*(\d{1,2}):(\d{2})\s*(am|pm)?(?=\s)/i);
        if (m) {
            h = parseInt(m[1]); mi = parseInt(m[2]);
            if (m[3] && m[3].toLowerCase() === "pm" && h < 12) h += 12;
            if (m[3] && m[3].toLowerCase() === "am" && h === 12) h = 0;
        } else {
            m = cut(/\s(?:в|at|@)\s*(\d{1,2})\s*(утра|дня|вечера|ночи|am|pm|ч\.?|часов|часа|час)?(?=\s)/i)
                || cut(/\s(\d{1,2})\s*(am|pm)(?=\s)/i);
            if (m) {
                h = parseInt(m[1]);
                const p = (m[2] || "").toLowerCase();
                if ((p === "вечера" || p === "дня" || p === "pm") && h < 12) h += 12;
                if ((p === "ночи" || p === "am") && h === 12) h = 0;
            }
        }
        if (h > 23 || mi > 59)
            h = -1;
        // "Tonight at 8" and "at 12"; "today at 8:00" when it is past eight, if the evening is still to come.
        const half = m && saidToday && !/^(?:[ap]m|утра|дня|вечера|ночи)$/i.test(m[m.length - 1] || "") && m[1][0] !== "0";
        const past = hour => new Date(day.getFullYear(), day.getMonth(), day.getDate(), hour, mi) <= now;
        if (half && evening && h === 12)
            h = 24;
        else if (half && h > 0 && h < 12 && (evening ? h >= 5 : past(h) && !past(h + 12)))
            h += 12;
        if (relDays > 0 && h >= 0) {
            day = new Date(now.getTime() + rel);
            rel = -1;
        }

        let at;
        if (rel >= 0) {
            at = now.getTime() + rel;
        } else if (h >= 0) {
            at = new Date(day.getFullYear(), day.getMonth(), day.getDate(), h, mi).getTime();
            // What is over never rings.
            if (at <= now.getTime() && day.getTime() === today.getTime())
                at = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1, h, mi).getTime();
        } else if (day.getTime() !== today.getTime()) {
            at = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 9, 0).getTime();
        } else {
            const t = now.getTime() + 3600000;
            at = Math.ceil(t / 300000) * 300000;
        }

        let title = s.replace(/\s+/g, " ").trim()
            .replace(/^(?:напомни(?:ть)?(?:\s+мне)?|remind\s+me(?:\s+to)?|нагадай(?:\s+мені)?)\s*/i, "")
            .replace(/^[,.:;\-–—\s]+|[,.:;\-–—\s]+$/g, "");
        if (title === "")
            title = Native.I18n.tr("Reminder");
        title = title.charAt(0).toUpperCase() + title.slice(1);

        return { at: at, title: title, hasTime: h >= 0 || rel >= 0 };
    }

    function persist() {
        const keep = Date.now() - 7 * 86400000;
        adapter.list = JSON.stringify(root.items.filter(r => !(r.done && r.at < keep)));
        view.writeAdapter();
    }

    function restore() {
        let rows;
        try {
            rows = JSON.parse(adapter.list || "[]");
        } catch (e) {
            return;
        }
        root.now = Date.now();
        root.items = (rows || []).sort((a, b) => a.at - b.at);
        for (const r of root.items)
            root.seq = Math.max(root.seq, r.id + 1);
        Qt.callLater(() => root.check(true));
    }

    FileView {
        id: view
        path: (Quickshell.env("HOME") + "/.config/quickintosh/rosa/" + "reminders.json")
        watchChanges: false
        onLoaded: { Native.DamagedFile.keep(view); root.restore() }
        onLoadFailed: (error) => {
            if (error === FileViewError.FileNotFound)
                view.writeAdapter();
        }

        JsonAdapter {
            id: adapter
            property string list: "[]"
        }
    }

    IpcHandler {
        target: "remind"
        function add(text: string): string {
            const r = root.add(text, null);
            return r ? r.title + " @ " + new Date(r.at).toString() : "empty";
        }
        function list(): string {
            return root.items.map(r => r.id + " " + new Date(r.at).toLocaleString() + " " + r.title
                                  + (r.done ? " ✓" : r.fired ? " (fired)" : "")).join("\n");
        }
        function remove(id: int): void { root.remove(id); }
        function done(): void { root.finishRing(); }
        function demo(): void {
            const r = { id: -1, title: "Позвонить маме", at: Date.now(), done: false, fired: true };
            root.ring(r);
            root.due(r);
        }
        function parse(text: string): string {
            const p = root.parse(text, null);
            return p ? p.title + " @ " + new Date(p.at).toString() : "empty";
        }
    }
}
