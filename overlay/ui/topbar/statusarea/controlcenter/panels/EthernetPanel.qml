pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.components
import qs.services

Item {
    id: root
    // Profile names come from nmcli; never interpret them as rich text.
    // CFText chooses the glyph renderer for the output scale.
    component PanelText: CFText {
        textFormat: Text.PlainText
    }
    signal closeRequested()
    property var target: null
    property bool confirming: false
    property bool removing: false
    property real px: 0
    property real py: 0
    readonly property bool needsKeyboard: !!target
    readonly property bool connectivityPanel: true
    implicitHeight: column.implicitHeight + 6
    // The keys go on from the row the menu came from.
    property Item _menuFrom: null
    function leaveMenu() {
        const from = root._menuFrom
        closeContextMenu()
        root._menuFrom = null
        if (from && from.visible) from.forceActiveFocus(Qt.PopupFocusReason)
    }
    function closeContextMenu() { target = null; confirming = false; removing = false }
    function request(d,forget) {
        // Repeater hands out copies of the link objects, so compare by device name.
        if (!d || !Wired.links.some(link => link.device === d.device)) return
        if (d.connected || forget) {
            root._menuFrom = root.Window.activeFocusItem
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
        y: 4
        width: parent.width
        Item {
            width: parent.width
            height: 36
            PanelText { x:12; anchors.verticalCenter:parent.verticalCenter; text:"Ethernet"; font.pixelSize:13; font.weight:Font.DemiBold }
            WifiSwitch {
                anchors.right:parent.right
                anchors.rightMargin:12
                anchors.verticalCenter:parent.verticalCenter
                ethernet:true
                enabled: !!Wired.first?.managed && Wired.first.carrier && !Wired.first.busy && !Wired.busy
                onEthernetRequested: root.request(Wired.first,false)
            }
        }
        Rectangle { x:12; width:parent.width-24; height:1; color: MenuBarMetrics.menuBorder }
        PanelText {
            x:12; height:28; verticalAlignment:Text.AlignVCenter; font.pixelSize:12
            visible: !Wired.first || Wired.failed || Wired.busy
            text: Wired.failed ? I18n.tr("Operation failed")
                : Wired.busy ? I18n.tr("Updating…") : Wired.status(null)
        }
        ScrollView {
            width:parent.width
            height:Math.min(240,list.implicitHeight)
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
                        height:64
                        Rectangle { anchors.fill:parent; anchors.margins:4; radius:6; color:hit.containsMouse ? MenuBarMetrics.selectedFill : "transparent" }
                        Rectangle {
                            x:12; y:12; width:22; height:22; radius:11
                            color:row.modelData.connected ? (Theme.isLight ? "#007AFF" : "#0A84FF") : MenuBarMetrics.selectedFill
                            ConnectionIcon { anchors.centerIn:parent; icon:"ethernet.png"; size:13; color:row.modelData.connected ? "#FFFFFF" : Theme.ink(row,false) }
                        }
                        Column {
                            x:42; y:8; width:parent.width-54; spacing:2
                            PanelText { width:parent.width; elide:Text.ElideRight; font.pixelSize:12; text:row.modelData.profile || row.modelData.device }
                            PanelText { font.pixelSize:11; text:[Wired.status(row.modelData),row.modelData.speed].filter(Boolean).join(" · ") }
                            PanelText { width:parent.width; elide:Text.ElideRight; gray:true; font.pixelSize:10; text:row.modelData.ip || row.modelData.ipv6 || row.modelData.device }
                        }
                        MouseArea {
                            id:hit
                            anchors.fill:parent
                            hoverEnabled:true
                            acceptedButtons:Qt.RightButton | Qt.LeftButton
                            onClicked: mouse => choose(mouse.x,mouse.y)
                            function choose(x,y) {
                                const p=mapToItem(root,x,y)
                                root._menuFrom=root.Window.activeFocusItem
                                root.px=p.x; root.py=p.y; root.target=row.modelData
                            }
                        }
                        KeyTarget { name:row.modelData.profile || row.modelData.device; details:Wired.status(row.modelData); radius:6; onActivated:hit.choose(width/2,height/2); onMenuRequested:hit.choose(width/2,height/2) }
                    }
                }
            }
        }
        Rectangle { x:12; width:parent.width-24; height:1; color:MenuBarMetrics.menuBorder }
        Item {
            width:parent.width; height:30
            Rectangle { anchors { fill:parent; leftMargin:6; rightMargin:6 }
                radius:6; color:settingsHit.containsMouse ? Theme.fillHover:"transparent" }
            PanelText { x:12; anchors.verticalCenter:parent.verticalCenter; font.pixelSize:12; text:I18n.tr("Ethernet Settings…") }
            MouseArea { id:settingsHit; anchors.fill:parent; hoverEnabled:true; cursorShape:Qt.PointingHandCursor; onClicked: padActivate()
function padActivate() { SettingsLauncher.open("network"); root.closeRequested() } }
            KeyTarget { name:I18n.tr("Ethernet Settings…"); radius:6; onActivated: { SettingsLauncher.open("network"); root.closeRequested() } }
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
        onDismissed:root.leaveMenu()
        onExecute: {
            if (root.confirming) Wired.change(root.target,root.removing)
            else if (root.target?.connected) Qt.callLater(root.request,root.target,false)
            else Wired.change(root.target,false)
        }
        onForget: Qt.callLater(root.request,root.target,true)
    }
}
