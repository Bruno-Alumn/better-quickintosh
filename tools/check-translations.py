#!/usr/bin/env python3
"""Does every text of overlay/ have its Spanish and Portuguese?

    tools/check-translations.py TREE

TREE is a Quickintosh shell directory: its catalogs have most of the texts. What we added, and what
is wrong there, is in overlay/assets/i18n/es.more.json and pt_BR.more.json. Prints each text that is
missing, or that lost a placeholder (%1); exits 1 if there are any. Changes nothing.
"""
import json
import re
import sys
from pathlib import Path

OURS = Path(__file__).resolve().parents[1] / "overlay/assets/i18n"


def problems(tree, ours=OURS):
    def read(path):
        return json.loads(path.read_text(encoding="utf-8"))

    english, out = read(ours / "en.json"), []
    for language in ("es", "pt_BR"):
        more = read(ours / f"{language}.more.json")
        known = {**read(Path(tree) / f"assets/i18n/{language}.json"), **more}
        out += [f"{language}: no translation of {key!r}" for key in english if key not in known]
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
