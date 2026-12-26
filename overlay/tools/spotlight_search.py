"""Spotlight file ranking in a child process, independent of QML teardown."""
import heapq
import itertools
import json
import os
from pathlib import Path
import re
import sys
import unicodedata


def normalize(value):
    return re.sub(r"[\u0300-\u036f]", "", unicodedata.normalize("NFD", value)).lower()


def load_index(path):
    rows = []
    try:
        with path.open(encoding="utf-8", errors="replace") as data:
            for line in data:
                original = line.rstrip("\n")
                if original:
                    value = normalize(original)
                    rows.append((original, value, value.rsplit("/", 1)[-1]))
    except FileNotFoundError:
        pass
    return rows


def search(rows, query, extensions=(), excludes=()):
    words = normalize(query).split()
    if not words and not extensions:
        return []
    exact = " ".join(words)

    def matches():
        for path, value, name in rows:
            if extensions and name.rsplit(".", 1)[-1] not in extensions:
                continue
            score = 0
            for word in words:
                pos = name.find(word)
                if pos >= 0:
                    score += 100 if pos == 0 else 60
                elif word in value:
                    score += 10
                else:
                    break
            else:
                if name == exact or name.rsplit(".", 1)[0] == exact:
                    score += 200
                if "/." in path or any(rule and ("/"+rule+"/" in path or path.startswith(rule + "/")) for rule in excludes):
                    continue
                yield score, path

    # Keep the original recency ordering for equal scores. The index is older than what was deleted since.
    best = (path for _, path in heapq.nlargest(120, matches(), key=lambda pair: pair[0]))
    return list(itertools.islice(filter(os.path.lexists, best), 40))


def main():
    path = Path.home() / ".cache/quickintosh/spotlight_file_index.txt"
    generation = None
    rows = []
    for line in sys.stdin:
        request = json.loads(line)
        if request["generation"] != generation:
            rows = load_index(path)
            generation = request["generation"]
        request["paths"] = search(rows, request["query"], request.get("extensions", []), request.get("excludes", []))
        print(json.dumps(request), flush=True)


if __name__ == "__main__":
    main()
