import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import qs.services

CaptureGlass {
    id: root
    property string title: I18n.tr("")
    property string result: ""
    property var colors: []
    property int copiedIndex: -1
    property bool copiedAll: false
    readonly property bool isPalette: title === "Color palette"
    readonly property bool isText: title === "Text Capture"
    property bool markdown:false
    property int historyIndex:0
    readonly property string current: isText && historyIndex>0 ? (CaptureState.textHistory[historyIndex] || result) : result
    readonly property string formatted: isText && markdown ? current.split('\n').map(line=>{
        const clean=line.trim()
        if (/^[•●▪]\s+/.test(clean))return clean.replace(/^[•●▪]\s+/,'- ')
        if (/^[A-Z][A-Z 0-9]{3,58}$/.test(clean))return '## '+clean
        return line
    }).join('\n') : current
    onVisibleChanged: if(visible){historyIndex=0;markdown=false;copiedAll=false}
    onFormattedChanged: copiedAll=false
    signal copyRequested(string value)
    signal dismissed()
    width: isPalette ? 488 : 440
    height: content.implicitHeight + 40
    radius: 22
    onResultChanged: { copiedIndex = -1; copiedAll = false }
    MouseArea { anchors.fill: parent }
    ColumnLayout {
        id: content
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 20 }
        spacing: 16
        Item {
            Layout.fillWidth: true; Layout.preferredHeight: 48
            Text { anchors.left: parent.left; anchors.top: parent.top; text: I18n.tr(root.title); color: "white"; font.pixelSize: 20; font.weight: Font.DemiBold }
            Text {
                anchors.left: parent.left; anchors.bottom: parent.bottom; width: parent.width - 42
                text: root.isPalette ? I18n.tr("Click a color to copy its HEX value") : I18n.tr("Select the text or copy the result below")
                color: "#c7cbd5"; font.pixelSize: 12; elide: Text.ElideRight
            }
            Rectangle {
                anchors.right: parent.right; anchors.top: parent.top
                width: 30; height: 30; radius: 15
                color: closeHover.containsMouse ? "#40ffffff" : "#18ffffff"
                Text { anchors.centerIn: parent; text: I18n.tr("×"); color: "white"; font.pixelSize: 20 }
                MouseArea { id: closeHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.dismissed() }
            }
        }
        GridLayout {
            visible: root.isPalette
            Layout.fillWidth: true
            columns: 4; rowSpacing: 10; columnSpacing: 10
            Repeater {
                model: root.isPalette ? root.colors : []
                Rectangle {
                    required property string modelData
                    required property int index
                    Layout.fillWidth: true; Layout.preferredHeight: 96
                    radius: 12; color: swatchMouse.containsMouse ? "#30ffffff" : "#14000000"
                    border.width: root.copiedIndex === index ? 2 : 1
                    border.color: root.copiedIndex === index ? Theme.accent : "#24ffffff"
                    Rectangle { x: 7; y: 7; width: parent.width - 14; height: 56; radius: 8; color: parent.modelData }
                    Text {
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 12 }
                        text: root.copiedIndex === parent.index ? I18n.tr("Copied ✓") : parent.modelData
                        color: "white"; font.family: "monospace"; font.pixelSize: 12
                    }
                    MouseArea {
                        id: swatchMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: { root.copyRequested(parent.modelData); root.copiedIndex = parent.index }
                    }
                }
            }
        }
        RowLayout {
            visible:root.isText
            Layout.fillWidth:true
            Repeater {
                model:[I18n.tr('Plain'),I18n.tr('Markdown')]
                Rectangle {
                    required property string modelData
                    required property int index
                    radius:14;implicitWidth:modeLabel.implicitWidth+24;implicitHeight:28
                    color:root.markdown===(index===1) ? '#007aff':modeHover.containsMouse ? '#35ffffff':'#20ffffff'
                    Text {id:modeLabel;anchors.centerIn:parent;text:parent.modelData;color:'white';font.pixelSize:12}
                    MouseArea {id:modeHover;anchors.fill:parent;hoverEnabled:true;onClicked:root.markdown=parent.index===1}
                }
            }
            Item { Layout.fillWidth:true }
            ComboBox {
                visible:CaptureState.textHistory.length>1 && CaptureState.textHistory[0]===root.result
                Layout.preferredWidth:155
                model:CaptureState.textHistory.map((v,i)=>i===0 ? I18n.tr('Latest'):v.slice(0,22).replace(/\s+/g,' '))
                currentIndex:root.historyIndex
                onActivated:i=>root.historyIndex=i
            }
        }
        ScrollView {
            visible: !root.isPalette
            Layout.fillWidth: true; Layout.preferredHeight: Math.min(180, textResult.implicitHeight + 12)
            TextArea {
                id: textResult; text: root.formatted; readOnly: true; selectByMouse: true
                color: "white"; font.pixelSize: 14; font.family: "monospace"
                textFormat: TextEdit.PlainText; wrapMode: TextEdit.Wrap
                background: Rectangle { color: "#22000000"; radius: 10 }
            }
        }
        Rectangle {
            Layout.fillWidth: true; Layout.preferredHeight: 40
            radius: 12; color: allMouse.containsMouse ? Theme.accent : Theme.accent
            Text {
                anchors.centerIn: parent
                text: root.copiedAll ? I18n.tr("Copied ✓") : root.isPalette ? I18n.tr("Copy entire palette") : I18n.tr("Copy result")
                color: "white"; font.pixelSize: 13; font.weight: Font.DemiBold
            }
            MouseArea { id: allMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.copyRequested(root.formatted); root.copiedAll = true } }
        }
    }
}
