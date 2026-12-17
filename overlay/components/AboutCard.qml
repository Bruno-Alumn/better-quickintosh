import QtQuick
import QtQuick.Layouts
import qs.services

Rectangle {
    id: root
    property url logo: ''
    property string title: I18n.tr('Quickintosh')
    property string subtitle: ''
    property var facts: []
    signal moveRequested()
    signal closeRequested()
    signal moreRequested()

    implicitWidth: 340
    implicitHeight: 452
    radius: 20
    clip: true
    color: MenuBarMetrics.glassEnabled
        ? (Theme.isLight ? Qt.rgba(0.96, 0.96, 0.98, 0.88) : Qt.rgba(0.14, 0.14, 0.17, 0.86))
        : (Theme.isLight ? '#f2f2f5' : '#242428')
    border.width: 1
    border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(1, 1, 1, 0.18)
    Accessible.name: I18n.tr('About This Mac')

    focus: true
    Keys.onEscapePressed: root.closeRequested()

    // Subtle Liquid Glass top-to-bottom specular sheen & inner rim
    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: parent.radius - 1
        border.width: 1
        border.color: Theme.isLight ? Qt.rgba(1, 1, 1, 0.70) : Qt.rgba(1, 1, 1, 0.10)
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.isLight ? Qt.rgba(1, 1, 1, 0.34) : Qt.rgba(1, 1, 1, 0.08) }
            GradientStop { position: 0.38; color: 'transparent' }
            GradientStop { position: 1.0; color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.02) : Qt.rgba(0, 0, 0, 0.14) }
        }
    }

    MouseArea {
        anchors.fill: parent
        onPressed: root.moveRequested()
        z: 0
    }

    // Authentic macOS traffic light window controls
    Row {
        id: trafficLights
        x: 16
        y: 16
        spacing: 8
        z: 2

        Repeater {
            model: [
                { fill: '#ff5f57', border: Qt.rgba(0.68, 0.10, 0.08, 0.35), active: true },
                { fill: Theme.isLight ? Qt.rgba(0, 0, 0, 0.12) : Qt.rgba(1, 1, 1, 0.14), border: Theme.isLight ? Qt.rgba(0, 0, 0, 0.06) : Qt.rgba(1, 1, 1, 0.06), active: false },
                { fill: Theme.isLight ? Qt.rgba(0, 0, 0, 0.12) : Qt.rgba(1, 1, 1, 0.14), border: Theme.isLight ? Qt.rgba(0, 0, 0, 0.06) : Qt.rgba(1, 1, 1, 0.06), active: false }
            ]

            Rectangle {
                id: dot
                required property int index
                required property var modelData
                width: 12
                height: 12
                radius: 6
                color: modelData.fill
                border.width: 0.5
                border.color: modelData.border

                Text {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -0.5
                    text: '×'
                    visible: dotMouse.containsMouse && dot.modelData.active
                    color: '#5a0905'
                    font.family: 'SF Pro Text'
                    font.pixelSize: 11
                    font.weight: Font.Bold
                    renderType: Text.NativeRendering
                }

                MouseArea {
                    id: dotMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: dot.modelData.active
                    cursorShape: dot.modelData.active ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.closeRequested()
                }
            }
        }
    }

    // Centered laptop hardware hero
    Item {
        id: heroDevice
        anchors.horizontalCenter: parent.horizontalCenter
        y: 44
        width: 138
        height: 86
        z: 1

        // Display lid
        Rectangle {
            id: displayLid
            anchors.horizontalCenter: parent.horizontalCenter
            y: 0
            width: 114
            height: 76
            radius: 7
            color: Theme.isLight ? '#d8dae0' : '#4a4b52'
            border.width: 1
            border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.18) : Qt.rgba(1, 1, 1, 0.24)

            // Bezel & glass screen
            Rectangle {
                anchors.fill: parent
                anchors.margins: 2
                radius: 5
                color: '#0e1014'

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 3
                    radius: 3
                    clip: true
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Theme.isLight ? '#3a6ea5' : '#1b2b4a' }
                        GradientStop { position: 0.55; color: Theme.isLight ? '#5d8dc2' : '#2a3d66' }
                        GradientStop { position: 1.0; color: Theme.isLight ? '#8bb4dc' : '#161b2a' }
                    }

                    // Diagonal glass reflection
                    Rectangle {
                        x: -20
                        y: -14
                        width: 72
                        height: 110
                        rotation: 18
                        color: Qt.rgba(1, 1, 1, 0.08)
                    }

                    Image {
                        anchors.centerIn: parent
                        width: 38
                        height: 38
                        source: root.logo
                        sourceSize: Qt.size(128, 128)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        mipmap: true
                    }
                }
            }
        }

        // Aluminum laptop base
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: displayLid.y + displayLid.height + 1
            width: 138
            height: 7
            radius: 3.5
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Theme.isLight ? '#b4b7be' : '#656770' }
                GradientStop { position: 0.15; color: Theme.isLight ? '#e2e4e9' : '#9a9ca6' }
                GradientStop { position: 0.5; color: Theme.isLight ? '#eef0f3' : '#b2b4be' }
                GradientStop { position: 0.85; color: Theme.isLight ? '#e2e4e9' : '#9a9ca6' }
                GradientStop { position: 1.0; color: Theme.isLight ? '#b4b7be' : '#656770' }
            }
            border.width: 0.5
            border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.16) : Qt.rgba(1, 1, 1, 0.22)

            // Center thumb notch
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                width: 24
                height: 2.5
                radius: 1.25
                color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.16) : Qt.rgba(0, 0, 0, 0.35)
            }
        }
    }

    // Model title & OS subtitle
    Column {
        id: headerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 24
        anchors.rightMargin: 24
        y: 146
        spacing: 3
        z: 1

        Text {
            width: parent.width
            text: root.title
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            color: Theme.textPrimary
            font.family: 'SF Pro Display'
            font.pixelSize: 22
            font.weight: Font.Bold
            renderType: Text.NativeRendering
        }

        Text {
            width: parent.width
            visible: root.subtitle !== ''
            text: root.subtitle
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            color: Theme.textSecondary
            font.family: 'SF Pro Text'
            font.pixelSize: 12
            font.weight: Font.Normal
            renderType: Text.NativeRendering
        }
    }

    // Hairline divider
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 28
        anchors.rightMargin: 28
        y: 204
        height: 1
        color: Theme.separator
        z: 1
    }

    // Clean tabular hardware specs
    Column {
        id: factColumn
        x: 24
        y: 220
        width: parent.width - 48
        spacing: 9
        z: 1

        Repeater {
            model: root.facts
            Item {
                id: factRow
                required property var modelData
                width: factColumn.width
                height: Math.max(label.implicitHeight, value.implicitHeight)

                Text {
                    id: label
                    objectName: 'about-fact-label'
                    x: 0
                    y: 0
                    width: 82
                    text: factRow.modelData.label
                    color: Theme.textSecondary
                    font.family: 'SF Pro Text'
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    horizontalAlignment: Text.AlignRight
                    renderType: Text.NativeRendering
                }

                Text {
                    id: value
                    objectName: 'about-fact-value'
                    x: 94
                    y: 0
                    width: parent.width - x
                    text: factRow.modelData.value || '—'
                    color: Theme.textPrimary
                    font.family: 'SF Pro Text'
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                    renderType: Text.NativeRendering
                }
            }
        }
    }

    // Liquid Glass "More Info…" pill button
    Rectangle {
        objectName: 'about-more'
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - height - 22
        width: 116
        height: 28
        radius: 14
        z: 1
        color: more.containsMouse
            ? (Theme.isLight ? Qt.rgba(0, 0, 0, 0.09) : Qt.rgba(1, 1, 1, 0.20))
            : (Theme.isLight ? Qt.rgba(0, 0, 0, 0.05) : Qt.rgba(1, 1, 1, 0.12))
        border.width: 1
        border.color: Theme.isLight ? Qt.rgba(0, 0, 0, 0.12) : Qt.rgba(1, 1, 1, 0.18)

        Text {
            anchors.centerIn: parent
            text: I18n.tr('More Info…')
            color: Theme.textPrimary
            font.family: 'SF Pro Text'
            font.pixelSize: 12
            font.weight: Font.Medium
            renderType: Text.NativeRendering
        }

        MouseArea {
            id: more
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.moreRequested()
        }
    }
}
