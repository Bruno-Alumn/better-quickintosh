import "Search.js" as FileSearch
import Quickshell.Services.UPower
import QtQuick
import QtQml.WorkerScript
import Quickshell.Services.UPower
import QtQuick.Controls
import Quickshell.Services.UPower
import QtQuick.Layouts
import Quickshell.Services.UPower
import QtQuick.VectorImage
import Quickshell.Services.UPower
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.components.glass
import qs.services
import qs.ui.topbar.statusarea
import "SpotlightEmojiData.js" as EmojiData
import "SpotlightCalc.js" as Calc
import "SpotlightRank.js" as Rank
import "SpotlightUnits.js" as Units

Scope {
    id: root

    property bool opened: false
    signal closeRequested()
    signal openRequested()

    Connections {
        target: LauncherState
        function onRequested() {
            if(LauncherState.pendingAction==='emoji'){LauncherState.pendingAction='';root.closeRequested();EmojiState.toggle();return}
            if (!root.opened) root.openRequested()
            else {if(spotlightLoader.item)spotlightLoader.item.reopen();root.applyPending()}
        }
    }

    Timer{id:appsWarmup;interval:250;onTriggered:{if(!root.opened && spotlightLoader.item)spotlightLoader.item.prepareApps()}}
    function applyPending() {
        if (LauncherState.pendingAction === "" || !spotlightLoader.item) return
        var a = LauncherState.pendingAction
        LauncherState.pendingAction = ""
        spotlightLoader.item.clickAction(a)
    }

    GlobalShortcut {
        name: "spotlight"
        description: I18n.tr("Toggle Spotlight")
        onPressed: {
            if (root.opened) {
                if (spotlightLoader.item) spotlightLoader.item.closeGracefully()
            } else {
                root.openRequested()
            }
        }
    }

    readonly property color glassColor: Theme.pick("#c0f2f2f2", "#c01e1e1e")
    readonly property color textColor:  Theme.pick(Theme.textPrimary, "#dfdfdf")

    property var fileIndex:  []
    property string fileQuery:""
    property int searchSerial:0
    property string completedQuery:""
    property var fileMatches:[]
    onFileIndexChanged:fileSearchWorker.sendMessage({type:"index",paths:root.fileIndex})
    function queueFileSearch(query){root.fileQuery=query;fileSearchDelay.restart()}
    Timer{id:fileSearchDelay;interval:25;onTriggered:{
        if(root.fileQuery.trim()===""){root.completedQuery="";root.fileMatches=[];root.searchSerial++;return}
        fileSearchWorker.sendMessage({type:"search",query:root.fileQuery,serial:++root.searchSerial})
    }}
    WorkerScript {
        id:fileSearchWorker
        source:"SearchWorker.js"
        onMessage:message=>{
            if(message.type==="indexed"){if(root.fileQuery)fileSearchDelay.restart();return}
            if(message.serial!==root.searchSerial || message.query!==root.fileQuery)return
            root.completedQuery=message.query;root.fileMatches=message.paths
            const win=spotlightLoader.item
            if(win && win.selectedAction==="files")win.refreshFiles(message.query)
        }
    }
    property bool indexReady: false

    function _safeShellPath(p) {
        var s = String(p)
        var home = Quickshell.env("HOME") || ""
        if (home !== "") {
            if (s === "~") s = home
            else if (s.indexOf("~/") === 0) s = home + s.slice(1)
        }
        return "'" + s.replace(/'/g, "'\\''") + "'"
    }

    readonly property string findExcludes: {
        var parts = ["-name '.*'"]
        var excludes = ShellConfig.options.spotlight.indexing.excludePaths
        for (var i = 0; i < excludes.length; i++) {
            var safe = String(excludes[i]).replace(/'/g, "")
            if (safe.length > 0) parts.push("-name '" + safe + "'")
        }
        return "\\( " + parts.join(" -o ") + " \\) -prune -o"
    }
    readonly property string fileIndexCache: "~/.cache/quickintosh/spotlight_file_index.txt"

    function applyIndexOutput(text) {
        var lines = text.trim().split("\n")
        var out = []
        for (var i = 0; i < lines.length; i++) { if (lines[i]) out.push(lines[i]) }
        root.fileIndex  = out
        root.indexReady = true
    }

    function mergeIncrementalOutput(text) {
        if (!root.indexReady) return
        var lines = text.trim().split("\n")
        var fresh = []
        var seen = {}
        for (var i = 0; i < lines.length; i++) {
            var p = lines[i]
            if (p && !seen[p]) { seen[p] = true; fresh.push(p) }
        }
        if (fresh.length === 0) return
        var kept = root.fileIndex.filter(function(path) { return !seen[path] })
        root.fileIndex = fresh.concat(kept)
    }

    // Nothing reads the index until Spotlight is opened, and many sessions never do. The
    // first opening loads the saved list and catches up from its date; a full walk, which
    // drops deleted files, waits until Spotlight closes. Before, every login read the list
    // and walked the whole home folder.
    property double lastFullIndex: 0
    function loadIndex() {
        if (root.indexReady) root.runIncrementalIndex()
        else if (!indexLoadProc.running && !indexProc.running) indexLoadProc.running = true
    }
    function reindexWhenDue() {
        if (!root.indexReady || indexProc.running || incrementalIndexProc.running) return
        const hours = Math.max(1, ShellConfig.options.spotlight.indexing.fullReindexHours)
        if (Date.now() - root.lastFullIndex >= hours * 3600000) indexProc.running = true
    }

    Process {
        id: indexLoadProc
        // First line: when the list was last touched and when the last full walk ended.
        command: ["bash", "-c", "idx=" + root.fileIndexCache + "; [ -s \"$idx\" ] || { echo __EMPTY__; exit; }; " +
            "echo \"$(stat -c %Y \"$idx\") $(stat -c %Y \"$idx.full\" 2>/dev/null || echo 0)\"; cat \"$idx\""]
        stdout: StdioCollector { id: indexLoadOut }
        onExited: {
            const text = indexLoadOut.text, end = text.indexOf("\n")
            const times = (end < 0 ? "" : text.slice(0, end)).split(" ")
            if (times.length !== 2 || !(Number(times[0]) > 0)) {
                indexProc.running = true
                return
            }
            root.lastIndexWalk = Number(times[0]) * 1000
            root.lastFullIndex = Number(times[1]) * 1000
            root.applyIndexOutput(text.slice(end + 1))
            root.runIncrementalIndex()
        }
    }

    Process {
        id: indexProc
        command: ["nice", "-n", "19", "bash", "-c",
            "idx=" + root.fileIndexCache + "; mkdir -p ~/.cache/quickintosh; " +
            // Written beside the list and moved over it: a walk that is cut short keeps the old one.
            "find ~ " + root.findExcludes + " -type f -printf '%T@ %p\\n' 2>/dev/null | sort -rn | cut -d' ' -f2- | tee \"$idx.new\" && mv -f \"$idx.new\" \"$idx\" && touch \"$idx.full\""
        ]
        stdout: StdioCollector { id: indexOut }
        onExited: code => {
            if (code !== 0) return
            root.lastFullIndex = Date.now()
            root.applyIndexOutput(indexOut.text)
        }
    }

    Process {
        id: incrementalIndexProc
        command: ["bash", "-c",
            "idx=" + root.fileIndexCache + "; mkdir -p ~/.cache/quickintosh; touch \"$idx\"; " +
            "new=$(find ~ " + root.findExcludes + " -type f -mmin -" + Math.max(2, root.incrementalWindow) + " -printf '%T@ %p\\n' 2>/dev/null | sort -rn | cut -d' ' -f2-); " +
            "if [ -n \"$new\" ]; then " +
            "tmp=$(mktemp \"$idx.XXXXXX\"); printf '%s\\n' \"$new\" > \"$tmp\"; " +
            "grep -vFxf <(printf '%s\\n' \"$new\") \"$idx\" >> \"$tmp\"; " +
            "mv \"$tmp\" \"$idx\"; " +
            "printf '%s\\n' \"$new\"; " +
            "fi"
        ]
        stdout: StdioCollector { id: incrementalIndexOut }
        onExited: {
            root.mergeIncrementalOutput(incrementalIndexOut.text)
            if (!root.opened) root.reindexWhenDue()
        }
    }

    function startReindex() { indexProc.running = true }

    // The list is only read while Spotlight is open, and walking the home folder every
    // few minutes all day costs battery. Catch up when it opens instead: the walk
    // reaches back to the one before it.
    property double lastIndexWalk: Date.now()
    property int incrementalWindow: 2
    function runIncrementalIndex() {
        if (indexProc.running || incrementalIndexProc.running) return
        root.incrementalWindow = Math.ceil((Date.now() - root.lastIndexWalk) / 60000) + 1
        root.lastIndexWalk = Date.now()
        incrementalIndexProc.running = true
    }

    readonly property var wallpaperList:WallpaperLibrary.personal.map(item=>({title:item.name,description:I18n.tr("Wallpaper"),path:item.path,thumb:(WallpaperLibrary.thumbnails[item.path] || "").replace(/^file:\/\//,""),isWallpaper:true,isVideo:item.video}))
    function refreshWallpaperList(){WallpaperLibrary.refresh()}

    Timer {
        interval: ShellConfig.options.spotlight.indexing.incrementalMinutes * 60 * 1000
        running: root.opened
        repeat: true
        onTriggered: root.runIncrementalIndex()
    }

    function searchIndex(query, limit) {
        if(query===root.completedQuery)return root.fileMatches.slice(0,limit || 30)
        // Until the worker answers, keep what still matches: the list must not empty and
        // fill again, with another top hit, on every key.
        const words=Rank.normalize(query).split(/\s+/).filter(Boolean)
        return words.length ? root.fileMatches.filter(path=>{const text=Rank.normalize(path);return words.every(word=>text.includes(word))}).slice(0,limit || 30):[]
    }

    property bool _spotlightLoaded: false
    Timer { interval: 650; running: RenderingState.prewarm; onTriggered: root._spotlightLoaded = true }
    property double lastMetadataRefresh: 0
    Timer {
        id: metadataRefresh
        interval: 180
        onTriggered: {
            if (root.opened) root.loadIndex()
            if (!root.opened || Date.now() - root.lastMetadataRefresh < 10000) return
            root.lastMetadataRefresh = Date.now()
            RecentFiles.refresh()
            root.refreshClipHistory()
            root.refreshUserActions()
        }
    }

    onOpenedChanged: {
        if (root.opened) {
            const wasLoaded = spotlightLoader.item !== null
            root._spotlightLoaded = true
            if (wasLoaded) { spotlightLoader.item.reopen(); root.applyPending() }
            metadataRefresh.restart()
        } else if (spotlightLoader.item) {
            spotlightLoader.item.closeGracefully()
        } else {
            root._spotlightLoaded = false
        }
        if (!root.opened) root.reindexWhenDue()
    }

    readonly property string clipDir: "$HOME/.cache/quickshell/spotlight_clip"

    Component.onCompleted: {
        var textScript =
            "#!/usr/bin/env bash\n" +
            "content=$(cat)\n" +
            "[ -z \"$content\" ] && exit 0\n" +
            "dir=\"$HOME/.cache/quickshell/spotlight_clip\"\n" +
            "mkdir -p \"$dir\"\n" +
            "h=$(printf '%s' \"$content\" | sha1sum | cut -d' ' -f1)\n" +
            "f=\"$dir/$h.txt\"\n" +
            "if [ -f \"$f\" ]; then touch \"$f\"; else printf '%s' \"$content\" > \"$dir/.$h.$$.tmp\" && mv -f \"$dir/.$h.$$.tmp\" \"$f\"; fi\n" +
            "ls -t \"$dir\" | tail -n +61 | while IFS= read -r old; do rm -f \"$dir/$old\"; done\n"

        var imageScript =
            "#!/usr/bin/env bash\n" +
            "dir=\"$HOME/.cache/quickshell/spotlight_clip\"\n" +
            "mkdir -p \"$dir\"\n" +
            "tmp=\"$dir/.$$.tmp\"\n" +
            "cat > \"$tmp\"\n" +
            "[ -s \"$tmp\" ] || { rm -f \"$tmp\"; exit 0; }\n" +
            "h=$(sha1sum < \"$tmp\" | cut -d' ' -f1)\n" +
            "f=\"$dir/$h.png\"\n" +
            "if [ -f \"$f\" ]; then touch \"$f\"; rm -f \"$tmp\"; else mv \"$tmp\" \"$f\"; fi\n" +
            "ls -t \"$dir\" | tail -n +61 | while IFS= read -r old; do rm -f \"$dir/$old\"; done\n"

        var lensScript =
            "#!/usr/bin/env bash\n" +
            "exec > \"$HOME/.cache/quickshell/spotlight_lens_debug.log\" 2>&1\n" +
            "echo \"=== $(date) ===\"\n" +
            "sleep 0.5\n" +
            "echo \"lancement de slurp...\"\n" +
            "geom=$(slurp)\n" +
            "echo \"resultat slurp: [$geom]\"\n" +
            "if [ -z \"$geom\" ]; then echo \"slurp annule ou echoue\"; exit 1; fi\n" +
            "tmp_dir=\"${XDG_RUNTIME_DIR:-$HOME/.cache/quickshell}\"\n" +
            "mkdir -p \"$tmp_dir\"\n" +
            "tmp_lens=$(mktemp \"$tmp_dir/spotlight-lens-XXXXXX.png\")\n" +
            "trap 'rm -f \"$tmp_lens\"' EXIT\n" +
            "grim -g \"$geom\" \"$tmp_lens\"\n" +
            "echo \"code retour grim: $?\"\n" +
            "if [ ! -s \"$tmp_lens\" ]; then echo \"capture manquante ou vide\"; exit 1; fi\n" +
            "echo \"upload vers uguu.se...\"\n" +
            "response=$(curl -sS --max-time 20 -F \"files[]=@${tmp_lens}\" https://uguu.se/upload)\n" +
            "echo \"code retour curl: $?\"\n" +
            "echo \"reponse upload: $response\"\n" +
            "imageLink=$(echo \"$response\" | grep -o '\"url\"[[:space:]]*:[[:space:]]*\"[^\"]*\"' | head -1 | sed -e 's/.*\"url\"[[:space:]]*:[[:space:]]*\"//' -e 's/\"$//' -e 's#\\\\/#/#g')\n" +
            "echo \"lien extrait: $imageLink\"\n" +
            "if [ -z \"$imageLink\" ] || [ \"$imageLink\" = \"null\" ]; then echo \"upload echoue, abandon\"; exit 1; fi\n" +
            "xdg-open \"https://lens.google.com/uploadbyurl?url=${imageLink}\"\n" +
            "echo \"code retour xdg-open: $?\"\n" +
            "echo \"termine\"\n"

        var textB64  = root.toBase64(textScript)
        var imageB64 = root.toBase64(imageScript)
        var lensB64  = root.toBase64(lensScript)
        clipScriptWriteProc.command = ["bash", "-c",
            "mkdir -p ~/.cache/quickshell ~/.cache/quickintosh && " +
            "echo " + textB64 + " | base64 -d > ~/.cache/quickshell/spotlight_clip_watch.sh && " +
            "echo " + imageB64 + " | base64 -d > ~/.cache/quickshell/spotlight_clip_watch_img.sh && " +
            "echo " + lensB64 + " | base64 -d > ~/.cache/quickshell/spotlight_lens.sh && " +
            "chmod +x ~/.cache/quickshell/spotlight_clip_watch.sh ~/.cache/quickshell/spotlight_clip_watch_img.sh ~/.cache/quickshell/spotlight_lens.sh"
        ]
        clipScriptWriteProc.running = true
    }

    Process {
        id: clipScriptWriteProc
        command: ["true"]
        onExited: {
            clipWatchTextProc.running = true
            clipWatchImageProc.running = true
        }
    }

    Process {
        id: clipWatchTextProc
        command: ["bash", "-c",
            "w=(wl-paste --type text --watch bash \"$HOME/.cache/quickshell/spotlight_clip_watch.sh\"); " +
            "if command -v flock >/dev/null 2>&1; then exec flock -n \"$HOME/.cache/quickshell/clip_text.lock\" \"${w[@]}\"; else exec \"${w[@]}\"; fi"]
    }

    Process {
        id: clipWatchImageProc
        command: ["bash", "-c",
            "w=(wl-paste --type image/png --watch bash \"$HOME/.cache/quickshell/spotlight_clip_watch_img.sh\"); " +
            "if command -v flock >/dev/null 2>&1; then exec flock -n \"$HOME/.cache/quickshell/clip_img.lock\" \"${w[@]}\"; else exec \"${w[@]}\"; fi"]
    }

    property var clipHistory: []

    function refreshClipHistory(){
        clipListProc.command=['python3',Quickshell.shellDir+'/tools/clipboard-history.py',root.clipDir,String(ShellConfig.options.spotlight.clipboard.maxEntries)]
        clipListProc.running=true
    }

    Process {
        id: clipListProc
        stdout: StdioCollector { id: clipListOut }
        onExited: {
            var lines = clipListOut.text.split("\n")
            var out = []
            for (var i = 0; i < lines.length; i++) {
                var l = lines[i]
                if (!l) continue
                var parts = l.split("\t")
                if (parts.length < 2) continue
                out.push({ type: parts[0], ref: parts[1], preview: parts[2] || "" })
            }
            root.clipHistory = out
            if(spotlightLoader.item && root.opened)spotlightLoader.item.refreshClipboardIfVisible()
        }
    }

    readonly property var systemActions: [
        { title: I18n.tr("Screenshot région"),    description: I18n.tr("Prefix: > | Capture zone"),             cmd: "sleep 0.5 && grim -g \"$(slurp)\" ~/Pictures/Screenshots/$(date +%Y%m%d_%H%M%S).png", icon: "screenshot/region.svg",  keywords: ["screenshot", "capture", "zone", "region"], instantClose: true },
        { title: I18n.tr("Screenshot écran"),     description: I18n.tr("Prefix: > | Capture totale"),           cmd: "sleep 0.5 && grim ~/Pictures/Screenshots/$(date +%Y%m%d_%H%M%S).png", icon: "screenshot/monitor.svg", keywords: ["screenshot", "capture", "ecran", "screen", "full"], instantClose: true },
        { title: I18n.tr("Screenshot fenêtre"),   description: I18n.tr("Prefix: > | Capture fenêtre active"),   cmd: "sleep 0.5 && geom=$(hyprctl activewindow -j | jq -r '\"\\(.at[0]),\\(.at[1]) \\(.size[0])x\\(.size[1])\"'); grim -g \"$geom\" ~/Pictures/Screenshots/$(date +%Y%m%d_%H%M%S).png", icon: "screenshot/monitor.svg", keywords: ["screenshot", "capture", "fenetre", "window", "active"], instantClose: true },
        { title: I18n.tr("Sélecteur de couleur"), description: I18n.tr("Prefix: > | Copier une couleur (hex)"), cmd: "sleep 0.5 && hyprpicker -a", icon: "color-picker", keywords: ["color", "couleur", "picker", "hex", "pipette"], instantClose: true },
        { title: I18n.tr("Google Lens"),          description: I18n.tr("Prefix: > | Recherche visuelle"),       cmd: "~/.cache/quickshell/spotlight_lens.sh", icon: "search.svg", keywords: ["lens", "image", "visuelle"], instantClose: true },
        { title: I18n.tr("Lock"),                 description: I18n.tr("Prefix: > | Verrouiller"),              cmd: "~/.config/quickintosh/hypr/lock-screen.sh", icon: "lock.svg", keywords: ["lock", "verrouiller", "verrou"] },
        { title: I18n.tr("Sleep"),                description: I18n.tr("Prefix: > | Veille"),                   cmd: "systemctl suspend", icon: "indicator.svg", keywords: ["sleep", "veille", "suspend"] },
        { title: I18n.tr("Hibernate"),            description: I18n.tr("Prefix: > | Veille prolongée"),         cmd: "systemctl hibernate", icon: "system-suspend-hibernate", keywords: ["hibernate", "hiberner", "veille prolongee"] },
        { title: I18n.tr("Reboot"),               description: I18n.tr("Prefix: > | Redémarrer (fermeture propre des apps)"), cmd: I18n.tr("hyprshutdown -t 'Redémarrage...' --post-cmd 'systemctl reboot'"), icon: "arrow-counterclockwise.svg", keywords: ["reboot", "redemarrer", "restart"], powerAction: "reboot" },
        { title: I18n.tr("Redémarrer vers le BIOS"), description: I18n.tr("Prefix: > | Reboot vers le firmware/UEFI (fermeture propre des apps)"), cmd: I18n.tr("hyprshutdown -t 'Redémarrage vers le BIOS...' --post-cmd 'systemctl reboot --firmware-setup'"), icon: "system-reboot", keywords: ["bios", "uefi", "firmware", "reboot"], powerAction: "bios" },
        { title: I18n.tr("Shutdown"),             description: I18n.tr("Prefix: > | Éteindre (fermeture propre des apps)"),   cmd: "hyprshutdown -t 'Extinction...' --post-cmd 'systemctl poweroff'", icon: "system-shutdown", keywords: ["shutdown", "eteindre", "poweroff", "arret"], powerAction: "poweroff" },
        { title: I18n.tr("Déconnexion"),          description: I18n.tr("Prefix: > | Quitter la session (fermeture propre des apps)"), cmd: I18n.tr("hyprshutdown -t 'Déconnexion...'"), icon: "system-log-out", keywords: ["logout", "deconnexion", "exit", "session"], powerAction: "logout" },
        { title: I18n.tr("Vider le presse-papier"), description: I18n.tr("Prefix: > | Efface tout l'historique"), cmd: "rm -rf ~/.cache/quickshell/spotlight_clip/*", icon: "edit-clear-all", keywords: ["wipe", "vider", "clipboard", "presse-papier", "clear"] },
        { title: I18n.tr("Fond d'écran aléatoire"), description: I18n.tr("Prefix: > | Change le fond d'écran au hasard"), icon: "media-playlist-shuffle", randomWallpaper: true, keywords: ["random", "aleatoire", "wallpaper", "hasard", "wall"] },
        { title: I18n.tr("Réindexer les fichiers"), description: I18n.tr("Prefix: > | Actualiser l'index de recherche"), icon: "view-refresh", reindex: true, keywords: ["reindex", "index", "actualiser", "refresh"] }
    ]

    property var userActions: []

    Process {
        id: userActionsProc
        running: true
        command: ["bash", "-c", "dir=~/.config/quickintosh/spotlight/actions; mkdir -p \"$dir\"; find \"$dir\" -maxdepth 1 -type f -executable -printf '%f\\n' 2>/dev/null | sort"]
        stdout: StdioCollector { id: userActionsOut }
        onExited: {
            var lines = userActionsOut.text.trim().split("\n")
            var out = []
            for (var i = 0; i < lines.length; i++) {
                var fname = lines[i]
                if (!fname) continue
                var name = fname.replace(/\.[^.]+$/, "")
                out.push({ title: name, description: I18n.tr("Action perso: >") + name.toLowerCase(), icon: "system-run", cmd: "\"$HOME/.config/quickintosh/spotlight/actions/\"'" + fname.replace(/'/g, "'\\''") + "'", keywords: [name.toLowerCase()] })
            }
            root.userActions = out
        }
    }

    function refreshUserActions() { userActionsProc.running = true }

    readonly property var allActions: root.systemActions.concat(root.userActions).filter(function(a) {
        return ShellConfig.options.spotlight.disabledActions.indexOf(a.title) === -1
    })

    function emojiCdnUrl(emoji) {
        var codes = []
        var arr = Array.from(emoji)
        for (var i = 0; i < arr.length; i++) {
            var cp = arr[i].codePointAt(0)
            if (cp === 0xFE0F) continue
            codes.push(cp.toString(16))
        }
        return "https://cdn.jsdelivr.net/npm/emoji-datasource-apple@15.1.2/img/apple/64/" + codes.join("-") + ".png"
    }

    readonly property var calcAliases:   [ShellConfig.options.spotlight.aliases.calc,   "calc "]
    readonly property var searchAliases: [ShellConfig.options.spotlight.aliases.search, "search "]
    readonly property var wallAliases:   [ShellConfig.options.spotlight.aliases.wall,   "wall"]
    readonly property var emojiAliases:  [ShellConfig.options.spotlight.aliases.emoji,  "emoji "]
    readonly property var shellAliases:  [ShellConfig.options.spotlight.aliases.sh,     "sh "]
    readonly property var todoAliases:   [ShellConfig.options.spotlight.aliases.todo,   "todo "]
    readonly property var prefixWords:   ["calc ", "search ", "wall", "emoji ", "sh ", "todo "]

    function extractRest(sub, aliases) {
        var lower = sub.toLowerCase()
        for (var i = 0; i < aliases.length; i++) {
            if (lower.indexOf(aliases[i]) === 0) return sub.substring(aliases[i].length)
        }
        return null
    }

    function computeTabHint(sub) {
        var lower = sub.toLowerCase()
        if (lower === "") return ""
        for (var i = 0; i < root.prefixWords.length; i++) {
            var w = root.prefixWords[i]
            if (w.indexOf(lower) === 0 && lower.length < w.length) return w.substring(lower.length)
        }
        return ""
    }

    readonly property var appCategoryOrder: [
        I18n.tr("Réseaux sociaux"), "Internet", I18n.tr("Office"), "Finance", I18n.tr("Développement"),
        I18n.tr("Graphics"), "Audio", I18n.tr("Vidéo"), I18n.tr("Games"), I18n.tr("Éducation"), "Science",
        I18n.tr("Système"), I18n.tr("Utilities"), I18n.tr("Accessibilité"), I18n.tr("Autres")
    ]

    function categoryForApp(entry) {
        var cats = (entry.categories || []).map(function(c) { return c.toLowerCase() })
        function has(list) { for (var i = 0; i < list.length; i++) if (cats.indexOf(list[i]) !== -1) return true; return false }
        if (has(["chat", "instantmessaging"])) return I18n.tr("Réseaux sociaux")
        if (has(["network", "webbrowser", "email", "filetransfer", "videoconference"])) return "Internet"
        if (has(["finance"])) return "Finance"
        if (has(["office"])) return I18n.tr("Office")
        if (has(["development"])) return I18n.tr("Développement")
        if (has(["graphics", "photography"])) return I18n.tr("Graphics")
        if (has(["audio"])) return "Audio"
        if (has(["video", "audiovideo"])) return I18n.tr("Vidéo")
        if (has(["game"])) return I18n.tr("Games")
        if (has(["education"])) return I18n.tr("Éducation")
        if (has(["science"])) return "Science"
        if (has(["settings", "system"])) return I18n.tr("Système")
        if (has(["accessibility"])) return I18n.tr("Accessibilité")
        if (has(["utility"])) return I18n.tr("Utilities")
        return I18n.tr("Autres")
    }

    readonly property var fileCategoryOrder: [
        "PDF", "Word", I18n.tr("Spreadsheets"), I18n.tr("Présentations"), I18n.tr("Text"), "Markdown",
        "Web", "Code", "Scripts", "Configuration", I18n.tr("Données"), I18n.tr("Bases de données"),
        "Images", I18n.tr("RAW Images"), I18n.tr("Vidéos"), "Audio", I18n.tr("Fonts"),
        "Archives", I18n.tr("Exécutables"), I18n.tr("Disks & ISO"), I18n.tr("Livres numériques"),
        I18n.tr("Modèles 3D"), I18n.tr("CAD"), I18n.tr("GIS & Maps"), I18n.tr("Certificats & Clés"),
        I18n.tr("Games & ROMs"), I18n.tr("AI & Machine Learning"), "Torrents", I18n.tr("Autres")
    ]

    readonly property var fileCategoryMap: ({
        pdf: "PDF", xps: "PDF", oxps: "PDF",
        doc: "Word", docx: "Word", docm: "Word", odt: "Word", ott: "Word", rtf: "Word", wpd: "Word", pages: "Word",
        xls: I18n.tr("Spreadsheets"), xlsx: I18n.tr("Spreadsheets"), xlsm: I18n.tr("Spreadsheets"), xlsb: I18n.tr("Spreadsheets"), ods: I18n.tr("Spreadsheets"), ots: I18n.tr("Spreadsheets"), csv: I18n.tr("Spreadsheets"), tsv: I18n.tr("Spreadsheets"), numbers: I18n.tr("Spreadsheets"), gnumeric: I18n.tr("Spreadsheets"),
        ppt: I18n.tr("Présentations"), pptx: I18n.tr("Présentations"), pptm: I18n.tr("Présentations"), odp: I18n.tr("Présentations"), key: I18n.tr("Présentations"), gslides: I18n.tr("Présentations"),
        txt: I18n.tr("Text"), log: I18n.tr("Text"), nfo: I18n.tr("Text"), readme: I18n.tr("Text"),
        md: "Markdown", markdown: "Markdown", mkd: "Markdown", rst: "Markdown", adoc: "Markdown", asciidoc: "Markdown", org: "Markdown",
        html: "Web", htm: "Web", xhtml: "Web", css: "Web", scss: "Web", sass: "Web", less: "Web", vue: "Web", svelte: "Web", astro: "Web",
        js: "Code", mjs: "Code", cjs: "Code", jsx: "Code", ts: "Code", tsx: "Code",
        c: "Code", h: "Code", cpp: "Code", hpp: "Code", cc: "Code", cs: "Code",
        java: "Code", kt: "Code", kts: "Code", swift: "Code", qml: "Code", lua: "Code",
        dart: "Code", scala: "Code", clj: "Code", ex: "Code", exs: "Code", erl: "Code", hrl: "Code",
        hs: "Code", ml: "Code", mli: "Code", rkt: "Code", lisp: "Code", jl: "Code", nim: "Code",
        fs: "Code", fsx: "Code", vb: "Code", pas: "Code", asm: "Code", s: "Code", f90: "Code", f95: "Code", cob: "Code", cbl: "Code", r: "Code",
        sh: "Scripts", bash: "Scripts", zsh: "Scripts", fish: "Scripts", csh: "Scripts", ksh: "Scripts",
        py: "Scripts", pyw: "Scripts", pl: "Scripts", pm: "Scripts", rb: "Scripts", rake: "Scripts",
        ps1: "Scripts", psm1: "Scripts", bat: "Scripts", cmd: "Scripts", vbs: "Scripts", awk: "Scripts", tcl: "Scripts",
        json: "Configuration", jsonc: "Configuration", json5: "Configuration", yaml: "Configuration", yml: "Configuration",
        toml: "Configuration", ini: "Configuration", conf: "Configuration", cfg: "Configuration", config: "Configuration",
        nix: "Configuration", env: "Configuration", properties: "Configuration", plist: "Configuration",
        gitignore: "Configuration", gitattributes: "Configuration", dockerignore: "Configuration", editorconfig: "Configuration",
        xml: I18n.tr("Données"), jsonl: I18n.tr("Données"), ndjson: I18n.tr("Données"), parquet: I18n.tr("Données"), orc: I18n.tr("Données"), avro: I18n.tr("Données"),
        arrow: I18n.tr("Données"), feather: I18n.tr("Données"), xsd: I18n.tr("Données"), dtd: I18n.tr("Données"), rdf: I18n.tr("Données"), ttl: I18n.tr("Données"),
        db: I18n.tr("Bases de données"), sqlite: I18n.tr("Bases de données"), sqlite3: I18n.tr("Bases de données"), mdb: I18n.tr("Bases de données"),
        accdb: I18n.tr("Bases de données"), mdf: I18n.tr("Bases de données"), ldf: I18n.tr("Bases de données"), bak: I18n.tr("Bases de données"),
        dbf: I18n.tr("Bases de données"), dump: I18n.tr("Bases de données"), rdb: I18n.tr("Bases de données"), sql: I18n.tr("Bases de données"),
        png: "Images", jpg: "Images", jpeg: "Images", jfif: "Images", gif: "Images", bmp: "Images",
        webp: "Images", avif: "Images", heic: "Images", heif: "Images", tiff: "Images", tif: "Images",
        ico: "Images", svg: "Images", svgz: "Images", psd: "Images", xcf: "Images", kra: "Images", ora: "Images",
        raw: I18n.tr("RAW Images"), cr2: I18n.tr("RAW Images"), cr3: I18n.tr("RAW Images"), nef: I18n.tr("RAW Images"), arw: I18n.tr("RAW Images"),
        dng: I18n.tr("RAW Images"), orf: I18n.tr("RAW Images"), rw2: I18n.tr("RAW Images"), raf: I18n.tr("RAW Images"), pef: I18n.tr("RAW Images"), srw: I18n.tr("RAW Images"),
        mp4: I18n.tr("Vidéos"), m4v: I18n.tr("Vidéos"), mkv: I18n.tr("Vidéos"), webm: I18n.tr("Vidéos"), avi: I18n.tr("Vidéos"), mov: I18n.tr("Vidéos"), qt: I18n.tr("Vidéos"),
        wmv: I18n.tr("Vidéos"), asf: I18n.tr("Vidéos"), mpg: I18n.tr("Vidéos"), mpeg: I18n.tr("Vidéos"), mts: I18n.tr("Vidéos"), m2ts: I18n.tr("Vidéos"), mxf: I18n.tr("Vidéos"),
        vob: I18n.tr("Vidéos"), ogv: I18n.tr("Vidéos"), flv: I18n.tr("Vidéos"), f4v: I18n.tr("Vidéos"), "3gp": I18n.tr("Vidéos"), "3g2": I18n.tr("Vidéos"), rm: I18n.tr("Vidéos"), rmvb: I18n.tr("Vidéos"), divx: I18n.tr("Vidéos"),
        mp3: "Audio", wav: "Audio", wave: "Audio", aiff: "Audio", aif: "Audio", flac: "Audio", alac: "Audio",
        m4a: "Audio", aac: "Audio", ac3: "Audio", ogg: "Audio", oga: "Audio", opus: "Audio", wma: "Audio",
        amr: "Audio", ape: "Audio", mid: "Audio", midi: "Audio",
        ttf: I18n.tr("Fonts"), otf: I18n.tr("Fonts"), ttc: I18n.tr("Fonts"), woff: I18n.tr("Fonts"), woff2: I18n.tr("Fonts"), eot: I18n.tr("Fonts"),
        pfb: I18n.tr("Fonts"), pfm: I18n.tr("Fonts"), fon: I18n.tr("Fonts"),
        zip: "Archives", zipx: "Archives", rar: "Archives", "7z": "Archives", tar: "Archives", gz: "Archives",
        tgz: "Archives", bz2: "Archives", xz: "Archives", zst: "Archives", lz4: "Archives", cab: "Archives",
        arj: "Archives", ace: "Archives", lzh: "Archives", lha: "Archives",
        exe: I18n.tr("Exécutables"), msi: I18n.tr("Exécutables"), msix: I18n.tr("Exécutables"), appx: I18n.tr("Exécutables"), deb: I18n.tr("Exécutables"),
        rpm: I18n.tr("Exécutables"), appimage: I18n.tr("Exécutables"), pkg: I18n.tr("Exécutables"), apk: I18n.tr("Exécutables"), aab: I18n.tr("Exécutables"),
        ipa: I18n.tr("Exécutables"), bin: I18n.tr("Exécutables"), run: I18n.tr("Exécutables"), com: I18n.tr("Exécutables"),
        iso: I18n.tr("Disks & ISO"), dmg: I18n.tr("Disks & ISO"), vhd: I18n.tr("Disks & ISO"), vhdx: I18n.tr("Disks & ISO"), vdi: I18n.tr("Disks & ISO"),
        vmdk: I18n.tr("Disks & ISO"), qcow: I18n.tr("Disks & ISO"), qcow2: I18n.tr("Disks & ISO"), cue: I18n.tr("Disks & ISO"), nrg: I18n.tr("Disks & ISO"), toast: I18n.tr("Disks & ISO"),
        epub: I18n.tr("Livres numériques"), mobi: I18n.tr("Livres numériques"), azw: I18n.tr("Livres numériques"), azw3: I18n.tr("Livres numériques"),
        fb2: I18n.tr("Livres numériques"), cbz: I18n.tr("Livres numériques"), cbr: I18n.tr("Livres numériques"), cb7: I18n.tr("Livres numériques"),
        cbt: I18n.tr("Livres numériques"), chm: I18n.tr("Livres numériques"), djvu: I18n.tr("Livres numériques"), djv: I18n.tr("Livres numériques"),
        obj: I18n.tr("Modèles 3D"), fbx: I18n.tr("Modèles 3D"), gltf: I18n.tr("Modèles 3D"), glb: I18n.tr("Modèles 3D"), dae: I18n.tr("Modèles 3D"),
        blend: I18n.tr("Modèles 3D"), "3ds": I18n.tr("Modèles 3D"), "3dm": I18n.tr("Modèles 3D"), stl: I18n.tr("Modèles 3D"), ply: I18n.tr("Modèles 3D"),
        usd: I18n.tr("Modèles 3D"), usdz: I18n.tr("Modèles 3D"), max: I18n.tr("Modèles 3D"), c4d: I18n.tr("Modèles 3D"),
        dwg: I18n.tr("CAD"), dxf: I18n.tr("CAD"), dwf: I18n.tr("CAD"), dgn: I18n.tr("CAD"), step: I18n.tr("CAD"), stp: I18n.tr("CAD"), iges: I18n.tr("CAD"), igs: I18n.tr("CAD"),
        sldprt: I18n.tr("CAD"), sldasm: I18n.tr("CAD"), ipt: I18n.tr("CAD"), iam: I18n.tr("CAD"),
        shp: I18n.tr("GIS & Maps"), shx: I18n.tr("GIS & Maps"), gpx: I18n.tr("GIS & Maps"), kml: I18n.tr("GIS & Maps"), kmz: I18n.tr("GIS & Maps"),
        geojson: I18n.tr("GIS & Maps"), gpkg: I18n.tr("GIS & Maps"), mbtiles: I18n.tr("GIS & Maps"),
        pem: I18n.tr("Certificats & Clés"), crt: I18n.tr("Certificats & Clés"), cer: I18n.tr("Certificats & Clés"), der: I18n.tr("Certificats & Clés"),
        gpg: I18n.tr("Certificats & Clés"), asc: I18n.tr("Certificats & Clés"), pfx: I18n.tr("Certificats & Clés"), p12: I18n.tr("Certificats & Clés"),
        csr: I18n.tr("Certificats & Clés"), jks: I18n.tr("Certificats & Clés"), ppk: I18n.tr("Certificats & Clés"),
        nes: I18n.tr("Games & ROMs"), sfc: I18n.tr("Games & ROMs"), smc: I18n.tr("Games & ROMs"), gba: I18n.tr("Games & ROMs"), gbc: I18n.tr("Games & ROMs"), gb: I18n.tr("Games & ROMs"),
        nds: I18n.tr("Games & ROMs"), n64: I18n.tr("Games & ROMs"), z64: I18n.tr("Games & ROMs"), unity: I18n.tr("Games & ROMs"), unitypackage: I18n.tr("Games & ROMs"),
        uasset: I18n.tr("Games & ROMs"), umap: I18n.tr("Games & ROMs"), godot: I18n.tr("Games & ROMs"), pck: I18n.tr("Games & ROMs"),
        onnx: I18n.tr("AI & Machine Learning"), pt: I18n.tr("AI & Machine Learning"), pth: I18n.tr("AI & Machine Learning"), ckpt: I18n.tr("AI & Machine Learning"),
        safetensors: I18n.tr("AI & Machine Learning"), gguf: I18n.tr("AI & Machine Learning"), ggml: I18n.tr("AI & Machine Learning"),
        tflite: I18n.tr("AI & Machine Learning"), h5: I18n.tr("AI & Machine Learning"), keras: I18n.tr("AI & Machine Learning"),
        pkl: I18n.tr("AI & Machine Learning"), pickle: I18n.tr("AI & Machine Learning"), npy: I18n.tr("AI & Machine Learning"), npz: I18n.tr("AI & Machine Learning"),
        torrent: "Torrents"
    })

    function categoryForFile(path) {
        var name = path.split("/").pop()
        var ext  = name.indexOf(".") > 0 ? name.split(".").pop().toLowerCase() : ""
        return root.fileCategoryMap[ext] || I18n.tr("Autres")
    }

    property var appUsage: ({})

    function cloneMap(m) { var o = {}
 for (var k in m) o[k] = m[k]; return o }

    function toBase64(str) {
        var encoded = encodeURIComponent(str)
        var bytes = []
        for (var i = 0; i < encoded.length; i++) {
            if (encoded[i] === '%') {
                bytes.push(parseInt(encoded.substr(i + 1, 2), 16))
                i += 2
            } else {
                bytes.push(encoded.charCodeAt(i))
            }
        }
        return Qt.btoa(bytes)
    }

    readonly property var todos: TasksState.tasks

    function addTodo(text)  { TasksState.addTask(text) }
    function toggleTodo(id) { TasksState.toggleTask(id) }
    function removeTodo(id) { TasksState.removeTask(id) }

    Process { id: shellExecProc; command: ["true"] }

    function runShellCommand(cmd) {
        var script = "#!/usr/bin/env bash\n" + cmd + "\nstatus=$?\necho\nif [ $status -eq 0 ]; then echo '[done]'; else echo \"[error, code $status]\"; fi\nread -p 'Press Enter to close'\n"
        var scriptB64 = root.toBase64(script)
        shellExecProc.command = ["bash", "-c",
            "mkdir -p ~/.cache/quickshell ~/.cache/quickintosh && echo " + scriptB64 + " | base64 -d > ~/.cache/quickshell/spotlight_shell_run.sh && chmod +x ~/.cache/quickshell/spotlight_shell_run.sh && " +
            "term=$(command -v ghostty || command -v foot || command -v kitty || command -v alacritty || command -v wezterm || command -v xterm); " +
            "\"$term\" -e ~/.cache/quickshell/spotlight_shell_run.sh"
        ]
        shellExecProc.running = true
    }

    function recordAppUsage(data) {
        if (!data || typeof data.execute !== "function") return
        var key = data.name
        if (!key) return
        var counts = root.cloneMap(root.appUsage)
        counts[key] = (counts[key] || 0) + 1
        root.appUsage = counts
        var b64 = root.toBase64(JSON.stringify(counts))
        usageSaveProc.command = ["sh", "-c", "d=~/.cache/quickshell; mkdir -p $d && echo " + b64 + " | base64 -d > $d/.usage.$$ && mv -f $d/.usage.$$ $d/spotlight_app_usage.json"]
        usageSaveProc.running = true
    }

    // What was picked for a query before. Queries are kept on this machine only, at most
    // 200 of them, and lose half their weight every 30 days without use.
    property var picks: ({})
    function dayNow() { return Math.floor(Date.now() / 86400000) }
    FileView {
        id: picksFile
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quickintosh/spotlight-picks.json"
        printErrors: false
        onLoaded: {
            try {
                const saved = JSON.parse(text())
                if (saved && typeof saved === "object" && !Array.isArray(saved)) root.picks = saved
            } catch (_) {}
        }
    }
    function resultKey(item) {
        if (!item || item.isWeb || item.isCalc || item.isWallpaper || item.isEmoji || item.dummy) return ""
        if (typeof item.execute === "function") return "app:" + (item.id || item.name)
        if (item.path) return "file:" + item.path
        return item.cmd || item.powerAction || item.reindex || item.randomWallpaper ? "action:" + item.title : ""
    }
    function rememberPick(query, item) {
        const key = root.resultKey(item)
        if (!key || query.trim() === "" || query.startsWith(">")) return
        root.picks = Rank.remember(root.picks, query, key, root.dayNow())
        picksFile.setText(JSON.stringify(root.picks))
    }

    // Prepared once per change of the installed apps, not per key.
    readonly property var searchableApps: DesktopEntries.applications.values.map(entry => ({
        entry: entry, name: entry.name, key: "app:" + (entry.id || entry.name),
        prepared: Rank.prepare(entry.name, [entry.genericName].concat(Array.from(entry.keywords || [])))
    }))
    function searchApps(query, limit) {
        return Rank.rank(query, root.searchableApps.map(app => ({
            prepared: app.prepared, key: app.key, launches: root.appUsage[app.name] || 0, name: app.name, value: app.entry
        })), root.picks, root.dayNow(), limit)
    }
    function matchesAction(action, query) {
        return Rank.has(action.title, query) || (action.keywords || []).some(word => Rank.has(word, query))
    }

    function sortAppsByUsage(apps) {
        var usage = root.appUsage
        return apps.slice().sort(function(a, b) {
            var ca = usage[a.name] || 0
            var cb = usage[b.name] || 0
            if (ca !== cb) return cb - ca
            return a.name.localeCompare(b.name)
        })
    }

    function isLaunchpadClutter(entry) {
        if (!entry) return true
        var id = String(entry.id || "").toLowerCase()
        var name = String(entry.name || "").toLowerCase()
        if (/^(xfce|eos-|lstopo|nm-connection-editor|thunar-bulk-rename|avahi-|bssh|bvnc|qv4l2|qvidcap|blueman-adapters|qt5ct|qt6ct|kvantum|nwg-)/.test(id)) return true
        if (/^(about xfce|application finder|bulk rename|color profiles|default applications|endeavouros |hardware locality|advanced network con|bluetooth adapters)/.test(name)) return true
        return false
    }

    readonly property var alphabeticalApps: DesktopEntries.applications.values.slice().sort(function(a, b) { return a.name.localeCompare(b.name) })
    readonly property var cachedAppItems: {
        var sorted = root.sortAppsByUsage(root.alphabeticalApps)
        var seen = {}
        var out = []
        for (var i = 0; i < sorted.length; i++) {
            var e = sorted[i]
            if (root.isLaunchpadClutter(e)) continue
            var key = String(e.name || "").trim().toLowerCase()
            if (!key || seen[key]) continue
            seen[key] = true
            out.push(root.wrapApp(e, root.categoryForApp(e)))
        }
        return out
    }

    function wrapApp(entry, cat) {
        return { name: entry.name, icon: entry.icon, _category: cat, execute: function() { entry.execute() } }
    }

    Process {
        id: usageLoadProc
        running: true
        command: ["sh", "-c", "cat ~/.cache/quickshell/spotlight_app_usage.json 2>/dev/null || echo '{}'"]
        stdout: StdioCollector { id: usageLoadOut }
        onExited: {
            try { root.appUsage = JSON.parse(usageLoadOut.text.trim() || "{}") } catch(e) { root.appUsage = {} }
        }
    }

    Process { id: usageSaveProc; command: ["sh", "-c", "true"] }

    property string previewWallpaper: ""
    property string nextRandom: ""
    property bool pendingRandomWallpaper: false

    function pickNextRandom() {
        var pool = root.wallpaperList.filter(function(w) { return w.path !== root.currentWallpaper })
        root.nextRandom = pool.length > 0 ? pool[Math.floor(Math.random() * pool.length)].path : ""
    }

    onWallpaperListChanged: {
        if (root.nextRandom === "") root.pickNextRandom()
        if (root.pendingRandomWallpaper && root.nextRandom !== "") {
            root.pendingRandomWallpaper = false
            root.setWallpaper(root.nextRandom, true)
        }
    }

    Binding {
        target: GlassWallpaper
        property: "preview"
        value: root.previewWallpaper
    }

    readonly property string currentWallpaper: root.previewWallpaper !== ""
        ? root.previewWallpaper
        : (GlassWallpaper.videoActive ? "" : GlassWallpaper.stillPath)

    function isVideoPath(path) {
        return /\.(mp4|webm|mkv|mov)$/i.test(path)
    }

    function setWallpaper(path, persist) {
        var video = root.isVideoPath(path)
        if (persist) {
            if (video) {
                ShellConfig.options.wallpaper.videoPath = path
            } else {
                ShellConfig.options.wallpaper.videoPath = ""
                ShellConfig.options.wallpaper.path = path
            }
            root.previewWallpaper = ""
            root.pickNextRandom()
        } else if (!video) {
            root.previewWallpaper = path
        }
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            id: bgWin
            required property var modelData
            screen: modelData
            WlrLayershell.layer:     WlrLayer.Background
            WlrLayershell.namespace: "quickshell:wallpaper"
            exclusiveZone: -1
            anchors { top: true; left: true; right: true; bottom: true }
            color: ShellConfig.options.wallpaper.backgroundColor

            property string source: GlassWallpaper.preview || WallpaperSettings.pathFor(screen.name) || root.currentWallpaper
            readonly property string screenVideo:WallpaperSettings.videoFor(screen.name) || (!WallpaperSettings.pathFor(screen.name) && GlassWallpaper.videoActive ? ShellConfig.options.wallpaper.videoPath:'')
            property var currentImg: null

            onSourceChanged: {
                if (source === "") {
                    currentImg = null
                    for (var i = bgContent.children.length - 1; i >= 0; i--) bgContent.children[i].destroy()
                    return
                }
                currentImg = imgComp.createObject(bgContent, { path: source })
                if (currentImg.status === Image.Ready) GlassWallpaper.settle(currentImg.path)
            }

            Component.onCompleted: {
                if (source !== "") {
                    currentImg = imgComp.createObject(bgContent, { path: source })
                    if (currentImg.status === Image.Ready) GlassWallpaper.settle(currentImg.path)
                }
            }

            Item {
                id: bgContent
                anchors.fill: parent
            }

            Loader {
                id: videoLayer
                anchors.fill: parent
                active: bgWin.screenVideo!==""
                source: "../../../../components/VideoWallpaper.qml"
                onLoaded: {
                    item.source = Qt.binding(function() { return bgWin.screenVideo })
                    item.paused = Qt.binding(function() { return WallpaperVideo.pauseReason(bgWin.screen.name)!=='' })
                }
            }

            Rectangle{anchors.fill:parent;color:"black";opacity:ShellConfig.options.wallpaper.dim;z:2}
            Column {
                anchors.centerIn: parent
                spacing: 8
                visible: ShellConfig.ready && I18n.ready && bgWin.source === "" && !GlassWallpaper.videoActive

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: I18n.tr("Aucun fond d'écran")
                    color: "#ffffff"
                    opacity: 0.9
                    font.pixelSize: 24
                    font.weight: Font.Medium
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: I18n.tr("Choisis une image dans Réglages › Fond d'écran, ou ajoute-en dans") + " " + ShellConfig.options.spotlight.indexing.wallpaperDir
                    color: "#ffffff"
                    opacity: 0.55
                    font.pixelSize: 14
                }
            }

            Image {
                visible: false
                width: 1
                height: 1
                source: root.nextRandom !== "" ? "file://" + root.nextRandom : ""
                asynchronous: true
                cache: true
                sourceSize: Qt.size(bgWin.width * (bgWin.screen?.devicePixelRatio ?? 1),
                                     bgWin.height * (bgWin.screen?.devicePixelRatio ?? 1))
            }

            Component {
                id: imgComp
                Image {
                    id: img
                    property string path
                    anchors.fill: parent
                    source: path !== "" ? "file://" + path : ""
                    fillMode: ShellConfig.options.wallpaper.fit==='fit' ? Image.PreserveAspectFit:ShellConfig.options.wallpaper.fit==='stretch' ? Image.Stretch:ShellConfig.options.wallpaper.fit==='center' ? Image.Pad:Image.PreserveAspectCrop
                    asynchronous: true

                    cache: true
                    sourceSize: Qt.size(bgWin.width * (bgWin.screen?.devicePixelRatio ?? 1),
                                         bgWin.height * (bgWin.screen?.devicePixelRatio ?? 1))
                    opacity: 0

                    onStatusChanged: if (status === Image.Ready) { fadeAnim.start(); if (bgWin.currentImg === img) GlassWallpaper.settle(path) }

                    NumberAnimation on opacity {
                        id: fadeAnim
                        running: false
                        from: 0
                        to: 1
                        duration: ShellConfig.options.wallpaper.transitionMs
                    }

                    Timer {
                        running: bgWin.currentImg !== img && bgWin.currentImg !== null && bgWin.currentImg.status === Image.Ready
                        interval: ShellConfig.options.wallpaper.transitionMs+10
                        onTriggered: img.destroy()
                    }
                }
            }
        }
    }

    FocusedScreen { id: panelScreen; held: root.opened || (spotlightLoader.item !== null && spotlightLoader.item.visible) }

    Loader {
        id: spotlightLoader
        active: root._spotlightLoaded
        asynchronous: !root.opened
        sourceComponent: Component {
            PanelWindow {
                id: win
                visible: root.opened || hideAnim.running
                mask: Region {x:0;y:32;width:win.width;height:root.opened && !win.closing ? Math.max(0,win.height-32):0}

                screen: panelScreen.screen
                // Its monitor was unplugged: without this the panel still counts as open.
                onClosed: if (root.opened) root.closeRequested()

                WlrLayershell.layer:         WlrLayer.Overlay
                WlrLayershell.namespace:     "quickshell:spotlight"
                WlrLayershell.keyboardFocus: root.opened && !win.closing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                color:         "transparent"
                exclusiveZone: -1
                anchors { top: true; left: true; right: true; bottom: true }

                property bool   actionsShown:   false
                property bool   closing:        false
                readonly property bool splitTarget: actionsShown && !closing
                property real   splitProgress:  splitTarget ? 1 : 0
                Behavior on splitProgress { NumberAnimation { duration: win.splitTarget ? splitGlass.totalDuration : splitGlass.totalDuration * 0.7; easing.type: Easing.Linear } }
                property string selectedAction: "applications"
                property string preparedGrid:"applications"
                onSelectedActionChanged:if(selectedAction==="applications" || selectedAction==="files")preparedGrid=selectedAction
                property string hoveredAction:  ""
                property int    currentIdx:     0
                property var    fileAnswers:    []
                property var    clipAnswers:    []

                readonly property bool gridMode: (selectedAction === "applications" || selectedAction === "files") && searchField.text === ""
                readonly property bool wallpaperMode: win.answers.length > 0 && win.answers[0].isWallpaper === true

                // What the user moved to. File results arrive a moment after the rest, and
                // must not put another row under the selection.
                property string selectedKey: ""
                function answerKey(item) { return item ? root.resultKey(item) || String(item.title || item.name || "") : "" }

                onAnswersChanged: {
                    if (win.currentIdx > 0 && win.selectedKey !== "" && win.answerKey(win.answers[win.currentIdx]) !== win.selectedKey) {
                        for (var at = 0; at < win.answers.length; at++)
                            if (win.answerKey(win.answers[at]) === win.selectedKey) { win.currentIdx = at; break }
                    }
                    if (win.currentIdx >= win.answers.length) win.currentIdx = Math.max(0, win.answers.length - 1)
                    // A new filter can put another wallpaper on the same row.
                    var current = win.answers[win.currentIdx]
                    if (root.opened && !win.closing && current && current.isWallpaper) wallPreviewDebounce.trigger(current.path)
                }

                onWallpaperModeChanged: {
                    if (win.wallpaperMode) {
                        if (win.answers.length > 0) wallPreviewDebounce.trigger(win.answers[win.currentIdx].path)
                    } else {
                        wallPreviewDebounce.stop()
                        root.previewWallpaper = ""
                    }
                }
                onCurrentIdxChanged: {
                    win.selectedKey = win.currentIdx > 0 ? win.answerKey(win.answers[win.currentIdx]) : ""
                    if (win.wallpaperMode && win.answers[win.currentIdx]) wallPreviewDebounce.trigger(win.answers[win.currentIdx].path)
                }

                Timer {
                    id: wallPreviewDebounce
                    interval: 120
                    repeat: false
                    property string pendingPath: ""
                    function trigger(path) { pendingPath = path; restart() }
                    onTriggered: root.setWallpaper(pendingPath, false)
                }

                property var unifiedSections: {
                    if (win.selectedAction !== "search") return []
                    var t = searchField.text
                    if (t === "") return []
                    var tl = t.trim().toLowerCase()
                    if (tl === "") return []
                    var sections = []

                    // An answer comes first when the text can only be a sum or a conversion.
                    var unit = Units.convert(t, Calc.evaluate)
                    var unitSection = unit ? { title: I18n.tr("Calculatrice"), items: [{ title: unit.text, description: t.trim(), icon: "accessories-calculator", isCalc: true, value: unit.value }] } : null
                    if (unit && unit.explicit) sections.push(unitSection)

                    var apps = ShellConfig.options.spotlight.sources.applications ? root.searchApps(t, 5) : []
                    if (apps.length > 0) sections.push({ title: I18n.tr("Applications"), items: apps })

                    var filePaths = ShellConfig.options.spotlight.sources.files ? root.searchIndex(t, 6) : []
                    if (filePaths.length > 0) {
                        var fileEntries = []
                        for (var fi = 0; fi < filePaths.length; fi++) fileEntries.push(win.makeFileEntry(filePaths[fi]))
                        sections.push({ title: I18n.tr("Fichiers"), items: fileEntries })
                    }

                    var sys = ShellConfig.options.spotlight.sources.actions
                        ? root.allActions.filter(function(a) { return root.matchesAction(a, tl) }).slice(0, 4)
                        : []
                    if (sys.length > 0) sections.push({ title: I18n.tr("Actions"), items: sys })

                    var mathStripped = t.trim().replace(/\b(pi|tau|e|phi)\b/gi, "").replace(/\b(sqrt|cbrt|abs|sin|cos|tan|asin|acos|atan|sinh|cosh|tanh|ln|log2|log|exp|floor|ceil|round|sign|min|max|pow|atan2|hypot)\b/gi, "")
                    if (/[0-9]/.test(t) && /^[0-9+\-*/^%!().,\s]*$/.test(mathStripped)) {
                        var calcRes = Calc.evaluate(t)
                        if (calcRes.ok) {
                            var calcSection = { title: I18n.tr("Calculatrice"), items: [{ title: calcRes.display, description: I18n.tr("Entrée pour copier"), icon: "accessories-calculator", isCalc: true, value: calcRes.display }] }
                            // "2+2" is a sum; "2024" or "2024-12-23" is as likely part of a name.
                            if (/[-+*/^%!()]/.test(t.trim()) && !/^\d+([-/]\d+)+$/.test(t.trim())) sections.unshift(calcSection)
                            else sections.push(calcSection)
                        }
                        // No error row here: "192.168.1.1" is a search. ">calc" reports errors.
                    }

                    if (unit && !unit.explicit) sections.push(unitSection)

                    // A file or action chosen for this query before leads. Apps already
                    // carry that in their own order.
                    var past = Rank.learned(root.picks, t, root.dayNow()), lead = null, best = 0.25
                    for (var ps = 0; ps < sections.length; ps++) {
                        for (var pi = 0; pi < sections[ps].items.length; pi++) {
                            var share = past[root.resultKey(sections[ps].items[pi])] || 0
                            if (share > best) { best = share; lead = { section: ps, item: pi } }
                        }
                    }
                    if (lead && !(sections[0].items[0] || {}).isCalc) {
                        var front = sections.splice(lead.section, 1)[0]
                        var chosen = front.items[lead.item]
                        sections.unshift({ title: front.title, items: [chosen].concat(front.items.filter(function(x) { return x !== chosen })) })
                    }

                    if (ShellConfig.options.spotlight.sources.webSearch) {
                        sections.push({ title: I18n.tr("Web"), items: [{ title: I18n.tr("Rechercher '") + t + "'", description: I18n.tr("Recherche"), icon: "internet-web-browser", isWeb: true, query: t }] })
                    }

                    return sections
                }

                property list<var> answers: {
                    var t = searchField.text
                    var action = win.selectedAction

                    if (t.startsWith(">")) {
                        var sub = t.substring(1)
                        var out = []

                        var calcRest = root.extractRest(sub, root.calcAliases)
                        if (calcRest !== null) {
                            var expr = calcRest.trim()
                            if (expr !== "") {
                                var calcRes2 = Calc.evaluate(expr)
                                if (calcRes2.ok) {
                                    out.push({ title: calcRes2.display, description: I18n.tr("Calculatrice (Entrée pour copier)"), icon: "accessories-calculator", isCalc: true, value: calcRes2.display })
                                } else {
                                    out.push({ title: calcRes2.error, description: I18n.tr("Expression invalide"), icon: "dialog-error", isCalcError: true })
                                }
                            }
                        }
                        else {
                            var searchRest = root.extractRest(sub, root.searchAliases)
                            if (searchRest !== null) {
                                var q = searchRest.trim()
                                if (q !== "") {
                                    out.push({ title: I18n.tr("Rechercher '") + q + "'", description: I18n.tr("Recherche"), icon: "internet-web-browser", isWeb: true, query: q })
                                }
                            }
                            else {
                                var wallRest = root.extractRest(sub, root.wallAliases)
                                if (wallRest !== null) {
                                    if (!WallpaperLibrary.loaded) Qt.callLater(root.refreshWallpaperList)
                                    var wq = wallRest.trim()
                                    for (var i = 0; i < root.wallpaperList.length; i++) {
                                        if (wq === "" || Rank.has(root.wallpaperList[i].title, wq)) {
                                            out.push(root.wallpaperList[i])
                                        }
                                    }
                                }
                                else {
                                    var emojiRest = root.extractRest(sub, root.emojiAliases)
                                    if (emojiRest !== null) {
                                        var eq = emojiRest.trim().toLowerCase()
                                        var edata = EmojiData.list()
                                        for (var ei = 0; ei < edata.length && out.length < 40; ei++) {
                                            var erow = edata[ei]
                                            if (eq === "" || erow[1].indexOf(eq) !== -1 || erow[2].indexOf(eq) !== -1) {
                                                out.push({ title: erow[1], description: I18n.tr("Emoji · Entrée pour copier"), isEmoji: true, value: erow[0], emojiUrl: root.emojiCdnUrl(erow[0]) })
                                            }
                                        }
                                    }
                                    else {
                                        var shellRest = root.extractRest(sub, root.shellAliases)
                                        if (shellRest !== null) {
                                            var scmd = shellRest.trim()
                                            if (scmd !== "") {
                                                out.push({ title: scmd, description: I18n.tr("Commande shell · Entrée pour exécuter dans un terminal"), icon: "utilities-terminal", isShellCmd: true, value: scmd })
                                            }
                                        }
                                        else {
                                            var todoRest = root.extractRest(sub, root.todoAliases)
                                            if (todoRest !== null) {
                                                var task = todoRest.trim()
                                                if (task !== "") {
                                                    out.push({ title: I18n.tr("Ajouter : '") + task + "'", description: I18n.tr("Entrée pour enregistrer"), icon: "notch/plus-circle.svg", isTodoAdd: true, value: task })
                                                } else if (root.todos.length === 0) {
                                                    out.push({ title: I18n.tr("Aucune tâche"), description: I18n.tr("Tape du texte après >todo pour en ajouter"), icon: "notch/list.svg", dummy: true, targetPrefix: ">todo " })
                                                } else {
                                                    for (var ti = 0; ti < root.todos.length; ti++) {
                                                        var td = root.todos[ti]
                                                        out.push({
                                                            title: td.text,
                                                            description: td.done ? I18n.tr("Terminé · Entrée pour supprimer") : I18n.tr("Entrée pour marquer comme terminé"),
                                                            icon: td.done ? "notch/check-circle.svg" : "notch/circle.svg",
                                                            isTodoItem: true,
                                                            todoId: td.id,
                                                            todoDone: td.done
                                                        })
                                                    }
                                                }
                                            }
                                            else {
                                                var filter = sub.trim().toLowerCase()
                                                if (filter === "") {
                                                    out.push({ title: I18n.tr("Calculatrice"),    description: I18n.tr("Prefix: >= ou >calc — pi, e, sin, sqrt, log, ^, !, %..."), icon: "accessories-calculator", dummy: true, targetPrefix: ">calc " })
                                                    out.push({ title: I18n.tr("Recherche"), description: I18n.tr("Prefix: >? ou >search"),  icon: "internet-web-browser",   dummy: true, targetPrefix: ">search " })
                                                    out.push({ title: I18n.tr("Fonds d'écran"),   description: I18n.tr("Prefix: >~ ou >wall"),    icon: "image-x-generic",        dummy: true, targetPrefix: ">wall " })
                                                    out.push({ title: I18n.tr("Emoji"),           description: I18n.tr("Prefix: >: ou >emoji"),   icon: "face-smile",             dummy: true, targetPrefix: ">emoji " })
                                                    out.push({ title: I18n.tr("Commande shell"),  description: I18n.tr("Prefix: >$ ou >sh"),      icon: "utilities-terminal",     dummy: true, targetPrefix: ">sh " })
                                                    out.push({ title: I18n.tr("Todo"),            description: I18n.tr("Prefix: >+ ou >todo — vide pour voir la liste"),    icon: "notch/check-circle.svg",               dummy: true, targetPrefix: ">todo " })
                                                }
                                                var sys2 = root.allActions.filter(function(a) {
                                                    return filter === "" || root.matchesAction(a, filter)
                                                })
                                                for (var j = 0; j < sys2.length; j++) out.push(sys2[j])
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        return out
                    }

                    if (action === "search") {
                        if (t === "") return []
                        var flat = []
                        for (var s = 0; s < win.unifiedSections.length; s++) {
                            var sec = win.unifiedSections[s]
                            for (var it = 0; it < sec.items.length; it++) {
                                var item = sec.items[it]
                                var tagged = { _section: sec.title }
                                for (var key in item) tagged[key] = item[key]
                                flat.push(tagged)
                            }
                        }
                        return flat
                    }

                    if (action === "applications") {
                        if (t === "") {
                            var allApps = root.alphabeticalApps
                            return allApps
                        }
                        return root.searchApps(t, 12)
                    }

                    if (action === "files")     return win.fileAnswers
                    if (action === "clipboard") return win.clipAnswers
                    return []
                }

                readonly property string topHitLabel: {
                    if (searchField.text === "" || win.answers.length === 0) return ""
                    var a = win.answers[win.currentIdx] || win.answers[0]
                    if (!a || a.dummy) return ""
                    if (typeof a.execute === "function") return I18n.tr("Ouvrir")
                    if (a.isWallpaper) return I18n.tr("Apply")
                    if (a.isCalc) return I18n.tr("Copier")
                    if (a.isWeb) return I18n.tr("Rechercher")
                    if (a.clipFile) return I18n.tr("Copier")
                    if (a.clipImage) return I18n.tr("Copier")
                    if (a.isEmoji) return I18n.tr("Copier")
                    if (a.isShellCmd) return I18n.tr("Exécuter")
                    if (a.isTodoAdd) return I18n.tr("Enregistrer")
                    if (a.isTodoItem) return a.todoDone ? I18n.tr("Supprimer") : I18n.tr("Mark as done")
                    if (a.randomWallpaper) return I18n.tr("Change")
                    if (a.reindex) return I18n.tr("Actualiser")
                    if (a.cmd) return I18n.tr("Exécuter")
                    if (a.path) return I18n.tr("Ouvrir")
                    return ""
                }

                readonly property var appItems: root.cachedAppItems
                property var fileItems: {
                    if (win.selectedAction !== "files" || searchField.text !== "") return []
                    return win.fileAnswers
                }

                function makeFileEntry(p) {
                    var parts = p.split("/")
                    var name  = parts[parts.length - 1]
                    var cat   = root.categoryForFile(p)
                    return {
                        name: name, title: name, description: p,
                        icon: IconResolver.fileIconName(name),
                        path: p,
                        isImage: cat === "Images",
                        _category: cat
                    }
                }

                function refreshFiles(query) {
                    var paths
                    if (query === "") {
                        var seen = {}
                        var combined = []
                        for (var ri = 0; ri < RecentFiles.files.length; ri++) {
                            var rp = RecentFiles.files[ri]
                            if (!seen[rp]) { seen[rp] = true; combined.push(rp) }
                        }
                        for (var fi = 0; fi < root.fileIndex.length && combined.length < 150; fi++) {
                            var fp = root.fileIndex[fi]
                            if (!seen[fp]) { seen[fp] = true; combined.push(fp) }
                        }
                        paths = combined.slice(0, 150)
                    } else {
                        paths = root.searchIndex(query, 30)
                    }
                    var out = []
                    for (var i = 0; i < paths.length; i++) out.push(win.makeFileEntry(paths[i]))
                    win.fileAnswers = out
                    win.currentIdx  = 0
                }

                function clickAction(action) { if(action==="emoji"){root.closeRequested();EmojiState.toggle();return}  if (action === "spotlight" || action === "applications") { searchField.text = ""; if (action === "spotlight") action = "" } if (action === "emoji") { searchField.text = ">emoji "; action = "actions" } else if (action === "command") { searchField.text = ">sh "; action = "actions" }
                    if (action === "applications" && !ShellConfig.options.spotlight.sources.applications) return
                    if (action === "files" && !ShellConfig.options.spotlight.sources.files) return
                    if (action === "actions" && !ShellConfig.options.spotlight.sources.actions) return
                    hoveredAction  = ""
                    selectedAction = action
                    actionsShown   = false
                    currentIdx     = 0
                    if (action === "clipboard") { searchField.text="";root.refreshClipHistory(); win.refreshClipboard(searchField.text) }
                    if (action === "files") win.refreshFiles(searchField.text)
                    if (action === "actions") {
                        if (!searchField.text.startsWith(">")) searchField.text = ">"
                    }
                    if (action === "wallpapers") {
                        searchField.text = ">wall "
                    }
                }

                function prepareApps(){if(!root.opened)selectedAction="applications"}
                function doClose() {
                    win.closing      = true
                    searchField.text = ""
                    actionsShown     = false
                    hoveredAction    = ""
                    // Preserve the prepared grid while the window is unmapped.
                    currentIdx       = 0
                    fileAnswers      = []
                    clipAnswers      = []
                    win.shellOutputCmd = ""
                    shellCaptureProc.running = false
                    win.showingShellOutput   = false
                    root.closeRequested()
                    appsWarmup.restart()
                    // Retain the compiled popup; visible=false unmaps the window.
                }

                function closeGracefully() {
                    if (win.closing) return
                    win.closing = true
                    showAnim.stop()
                    hideAnim.start()
                }

                function reopen() {
                    win.closing = false
                    hideAnim.stop()
                    if (LauncherState.pendingAction === "") selectedAction = ""
                    root.applyPending()
                    searchField.forceActiveFocus()
                    showAnim.start()
                    Qt.callLater(function(){if(root.opened && !win.closing)searchField.forceActiveFocus()})
                }

                Shortcut { sequence:"Escape";context:Qt.WindowShortcut;enabled:root.opened && !win.closing;onActivated:win.closeGracefully() }
                function refreshClipboardIfVisible(){if(selectedAction === "clipboard")refreshClipboard(searchField.text)}
                function refreshClipboard(query) {
                    var q = query.trim()
                    var out = []
                    for (var i = 0; i < root.clipHistory.length; i++) {
                        var e = root.clipHistory[i]
                        if (e.type === "image") {
                            if (!ShellConfig.options.spotlight.clipboard.enableImage) continue
                            if (q !== "") continue
                            out.push({ name: I18n.tr("Image copiée"), title: I18n.tr("Image copiée"), description: I18n.tr("Presse-papier · Image"), clipImage: e.ref })
                        } else {
                            if (!ShellConfig.options.spotlight.clipboard.enableText) continue
                            if (q !== "" && !Rank.has(e.preview, q)) continue
                            out.push({ name: e.preview, title: e.preview, description: I18n.tr("Presse-papier · Texte"), icon: "edit-paste", clipFile: e.ref })
                        }
                    }
                    win.clipAnswers = out
                    win.currentIdx  = 0
                }

                property string shellOutput:    ""
                property string shellOutputCmd: ""
                property bool   showingShellOutput: false

                function runInlineShell(cmd) {
                    if (shellCaptureProc.running) shellCaptureProc.running = false
                    win.shellOutputCmd = cmd
                    shellCaptureProc.command = ["timeout", "15", "bash", "-c", cmd]
                    shellCaptureProc.running = true
                }

                Process {
                    id: shellCaptureProc
                    // A replaced command still exits, and its output is not the new one's.
                    property string startedFor: ""
                    onStarted: startedFor = win.shellOutputCmd
                    stdout: StdioCollector { id: shellCaptureOut }
                    stderr: StdioCollector { id: shellCaptureErr }
                    onExited: {
                        if (!root.opened || win.closing || startedFor !== win.shellOutputCmd) return
                        var out = shellCaptureOut.text
                        var err = shellCaptureErr.text
                        var combined = out
                        if (err.trim() !== "") combined += (combined.trim() !== "" ? "\n\n--- errors ---\n" : "") + err
                        if (combined.trim() === "") combined = I18n.tr("(no output)")
                        win.shellOutput = combined
                        win.showingShellOutput = true
                    }
                }

                Component.onCompleted: {
                    if (root.opened) {
                        showAnim.start()
                        searchField.forceActiveFocus()
                    }
                    if (LauncherState.pendingAction !== "") {
                        var pa = LauncherState.pendingAction
                        LauncherState.pendingAction = ""
                        win.clickAction(pa)
                    }
                }

                SequentialAnimation {
                    id: showAnim
                    PropertyAnimation { target: bgPanel; property: "opacity"; from: 0; to: 1; duration: Math.min(160, ShellMotion.enter()); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                }
                SequentialAnimation {
                    id: hideAnim
                    PauseAnimation { duration: win.splitProgress > 0.02 ? splitGlass.totalDuration * 0.4 : 0 }
                    PropertyAnimation { target: bgPanel; property: "opacity"; to: 0; duration: Math.min(120, ShellMotion.exit(1.5)); easing.type: Easing.InOutCubic }
                    ScriptAction { script: win.doClose() }
                }

                MouseArea { anchors.fill: parent; onClicked: win.closeGracefully() }

                SplitGlass {
                    id: splitGlass
                    progress: win.splitProgress
                    bar: Qt.rect(bgPanel.x, bgPanel.y, bgPanel.width, bgPanel.height)
                    barRadius: bgPanel.radius
                    bubbleCenterY: bgPanel.y + 32
                    rightEdge: win.width / 2 + 442
                    baseColor: root.glassColor
                    rimColor: Qt.rgba(1, 1, 1, 0.3)
                    opacity: bgPanel.opacity
                }

                BoxGlass {
                    id: bgPanel
                    z: 1; opacity: 0
                    anchors.top:              parent.top
                    anchors.topMargin:        200
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: (win.gridMode || win.showingShellOutput) ? 680 : (win.actionsShown ? 340 : 540)
                    Behavior on width { enabled:root.opened && !win.gridMode; NumberAnimation { duration: Math.min(180, ShellMotion.split(1.5)); easing.type: Easing.InOutCubic } }
                    implicitHeight: panelCol.implicitHeight + 8
                    radius: 30; transparent: true; highlightEnabled: false; layer.enabled: true

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked:    mouse.accepted = true
                        onPositionChanged: {
                            if (win.selectedAction !== "") return
                            win.actionsShown  = true
                            win.hoveredAction = ""
                        }

                        ColumnLayout {
                            id:              panelCol
                            anchors.left:    parent.left
                            anchors.right:   parent.right
                            anchors.top:     parent.top
                            anchors.margins: 4
                            spacing:         0

                            Item {
                                Layout.fillWidth:       true
                                Layout.preferredHeight: 56

                                VectorImage {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left:           parent.left
                                    anchors.leftMargin:     14
                                    width: 24; height: 24
                                    source: {
                                        var b = Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/")
                                        var t = searchField.text
                                        if (t.startsWith(">")) return b + "spotlight/actions.svg"
                                        if (win.selectedAction === "applications") return b + "spotlight/applications.svg"
                                        if (win.selectedAction === "files")        return b + "spotlight/files.svg"
                                        if (win.selectedAction === "actions")      return b + "spotlight/actions.svg"
                                        if (win.selectedAction === "clipboard")    return b + "spotlight/clipboard.svg"
                                        return b + "search.svg"
                                    }
                                    preferredRendererType: VectorImage.CurveRenderer
                                    layer.enabled: true
                                    layer.effect: MultiEffect { colorization: 1; colorizationColor: Qt.rgba(root.textColor.r, root.textColor.g, root.textColor.b, 0.5) }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left:           parent.left
                                    anchors.leftMargin:     52
                                    anchors.right:          parent.right
                                    anchors.rightMargin:    8
                                    font.family:    "SF Pro Text"
                                    font.pixelSize: 26
                                    font.weight:    Font.Medium
                                    color:          root.textColor
                                    opacity:        0.5
                                    renderType:     Text.NativeRendering
                                    visible:        searchField.text === ""
                                    elide:          Text.ElideRight
                                    text: {
                                        if (win.hoveredAction === "" && win.selectedAction === "") return "Spotlight Search"
                                        var act = win.hoveredAction !== "" ? win.hoveredAction : win.selectedAction
                                        if (act === "applications") return "Applications"
                                        if (act === "files")        return I18n.tr("Fichiers")
                                        if (act === "actions")      return "Actions"
                                        if (act === "clipboard")    return I18n.tr("Presse-papier")
                                        return "Spotlight Search"
                                    }
                                }

                                TextMetrics {
                                    id:   typedMetrics
                                    font: searchField.font
                                    text: searchField.text
                                }
                                Text {
                                    anchors.verticalCenter: searchField.verticalCenter
                                    x: searchField.x + searchField.leftPadding + typedMetrics.width + 2
                                    text: searchField.text.startsWith(">") ? root.computeTabHint(searchField.text.substring(1)) : ""
                                    visible: text !== "" && searchField.activeFocus
                                    color:   root.textColor
                                    opacity: 0.35
                                    font.family:    "SF Pro Text"
                                    font.pixelSize: 26
                                    font.weight:    Font.Medium
                                    renderType:     Text.NativeRendering
                                }

                                Rectangle {
                                    id: topHitBadge
                                    visible: !searchField.text.startsWith(">") && win.topHitLabel !== "" && searchField.activeFocus
                                    anchors.verticalCenter: searchField.verticalCenter
                                    x: searchField.x + searchField.leftPadding + typedMetrics.width + 10
                                    width: badgeLabel.implicitWidth + 16
                                    height: 24
                                    radius: 12
                                    color: Theme.pick("#14000000", "#22ffffff")
                                    Text {
                                        id: badgeLabel
                                        anchors.centerIn: parent
                                        text: I18n.tr("—  ") + win.topHitLabel
                                        color: root.textColor
                                        opacity: 0.7
                                        font.family:    "SF Pro Text"
                                        font.pixelSize: 13
                                        font.weight:    Font.Medium
                                        renderType:     Text.NativeRendering
                                    }
                                }

                                TextField {
                                    id: searchField
                                    objectName:'launcher-search-field'
                                    SearchEditMenu{id:searchEditMenu;field:searchField;parent:Overlay.overlay}
                                    MouseArea{anchors.fill:parent;acceptedButtons:Qt.RightButton;onPressed:event=>searchEditMenu.openAt(searchField,event.x,event.y)}
                                    leftPadding:0;rightPadding:0
                                    anchors.fill:        parent
                                    anchors.leftMargin:  50
                                    anchors.rightMargin: 14
                                    font.family:         "SF Pro Text"
                                    font.pixelSize:      26
                                    font.weight:         Font.Medium
                                    color:               root.textColor
                                    renderType:          Text.NativeRendering
                                    background:          Item {}
                                    focus: root.opened && !win.closing

                                    function applyPrefix(p) {
                                        text = p
                                        cursorPosition = p.length
                                    }

                                    cursorVisible: root.opened && !win.closing && activeFocus
                                    onTextChanged: {
                                        // A new query starts at its top hit.
                                        win.currentIdx = 0
                                        root.queueFileSearch(text)
                                        var t = text
                                        if (win.showingShellOutput) win.showingShellOutput = false
                                        if (t.startsWith(">")) {
                                            if (win.selectedAction !== "actions") {
                                                win.hoveredAction = ""; win.selectedAction = "actions"; win.actionsShown = false; win.currentIdx = 0
                                            }
                                            return
                                        }
                                        if (t === "") {
                                            if (win.selectedAction === "files") { win.refreshFiles(""); return }
                                            if (win.selectedAction === "applications") { return }
                                            if (win.selectedAction === "clipboard") { win.refreshClipboard(""); return }
                                            win.clickAction("")
                                            win.fileAnswers = []
                                            return
                                        }
                                        if (win.selectedAction === "" || win.selectedAction === "actions") {
                                            if (t.length > 0) win.clickAction("search")
                                        }
                                        if (win.selectedAction === "files") win.refreshFiles(t)
                                        if (win.selectedAction === "clipboard") win.refreshClipboard(t)
                                    }

                                    Keys.onPressed: function(event) {
                                        if (event.key === Qt.Key_Escape) {
                                            win.closeGracefully(); event.accepted = true; return
                                        }
                                        if (event.key === Qt.Key_Tab) {
                                            var t = searchField.text
                                            if (t.startsWith(">")) {
                                                var hint = root.computeTabHint(t.substring(1))
                                                if (hint !== "") searchField.applyPrefix(t + hint)
                                            } else if (win.topHitLabel !== "") {
                                                var top = win.answers[win.currentIdx] || win.answers[0]
                                                var full = top && (top.name || top.title)
                                                if (full) searchField.applyPrefix(full)
                                            }
                                            event.accepted = true; return
                                        }
                                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_1) { searchField.text = ""; win.clickAction("applications"); event.accepted = true; return }
                                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_2) { searchField.text = ""; win.clickAction("files"); event.accepted = true; return }
                                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_3) { win.clickAction("actions"); event.accepted = true; return }
                                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_4) { searchField.text = ""; win.clickAction("clipboard"); event.accepted = true; return }
                                        if (win.gridMode && !win.showingShellOutput) {
                                            if (event.key === Qt.Key_Down)  { grid.moveSelection(0, 1);  event.accepted = true; return }
                                            if (event.key === Qt.Key_Up)    { grid.moveSelection(0, -1); event.accepted = true; return }
                                            if (event.key === Qt.Key_Right) { grid.moveSelection(1, 0);  event.accepted = true; return }
                                            if (event.key === Qt.Key_Left)  { grid.moveSelection(-1, 0); event.accepted = true; return }
                                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { grid.activateCurrent(); event.accepted = true; return }
                                        }
                                        if (event.key === Qt.Key_Down)   { win.currentIdx = Math.min(win.currentIdx+1, Math.max(0, win.answers.length - 1)); event.accepted = true; return }
                                        if (event.key === Qt.Key_Up)     { win.currentIdx = Math.max(win.currentIdx-1, 0); event.accepted = true; return }
                                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                            var current = win.answers[win.currentIdx]
                                            if (current && current.dummy && current.targetPrefix) {
                                                searchField.applyPrefix(current.targetPrefix)
                                            } else {
                                                results.activateIndex(win.currentIdx)
                                            }
                                            event.accepted = true; return
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth:   true
                                Layout.leftMargin:  12
                                Layout.rightMargin: 12
                                height: 1; radius: 1; color: "#40555555"
                                visible: win.gridMode || win.answers.length > 0
                            }

                            Item {
                                id: resultsContainer
                                Layout.fillWidth: true
                                Layout.preferredHeight: win.showingShellOutput
                                    ? 320
                                    : win.gridMode
                                        ? 454
                                        : (win.answers.length > 0 ? Math.min(400, results.implicitHeight + 20) : 0)
                                Behavior on Layout.preferredHeight { enabled: root.opened && !win.gridMode; NumberAnimation { duration: ShellMotion.spatial(0.8); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve } }
                                clip: true

                                SpotlightCategoryGrid {
                                    id: grid
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    visible: win.gridMode && !win.showingShellOutput
                                    items:         win.preparedGrid === "applications" ? win.appItems : win.fileItems
                                    categoryOrder: win.preparedGrid === "applications" ? root.appCategoryOrder : root.fileCategoryOrder
                                    sectioned:     win.preparedGrid === "files"
                                    mode:          win.preparedGrid === "applications" ? "apps" : "files"
                                    fontFamily:       "SF Pro Text"
                                    fontFamilyMedium: "SF Pro Text"
                                    onItemClicked: function(data) { root.recordAppUsage(data); win.closeGracefully() }
                                }

                                SpotlightResults {
                                    id: results
                                    anchors.fill: parent
                                    visible: !win.gridMode && !win.showingShellOutput
                                    searchText:       searchField.text
                                    answers:          win.answers
                                    fontFamily:       "SF Pro Text"
                                    fontFamilyMedium: "SF Pro Text"
                                    currentIdx:       win.currentIdx
                                    showWhenEmpty:    win.selectedAction === "clipboard"
                                    sectioned:        win.selectedAction === "search"
                                    onHoveredIdx:     function(idx) { win.currentIdx = idx }
                                    onItemClicked:    function(data) {
                                        if (data.isWallpaper) { root.setWallpaper(data.path, true) } else { root.recordAppUsage(data); root.rememberPick(searchField.text, data) }
                                        if (data.instantClose) { win.doClose() } else { win.closeGracefully() }
                                    }
                                    onReindexRequested: root.startReindex()
                                    onShellCmdRequested: function(cmd) {
                                        if (/^\s*sudo\b/.test(cmd)) {
                                            root.runShellCommand(cmd)
                                            win.closeGracefully()
                                        } else {
                                            win.runInlineShell(cmd)
                                        }
                                    }
                                    onTodoAddRequested: function(text) { root.addTodo(text); win.closeGracefully() }
                                    onTodoItemActivated: function(id, done) {
                                        if (done) root.removeTodo(id); else root.toggleTodo(id)
                                    }
                                    onRandomWallpaperRequested: {
                                        if (root.nextRandom === "")
                                            root.pickNextRandom()
                                        if (root.nextRandom !== "")
                                            root.setWallpaper(root.nextRandom, true)
                                        else {
                                            root.pendingRandomWallpaper = true
                                            root.refreshWallpaperList()
                                        }
                                    }
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 6
                                    visible: win.showingShellOutput

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Text {
                                            Layout.fillWidth: true
                                            text: I18n.tr("$ ") + win.shellOutputCmd
                                            color: Theme.ink(parent, false)
                                            font.family: "SF Pro Text"
                                            font.pixelSize: 13
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }

                                        Rectangle {
                                            width: copyLabel.implicitWidth + 16
                                            height: 24
                                            radius: 12
                                            color: Theme.pick("#14000000", "#22ffffff")
                                            Text {
                                                id: copyLabel
                                                anchors.centerIn: parent
                                                text: I18n.tr("Copier")
                                                color: Theme.ink(parent, false)
                                                opacity: 0.75
                                                font.pixelSize: 11
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: Quickshell.execDetached(["bash", "-c", "printf '%s' " + results.shQuote(win.shellOutput) + " | wl-copy"])
                                            }
                                        }

                                        Rectangle {
                                            width: closeLabel.implicitWidth + 16
                                            height: 24
                                            radius: 12
                                            color: Theme.pick("#14000000", "#22ffffff")
                                            Text {
                                                id: closeLabel
                                                anchors.centerIn: parent
                                                text: I18n.tr("Fermer (Échap)")
                                                color: Theme.ink(parent, false)
                                                opacity: 0.75
                                                font.pixelSize: 11
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.showingShellOutput = false
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: 12
                                        color: "#20000000"
                                        clip: true

                                        Flickable {
                                            anchors.fill: parent
                                            anchors.margins: 10
                                            contentWidth: width
                                            contentHeight: outputText.implicitHeight
                                            boundsBehavior: Flickable.StopAtBounds
                                            clip: true

                                            Text {
                                                id: outputText
                                                width: parent.width
                                                text: win.shellOutput
                                                color: Theme.ink(parent, false)
                                                font.family: "SF Mono"
                                                font.pixelSize: 12
                                                wrapMode: Text.Wrap
                                                textFormat: Text.PlainText
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    anchors.fill: parent
                    opacity: bgPanel.opacity
                    SpotlightActionBtn { bud:splitGlass.buds[0];action:"applications";iconSrc:Qt.resolvedUrl(Quickshell.shellDir+"/assets/icons/spotlight/applications.svg");textColor:root.textColor;onHovered:function(a){win.hoveredAction=a}
onSelected:function(a){win.clickAction(a)} }
                    SpotlightActionBtn { bud:splitGlass.buds[1];action:"files";iconSrc:Qt.resolvedUrl(Quickshell.shellDir+"/assets/icons/spotlight/files.svg");textColor:root.textColor;onHovered:function(a){win.hoveredAction=a}
onSelected:function(a){win.clickAction(a)} }
                    SpotlightActionBtn { bud:splitGlass.buds[2];action:"actions";iconSrc:Qt.resolvedUrl(Quickshell.shellDir+"/assets/icons/spotlight/actions.svg");textColor:root.textColor;onHovered:function(a){win.hoveredAction=a}
onSelected:function(a){win.clickAction(a)} }
                    SpotlightActionBtn { bud:splitGlass.buds[3];action:"clipboard";iconSrc:Qt.resolvedUrl(Quickshell.shellDir+"/assets/icons/spotlight/clipboard.svg");iconSize:36;textColor:root.textColor;onHovered:function(a){win.hoveredAction=a}
onSelected:function(a){win.clickAction(a)} }
                }

                GlassBackdrop {
                    element: "spotlight"
                    preload:true;hostWindow:win;warmItem:bgPanel;preparationRegion:Qt.rect((screenSize.width-bgPanel.width)/2,Math.max(0,bgPanel.y),bgPanel.width,Math.max(520,bgPanel.height));presentationActive:root.opened || hideAnim.running
                    ready: !Theme.plainSurfaces && (root.opened || hideAnim.running || prewarming)
                }
            }
        }
    }

    component SpotlightActionBtn: Item {
        id: btn
        required property string action
        required property url    iconSrc
        required property var    bud
        required property color  textColor
        readonly property bool   active: btn.bud.t > 0.9
        property int iconSize: 30
        signal hovered(string action)
        signal selected(string action)
        width: 58; height: 58
        x: btn.bud.x - btn.width / 2
        y: btn.bud.y - btn.height / 2
        VectorImage { anchors.centerIn:parent;width:btn.iconSize;height:btn.iconSize;opacity:Math.max(0, Math.min(1, (btn.bud.r / 29 - 0.7) / 0.3));source:btn.iconSrc;preferredRendererType:VectorImage.CurveRenderer;layer.enabled:true;layer.effect:MultiEffect{colorization:1;colorizationColor:btn.textColor} }
        MouseArea { anchors.fill:parent;enabled:btn.active;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onEntered:btn.hovered(btn.active?btn.action:"");onExited:btn.hovered("");onClicked:btn.selected(btn.action) }
    }
}
