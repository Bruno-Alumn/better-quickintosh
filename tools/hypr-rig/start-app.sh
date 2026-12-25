#!/usr/bin/env bash
# start-app.sh CLASS [FILE]: window.py as an application that the shell starts. Notes the files it is given.
here="$(cd "$(dirname "$0")" && pwd)"
echo "${2:-}" >> "$RIG_OUT/$1.args"
exec python3 "$here/window.py" "$1" 500 360 >> "$RIG_OUT/$1.keys"
