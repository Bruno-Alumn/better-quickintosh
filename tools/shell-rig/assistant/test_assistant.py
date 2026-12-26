#!/usr/bin/env python3
"""Tests of the assistant as it runs: its own QML in a quickshell without a display, against a server
that answers like Anthropic, OpenAI, Gemini or Ollama as each test says. No key, no network, own HOME.

    test_assistant.py TREE [TEST...]   TREE is a whole shell: upstream's with overlay/ laid over it

QS names the quickshell to use, otherwise `qs` or `quickshell` of the PATH."""
import http.server
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = Path(__file__).resolve().parent
QS = os.environ.get("QS") or shutil.which("qs") or shutil.which("quickshell")
TREE = None
PATIENCE = 1.5  # seconds; the real one is two minutes
AI = "ui/topbar/statusarea/ai"

SECRET_TOOL = """#!/bin/sh
# secret-tool store|lookup|clear ... NAME VALUE, with the text of `store` on its standard input
d="$HOME/keyring"; mkdir -p "$d"; for last; do :; done
[ ! -e "$HOME/keyring-locked" ] || exit 1
echo "$*" >> "$HOME/keyring-arguments"
case "$1" in
    store) cat > "$d/$last" ;;
    lookup) cat "$d/$last" 2>/dev/null ;;
    clear) rm -f "$d/$last" ;;
esac
"""


class Reply:
    """What the service sends. A number in `parts` is a rest in seconds. `drop`: the connection breaks."""
    def __init__(self, *parts, status=200, drop=False):
        self.parts, self.status, self.drop = parts, status, drop


def sse(*events):
    return b"".join(b"data: " + json.dumps(event, ensure_ascii=False).encode() + b"\n\n" for event in events)


def anthropic(*texts, stop="end_turn", calls=()):
    events = [{"type": "message_start", "message": {}}, {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}]
    events += [{"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": text}} for text in texts]
    for index, (name, args) in enumerate(calls, 1):
        text = json.dumps(args)
        events.append({"type": "content_block_start", "index": index, "content_block": {"type": "tool_use", "id": f"call{index}", "name": name}})
        events += [{"type": "content_block_delta", "index": index, "delta": {"type": "input_json_delta", "partial_json": part}} for part in (text[:5], text[5:])]
    events.append({"type": "message_delta", "delta": {"stop_reason": "tool_use" if calls else stop}})
    return sse(*events, {"type": "message_stop"})


def openai(*texts, stop="stop", calls=()):
    events = [{"choices": [{"index": 0, "delta": {"content": text}}]} for text in texts]
    for index, (name, args) in enumerate(calls):
        text = json.dumps(args)
        events.append({"choices": [{"delta": {"tool_calls": [{"index": index, "id": f"call{index}", "function": {"name": name, "arguments": text[:4]}}]}}]})
        events.append({"choices": [{"delta": {"tool_calls": [{"index": index, "function": {"arguments": text[4:]}}]}}]})
    events.append({"choices": [{"delta": {}, "finish_reason": "tool_calls" if calls else stop}]})
    return sse(*events, {"choices": [], "usage": {}}) + b"data: [DONE]\n\n"


def gemini(*texts, stop="STOP", calls=()):
    events = [{"candidates": [{"content": {"parts": [{"text": text}]}}]} for text in texts]
    parts = [{"functionCall": {"name": name, "args": args}, "thoughtSignature": "signed"} for name, args in calls]
    return sse(*events, {"candidates": [{"content": {"parts": parts}, "finishReason": stop}]})


def ollama(*texts, stop="stop"):
    lines = [{"message": {"role": "assistant", "content": text}, "done": False} for text in texts]
    return b"".join(json.dumps(line, ensure_ascii=False).encode() + b"\n" for line in lines + [{"message": {"content": ""}, "done": True, "done_reason": stop}])


