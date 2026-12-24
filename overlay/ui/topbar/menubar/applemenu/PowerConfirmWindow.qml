import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts
import QtQuick.VectorImage
import QtQuick.Effects
import qs.components.glass
import qs.components
import qs.services
import qs.ui.topbar.statusarea

Scope {
    id: root

    property string action: ""
    readonly property bool opened: root.action !== ""
    signal confirmed(string action)
    signal cancelled()

    readonly property var texts: ({
        poweroff: {
            title: I18n.tr("Voulez-vous vraiment éteindre l'ordinateur maintenant ?"),
            detail: I18n.tr("Si vous ne faites rien, l'ordinateur s'éteindra automatiquement dans"),
            button: I18n.tr("Éteindre"),
            icon: "dropdown/power.svg"
        },
        reboot: {
            title: I18n.tr("Voulez-vous vraiment redémarrer l'ordinateur maintenant ?"),
            detail: I18n.tr("Si vous ne faites rien, l'ordinateur redémarrera automatiquement dans"),
            button: I18n.tr("Redémarrer"),
            icon: "dropdown/reload.svg"
        },
        bios: {
            title: I18n.tr("Voulez-vous vraiment redémarrer vers le BIOS maintenant ?"),
            detail: I18n.tr("Si vous ne faites rien, l'ordinateur redémarrera vers le BIOS dans"),
            button: I18n.tr("Redémarrer"),
            icon: "dropdown/reload.svg"
        },
        logout: {
            title: I18n.tr("Voulez-vous vraiment fermer la session maintenant ?"),
            detail: I18n.tr("Si vous ne faites rien, la session se fermera automatiquement dans"),
            button: I18n.tr("Fermer la session"),
            icon: "notch/log-out.svg"
        }
    })

    readonly property var current: root.texts[root.shownAction] || null
    // The action is cleared as soon as the dialog is answered. Keep its text for the fade out.
    property string shownAction: ""
    property int remaining: 60

    onActionChanged: root.syncAction()
    Component.onCompleted: root.syncAction()
    function syncAction() {
        if (root.action === "") return
        root.remaining = 60
        root.shownAction = root.action
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.opened
        onTriggered: {
            root.remaining -= 1
            if (root.remaining <= 0)
                root.confirmed(root.action)
        }
    }

    Presence { id: presence; wanted: root.opened }
    FocusedScreen { id: panelScreen; held: presence.present }

    Loader {
        active: presence.present
        sourceComponent: Component {
            PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

                id: panel
                property bool entered: false
                Component.onCompleted: panel.entered = true

                screen: panelScreen.screen

                anchors {
                    top: true
                    left: true
                    right: true
                    bottom: true
                }
                color: "transparent"
                exclusiveZone: -1
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell:power"
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

                GlassBackdrop { element: "power" }

                Rectangle {
                    anchors.fill: parent
                    color: Theme.isLight ? "#1a000000" : "#26000000"
                    opacity: root.opened && panel.entered ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade() } }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.cancelled()
                    }
                }

                Item {
                    id: win
                    width: 350
                    height: _content.implicitHeight + 40
                    anchors.centerIn: parent
                    focus: true
                    opacity: root.opened && panel.entered ? 1 : 0
                    scale: root.opened && panel.entered ? 1 : 0.96
                    Behavior on opacity { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }
                    Behavior on scale { NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve } }

                    Keys.onEscapePressed: root.cancelled()
                    Keys.onReturnPressed: root.confirmed(root.action)
                    Keys.onEnterPressed: root.confirmed(root.action)

                    MouseArea {
                        anchors.fill: parent
                        onClicked: function(e) { e.accepted = true }
                    }

                    BoxGlass {
                        anchors.fill: parent
                        radius: 18
                        color: Theme.isLight ? Qt.rgba(0.96, 0.96, 0.98, 0.88) : Qt.rgba(0.12, 0.12, 0.14, 0.78)
                        light: Theme.isLight ? Qt.rgba(1, 1, 1, 0.65) : Qt.rgba(1, 1, 1, 0.22)
                        rimStrength: Theme.isLight ? 1.0 : 1.4
                    }

                    Column {
                        id: _content

PadUI.ControllerScope {
        area: "power"
        scope: _content
        priority: 125
        active: root.opened
        onDismissed: { root.cancelled() }
        
    }
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 20
                        spacing: 14

                        VectorImage {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 44
                            height: 44
                            source: root.current ? Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/" + root.current.icon) : ""
                            preferredRendererType: VectorImage.CurveRenderer
                            layer.enabled: true
                            layer.effect: MultiEffect {
                                colorization: 1
                                colorizationColor: Theme.ink(win, false)
                            }
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            renderType: Text.NativeRendering
                            text: root.current ? root.current.title : ""
                            color: Theme.ink(win, false)
                            font.family: "SF Pro Text"
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            renderType: Text.NativeRendering
                            text: root.current ? root.current.detail + " " + root.remaining + " " + I18n.plural("second.", "secondes.", root.remaining) : ""
                            color: Theme.ink(win, true)
                            font.family: "SF Pro Text"
                            font.pixelSize: 12
                        }

                        RowLayout {
                            width: 310
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 10

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                height: 32
                                radius: 16
                                color: _cancelArea.containsMouse ? Theme.fillHover : Theme.fillControl
                                border.width: 1
                                border.color: Theme.controlRim

                                Behavior on color {
                                    ColorAnimation { duration: ShellMotion.duration(120) }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    renderType: Text.NativeRendering
                                    text: I18n.tr("Annuler")
                                    color: Theme.ink(win, false)
                                    font.family: "SF Pro Text"
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: _cancelArea

function padActivate(){root.cancelled()}
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.cancelled()
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                height: 32
                                radius: 16
                                color: Theme.accent
                                opacity: _okArea.containsMouse ? 0.85 : 1

                                Text {
                                    anchors.centerIn: parent
                                    renderType: Text.NativeRendering
                                    text: root.current ? root.current.button : ""
                                    color: Theme.onAccent
                                    font.family: "SF Pro Text"
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: _okArea

function padActivate(){root.confirmed(root.action)}
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.confirmed(root.action)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
