import QtQuick
import Quickshell
import Quickshell.Io
import qs.components
import qs.services

Scope {
    id: root
    property bool opened: false
    signal closeRequested()
    readonly property int winWidth: 340
    readonly property int winHeight: 452

    Loader {
        active: root.opened
        sourceComponent: FloatingWindow {
            id: window
            title: I18n.tr('About This Mac')
            visible: root.opened
            implicitWidth: root.winWidth
            implicitHeight: root.winHeight
            minimumSize: Qt.size(root.winWidth, root.winHeight)
            maximumSize: minimumSize
            color: 'transparent'
            onClosed: root.closeRequested()

            AboutCard {
                anchors.fill: parent
                logo: Quickshell.shellDir + '/assets/branding/quickintosh.png'
                title: model.result !== '' ? model.result : I18n.tr('Quickintosh')
                subtitle: os.result !== '' ? os.result : I18n.tr('Quickintosh')
                facts: [
                    { label: I18n.tr('Processor'), value: cpu.result },
                    { label: I18n.tr('Graphics'),  value: gpu.result },
                    { label: I18n.tr('Memory'),    value: ram.result },
                    { label: I18n.tr('OS'),        value: os.result },
                    { label: I18n.tr('Kernel'),    value: kernel.result }
                ]
                onMoveRequested: window.startSystemMove()
                onCloseRequested: root.closeRequested()
                onMoreRequested: { SettingsLauncher.open('about'); root.closeRequested() }
            }

            Process {
                id: model
                property string result: ''
                command: ['sh', '-c', "cat /sys/class/dmi/id/product_name 2>/dev/null | sed -E 's/[[:space:]]+Laptop([[:space:]]+)/\\1/I; s/-[A-Za-z0-9]*[xX]{2,}$//; s/[[:space:]]+$//'"]
                running: true
                stdout: StdioCollector { onStreamFinished: model.result = text.trim() }
            }
            Process {
                id: cpu
                property string result: ''
                command: ['sh', '-c', "awk -F ': ' '/model name/{s=$2; gsub(/\\(R\\)|\\(TM\\)| CPU/, \"\", s); gsub(/  +/, \" \", s); print s; exit}' /proc/cpuinfo"]
                running: true
                stdout: StdioCollector { onStreamFinished: cpu.result = text.trim() }
            }
            Process {
                id: gpu
                property string result: ''
                command: ['sh', '-c', "lspci 2>/dev/null | grep -iE 'vga|3d|display' | sed 's/.*: //; s/ (rev [0-9a-f]*)//' | awk '{v=\"\"; if($0~/^Intel/)v=\"Intel\"; else if($0~/^NVIDIA/)v=\"NVIDIA\"; else if($0~/AMD|ATI/)v=\"AMD\"; if(match($0,/\\[[^]]+\\]$/)){m=substr($0,RSTART+1,RLENGTH-2); out=(v!=\"\"&&index(tolower(m),tolower(v))!=1)?(v\" \"m):m}else{out=$0} if(res!=\"\")res=res\" · \"out; else res=out} END{print res}'"]
                running: true
                stdout: StdioCollector { onStreamFinished: gpu.result = text.trim() }
            }
            Process {
                id: ram
                property string result: ''
                command: ['sh', '-c', "awk '/^MemTotal:/{gb=int(($2+1048575)/1048576); if(gb==15)gb=16; else if(gb==31)gb=32; else if(gb==63)gb=64; print gb \" GB\"}' /proc/meminfo"]
                running: true
                stdout: StdioCollector { onStreamFinished: ram.result = text.trim() }
            }
            Process {
                id: os
                property string result: ''
                command: ['sh', '-c', '. /etc/os-release 2>/dev/null; d="${PRETTY_NAME:-$NAME}"; [ -n "$d" ] && echo "Quickintosh · $d" || echo "Quickintosh"']
                running: true
                stdout: StdioCollector { onStreamFinished: os.result = text.trim() }
            }
            Process {
                id: kernel
                property string result: ''
                command: ['uname', '-r']
                running: true
                stdout: StdioCollector { onStreamFinished: kernel.result = text.trim() }
            }
        }
    }
}