class Service(http.server.ThreadingHTTPServer):
    """Gives the replies in `replies` one after the other and keeps the requests. Titles are answered apart."""
    daemon_threads = True

    def __init__(self):
        super().__init__(("127.0.0.1", 0), Handler)
        self.replies, self.requests = [], []
        threading.Thread(target=self.serve_forever, daemon=True).start()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if "short title" in json.dumps(body):
            text = json.dumps({"content": [{"text": "A title"}], "choices": [{"message": {"content": "A title"}}], "message": {"content": "A title"},
                               "candidates": [{"content": {"parts": [{"text": "A title"}]}}]}).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(text)))
            self.end_headers()
            self.wfile.write(text)
            return
        self.server.requests.append((self.path, dict(self.headers), body))
        reply = self.server.replies.pop(0) if self.server.replies else Reply(b'{"error": {"message": "no reply was planned"}}', status=500)
        self.close_connection = True
        try:
            self.send_response(reply.status)
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for part in reply.parts:
                self.wfile.flush()
                if isinstance(part, bytes):
                    self.wfile.write(b"%x\r\n%s\r\n" % (len(part), part))
                else:
                    time.sleep(part)
            if not reply.drop:
                self.wfile.write(b"0\r\n\r\n")
        except OSError:
            pass  # the assistant hung up


class Shell:
    """A quickshell with the assistant."""
    def __init__(self, tree, home):
        run = home.parent / f"run-{time.monotonic_ns()}"
        run.mkdir(mode=0o700)
        self.file, self.log = tree / "assistant-test.qml", run / "log"
        self.env = {**os.environ, "HOME": str(home), "XDG_RUNTIME_DIR": str(run), "QT_QPA_PLATFORM": "offscreen", "LANG": "C.UTF-8",
                    "PATH": f"{home.parent / 'bin'}:{home.parent.parent / 'bin'}", "XDG_CACHE_HOME": str(home / ".cache"), "XDG_CONFIG_HOME": str(home / ".config"),
                    "XDG_STATE_HOME": str(home / ".local/state"), "XDG_DATA_HOME": str(home / ".local/share"), "QT_QUICK_BACKEND": "software"}
        for name in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "DBUS_SESSION_BUS_ADDRESS"):
            self.env.pop(name, None)
        with open(self.log, "wb") as log:
            self.process = subprocess.Popen([QS, "-p", str(self.file)], env=self.env, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
        try:
            self.until(lambda state: state["ready"], 40)
        except BaseException:
            self.end()
            raise

    def call(self, *arguments):
        return subprocess.run([QS, "-p", str(self.file), "ipc", "call", "assistant", *arguments], env=self.env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=20)

    def state(self):
        answer = self.call("state").stdout.strip()
        return json.loads(answer) if answer.startswith("{") else None

    def until(self, holds, seconds=10):
        end, state = time.monotonic() + seconds, None
        while time.monotonic() < end and self.process.poll() is None:
            state = self.state()
            if state and holds(state):
                return state
            time.sleep(.03)
        raise AssertionError(f"did not happen in {seconds} s: {json.dumps({**(state or {}), 'chats': None})[:1500]}\n{self.problems()}")

    def problems(self):
        lines = self.log.read_text(encoding="utf-8", errors="replace").splitlines()
        return "\n".join(line for line in lines if not re.search("INFO|qmlscanner|FileView|HYPRLAND|fileview", line))[-2000:]

    def end(self):
        self.process.send_signal(signal.SIGTERM)
        try:
            self.process.wait(5)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()


class Case(unittest.TestCase):
    KEYS = {"anthropic": "key-a", "openai": "key-o", "google": "key-g"}

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp(prefix="assistant-"))
        cls.addClassCleanup(shutil.rmtree, cls.folder, True)
        cls.service = Service()
        cls.addClassCleanup(cls.service.shutdown)
        cls.url = f"http://127.0.0.1:{cls.service.server_port}"
        cls.tree = cls.folder / "tree"
        # Only what the assistant needs: other services want a display.
        shutil.copytree(TREE / AI, cls.tree / AI)
        shutil.copytree(TREE / "assets/i18n", cls.tree / "assets/i18n")
        (cls.tree / "services").mkdir()
        for name in ("I18n.qml", "ShellConfig.qml", "DamagedFile.qml", "SavedJson.js", "BoundedRun.js"):
            shutil.copy(TREE / "services" / name, cls.tree / "services")
        shutil.copy(HERE / "assistant-test.qml", cls.tree)
        provider = cls.tree / AI / "AiProvider.qml"
        text = provider.read_text(encoding="utf-8")
        for old, new in (("https://api.anthropic.com", cls.url + "/anthropic"), ("https://api.openai.com", cls.url + "/openai"),
                         ("https://generativelanguage.googleapis.com", cls.url + "/google"), ("patience: 120000", f"patience: {int(PATIENCE * 1000)}")):
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        provider.write_text(text, encoding="utf-8")
        # All programs but the keyring of this computer and an ollama that runs here.
        (cls.folder / "bin").mkdir()
        for folder in os.environ["PATH"].split(":"):
            for program in Path(folder).glob("*") if folder else ():
                link = cls.folder / "bin" / program.name
                if program.name not in ("secret-tool", "ollama") and not link.is_symlink():
                    link.symlink_to(program)

    def home(self, settings=None, raw=None):
        home = Path(tempfile.mkdtemp(prefix="home-", dir=self.folder)) / "home"
        (home / ".config/macos-shell").mkdir(parents=True)
        text = raw if raw is not None else json.dumps({"keys": self.KEYS, "ollamaHost": self.url, "ollamaModel": "llama", **(settings or {})})
        (home / ".config/macos-shell/ai.json").write_text(text, encoding="utf-8")
        (home.parent / "bin").mkdir()
        return home

    def keyring(self, home):
        tool = home.parent / "bin/secret-tool"
        tool.write_text(SECRET_TOOL, encoding="utf-8")
        tool.chmod(0o755)

    def shell(self, home):
        shell = Shell(self.tree, home)
        self.addCleanup(shell.end)
        return shell

    def saved(self, home):
        return json.loads((home / ".config/macos-shell/ai.json").read_text(encoding="utf-8"))

    def wait(self, holds, seconds=8):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            try:
                if holds():
                    return
            except (OSError, ValueError, KeyError):
                pass
            time.sleep(.05)
        self.fail("did not happen in time")


