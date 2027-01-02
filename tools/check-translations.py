#!/usr/bin/env python3
"""Does every text of overlay/ have its Spanish and Portuguese?

    tools/check-translations.py TREE

TREE is a Quickintosh shell directory: its catalogs have most of the texts. What we added, and what
is wrong there, is in overlay/assets/i18n/es.more.json and pt_BR.more.json. Prints each text that is
missing, from en.json, between the quotes of a tr() or handed to a row of Settings, or that lost a
placeholder (%1); exits 1 if there are any. Changes nothing.
"""
import json
import re
import sys
from pathlib import Path

OURS = Path(__file__).resolve().parents[1] / "overlay/assets/i18n"
TR = re.compile(r"""\bI18n\.tr\(\s*(?:"((?:[^"\\\n]|\\.)+)"|'((?:[^'\\\n]|\\.)+)')\s*[,)]""")

# The functions with which a page of Settings describes its rows: which arguments are a text that is
# translated where it is shown, which a list of them, and which has a description.
ROWS = {
    "card": ((0, 2), (), None), "row": ((0,), (), 2), "info": ((0,), (), None), "toggle": ((0,), (), 3),
    "choice": ((0,), (1,), 4), "button": ((0, 1), (), 3), "pref": ((0,), (), 4), "idleTime": ((0,), (), 3),
    "input": ((0,), (), 3), "setting": ((0,), (2,), None),
}
# The same in every language.
NAMES = {"MAC", "IPv4", "IPv6", "DNS", "dnsmasq", "Flatpak", "IPP Everywhere", "Moonlight", "Xbox One", "DualSense", "Switch Pro",
         "VA-API", "NVIDIA NVENC", "MacTahoe", "MacTahoe Dark", "Bibata", "Português (Brasil)"}
NUMBER = re.compile(r"[\d.]+ ?(?:[KMGT]?bps|[kMG]?Hz|ms|dB|px|%)")
TOKEN = re.compile(r"""//[^\n]*|/\*.*?\*/|"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|[\w$]+|\?\.|\?\?|\s+|.""", re.S)


def unquoted(double, single):
    return json.loads('"' + (double or single.replace("\\'", "'").replace('"', '\\"')) + '"')


def parts(tokens, separator):
    """The tokens between separators that are in no bracket of their own, up to the bracket that closes."""
    out, depth = [[]], 0
    for token in tokens:
        depth += (token in "([{") - (token in ")]}")
        if depth < 0:
            break
        if token == separator and depth == 0:
            out.append([])
        else:
            out[-1].append(token)
    return out


def values(tokens, lists=False):
    """The texts that an expression can be: a text, either side of a condition, the items of a list."""
    sides = parts(tokens, "?")
    if len(sides) > 1:
        rest, depth, at = tokens[len(sides[0]) + 1:], 0, 0
        for at, token in enumerate(rest):
            depth += (token in "([{?") - (token in ")]}:")
            if depth < 0:
                break
        return values(rest[:at], lists) + values(rest[at + 1:], lists)
    if len(tokens) == 1 and tokens[0][0] in "\"'":
        text = tokens[0][1:-1]
        return [unquoted(text, "") if tokens[0][0] == '"' else unquoted("", text)] if text else []
    if lists and tokens and tokens[0] == "[":
        return [text for item in parts(tokens[1:], ",") for text in values(item)]
    return []


def rows(source):
    """The texts of a page of Settings that its rows translate themselves."""
    if not (re.search(r"\bfunction card\(", source) and re.search(r"\bfunction row\(", source)):
        return []
    tokens = [t for t in TOKEN.findall(source) if not t.isspace() and t[:2] not in ("//", "/*")]
    found = []
    for at, token in enumerate(tokens[:-1]):
        if token not in ROWS or tokens[at + 1] != "(" or tokens[at - 1] in ("function", "."):
            continue
        texts, lists, extra = ROWS[token]
        given = dict(enumerate(parts(tokens[at + 2:at + 4000], ",")))
        for n in texts:
            found += values(given.get(n, []))
        for n in lists:
            found += values(given.get(n, []), True)
        if given.get(extra, [])[:1] == ["{"]:
            for entry in parts(given[extra][1:], ","):
                if entry[:2] in (["description", ":"], ["buttonText", ":"]):
                    found += values(entry[2:])
    return [text for text in found if text not in NAMES and not NUMBER.fullmatch(text)]


def asked(overlay):
    """The texts of our files that are translated as they are, with the file."""
    found = {}
    for path in sorted(overlay.rglob("*")):
        if path.suffix in (".qml", ".js"):
            source = path.read_text(encoding="utf-8")
            for text in [unquoted(*pair) for pair in TR.findall(source)] + rows(source):
                if re.search("[A-Za-z]{2}", text):
                    found.setdefault(text, path.name)
    return found


def problems(tree, ours=OURS):
    def read(path):
        return json.loads(path.read_text(encoding="utf-8"))

    english, out = read(ours / "en.json"), []
    used = asked(ours.parents[1])
    for language in ("es", "pt_BR"):
        more = read(ours / f"{language}.more.json")
        known = {**read(Path(tree) / f"assets/i18n/{language}.json"), **more}
        out += [f"{language}: no translation of {key!r}" for key in english if key not in known]
        out += [f"{language}: no translation of {key!r} in {name}" for key, name in used.items() if key not in known and key not in english]
        out += [f"{language}: not in en.json: {key!r}" for key in more if key not in english]
        out += [f"{language}: other placeholders in {key!r}" for key, text in more.items()
                if key in english and sorted(re.findall(r"%\d", text)) != sorted(re.findall(r"%\d", english[key]))]
    return out


if __name__ == "__main__":
    if len(sys.argv) != 2 or not Path(sys.argv[1]).is_dir():
        sys.exit(__doc__.split("\n\n")[1].strip())
    found = problems(sys.argv[1])
    print("\n".join(found), end="\n" if found else "")
    sys.exit(bool(found))
