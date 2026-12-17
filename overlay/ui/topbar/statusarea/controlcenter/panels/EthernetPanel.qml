pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.components
import qs.services

Item {
    id: root
    signal closeRequested()
    property var target: null
    property bool confirming: false
    property bool removing: false
    property real px: 0
    property real py: 0
    readonly property bool needsKeyboard: !!target
    readonly property bool connectivityPanel: true
    implicitHeight: column.implicitHeight + 10
    function closeContextMenu() { target = null; confirming = false; removing = false }
    function request(d,forget) {
        if (!d || !Wired.links.some(link => link === d)) return
        if (d.connected || forget) {
            target = d
            removing = forget
            confirming = true
        } else {
            closeContextMenu()
            Wired.change(d,false)
        }
    }
    Connections {
        target: Wired
        function onLinksChanged() { root.closeContextMenu() }
    }
    Column {
        id: column
        y: 10
        width: parent.width
        Item {
            width: parent.width
            height: 54
            CFText { x:20; anchors.verticalCenter:parent.verticalCenter; text:"Ethernet"; font.pixelSize:17; font.weight:Font.DemiBold }
            WifiSwitch {
                anchors.right:parent.right
                anchors.rightMargin:20
                anchors.verticalCenter:parent.verticalCenter
                ethernet:true
                enabled: !!Wired.first?.managed && Wired.first.carrier && !Wired.first.busy && !Wired.busy
                onEthernetRequested: root.request(Wired.first,false)
            }
        }
        Rectangle { x:20; width:parent.width-40; height:1; color: MenuBarMetrics.menuBorder }
        CFText {
            x:20; height:36; verticalAlignment:Text.AlignVCenter
            visible: !Wired.first || Wired.failed || Wired.busy
            text: Wired.failed ? I18n.tr("Operation failed")
                : Wired.busy ? I18n.tr("Updating…") : Wired.status(null)
        }
        ScrollView {
            width:parent.width
            height:Math.min(320,list.implicitHeight)
            clip:true
            Column {
                id:list
                width:root.width
                Repeater {
                    model:Wired.links
                    delegate: Item {
                        id: row
                        required property var modelData
                        width:list.width
                        height:88
                        Rectangle { anchors.fill:parent; anchors.margins:4; radius:8; color:hit.containsMouse ? MenuBarMetrics.selectedFill : "transparent" }
                        Rectangle {
                            x:20; y:16; width:30; height:30; radius:15
                            color:row.modelData.connected ? (Theme.isLight ? "#007AFF" : "#0A84FF") : MenuBarMetrics.selectedFill
                            ConnectionIcon { anchors.centerIn:parent; icon:"ethernet.png"; size:20; color:row.modelData.connected ? "#FFFFFF" : Theme.ink(row,false) }
                        }
                        Column {
                            x:62; y:12; width:parent.width-82; spacing:4
                            CFText { width:parent.width; elide:Text.ElideRight; font.pixelSize:14; text:row.modelData.profile || row.modelData.device }
                            CFText { font.pixelSize:13; text:[Wired.status(row.modelData),row.modelData.speed].filter(Boolean).join(" · ") }
                            CFText { width:parent.width; elide:Text.ElideRight; gray:true; font.pixelSize:12; text:row.modelData.ip || row.modelData.ipv6 || row.modelData.device }
                        }
                        MouseArea {
                            id:hit
                            anchors.fill:parent
                            hoverEnabled:true
                            acceptedButtons:Qt.RightButton | Qt.LeftButton
                            onClicked: mouse => {
                                const p=mapToItem(root,mouse.x,mouse.y)
                                root.px=p.x; root.py=p.y; root.target=row.modelData
                            }
                        }
                    }
                }
            }
        }
        Rectangle { x:20; width:parent.width-40; height:1; color:MenuBarMetrics.menuBorder }
        Item {
            width:parent.width; height:44
            CFText { x:20; anchors.verticalCenter:parent.verticalCenter; gray:true; font.pixelSize:14; text:I18n.tr("Ethernet Settings…") }
            MouseArea { anchors.fill:parent; cursorShape:Qt.PointingHandCursor; onClicked:{ SettingsLauncher.open("network"); root.closeRequested() } }
        }
    }
    ConnectionMenu {
        visible:!!root.target
        pointerX:root.px
        pointerY:root.py
        commandEnabled: !!root.target?.managed && root.target.carrier && !Wired.busy && !root.target.busy
        command:root.confirming ? (root.removing ? I18n.tr("Confirm deletion") : I18n.tr("Confirm disconnect"))
            : root.target?.connected ? I18n.tr("Déconnecter") : I18n.tr("Connecter")
        removable:!root.confirming && !!root.target?.uuid
        removal:I18n.tr("Forget connection")
        extraLabel: root.confirming ? I18n.tr("Cancel") : I18n.tr("Details…")
        copyLabel: !root.confirming && (root.target?.ip || root.target?.ipv6) ? I18n.tr("Copy IP") : ""
        onExtra: { if (!root.confirming) { SettingsLauncher.open("network"); root.closeRequested() } }
        onCopyAddress: Quickshell.execDetached(["wl-copy",(root.target.ip || root.target.ipv6).split("/")[0]])
        onDismissed:root.closeContextMenu()
        onExecute: {
            if (root.confirming) Wired.change(root.target,root.removing)
            else if (root.target?.connected) Qt.callLater(root.request,root.target,false)
            else Wired.change(root.target,false)
        }
        onForget: Qt.callLater(root.request,root.target,true)
    }
}
