import qs.services as RenderPolicy
import QtQuick.Effects
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services

Item {
    id: root

    required property var    items
    required property var    categoryOrder
    property bool             sectioned: false
    property int              suggestionsCount: 6
    required property string  fontFamily
    required property string  fontFamilyMedium
    required property string  mode

    signal itemClicked(var data)

    function scrollCategoryWheel(event){categoryStrip.scrollCategories(event)}
    property string activeCategory: ""

    onModeChanged: root.activeCategory = ""

    // Keyboard selection, as an index into filteredItems. -1: nothing selected.
    property int currentIdx: -1
    onFilteredItemsChanged: root.currentIdx = -1
    onVisibleChanged: root.currentIdx = -1

    function moveSelection(dx, dy) {
        if (root.filteredItems.length === 0) return
        var rows = root.rowModel
        var at = -1
        for (var i = 0; i < rows.length; i++) {
            var count = rows[i].items.length
            if (count > 0 && root.currentIdx >= rows[i].start && root.currentIdx < rows[i].start + count) { at = i; break }
        }
        var next = 0
        if (at >= 0 && dx !== 0) {
            next = Math.max(0, Math.min(root.filteredItems.length - 1, root.currentIdx + dx))
        } else if (at >= 0) {
            // Skip section titles; keep the column where the target row is long enough.
            var target = at + dy
            while (target >= 0 && target < rows.length && rows[target].items.length === 0) target += dy
            if (target < 0 || target >= rows.length) return
            next = rows[target].start + Math.min(root.currentIdx - rows[at].start, rows[target].items.length - 1)
        }
        root.currentIdx = next
        for (var r = 0; r < rows.length; r++) {
            if (rows[r].items.length > 0 && next >= rows[r].start && next < rows[r].start + rows[r].items.length) {
                scrollArea.positionViewAtIndex(r, ListView.Contain)
                break
            }
        }
    }

    function activateCurrent() {
        var item = root.filteredItems[root.currentIdx]
        if (item) root.activate(item)
    }

    readonly property var availableCategories: {
        var out = []
        for (var i = 0; i < root.categoryOrder.length; i++) {
            var c = root.categoryOrder[i]
            for (var j = 0; j < root.items.length; j++) {
                if (root.items[j]._category === c) { out.push(c); break }
            }
        }
        return out
    }

    readonly property var filteredItems: root.activeCategory === ""
        ? root.items
        : root.items.filter(function(i) { return i._category === root.activeCategory })

    function activate(data) {
        if (root.mode === "apps") {
            if (typeof data.execute === "function") data.execute()
        } else if (root.mode === "files") {
            Quickshell.execDetached(["xdg-open", data.path])
        }
        root.itemClicked(data)
    }

    component Pill: Rectangle {
        id: pill
        required property string label
        required property bool   active
        signal clicked()
        width:  pillLabel.implicitWidth + 16
        height: 24
        radius: 12
        color:  pill.active ? Theme.pick("#24000000", "#40ffffff") : Theme.pick("#0f000000", "#18ffffff")
        Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(120) } }
        Text {
            id: pillLabel
            anchors.centerIn: parent
            text: I18n.tr(pill.label)
            color: Theme.ink(parent, false)
            font.family: root.fontFamilyMedium
            font.weight: Font.Medium
            font.pixelSize: 11
            renderType: Text.NativeRendering
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onWheel:event=>root.scrollCategoryWheel(event);onClicked: pill.clicked() }
    }

    readonly property int columns: Math.max(1, Math.floor((root.width + 2) / 88))
    readonly property var rowModel: {
        var groups = root.sectioned
            ? [{title: I18n.tr("Suggestions"), items: root.filteredItems.slice(0, root.suggestionsCount)},
               {title: I18n.tr("Récents"), items: root.filteredItems.slice(root.suggestionsCount)}]
            : [{title: I18n.tr(""), items: root.filteredItems}]
        var rows = []
        var start = 0
        for (var g = 0; g < groups.length; g++) {
            if (groups[g].items.length === 0) continue
            if (groups[g].title !== "") rows.push({title: groups[g].title, items: [], start: start})
            for (var i = 0; i < groups[g].items.length; i += root.columns)
                rows.push({title: I18n.tr(""), items: groups[g].items.slice(i, i + root.columns), start: start + i})
            start += groups[g].items.length
        }
        return rows
    }

    component Tile: Item {
                                    id: tile
                                    required property var modelData
                                    property int flatIndex: -1
                                    width: 78; height: 90

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: -4
                                        radius: 14
                                        visible: tile.flatIndex >= 0 && tile.flatIndex === root.currentIdx
                                        color: Theme.pick("#1f000000", "#38ffffff")
                                    }

                                    Rectangle {
                                        id: iconBg
                                        anchors.top:              parent.top
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 56; height: 56
                                        color: "transparent"

                                        Image {
                                            id: ico
                                            layer.enabled:false
                                            layer.effect:MultiEffect{saturation:0;colorization:1;colorizationColor:AppearanceState.iconColor}
                                            anchors.fill:    parent
                                            property bool directLoadFailed: false
                                            onStatusChanged: if (status === Image.Error) directLoadFailed = true
                                            source: {
                                                if (tile.modelData.isImage && !directLoadFailed) return "file://" + tile.modelData.path
                                                if (tile.modelData.isWallpaper && !directLoadFailed) return "file://" + (tile.modelData.thumb ? tile.modelData.thumb : tile.modelData.path)
                                                if (tile.modelData.clipImage && !directLoadFailed) return "file://" + tile.modelData.clipImage
                                                return root.mode === "apps" ? IconResolver.forApp(tile.modelData) : IconResolver.byName(tile.modelData.icon || "image-x-generic")
                                            }
                                            fillMode: (tile.modelData.isImage || tile.modelData.isWallpaper || tile.modelData.clipImage) ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                                            asynchronous: true
                                            sourceSize.width:  112
                                            sourceSize.height: 112
                                            smooth:   true
                                            mipmap:   true
                                        }

                                        Loader {
                                            anchors.fill: parent
                                            active: root.visible && tile.modelData.isVideo === true
                                            source: "../../../../components/VideoFrame.qml"
                                            onLoaded: item.source = tile.modelData.path
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            visible: ico.status !== Image.Ready
                                            text:    (tile.modelData.name || tile.modelData.title || "?")[0].toUpperCase()
                                            color: Theme.ink(parent, false)
                                            font.pixelSize: 20
                                            font.weight:    Font.Bold
                                            renderType:     Text.NativeRendering
                                        }
                                    }

                                    Text {
                                        anchors.top:        iconBg.bottom
                                        anchors.topMargin:  6
                                        anchors.left:       parent.left
                                        anchors.right:      parent.right
                                        horizontalAlignment: Text.AlignHCenter
                                        text:           tile.modelData.name || tile.modelData.title || ""
                                        color: Theme.ink(parent, false)
                                        font.family:    root.fontFamily
                                        font.pixelSize: 11
                                        wrapMode:       Text.WordWrap
                                        maximumLineCount: 2
                                        elide:          Text.ElideRight
                                        renderType:     Text.NativeRendering
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape:  Qt.PointingHandCursor
                                        onClicked:    root.activate(tile.modelData)
                                    }
                                
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 10

        Flickable {
            id:categoryStrip
            objectName:'launchpad-category-strip'
            flickableDirection:Flickable.HorizontalFlick
            onDraggingChanged:if(dragging)categoryWheel.stop()
            onContentWidthChanged:{if(categoryWheel)categoryWheel.stop();contentX=Math.max(0,Math.min(contentX,Math.max(0,contentWidth-width)))}
            onWidthChanged:{if(categoryWheel)categoryWheel.stop();contentX=Math.max(0,Math.min(contentX,Math.max(0,contentWidth-width)))}
            NumberAnimation{id:categoryWheel;target:categoryStrip;property:'contentX';duration:SettingsPreferences.accessibility.reduceMotion ? 0:110;easing.type:Easing.OutCubic}
            function scrollCategories(event){
                    if(categoryStrip.contentWidth<=categoryStrip.width){event.accepted=false;return}
                    categoryStrip.cancelFlick()
                    const pixels=event.pixelDelta.x || event.pixelDelta.y
                    const delta=pixels || (event.angleDelta.x || event.angleDelta.y)*.4
                    const start=categoryWheel.running ? categoryWheel.to:categoryStrip.contentX
                    const destination=Math.max(0,Math.min(categoryStrip.contentWidth-categoryStrip.width,start-delta))
                    categoryWheel.stop()
                    if(pixels || SettingsPreferences.accessibility.reduceMotion)categoryStrip.contentX=destination
                    else{categoryWheel.from=categoryStrip.contentX;categoryWheel.to=destination;categoryWheel.start()}
                    event.accepted=true
            }
            WheelHandler{parent:categoryStrip;target:null;orientation:Qt.Vertical;acceptedDevices:PointerDevice.Mouse | PointerDevice.TouchPad;onWheel:event=>categoryStrip.scrollCategories(event)}
            WheelHandler{parent:categoryStrip;target:null;orientation:Qt.Horizontal;acceptedDevices:PointerDevice.Mouse | PointerDevice.TouchPad;onWheel:event=>categoryStrip.scrollCategories(event)}
            contentHeight:height
            Layout.fillWidth: true
            Layout.preferredHeight: 24
            contentWidth: pillRow.implicitWidth
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Row {
                id: pillRow
                spacing: 5

                Pill { label: I18n.tr("Tout"); active: root.activeCategory === ""; onClicked: root.activeCategory = "" }

                Repeater {
                    model: root.availableCategories
                    delegate: Pill {
                        required property string modelData
                        label:  modelData
                        active: root.activeCategory === modelData
                        onClicked: root.activeCategory = modelData
                    }
                }
            }
        }

        ListView {
            id: scrollArea
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            reuseItems: true
            // Prepare two viewports asynchronously instead of constructing
            // whole rows of icons on the first wheel event that exposes them.
            cacheBuffer: Math.max(200, height * 2)
            pixelAligned: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.rowModel
            delegate: Item {
                id: gridRow
                required property var modelData
                width: scrollArea.width
                height: modelData.title !== "" ? 28 : 100
                Text {
                    visible: parent.modelData.title !== ""
                    text: parent.modelData.title
                    color: Theme.ink(parent, false)
                    opacity: 0.55
                    font.family: root.fontFamilyMedium
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    renderType: Text.NativeRendering
                }
                Row {
                    // Room for the selection, which extends 4 px past its tile.
                    x: 4; y: 4
                    spacing: 10
                    Repeater {
                        model: parent.parent.modelData.items
                        delegate: Tile {
                            required property int index
                            flatIndex: gridRow.modelData.start + index
                        }
                    }
                }
            }
        }
    }
}
