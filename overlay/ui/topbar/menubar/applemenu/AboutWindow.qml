import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import QtQuick
import Quickshell
import Quickshell.Io
import qs.components
import qs.services

Scope {
    id: root
    property bool opened: false
    signal closeRequested()
    readonly property int winWidth: 315
    readonly property int winHeight: 470

    Loader {
        active: root.opened
        sourceComponent: FloatingWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

            id: window

PadUI.ControllerScope {
        area: "about"
        scope: window.contentItem
        priority: 75
        active: root.opened
        onDismissed: { root.closeRequested() }
        
    }
            title: I18n.tr('About Quickintosh')
            visible: root.opened
            implicitWidth: root.winWidth
            implicitHeight: root.winHeight
            minimumSize: Qt.size(root.winWidth, root.winHeight)
            maximumSize: minimumSize
            color: 'transparent'
            onClosed: root.closeRequested()

            AboutCard {
                hostWindow: window
                anchors.fill: parent
                focus: true
                Keys.onEscapePressed: root.closeRequested()
                logo: Quickshell.shellDir + '/assets/branding/computer.png'
                modelName: device.fields[0] || 'Quickintosh'
                subtitle: device.fields[1] || 'Linux'
                facts: [{label:I18n.tr('Processor'),value:cpu.result},
                        {label:I18n.tr('Memory'),value:ram.result},
                        {label:I18n.tr('Serial number'),value:device.fields[2]},
                        {label:I18n.tr('System'),value:device.fields[3] || 'Linux'}].filter((fact, at) => at !== 2 || fact.value)
                onMoveRequested: window.startSystemMove()
                onCloseRequested: root.closeRequested()
                onMoreRequested: {SettingsLauncher.open('about');root.closeRequested()}
            }
            Process {
                id: cpu
                property string result: ''
                command: ['sh','-c',"awk -F ': ' '/model name/{s=$2; gsub(/\\(R\\)|\\(TM\\)| CPU/, \"\", s); gsub(/  +/, \" \", s); print s; exit}' /proc/cpuinfo"]
                running: true
                stdout: StdioCollector {onStreamFinished: cpu.result = text.trim()}
            }
            Process {
                id: device
                property var fields: []
                command: ['sh','-c',"(sed -E 's/[[:space:]]+Laptop([[:space:]]+)/\\1/I; s/-[A-Za-z0-9]*[xX]{2,}$//; s/[[:space:]]+$//' /sys/class/dmi/id/product_name 2>/dev/null || hostname); uname -m; (cat /sys/class/dmi/id/product_serial 2>/dev/null || echo); . /etc/os-release; echo \"$PRETTY_NAME\""]
                running: true
                stdout: StdioCollector {onStreamFinished: device.fields = text.trim().split('\n').map(v => /^(default string|unknown|system product name|to be filled by o.e.m.)$/i.test(v) ? '' : v)}
            }
            Process {
                id: ram
                property string result: ''
                command: ['sh','-c',"awk '/^MemTotal:/{gb=int(($2+1048575)/1048576); if(gb==15)gb=16; else if(gb==31)gb=32; else if(gb==63)gb=64; print gb \" GB\"}' /proc/meminfo"]
                running: true
                stdout: StdioCollector {onStreamFinished: ram.result = text.trim()}
            }
        }
    }
}
