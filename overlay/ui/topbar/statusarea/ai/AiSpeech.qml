import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

Item {
    id: root

    property var resultCallback: null
    property var errorCallback: null
    property bool recording: false
    property bool transcribing: false

    property string _tmpWav: Quickshell.env("XDG_RUNTIME_DIR") + "/qs-ai-stt-" + Date.now() + ".wav"
    property string _binCache: ""
    property string _modelPath: ""
    property string _pendingBin: ""
    property double _startedAt: 0

    function start() {
        if (root.recording || root.transcribing) return
        root._tmpWav = Quickshell.env("XDG_RUNTIME_DIR") + "/qs-ai-stt-" + Date.now() + ".wav"
        recProc.command = ["pw-record", "--rate", "16000", "--channels", "1", "--format", "s16", root._tmpWav]
        recProc._stderrText = ""
        recProc.running = true
        root.recording = true
        root._startedAt = Date.now()
    }

    function stop() {
        if (!root.recording) return
        recProc.running = false
        root.recording = false
        // A slow computer needs several times as long as was spoken.
        globalTimer.interval = 25000 + 6 * (Date.now() - root._startedAt)
    }

    // What was said does not stay on the disk.
    function _forget() {
        Quickshell.execDetached(["rm", "-f", "--", root._tmpWav, root._tmpWav.replace(".wav", ".txt")])
    }
    Component.onDestruction: _forget()

    function _fail(msg) {
        root.recording = false
        root.transcribing = false
        globalTimer.stop()
        recProc.running = false
        whisperProc.running = false
        _forget()
        if (root.errorCallback) root.errorCallback(msg)
    }

    Timer {
        id: globalTimer
        interval: 25000
        repeat: false
        onTriggered: {
            root._fail(I18n.tr("The transcription took too long and was stopped. A smaller Whisper model is faster."))
        }
    }

    Process {
        id: recProc
        property string _stderrText: ""
        command: []
        running: false
        stderr: StdioCollector {
            onStreamFinished: { recProc._stderrText = text }
        }
        onExited: function(exitCode) {
            if (root._tmpWav === "") return
            if (exitCode !== 0) {
                var detail = recProc._stderrText.trim()
                root._fail(I18n.tr("pw-record a échoué (code ") + exitCode + ")" + (detail !== "" ? " : " + detail.substring(0, 200) : I18n.tr(" — vérifie que PipeWire tourne et que pw-record est installé")) + ".")
                return
            }
            checkWavProc.command = ["sh", "-c", "test -s '" + root._tmpWav + "' && echo ok || echo empty"]
            checkWavProc.running = true
        }
    }

    Process {
        id: checkWavProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() !== "ok") {
                    root._fail(I18n.tr("Aucun son enregistré (fichier vide). Vérifie que ton micro est bien détecté : pw-record --list-targets"))
                    return
                }
                root._transcribe()
            }
        }
    }

    function _transcribe() {
        root.transcribing = true
        globalTimer.restart()
        if (root._binCache === "") {
            detectProc.running = true
        } else {
            _runWhisper(root._binCache)
        }
    }

    Process {
        id: detectProc
        command: ["sh", "-c", "command -v whisper-cli || command -v whisper-cpp || command -v main || true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var bin = text.trim().split("\n")[0]
                if (bin === "") {
                    root._fail(I18n.tr("whisper-cpp introuvable dans le PATH. Vérifie ton installation Nix (environment.systemPackages)."))
                    return
                }
                root._binCache = bin
                root._runWhisper(bin)
            }
        }
    }

    function _findModel() {
        var name = AiConfig.whisperModel
        return "for p in " +
            "\"$HOME/.cache/whisper/ggml-" + name + ".bin\" " +
            "\"$HOME/.cache/whisper.cpp/ggml-" + name + ".bin\" " +
            "\"$XDG_DATA_HOME/whisper.cpp/ggml-" + name + ".bin\" " +
            "\"$HOME/.local/share/whisper.cpp/ggml-" + name + ".bin\" " +
            "\"$HOME/.local/share/whisper/ggml-" + name + ".bin\" " +
            "/run/current-system/sw/share/whisper.cpp/ggml-" + name + ".bin " +
            "/run/current-system/sw/share/whisper-cpp/ggml-" + name + ".bin " +
            "$(find /nix/store -maxdepth 2 -iname 'whisper*' -type d 2>/dev/null | head -5 | while read d; do find \"$d\" -iname 'ggml-" + name + "*.bin' 2>/dev/null; done) " +
            "$(find /nix/store -maxdepth 3 -iname 'ggml-" + name + "*.bin' 2>/dev/null | head -1) " +
            "; do [ -f \"$p\" ] && echo \"$p\" && exit 0; done; echo ''"
    }

    Process {
        id: findModelProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var p = text.trim()
                if (p === "") {
                    root._fail(I18n.tr("Modèle whisper introuvable (nom attendu : ggml-") + AiConfig.whisperModel + ".bin). " + I18n.tr("Download it with: ") + "mkdir -p ~/.local/share/whisper.cpp && curl -L -o ~/.local/share/whisper.cpp/ggml-" + AiConfig.whisperModel + ".bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-" + AiConfig.whisperModel + ".bin")
                    return
                }
                root._modelPath = p
                root._runWhisperWithModel(root._pendingBin, p)
            }
        }
    }

    function _runWhisper(bin) {
        if (root._modelPath !== "") {
            _runWhisperWithModel(bin, root._modelPath)
            return
        }
        root._pendingBin = bin
        findModelProc.command = ["sh", "-c", _findModel()]
        findModelProc.running = true
    }

    function _runWhisperWithModel(bin, modelPath) {
        whisperProc.command = [
            bin,
            "-m", modelPath,
            "-f", root._tmpWav,
            "-l", AiConfig.whisperLang,
            "-nt",
            "-otxt",
            "-of", root._tmpWav.replace(".wav", "")
        ]
        whisperProc._stderrText = ""
        whisperProc.running = true
    }

    Process {
        id: whisperProc
        property string _stderrText: ""
        command: []
        running: false
        stdout: StdioCollector {}
        stderr: StdioCollector {
            onStreamFinished: { whisperProc._stderrText = text }
        }
        onExited: function(exitCode) {
            if (!root.transcribing) return
            if (exitCode !== 0) {
                var detail = whisperProc._stderrText.trim()
                root._fail(I18n.tr("whisper-cli a échoué (code ") + exitCode + ")" + (detail !== "" ? " : " + detail.substring(0, 200) : "") + ".")
                return
            }
            readTxtProc.command = ["sh", "-c", "cat '" + root._tmpWav.replace(".wav", "") + ".txt' 2>/dev/null"]
            readTxtProc.running = true
        }
    }

    Process {
        id: readTxtProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                globalTimer.stop()
                root.transcribing = false
                var txt = text.trim()
                root._forget()
                var meaningful = txt.replace(/[.\u2026\s]/g, "")
                if (txt === "" || meaningful === "") {
                    if (root.errorCallback) root.errorCallback(I18n.tr("Aucune parole claire détectée (parle plus fort/près du micro, ou le modèle '") + AiConfig.whisperModel + I18n.tr("' est peut-être trop léger pour ce cas)."))
                } else {
                    if (root.resultCallback) root.resultCallback(txt)
                }
            }
        }
    }
}
