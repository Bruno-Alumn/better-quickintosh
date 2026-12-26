pragma ComponentBehavior: Bound

import QtQuick
import qs.components
import qs.components.glass
import qs.services
import qs.ui.topbar.statusarea.notifcenter

Item {
    id: root

    property Item glassBackdrop: null
    property bool suspended: false

    readonly property var cfg: ShellConfig.options.lockscreen

    property int maxShown: 4

    readonly property var all: {
        const groups = NotifService.appGroupsList.concat(NotifService.systemGroupsList)
        const out = []
        for (let g = 0; g < groups.length; g++) {
            for (let i = 0; i < groups[g].items.length; i++)
                out.push(groups[g].items[i])
        }

        // A notification that got a new text keeps its number, and a new session starts at 1 again.
        const at = new Map(out.map(n => [n, NotifService.receivedTime(n)]))
        out.sort((a, b) => at.get(b) - at.get(a) || b.id - a.id)
        return out
    }
    readonly property var shown: root.all.slice(0, root.maxShown)
    readonly property int hiddenCount: Math.max(0, root.all.length - root.maxShown)

    property double now: Date.now()
    onVisibleChanged: if (visible) root.now = Date.now()
    Timer {
        interval: 30000
        repeat: true
        running: root.visible
        onTriggered: root.now = Date.now()
    }

    onAllChanged: root.now = Date.now()

    function relTime(notification) {
        const ts = NotifService.receivedTime(notification)
        const s = Math.max(0, Math.floor((root.now - ts) / 1000))
        if (s < 60) return I18n.tr("maintenant")
        const m = Math.floor(s / 60)
        if (m < 60) return I18n.tr("il y a %1 min").arg(m)
        const h = Math.floor(m / 60)
        if (h < 24) return I18n.tr("il y a %1 h").arg(h)
        return I18n.tr("hier")
    }

    visible: root.cfg.showNotifications && root.shown.length > 0 && !root.suspended
    implicitWidth: 340
    implicitHeight: root.visible ? stack.implicitHeight : 0

    opacity: root.visible ? 1 : 0
    Behavior on opacity {
        NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
    }

    Column {
        id: stack
        width: parent.width
        spacing: 8

        Repeater {
            model: root.shown

            delegate: Item {
                id: card

                required property var modelData

                readonly property bool valid: card.modelData !== null && card.modelData !== undefined

                readonly property string appName: card.valid ? (card.modelData.appName || "") : ""
                readonly property string title: card.valid
                    ? ((root.cfg.showNotificationPreviews && SettingsPreferences.canPreview())
                        ? (card.modelData.summary || card.appName)
                        : (card.appName.length > 0 ? card.appName : I18n.tr("Notification")))
                    : ""
                readonly property string body: (card.valid && (root.cfg.showNotificationPreviews && SettingsPreferences.canPreview()))
                    ? NotifService.plainBody(card.modelData.body)
                    : ""
                property bool appeared: false

                Component.onCompleted: Qt.callLater(function() { card.appeared = true })

                width: stack.width
                height: Math.max(58, textCol.implicitHeight + 22)
                opacity: card.appeared ? 1 : 0
                transform: Translate {
                    x: card.appeared ? 0 : 14
                    Behavior on x {
                        NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                    }
                }
                Behavior on opacity {
                    NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                }
                Behavior on y {
                    NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve }
                }

                CFClippingRect {
                    anchors.fill: parent
                    radius: 16

                    BoxGlass {
                        anchors.fill: parent
                        backdrop: root.glassBackdrop
                        radius: 16
                        color: Qt.rgba(1, 1, 1, 0.08)
                        light: Qt.rgba(1, 1, 1, 0.34)
                        rimStrength: 0.62
                        highlightEnabled: true
                    }
                }

                Item {
                    id: iconBox
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34
                    height: 34

                    NotifIcon {
                        id: notifIcon
                        anchors.fill: parent
                        size: 34
                        icon: card.valid ? (card.modelData.appIcon || "") : ""
                        appName: card.appName
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 8
                        color: Qt.rgba(1, 1, 1, 0.14)
                        visible: notifIcon.resolvedSource === ""

                        CFVI {
                            anchors.centerIn: parent
                            icon: "settings/notifications.svg"
                            size: 18
                            gray: true
                        }
                    }
                }

                Column {
                    id: textCol
                    anchors.left: iconBox.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Item {
                        width: parent.width
                        height: titleText.implicitHeight

                        Text {
                            id: titleText
                            anchors.left: parent.left
                            anchors.right: timeText.left
                            anchors.rightMargin: 8
                            text: card.title
                            textFormat: Text.PlainText // markup could load a picture from the internet, on a locked screen
                            color: "#f2ffffff"
                            font.family: "SF Pro Display"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            renderType: Text.NativeRendering
                        }

                        Text {
                            id: timeText
                            anchors.right: parent.right
                            anchors.verticalCenter: titleText.verticalCenter
                            text: card.valid ? root.relTime(card.modelData) : ""
                            color: "#99ffffff"
                            font.family: "SF Pro Display"
                            font.pixelSize: 11
                            renderType: Text.NativeRendering
                        }
                    }

                    Text {
                        width: parent.width
                        visible: text.length > 0
                        text: card.body
                        textFormat: Text.PlainText
                        color: "#ccffffff"
                        font.family: "SF Pro Display"
                        font.pixelSize: 12
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        renderType: Text.NativeRendering
                    }
                }
            }
        }

        Text {
            width: parent.width
            visible: root.hiddenCount > 0
            horizontalAlignment: Text.AlignHCenter
            text: root.hiddenCount === 1
                ? I18n.tr("+ 1 autre notification")
                : I18n.tr("+ %1 autres notifications").arg(root.hiddenCount)
            color: "#b3ffffff"
            font.family: "SF Pro Display"
            font.pixelSize: 12
            font.weight: Font.Medium
            renderType: Text.NativeRendering
        }
    }
}
