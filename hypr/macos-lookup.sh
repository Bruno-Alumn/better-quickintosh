#!/usr/bin/env bash
# macOS Look Up (Cmd+Ctrl+D): instant dictionary definition of selected text
set -euo pipefail

RAW="$(wl-paste -p --no-newline 2>/dev/null || true)"
if [ -z "${RAW// /}" ]; then
    RAW="$(wl-paste --no-newline 2>/dev/null || true)"
fi

RAW="${RAW:0:400}" # a whole selected document is not a word
WORD="$(printf '%s' "$RAW" | tr '\n\r\t' '   ' | sed -E "s/’/'/g; s/^[^[:alnum:]]+//; s/[^[:alnum:]' -].*$//" | awk '{print $1}' | sed -E "s/'s?$//" | tr '[:upper:]' '[:lower:]')"
if [ -z "$WORD" ] || [ "${#WORD}" -gt 48 ]; then
    notify-send -a "Look Up" -i accessories-dictionary "Look Up" "Highlight or copy a word first, then press Cmd+Ctrl+D."
    exit 0
fi

RESULT="$(python3 - "$WORD" <<'PY'
import sys, json, urllib.error, urllib.request, urllib.parse
w = sys.argv[1]
url = f"https://api.dictionaryapi.dev/api/v2/entries/en/{urllib.parse.quote(w)}"
try:
    req = urllib.request.Request(url, headers={"User-Agent": "Quickintosh-LookUp/1.0"})
    with urllib.request.urlopen(req, timeout=2.5) as r:
        data = json.loads(r.read().decode("utf-8", "ignore"))
    entry = data[0]
    phon = entry.get("phonetic") or ""
    if not phon:
        for p in entry.get("phonetics", []):
            if p.get("text"):
                phon = p["text"]
                break
    lines = []
    for m in entry.get("meanings", [])[:2]:
        pos = m.get("partOfSpeech", "")
        defs = m.get("definitions", [])
        if defs:
            d = defs[0].get("definition", "").strip()
            if d:
                lines.append(f"({pos}) {d}" if pos else d)
    title = f"{w}  {phon}".strip()
    body = "\n".join(lines)[:360] or "No definition found."
    print(title)
    print(body)
except urllib.error.HTTPError as e:
    print(w)
    print("No English definition found." if e.code == 404 else f"The dictionary service returned an error ({e.code}).")
except OSError:
    print(w)
    print("Can't reach the dictionary. Check your internet connection.")
except Exception:
    print(w)
    print("No English definition found.")
PY
)"

TITLE="$(printf '%s\n' "$RESULT" | head -n1)"
BODY="$(printf '%s\n' "$RESULT" | tail -n +2)"
notify-send -a "Dictionary" -i accessories-dictionary -t 8000 "$TITLE" "$BODY"
