#!/usr/bin/env bash
# run.sh UPSTREAM: build upstream's shell, lay overlay/ over a copy, start both with two displays, open
# every panel, type, notify, unplug a display and lock, and compare what they say. About a minute.
# Runs in Arch (see README.md); everything goes to $RIG (default /work), pictures to $RIG/out.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export RIG="${RIG:-/work}" PATH="$PATH:/usr/lib/qt6/bin"; mkdir -p "$RIG"
# There is no Hyprland here. Upstream shows its island only once hyprctl has answered or failed, and a
# missing program does neither: then only our island would run, with nothing to compare it to.
mkdir -p "$RIG/bin"; printf '#!/bin/sh\necho "no Hyprland here" >&2\nexit 1\n' > "$RIG/bin/hyprctl"
chmod +x "$RIG/bin/hyprctl"; export PATH="$RIG/bin:$PATH"
bash "$here/build.sh" "$1"
rm -rf "$RIG/out"
rc=0
for drive in panels input; do
    bash "$here/one.sh" new "$drive" > "$RIG/new-$drive.txt" 2>&1 & theirs=$!
    bash "$here/one.sh" newours "$drive" || rc=1
    wait "$theirs" || { echo "note: upstream's own shell has trouble here:"; grep -E ' no |DIED|CRASHED|NOT' "$RIG/new-$drive.txt" || true; }
done
# Upstream's files too: what Qt's JavaScript does not have stops them only when they get there.
python3 "$here/../lint-qml.py" --missing-js "$RIG/newours" || rc=1
python3 "$here/settings.py" "$RIG/newours" || rc=1
python3 "$here/assistant/test_assistant.py" "$RIG/newours" || rc=1
python3 "$here/files/test_files.py" "$RIG/newours" || rc=1
rm -rf "$RIG/keys"; mkdir "$RIG/keys"
cp "$here/keys/tst_keys.qml" "$RIG/newours/components/KeyTarget.qml" "$RIG/newours/ui/topbar/statusarea/notifcenter/NotifItem.qml" "$RIG/keys"
QT_QPA_PLATFORM=offscreen QML_XHR_ALLOW_FILE_READ=1 qmltestrunner -input "$RIG/keys" || rc=1
RIG_LAYERS=1 bash "$here/one.sh" newours idle || rc=1
python3 "$here/layers.py" "$RIG/out/newours-idle/log" || rc=1
python3 "$here/compare.py" "$RIG/out" || rc=1
exit "$rc"