class Talk(Case):
    """One shell for all of these: each test starts a new conversation."""
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.place = cls.home(cls)
        cls.one = Shell(cls.tree, cls.place)
        cls.addClassCleanup(cls.one.end)

    def setUp(self):
        self.one.call("configure", "provider", "anthropic")
        self.new()

    def new(self):
        self.one.call("send", "/clear")
        self.service.replies.clear()
        self.service.requests.clear()

    def ask(self, text, *replies, provider=None):
        if provider:
            self.one.call("configure", "provider", provider)
        self.service.replies.extend(replies)
        before = len(self.one.state()["entries"])
        self.one.call("send", text)
        state = self.one.until(lambda state: not state["loading"] and len(state["entries"]) > before + 1)
        return state

    def test_each_service(self):
        for provider, stream, path, header in (
                ("anthropic", anthropic, "/anthropic/v1/messages", ("x-api-key", "key-a")), ("openai", openai, "/openai/v1/chat/completions", ("authorization", "Bearer key-o")),
                ("google", gemini, "/google/v1beta/models/", ("x-goog-api-key", "key-g")), ("ollama", ollama, "/api/chat", None)):
            with self.subTest(provider):
                self.new()
                state = self.ask("hello", Reply(stream("Hel", "lo **you** ⌘")), provider=provider)
                self.assertEqual(state["entries"], [["user", "hello"], ["assistant", "Hello **you** ⌘"]])
                self.assertEqual(state["messages"], ["user", "assistant"])
                where, headers, _ = self.service.requests[0]
                self.assertTrue(where.startswith(path), where)
                self.assertNotIn("key-", where)
                if header:
                    self.assertEqual({k.lower(): v for k, v in headers.items()}[header[0]], header[1])

    def test_a_stream_in_pieces(self):
        """Characters and lines arrive cut anywhere."""
        for provider, stream in (("anthropic", anthropic), ("ollama", ollama)):
            with self.subTest(provider):
                self.new()
                data = stream("naïve 👩‍💻 ", "日本語 ", "ok")
                parts = []
                for at in range(0, len(data), 7):
                    parts += [data[at:at + 7], .002]
                state = self.ask("hello", Reply(*parts), provider=provider)
                self.assertEqual(state["entries"][-1], ["assistant", "naïve 👩‍💻 日本語 ok"])

    def test_the_answer_grows(self):
        self.service.replies.append(Reply(sse({"type": "content_block_delta", "delta": {"type": "text_delta", "text": "first"}}), .8, anthropic(" second")))
        self.one.call("send", "hello")
        self.one.until(lambda state: state["loading"] and state["entries"][-1] == ["assistant", "first"])
        self.one.until(lambda state: not state["loading"] and state["entries"][-1] == ["assistant", "first second"])

    def test_refusals(self):
        for provider, status, body, said in (
                ("anthropic", 401, b'{"error": {"message": "invalid x-api-key"}}', "invalid x-api-key"), ("openai", 429, b'{"error": {"message": "slow down"}}', "slow down"),
                ("google", 400, b'[{"error": {"message": "bad model"}}]', "bad model"), ("ollama", 404, b'{"error": "model not found"}', "model not found"),
                ("anthropic", 529, b"<html>" + b"x" * 5000, "anthropic")):
            with self.subTest(provider, status=status):
                self.new()
                state = self.ask("hello", Reply(body, status=status), provider=provider)
                self.assertEqual(state["entries"][-1][0], "tool")
                self.assertIn(said, state["entries"][-1][1])
                self.assertLess(len(state["entries"][-1][1]), 800)
                self.assertEqual(state["messages"], ["user"])
        self.assertEqual(self.ask("again", Reply(anthropic("fine")), provider="anthropic")["entries"][-1], ["assistant", "fine"])

    def test_an_error_within_the_answer(self):
        for provider, part, error in (
                ("anthropic", sse({"type": "content_block_delta", "delta": {"type": "text_delta", "text": "Half"}}), sse({"type": "error", "error": {"message": "Overloaded"}})),
                ("openai", sse({"choices": [{"delta": {"content": "Half"}}]}), sse({"error": {"message": "Overloaded"}})),
                ("ollama", b'{"message": {"content": "Half"}}\n', b'{"error": "Overloaded"}\n')):
            with self.subTest(provider):
                self.new()
                state = self.ask("hello", Reply(part, error), provider=provider)
                self.assertEqual(state["entries"][1], ["assistant", "Half"])
                self.assertIn("Overloaded", state["entries"][2][1])
                self.assertEqual(state["messages"], ["user", "assistant"])

    def test_a_lost_connection(self):
        state = self.ask("hello", Reply(sse({"type": "content_block_delta", "delta": {"type": "text_delta", "text": "Half"}}), .1, drop=True))
        self.assertEqual([entry[0] for entry in state["entries"]], ["user", "assistant", "tool"])
        self.ask("go on", Reply(anthropic("rest")))
        self.assertEqual([m["content"] for m in self.service.requests[-1][2]["messages"]], ["hello", "Half", "go on"])

    def test_silence(self):
        started = time.monotonic()
        state = self.ask("hello", Reply(anthropic("late")[:40], 6, anthropic("late")))
        self.assertGreater(time.monotonic() - started, PATIENCE - .1)
        self.assertLess(time.monotonic() - started, 5)
        self.assertEqual(state["entries"][-1][0], "tool")
        self.assertIn("1.5", state["entries"][-1][1])
        time.sleep(.3)
        self.assertEqual(len(self.one.state()["entries"]), 2)

    def test_stop(self):
        self.service.replies += [Reply(sse({"type": "content_block_delta", "delta": {"type": "text_delta", "text": "Half"}}), 1, anthropic(" more"))]
        self.one.call("send", "hello")
        self.one.until(lambda state: state["entries"][-1] == ["assistant", "Half"])
        self.one.call("stop")
        state = self.one.state()
        self.assertFalse(state["loading"])
        time.sleep(1.2)
        self.assertEqual(self.one.state()["entries"], state["entries"])
        self.assertEqual(self.ask("next", Reply(anthropic("new")))["entries"][-1], ["assistant", "new"])

    def test_a_question_during_an_answer(self):
        """Only the newest question is answered, in its own bubble."""
        self.service.replies += [Reply(.6, anthropic("one")), Reply(anthropic("two"))]
        self.one.call("send", "first")
        self.one.call("send", "second")
        self.one.until(lambda state: not state["loading"] and state["entries"][-1] == ["assistant", "two"])
        time.sleep(.8)
        self.assertEqual([e[1] for e in self.one.state()["entries"]], ["first", "second", "two"])

    def test_empty_and_long_answers(self):
        self.assertEqual(self.ask("hello", Reply(anthropic()))["entries"][-1][0], "tool")
        state = self.ask("hello", Reply(anthropic("a long st", stop="max_tokens")))
        self.assertEqual([entry[0] for entry in state["entries"][-2:]], ["assistant", "tool"])
        self.assertTrue(all(m["content"] for m in self.service.requests[-1][2]["messages"]))

    def test_no_server(self):
        with socket.socket() as free:
            free.bind(("127.0.0.1", 0))
            port = free.getsockname()[1]
        self.one.call("configure", "ollamaHost", f"http://127.0.0.1:{port}")
        try:
            self.assertIn("Ollama", self.ask("hello", provider="ollama")["entries"][-1][1])
        finally:
            self.one.call("configure", "ollamaHost", self.url)

    def test_tools(self):
        for provider, stream in (("anthropic", anthropic), ("openai", openai), ("google", gemini)):
            with self.subTest(provider):
                self.new()
                self.one.call("configure", "provider", provider)
                self.service.replies += [Reply(stream("I look.", calls=[("run", {"command": "echo out; echo err >&2; exit 3"}), ("run", {"command": "echo two"})])), Reply(stream("Done."))]
                self.one.call("send", "look")
                self.one.until(lambda state: state["item"] == "run" and not state["busy"])
                self.assertEqual(len(self.service.requests), 1, "nothing runs or is sent before the user agrees")
                self.one.call("approve")
                self.one.until(lambda state: any("exit status 3" in entry[1] for entry in state["entries"]) and state["item"] == "run")
                self.one.call("reject")
                state = self.one.until(lambda state: state["entries"][-1] == ["assistant", "Done."] and not state["loading"])
                self.assertEqual([entry[0] for entry in state["entries"]], ["user", "assistant", "tool", "tool", "assistant"])
                sent = json.dumps(self.service.requests[1][2])
                for piece in ("out", "stderr: err", "exit status 3"):
                    self.assertIn(piece, sent)
                if provider == "google":
                    self.assertIn('"thoughtSignature": "signed"', sent)
                # The next service gets the same talk in words it knows.
                other = "openai" if provider == "anthropic" else "anthropic"
                self.assertEqual(self.ask("and?", Reply((openai if other == "openai" else anthropic)("Yes.")), provider=other)["entries"][-1], ["assistant", "Yes."])
                self.assertNotRegex(json.dumps(self.service.requests[-1][2]["messages"]), "tool_call_id|tool_use|functionCall")

    def test_a_command_with_much_output_or_none_of_an_end(self):
        def run(command):
            self.service.replies += [Reply(anthropic("Go.", calls=[("run", {"command": command})])), Reply(anthropic("Done."))]
            self.one.call("send", "run it")
            self.one.until(lambda state: state["item"] == "run" and not state["loading"])
            self.one.call("approve")
        run("yes")
        state = self.one.until(lambda state: state["entries"][-1] == ["assistant", "Done."], 15)
        self.assertLess(len(state["entries"][-2][1]), 21000)
        self.new()
        started = time.monotonic()
        run("sleep 30 & echo started")  # like a browser that stays open
        state = self.one.until(lambda state: state["entries"][-1] == ["assistant", "Done."])
        self.assertIn("started", state["entries"][-2][1])
        self.assertLess(time.monotonic() - started, 8)
        self.new()
        run("echo so far; sleep 30")
        self.one.until(lambda state: state["busy"])
        time.sleep(.3)
        self.one.call("reject")
        state = self.one.until(lambda state: state["entries"][-1] == ["assistant", "Done."])
        self.assertIn("so far", state["entries"][-2][1])

    def test_a_call_that_makes_no_sense(self):
        """It is answered like any other: a call without its result ends a conversation for good."""
        for provider, stream in (("anthropic", anthropic), ("openai", openai), ("google", gemini)):
            with self.subTest(provider):
                self.new()
                calls = [("run", {"command": ["ls"]}), ("run", {}), ("write", {"path": "/x"}), ("fly", {"to": "moon"}), ("read", None)]
                state = self.ask("go", Reply(stream("\n\n", calls=calls)), Reply(stream("I see.")), provider=provider)
                state = self.one.until(lambda state: state["entries"][-1] == ["assistant", "I see."] and not state["loading"])
                self.assertEqual((state["item"], [entry[0] for entry in state["entries"]].count("tool")), ("", 5))
                sent = self.service.requests[1][2]
                if provider == "anthropic":
                    self.assertEqual([part["type"] for part in sent["messages"][1]["content"]], ["tool_use"] * 5, "no blank text")
                    self.assertTrue(all(isinstance(part["input"], dict) for part in sent["messages"][1]["content"]))
                    self.assertEqual(len(sent["messages"][2]["content"]), 5)

    def test_the_microphone_fails_during_an_answer(self):
        self.service.replies.append(Reply(sse({"type": "content_block_delta", "delta": {"type": "text_delta", "text": "first"}}), .6, anthropic(" second")))
        self.one.call("send", "hello")
        self.one.until(lambda state: state["entries"][-1] == ["assistant", "first"])
        self.one.call("note", "no microphone")
        self.assertTrue(self.one.state()["loading"])
        state = self.one.until(lambda state: not state["loading"])
        self.assertEqual(state["entries"], [["user", "hello"], ["assistant", "first second"], ["tool", "no microphone"]])
        self.assertEqual(state["messages"], ["user", "assistant"])

    def test_the_open_conversation_is_not_loaded_or_saved_again(self):
        others = [c["id"] for c in self.one.state()["chats"]]
        for text in ("one", "two"):
            self.ask(text, Reply(anthropic("yes " + text)))
        chat = self.one.state()["chatId"]
        self.one.call("send", "/chat load " + chat)
        time.sleep(.4)
        self.assertEqual(self.one.state()["messages"], ["user", "assistant"] * 2)
        self.one.call("send", "/chat delete " + chat)
        self.one.call("close")
        self.one.call("reopen")
        time.sleep(.3)
        self.assertEqual([c["id"] for c in self.one.state()["chats"] if c["id"] not in others], [])
        self.ask("three", Reply(anthropic("yes")))
        self.one.call("send", "/chat clear")
        self.one.call("close")
        self.one.call("reopen")
        self.assertEqual(self.one.state()["chats"], [])

    def test_files(self):
        path = self.place / "a file.txt"
        text = "one \U0001f600\n" + "é" * 150000 + "\n$HOME `id` 'q' \"d\"\n\n"
        self.service.replies += [Reply(anthropic("W.", calls=[("write", {"path": str(path), "content": text})])), Reply(anthropic("Written.")),
                                 Reply(anthropic("E.", calls=[("edit", {"path": str(path), "old_text": "one", "new_text": "two"})])), Reply(anthropic("Edited."))]
        self.one.call("send", "write")
        self.one.until(lambda state: state["item"] == "write")
        self.one.call("approve")
        self.one.until(lambda state: state["entries"][-1] == ["assistant", "Written."])
        self.assertEqual(path.read_text(encoding="utf-8"), text)
        self.one.call("send", "edit")
        self.one.until(lambda state: state["item"] == "edit")
        self.one.call("approve")
        self.one.until(lambda state: state["entries"][-1] == ["assistant", "Edited."])
        self.assertEqual(path.read_text(encoding="utf-8"), "two" + text[3:])

    def test_a_long_conversation_is_kept_and_shortened(self):
        long = "wörd " * 30000  # more than an argument of a program may hold
        self.ask("Long one", *[Reply(anthropic(long))])
        for _ in range(2):
            self.ask("more", Reply(anthropic(long)))
        state = self.ask("the last question", Reply(anthropic("Short.")))
        sent = self.service.requests[-1][2]["messages"]
        self.assertLess(len(json.dumps(sent, ensure_ascii=False)), 420000)
        self.assertEqual((sent[0]["role"], sent[-1]["content"]), ("user", "the last question"))
        self.assertEqual(len(state["messages"]), 8, "the talk itself is not shortened")
        self.one.call("send", "/chat new")
        chat = self.one.until(lambda state: state["chats"] and state["chats"][0]["messageCount"] == 8)["chats"][0]
        self.assertEqual(chat["title"], "A title")
        file = self.place / f".config/macos-shell/ai-chats/{chat['id']}.json"
        self.wait(lambda: len(json.loads(file.read_text(encoding="utf-8"))["messages"]) == 8)
        self.assertEqual(file.stat().st_mode & 0o777, 0o600)
        self.one.call("send", "/chat load " + chat["id"])
        state = self.one.until(lambda state: len(state["entries"]) == 8)
        self.assertEqual(state["entries"][1], ["assistant", f"{len(long)} characters"])
        self.one.call("send", "/chat delete " + chat["id"])
        self.wait(lambda: not file.exists())

    def test_the_window_closes_and_opens(self):
        self.service.replies.append(Reply(sse({"type": "content_block_delta", "delta": {"type": "text_delta", "text": "Half"}}), 1, anthropic(" more")))
        self.one.call("send", "hello")
        self.one.until(lambda state: state["entries"][-1:] == [["assistant", "Half"]])
        self.one.call("close")
        self.one.call("reopen")
        time.sleep(1.2)
        state = self.one.state()
        self.assertEqual(state["entries"], [["user", "hello"], ["assistant", "Half"]])
        self.assertFalse(state["loading"])

    def test_no_key(self):
        self.one.call("send", "/key remove google")
        state = self.ask("hello", provider="google")
        self.assertEqual((state["entries"][-1][0], self.service.requests), ("tool", []))
        self.one.call("key", "google", "key-g")


