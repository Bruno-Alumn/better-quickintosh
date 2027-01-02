#!/usr/bin/env bash
# start-app.sh CLASS [FILE]: window.py as an application that the shell starts. Notes the files it is given. With a file
# "slowly" beside them it takes its time.
here="$(cd "$(dirname "$0")" && pwd)"
echo "${2:-}" >> "$RIG_OUT/$1.args"
[ ! -e "$RIG_OUT/slowly" ] || sleep 2.5
exec python3 "$here/window.py" "$1" 500 360 >> "$RIG_OUT/$1.keys"
