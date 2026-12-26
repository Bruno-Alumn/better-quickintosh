import Quickshell
import QtQuick
import qs.services

Item {
    id: root

    property bool shown: true
    // Prepare replicas only for a backdrop that has actually needed them.
    // Once prepared, retain them: reopening must not rebuild the scene.
    property bool snapshotRetained:false
    function syncSnapshotLease(){if(root.shown)root.snapshotRetained=true}
    onShownChanged:syncSnapshotLease()
    property bool widgetsShown: true
    property bool widgetsPrepared:false
    onWidgetsShownChanged:if(widgetsShown)widgetsPrepared=true
    Component.onCompleted:{if(widgetsShown)widgetsPrepared=true;syncSnapshotLease()}

    visible: root.shown

    Item {
        visible: root.widgetsShown
        x: WidgetState.desktopOffsetX
        y: WidgetState.desktopOffsetY

        Repeater {
            model:ScriptModel{values:root.snapshotRetained && root.widgetsPrepared && WidgetState.showDesktopWidgets ? WidgetState.desktop:[];objectProp:"id"}

            delegate: Loader {
                id: wl
                required property var modelData
                readonly property var spec: WidgetState.entryOf("desktop", wl.modelData.id) || wl.modelData

                readonly property var dims: WidgetState.desktopSize(wl.spec)
                width: dims.w
                height: dims.h
                x: WidgetState.widgetX(wl.spec.x, width)
                y: WidgetState.widgetY(wl.spec.y, dims.h)
                Component.onCompleted: wl.setSource(Qt.resolvedUrl("../../ui/widgets/WidgetSnapshot.qml"), { widgetData: wl.spec })
                onLoaded: wl.item.widgetData = Qt.binding(function() { return wl.spec })
            }
        }
    }

    Repeater {
        model:ScriptModel{values:root.snapshotRetained && WidgetState.showDesktopIcons ? DesktopFiles.layout.filter(cell=>
            cell.x+Math.max(cell.w,WidgetState.iconSize)+16>=0 && cell.y+Math.max(cell.h,WidgetState.iconSize)+16>=0
            && cell.x-16<=root.width && cell.y-16<=root.height):[];objectProp:"path"}

        delegate: Item {
            id: cell
            required property var modelData

            x: cell.modelData.x
            y: cell.modelData.y
            width: cell.modelData.w
            height: cell.modelData.h

            Image {
                id: glyph
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 8
                width:WidgetState.iconSize
                height:width
                source: !cell.modelData.isDir && DesktopFiles.isImage(cell.modelData.name)
                    ? QuickLookState.urlFor(cell.modelData.path)
                    : DesktopFiles.iconPathFor(cell.modelData.name, cell.modelData.isDir)
                sourceSize:Qt.size(width*2,height*2)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: true
            }

            Text {
                anchors.top: glyph.bottom
                anchors.topMargin: 4
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 4
                anchors.rightMargin: 4
                horizontalAlignment: Text.AlignHCenter
                text: DesktopFiles.labelFor(cell.modelData.name)
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: "#ffffff"
                style: Text.Outline
                styleColor: Qt.rgba(0, 0, 0, 0.55)
                font.pixelSize: 12
                font.family: "SF Pro Text"
                renderType: Text.NativeRendering
            }
        }
    }
}