class Settings(Case):
    def test_a_key_without_a_keyring(self):
        home = self.home({"keys": {}})
        shell = self.shell(home)
        shell.call("send", "/key set openai  sk-1 ")
        self.wait(lambda: self.saved(home)["keys"] == {"openai": "sk-1"})
        self.assertEqual((home / ".config/macos-shell/ai.json").stat().st_mode & 0o777, 0o600)
        shell.call("send", "/key remove openai")
        self.wait(lambda: "keys" not in self.saved(home))

    def test_a_keyring_and_two_programs(self):
        """The shell and the Settings app see each other's keys, and neither shows them in `ps`."""
        home = self.home({"keys": {}, "customProviders": [{"id": "mine", "endpoint": self.url, "format": "openai", "model": "m"}]})
        self.keyring(home)
        one, two = self.shell(home), self.shell(home)
        one.call("key", "mine", "sk-secret")
        two.until(lambda state: state["keys"] == {"mine": "sk-secret"})
        self.assertEqual((home / "keyring/mine").read_text(), "sk-secret")
        self.assertNotIn("sk-secret", (home / ".config/macos-shell/ai.json").read_text())
        self.assertNotIn("sk-secret", (home / "keyring-arguments").read_text())
        two.call("key", "mine", "")
        one.until(lambda state: state["keys"] == {})
        self.assertFalse((home / "keyring/mine").exists())

    def test_a_keyring_that_refuses(self):
        home = self.home({"keys": {}})
        self.keyring(home)
        (home / "keyring-locked").touch()
        self.shell(home).call("key", "openai", "sk-2")
        self.wait(lambda: self.saved(home)["keys"] == {"openai": "sk-2"})
        again = self.shell(home)
        self.assertEqual(again.state()["keys"], {"openai": "sk-2"})
        (home / "keyring-locked").unlink()
        again.call("key", "openai", "sk-3")
        self.wait(lambda: "keys" not in self.saved(home) and (home / "keyring/openai").read_text() == "sk-3")

    def test_a_new_key_wins_over_an_old_one_in_a_locked_keyring(self):
        home = self.home({"keys": {}})
        self.keyring(home)
        (home / "keyring").mkdir()
        for name in ("openai", "google"):
            (home / "keyring" / name).write_text("sk-old")
        shell = self.shell(home)
        self.assertEqual(shell.state()["keys"], {"openai": "sk-old", "google": "sk-old"})
        (home / "keyring-locked").touch()
        shell.call("key", "openai", "sk-new")
        shell.call("key", "google", "")
        self.wait(lambda: self.saved(home)["keys"] == {"openai": "sk-new", "google": ""})
        (home / "keyring-locked").unlink()
        self.assertEqual(self.shell(home).state()["keys"], {"openai": "sk-new"})
        self.wait(lambda: not (home / "keyring/google").exists() and self.saved(home)["keys"] == {"openai": "sk-new"})

    def test_an_empty_file_and_a_damaged_list(self):
        home = self.home(raw="null")
        chats = home / ".config/macos-shell/ai-chats"
        chats.mkdir()
        (chats / "index.json").write_text('[{"id": "chat_1", "title": "Old')
        shell = self.shell(home)
        shell.call("configure", "cloudModel", "x")
        self.wait(lambda: (self.saved(home) or {})["cloudModel"] == "x")
        self.wait(lambda: "chat_1" in (chats / "index.json.broken").read_text())

    def test_a_damaged_file(self):
        home = self.home(raw='{"provider": "openai", "keys": {"openai": "sk-4"')
        shell = self.shell(home)
        shell.call("configure", "cloudModel", "x")
        self.wait(lambda: self.saved(home)["cloudModel"] == "x")
        self.assertIn("sk-4", (home / ".config/macos-shell/ai.json.broken").read_text())


if __name__ == "__main__":
    if len(sys.argv) < 2 or not (Path(sys.argv[1]) / "shell.qml").exists():
        sys.exit(__doc__)
    if not QS:
        sys.exit("no quickshell: set QS")
    TREE = Path(sys.argv.pop(1)).resolve()
    unittest.main()
