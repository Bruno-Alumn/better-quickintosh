import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import "../../../../services/BoundedRun.js" as BoundedRun

// Runs the command typed after ">$" and shows what it wrote. One that needs a password goes to a terminal.
ColumnLayout {
    id: root

    property bool showing: false
    signal sentToTerminal()

    property string command: ""
    property string output: ""
    // The number of the run whose output is waited for, or 0 after cancel(): the same command may run twice.
    property int awaited: 0
    property int runs: 0

    function run(text) {
        if (/^\s*sudo\b/.test(text)) {
            runInTerminal(text)
            sentToTerminal()
            return
        }
        if (capture.running) capture.running = false
        command = text
        awaited = ++runs
        // Nobody reads more than that, and `yes` would fill the memory.
        capture.command = ["timeout", "--kill-after=2", "15", "bash", "-c", BoundedRun.script(100000, 20000), "bash", text]
        capture.running = true
    }
    function cancel() {
        awaited = 0
        capture.running = false
    }

    function runInTerminal(text) {
        // Its own file and no Process: the command before may still wait in its terminal.
        const script = "#!/usr/bin/env bash\nrm -f -- \"$0\"\n" + text + "\nstatus=$?\necho\nif [ $status -eq 0 ]; then echo '[done]'; else echo \"[error, code $status]\"; fi\nread -p 'Press Enter to close'\n"
        Quickshell.execDetached(["bash", "-c",
            "mkdir -p ~/.cache/quickshell && script=$(mktemp ~/.cache/quickshell/spotlight_run.XXXXXX) && printf %s \"$1\" > \"$script\" && chmod +x \"$script\" && " +
            "term=$(command -v ghostty || command -v foot || command -v kitty || command -v alacritty || command -v wezterm || command -v xterm); " +
            "\"$term\" -e \"$script\"", "bash", script])
    }

    spacing: 6
    visible: showing

    Process {
        id: capture
        // A replaced command still exits, and its output is not the new one's.
        property int startedFor: 0
        onStarted: startedFor = root.awaited
        stdout: StdioCollector { id: written }
        stderr: StdioCollector { id: complaints }
        onExited: code => {
            if (root.awaited === 0 || startedFor !== root.awaited) return
            let text = written.text
            if (complaints.text.trim() !== "") text += (text.trim() !== "" ? "\n\n--- errors ---\n" : "") + complaints.text
            if (text.trim() === "") text = I18n.tr("(no output)")
            if (code === 124) text += "\n\n" + I18n.tr("(stopped after 15 seconds)")
            else if (code !== 0) text += "\n\n" + I18n.tr("(exit status %1)").arg(code)
            root.output = text
            root.showing = true
        }
    }

    component Button: Rectangle {
        id: button
        property alias text: label.text
        signal clicked()
        width: label.implicitWidth + 16
        height: 24
        radius: 12
        color: Theme.fillControl
        Text {
            id: label
            anchors.centerIn: parent
            color: Theme.textPrimary
            opacity: 0.75
            font.pixelSize: 11
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.fillWidth: true
            text: "$ " + root.command
            textFormat: Text.PlainText
            color: Theme.textPrimary
            font.family: "SF Pro Text"
            font.pixelSize: 13
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }

        Button {
            text: I18n.tr("Copier")
            onClicked: Quickshell.execDetached(["bash", "-c", "printf %s \"$1\" | wl-copy", "bash", root.output])
        }

        Button {
            text: I18n.tr("Fermer (Échap)")
            onClicked: root.showing = false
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
            contentHeight: content.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Text {
                id: content
                width: parent.width
                text: root.output
                color: Theme.textPrimary
                font.family: "SF Mono"
                font.pixelSize: 12
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
        }
    }
}
