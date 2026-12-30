import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "AiText.js" as AiText
import "../../../../services/BoundedRun.js" as BoundedRun

Item {
    id: root

    property var resultCallback: null

    property var blockedCallback: null

    property var queue: []
    readonly property var current: queue.length > 0 ? queue[0] : null
    property bool busy: false

    property string _editPath: ""
    property var    _editList: []
    // The conversation went on without what is running: its end is not told to the next one.
    property bool _abandoned: false
    property bool _stopped: false

    function _emit(text)    { if (root.resultCallback) root.resultCallback(text) }
    function _blocked(cmd, reason, again) { if (root.blockedCallback) root.blockedCallback(cmd, reason, again === true) }

    function isDangerous(cmd) {
        var c = cmd.trim()

        var criticalRoots = ["/", "/boot", "/etc", "/dev", "/usr", "/bin", "/sbin", "/lib", "/sys", "/proc"]
        if (/\brm\b/i.test(c) && /-[a-z]*r/i.test(c) && /-[a-z]*f/i.test(c)) {
            for (var i = 0; i < criticalRoots.length; i++) {
                var root_ = criticalRoots[i]
                var esc = root_.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
                var re = new RegExp("(^|\\s)" + esc + "\\/?(\\*|\\s|$)")
                if (re.test(c)) return I18n.tr("suppression récursive forcée dans ") + root_
            }
            if (/(^|\s)~\/?(\s|$)/.test(c)) return I18n.tr("suppression récursive forcée du dossier personnel entier")
            if (/(^|\s)\$home\/?(\s|$)/i.test(c)) return I18n.tr("suppression récursive forcée du dossier personnel entier")
        }

        if (/:\(\)\s*\{\s*:\s*\|\s*:\s*&\s*\}\s*;\s*:/.test(c))
            return "fork bomb"

        if (/(^|\s)mkfs(\.\w+)?(\s|$)/i.test(c))
            return I18n.tr("formatage de partition/disque")

        if (/(^|\s)dd\b.*\bof=\/dev\/(sd|nvme|hd|vd)/i.test(c))
            return I18n.tr("écriture brute sur un disque entier")

        if (/>\s*\/dev\/(sd|nvme|hd|vd)[a-z0-9]*\b/i.test(c))
            return I18n.tr("écriture directe sur un périphérique disque")

        if (/^(sudo\s+)?userdel\b/i.test(c))
            return I18n.tr("suppression d'un compte utilisateur système")

        if (/^(sudo\s+)?passwd\b/i.test(c))
            return I18n.tr("modification d'un mot de passe système")

        if (/\bchmod\s+(-[a-z]*r[a-z]*\s+)?000\s+\/(\s|$)/i.test(c))
            return I18n.tr("retrait de tous les droits sur la racine")
        if (/\bchown\s+.*-r.*\s+\/(\s|$)/i.test(c))
            return I18n.tr("changement de propriétaire récursif sur la racine")
        if (/>\s*\/etc\/(passwd|shadow|sudoers)\b/i.test(c))
            return I18n.tr("écrasement d'un fichier système sensible")
        if (/\bwipefs\b/i.test(c))
            return I18n.tr("effacement des signatures de systèmes de fichiers")

        return ""
    }

    // The fenced blocks of an answer. A file may hold blocks of its own: "```sh" opens one more, "```" closes the
    // last one, and a fence shorter than the first is text. Never guess where a file ends: `unclear` says that.
    function fencedBlocks(content) {
        const lines = String(content).split("\n"), out = []
        // Under a point of a list too, or in a quotation.
        const fence = line => /^((?:[ \t]*(?:[-*+>]|\d+[.)])[ \t]+)*[ \t]*)(`{3,}|~{3,})[ \t]*((?!.*```).*)$/.exec(line)
        const start = line => fence(line) || /^(.*?)(`{3,})((?:run|read)[ \t]*|(?:write|edit)[ \t]+path=(?!.*```).*)$/.exec(line)
        for (let i = 0; i < lines.length; i++) {
            const open = start(lines[i])
            if (!open) continue
            const mark = open[2], indent = /^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*$/.test(open[1]) ? open[1].length : 0, body = []
            let depth = 1
            for (i++; i < lines.length; i++) {
                const at = fence(lines[i])
                if (at && at[2][0] === mark[0] && at[2].length >= mark.length) depth += at[3].trim() !== "" ? 1 : -1
                if (depth === 0) break
                body.push(lines[i].replace(new RegExp("^[ \\t]{0," + indent + "}"), ""))
            }
            out.push({ info: open[3].trim(), body: body.join("\n"), open: depth > 0, unclear: depth > 0, mark: mark })
        }
        // Three backticks also end at those of a block inside: a later block without a word may begin at the real end.
        out.forEach((block, i) => { if (block.mark.length === 3 && out.slice(i + 1).some(later => later.info === "")) block.unclear = true })
        return out
    }

    // An action in lines of four backticks is that action, and those lines say where it ends.
    function _unwrap(block) {
        const lines = block.body.split("\n")
        while (lines.length > 0 && lines[lines.length - 1].trim() === "") lines.pop()
        const head = /^[ \t]*`{3,}[ \t]*((?:run|read|write|edit)(?:[ \t].*)?)$/.exec(lines[0] || "")
        if (block.info !== "" || block.open || block.mark.length < 4 || !head || !/^[ \t]*`{3,}[ \t]*$/.test(lines[lines.length - 1])) return block
        return { info: head[1].trim(), body: lines.slice(1, -1).join("\n"), open: false, unclear: false, mark: block.mark }
    }

    function parseActions(content) {
        let blocks = []
        const add = action => { blocks = blocks.concat(root._enqueueOrBlock(action) || []) }
        for (const found of root.fencedBlocks(content)) {
            const block = root._unwrap(found)
            const head = /^(run|read|write|edit)(?:\s+(.*))?$/.exec(block.info)
            if (!head) continue
            const kind = head[1], text = block.body.trim()
            if (kind === "run" || kind === "read") {
                if (block.open) root._blocked(kind, I18n.tr("The block has no end, so something may be missing."), true)
                else if (text !== "") add({ type: kind, cmd: text })
                continue
            }
            const path = root._extractPath(head[2] || "")
            if (path === "") continue
            if (block.unclear) {
                root._blocked(kind + " " + path, I18n.tr("It is not clear where the text ends. Begin and end the block with four backticks."), true)
                break // what follows may be part of the text
            } else if (kind === "write") {
                add({ type: "write", path: path, newContent: block.body === "" ? "" : block.body + "\n" })
            } else {
                const edits = root._parseEditBlocks(block.body), count = line => (block.body.match(line) || []).length
                if (edits.length === 0 || edits.length !== count(/^<<<OLD$/gm) || edits.length !== count(/^===$/gm))
                    root._blocked("edit " + path, I18n.tr("The change is not written as <<<OLD, ===, >>>."), true)
                else add({ type: "edit", path: path, edits: edits })
            }
        }
        if (blocks.length > 0) root.queue = root.queue.concat(blocks)
        return blocks.length
    }

    function enqueueFromToolCall(name, args) {
        // Models get this wrong at times.
        var needed = ({ run: ["command"], read: ["path"], write: ["path", "content"], edit: ["path", "old_text", "new_text"] })[name]
        if (!needed || !needed.every(function(field, i) { return typeof args[field] === "string" && (i > 0 || args[field].trim() !== "") })) return false
        var action = AiToolSchema.toAction(name, args)
        if (!action) return false
        var result = root._enqueueOrBlock(action)
        if (result && result.length > 0) {
            root.queue = root.queue.concat(result)
            return true
        }
        return false
    }

    function _describeForBlock(action) {
        if (action.type === "run")   return action.cmd
        if (action.type === "write") return "write " + action.path
        if (action.type === "edit")  return "edit " + action.path
        return action.type
    }

    function _enqueueOrBlock(action) {
        if (action.path !== undefined) action.path = root._cleanPath(action.path)
        if (action.type === "read") action.cmd = root._cleanPath(action.cmd)
        if (action.type === "run") {
            var reason = root.isDangerous(action.cmd)
            if (reason !== "") { root._blocked(action.cmd, reason); return [] }
        } else if (action.type === "write" || action.type === "edit") {
            var reasonP = root._dangerousPath(action.path)
            if (reasonP !== "") { root._blocked(root._describeForBlock(action), reasonP); return [] }
        }
        return [action]
    }

    function _dangerousPath(path) {
        var blocked = ["/etc/passwd", "/etc/shadow", "/etc/sudoers", "/boot"]
        for (var i = 0; i < blocked.length; i++) {
            if (path === blocked[i] || path.indexOf(blocked[i] + "/") === 0)
                return I18n.tr("écriture dans un fichier/dossier système protégé (") + blocked[i] + ")"
        }
        return ""
    }

    function _extractPath(argLine) {
        const m = /path=(?:(["'`])(.+?)\1(?=\s|$)|(.*?)(?:\s+\w+=\S+)*\s*$)/.exec(argLine) // `lang=python` is not part of it
        return m ? root._cleanPath(m[2] || m[3] || "") : ""
    }

    // With its spaces, without quotes around it, and "~" as the home folder: no shell reads it.
    function _cleanPath(path) {
        const text = String(path).trim(), quoted = /^(["'`])(.*)\1$/.exec(text)
        return (quoted ? quoted[2] : text).replace(/^~(?=\/|$)/, () => Quickshell.env("HOME") || "~")
    }

    function _parseEditBlocks(body) {
        var out = []
        var re = /<<<OLD\n([\s\S]*?)\n===\n(?:([\s\S]*?)\n)??>>>[ \t]*(?=\n|$)/g // nothing after === takes the text out
        var m
        while ((m = re.exec(body)) !== null) {
            out.push({ oldText: m[1], newText: m[2] || "" })
        }
        return out
    }

    function dequeue() {
        if (root.queue.length === 0) return
        root.queue = root.queue.slice(1)
    }

    function clearQueue() {
        root.queue = []
        root._abandoned = root.busy
        if (root.busy && proc.payload === null) proc.signal(15)
    }

    function rejectCurrent() {
        var item = root.current
        if (!item) return
        if (root.busy) { // it runs: this is a stop, and its output so far is the answer
            if (proc.payload !== null) return // half a file is worse than one that was not wanted
            root._stopped = true
            proc.signal(15)
            return
        }
        dequeue()
        _emit(I18n.tr("(action rejetée par l'utilisateur : ") + _describe(item) + ")")
    }

    function _describe(item) {
        if (item.type === "run")   return "run: " + item.cmd
        if (item.type === "read")  return "read: " + item.cmd
        if (item.type === "write") return "write: " + item.path
        if (item.type === "edit")  return "edit: " + item.path
        return item.type
    }

    Process {
        id: proc
        property var payload: null
        property int status: 0
        property bool open: false

        onStarted: {
            if (payload !== null) write(payload)
            stdinEnabled = false
        }
        // Quickshell reads what is there when the program ends, says that the output is over, then how it
        // ended, then this, which also comes when there is no such program.
        onExited: code => status = code
        onRunningChanged: {
            if (running || !open) return
            open = false
            root._finish(outCollector.text, errCollector.text, status)
        }
        stdout: StdioCollector { id: outCollector }
        stderr: StdioCollector { id: errCollector }
    }

    function _finish(outText, errText, status) {
        root.busy = false
        var result = outText.trim()
        var err = errText.trim()
        var stopped = root._stopped
        root._stopped = false
        if (root._abandoned) {
            root._abandoned = false
            root._editPath = ""
            root._editList = []
            return
        }
        if (root._editPath !== "" && !stopped) {
            // Not `result`: the file keeps its blank lines. The mark says that it was read to the end.
            _applyEditFromRead(outText.slice(-1) === "\u0001" ? outText.slice(0, -1) : null, err)
            return
        }
        root._editPath = ""
        root._editList = []
        if (err !== "") result += (result !== "" ? "\n" : "") + "stderr: " + err
        if (result === "") result = I18n.tr("(aucune sortie)")
        result = AiText.clip(result)
        if (stopped) result += "\n(stopped by the user)"
        else if (status === 124) result += "\n(stopped after " + root.longest + " seconds)"
        else if (status !== 0) result += "\n(exit status " + status + ")"
        dequeue()
        root._emit(result)
    }

    // Seconds a command may take, and the characters of its output that are read at all.
    readonly property int longest: 600
    readonly property string runner: BoundedRun.script(200000, 50000)

    function _start(command, payload) {
        root.busy = true
        proc.payload = payload === undefined ? null : payload
        proc.status = 127
        proc.open = true
        proc.command = command
        proc.stdinEnabled = true
        proc.running = true
    }

    function approveCurrent() {
        var item = root.current
        if (!item || root.busy) return

        if (item.type === "run") {
            // `timeout` passes the end on to everything the command started.
            _start(["timeout", "--kill-after=5", String(root.longest), "bash", "-c", root.runner, "bash", item.cmd])
        } else if (item.type === "read") {
            _start(["sh", "-c", "head -c 200000 -- \"$1\"", "sh", item.cmd])
        } else if (item.type === "write") {
            _doWrite(item.path, item.newContent)
        } else if (item.type === "edit") {
            root._editPath = item.path
            root._editList = item.edits
            _start(["sh", "-c", "cat -- \"$1\" && printf '\\001'", "sh", item.path])
        }
    }

    // A new file in the place of the old one, once all of it has arrived: a full disk or a shell that
    // is restarted must not leave half of the user's file. Keeps its mode, and a link as a link.
    // Where a new one is not possible or not the same (a folder that is read-only, someone else's file, one
    // with two names), the text goes into the old one.
    // Group, tags and access lists of the old file come along, or the text goes into that file.
    readonly property string writer: "p=$(realpath -m -- \"$1\") && d=$(dirname -- \"$p\") && mkdir -p -- \"$d\" || exit\n"
        + "into= n= t=\n"
        + "trap 'rm -f -- \"$t\" \"$n\" 2>/dev/null' EXIT\n"
        + "trap 'exit 143' TERM INT HUP\n"
        + "if [ -e \"$p\" ]; then\n"
        + "[ -f \"$p\" ] || { echo \"$p: not a file\" >&2; exit 1; }\n"
        + "[ -w \"$p\" ] || { echo \"$p: read-only\" >&2; exit 1; }\n"
        + "if [ ! -w \"$d\" ] || [ ! -O \"$p\" ] || [ \"$(stat -c %h -- \"$p\")\" -gt 1 ]; then into=1; fi\n"
        + "fi\n"
        + "if [ -z \"$into\" ] && [ -e \"$p\" ]; then\n"
        + "n=$(mktemp -- \"$d/.write.XXXXXX\") || exit; cp --attributes-only --preserve=mode,xattr -- \"$p\" \"$n\" 2>/dev/null && [ \"$(stat -c %g -- \"$p\")\" = \"$(stat -c %g -- \"$n\")\" ] || { rm -f -- \"$n\"; n=; into=1; }\n"
        + "fi\n"
        + "if [ \"$n\" ]; then t=$n; elif [ \"$into\" ]; then t=$(mktemp); else t=$(mktemp -- \"$d/.write.XXXXXX\"); fi || exit\n"
        + "cat > \"$t\" || exit\n"
        + "[ \"$(wc -c < \"$t\")\" -eq \"$3\" ] || { echo 'incomplete, not written' >&2; exit 1; }\n"
        + "if [ \"$into\" ]; then cat \"$t\" > \"$p\" || exit; else\n"
        + "if [ -z \"$n\" ]; then chmod \"$(printf %o $((0666 & ~$(umask))))\" -- \"$t\"; fi || exit\n"
        + "mv -fT -- \"$t\" \"$p\" || exit; fi\n"
        + "printf '%s\\n' \"$2\""
    function _bytes(text) {
        let n = 0
        for (const c of text) {
            const code = c.codePointAt(0)
            n += code < 0x80 ? 1 : code < 0x800 ? 2 : code < 0x10000 ? 3 : 4
        }
        return n
    }

    function _doWrite(path, content, message) {
        // Half a character: Qt would send another length. (Not with /u, which takes whole ones too in QML.)
        content = content.replace(/[\ud800-\udbff][\udc00-\udfff]|[\ud800-\udfff]/g, c => c.length === 2 ? c : "\ufffd")
        _start(["sh", "-c", root.writer, "sh", path, message || I18n.tr("Fichier écrit : ") + path, String(_bytes(content))], content)
    }

    function _applyEditFromRead(content, err) {
        var path  = root._editPath
        var edits = root._editList
        root._editPath = ""
        root._editList = []

        // U+FFFD: not UTF-8 text, and writing it back would destroy it.
        if (content === null || content.indexOf("\ufffd") !== -1) {
            dequeue()
            root._emit(I18n.tr("Échec de lecture avant édition : ") + path + "\n" + err)
            return
        }

        var applied = 0
        var failedIdx = []
        for (var i = 0; i < edits.length; i++) {
            var idx = content.indexOf(edits[i].oldText)
            if (idx === -1) { failedIdx.push(i + 1); continue }
            content = content.substring(0, idx) + edits[i].newText + content.substring(idx + edits[i].oldText.length)
            applied++
        }

        if (applied === 0) {
            dequeue()
            root._emit(I18n.tr("Échec : aucun des blocs 'edit' ne correspond au contenu actuel. Fichier non modifié : ") + path)
            return
        }

        var msg  = I18n.tr("Fichier modifié : ") + path + " (" + applied + "/" + edits.length + ")"
        if (failedIdx.length > 0) msg += I18n.tr(" — blocs non trouvés : #") + failedIdx.join(", #")

        _doWrite(path, content, msg)
    }
}
