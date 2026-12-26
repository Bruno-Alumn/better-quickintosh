import "Library.js" as Library
import QtQuick.Controls.impl as Impl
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

    property var browser: null
    property alias offset: scrollArea.contentY
    function resetPosition() { scrollArea.positionViewAtBeginning() }
    function reveal(index) {
        const row = rowModel.findIndex(r => r.items.includes(filteredItems[index]))
        if (row >= 0) scrollArea.positionViewAtIndex(row,ListView.Contain)
    }
    signal itemClicked(var data)

    function scrollCategoryWheel(event){categoryStrip.scrollCategories(event)}
    property string activeCategory: ""
    property int padIndex: -1
    onFilteredItemsChanged: padIndex=-1
    onVisibleChanged: padIndex=-1
    function navigatePad(button) {
        if (browser) {
            if (button === 0) browser.activate(browser.current)
            else if (button === 9 || button === 10) {
                const choices = browser.filters
                const position = choices.findIndex(t => t.key === browser.filter)
                browser.filter = choices[(position+choices.length+(button===9?-1:1))%choices.length].key
            } else {
                const delta = ({11:-columns,12:columns,13:-1,14:1})[button]
                if (delta) browser.select(browser.explicitSelection ? browser.win.currentIdx + delta : 0)
            }
            return
        }
        if (button===9 || button===10) {
            let categories=[""].concat(availableCategories)
            activeCategory=categories[(categories.indexOf(activeCategory)+categories.length+(button===9?-1:1))%categories.length]
            return
        }
        if (!filteredItems.length) return
        if (button===0 && padIndex>=0) { activate(filteredItems[padIndex]); return }
        const delta=button===11?-columns:button===12?columns:button===13?-1:button===14?1:0
        if (!delta && button!==0) return
        padIndex=padIndex<0 ? 0 : Math.max(0,Math.min(filteredItems.length-1,padIndex+delta))
        let row=rowModel.findIndex(r=>r.items.includes(filteredItems[padIndex]))
        if (row>=0) scrollArea.positionViewAtIndex(row,ListView.Contain)
    }


    onModeChanged: root.activeCategory = ""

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
        if (browser) { browser.activate(data); return }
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
        width:  pillLabel.implicitWidth + 20
        height: 28
        radius: 14
        color:  pill.active ? "#40ffffff" : "#18ffffff"
        Behavior on color { ColorAnimation { duration:RenderPolicy.ShellMotion.duration(120) } }
        Text {
            id: pillLabel
            anchors.centerIn: parent
            text: I18n.tr(pill.label)
            color: Theme.textPrimary
            font.family: root.fontFamilyMedium
            font.weight: Font.Medium
            font.pixelSize: 12
            renderType: Text.NativeRendering
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onWheel:event=>root.scrollCategoryWheel(event);onClicked: pill.clicked() }
    }

    readonly property int columns: Math.max(1, Math.floor((root.width + 10) / 88))
    readonly property var rowModel: {
        var groups = root.sectioned
            ? [{title: I18n.tr("Suggestions"), items: root.filteredItems.slice(0, root.suggestionsCount)},
               {title: I18n.tr("Récents"), items: root.filteredItems.slice(root.suggestionsCount)}]
            : [{title: I18n.tr(""), items: root.filteredItems}]
        var rows = []
        for (var g = 0; g < groups.length; g++) {
            if (groups[g].items.length === 0) continue
            if (groups[g].title !== "") rows.push({title: groups[g].title, items: []})
            for (var i = 0; i < groups[g].items.length; i += root.columns)
                rows.push({title: I18n.tr(""), items: groups[g].items.slice(i, i + root.columns)})
        }
        return rows
    }

    component Tile: Item {
                                    id: tile

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 14
                                        color: "transparent"
                                        border.color: AppearanceState.wallpaperAccent
                                        border.width: 3
                                        visible: root.browser ? root.browser.explicitSelection && root.browser.current === tile.modelData :
                                            root.padIndex>=0 && root.filteredItems[root.padIndex]===tile.modelData
                                    }
                                    required property var modelData
                                    width: 78; height: 90

                                    Rectangle {
                                        id: iconBg
                                        anchors.top:              parent.top
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 56; height: 56
                                        color: "transparent"

                                        Image {
                                            id: ico
                                            visible: root.mode !== "actions"
                                            layer.enabled:false
                                            layer.effect:MultiEffect{saturation:0;colorization:1;colorizationColor:AppearanceState.iconColor}
                                            anchors.fill:    parent
                                            property bool directLoadFailed: false
                                            onStatusChanged: if (status === Image.Error) directLoadFailed = true
                                            source: {
                                                if (tile.modelData.isImage && !directLoadFailed) return QuickLookState.urlFor(tile.modelData.path)
                                                if (tile.modelData.isWallpaper && !directLoadFailed) return QuickLookState.urlFor(tile.modelData.thumb || tile.modelData.path)
                                                if (tile.modelData.clipImage && !directLoadFailed) return QuickLookState.urlFor(tile.modelData.clipImage)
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


                                        Impl.IconImage {
                                            anchors.centerIn: parent; width: 38; height: 38
                                            visible: !ico.visible || ico.status === Image.Error
                                            readonly property bool appsGlyph: Library.symbol(tile.modelData) === "apps"
                                            source: !visible ? "" : appsGlyph && LayeredIcons.customApps ? LayeredIcons.appsSymbol : "icons/"+Library.symbol(tile.modelData)+".png"
                                            color: Library.symbolTint(Theme.textPrimary, appsGlyph, LayeredIcons.customApps); mipmap: true
                                        }
                                        Impl.IconImage {
                                            visible: root.mode === "apps" && !!root.browser?.favorites.includes(tile.modelData.id)
                                            anchors.right: parent.right; anchors.bottom: parent.bottom
                                            width: 15; height: 15; source: "icons/star.png"
                                            color: Theme.textPrimary; mipmap: true
                                        }
                                    }

                                    Text {
                                        anchors.top:        iconBg.bottom
                                        anchors.topMargin:  6
                                        anchors.left:       parent.left
                                        anchors.right:      parent.right
                                        horizontalAlignment: Text.AlignHCenter
                                        textFormat: Text.PlainText
                                        text: tile.modelData.name || tile.modelData.title || ""
                                        color: Theme.textPrimary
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
                                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                                        onClicked: event => {
                                            if (event.button === Qt.RightButton) root.browser?.context(this,event.x,event.y,tile.modelData)
                                            else root.activate(tile.modelData)
                                        }
                                    }
                                
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 12

        Flickable {
            id:categoryStrip
            visible: !root.browser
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
            Layout.preferredHeight: 28
            contentWidth: pillRow.implicitWidth
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Row {
                id: pillRow
                spacing: 6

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
                required property var modelData
                width: scrollArea.width
                height: modelData.title !== "" ? 28 : 100
                Text {
                    visible: parent.modelData.title !== ""
                    text: parent.modelData.title
                    color: Theme.textPrimary
                    opacity: 0.55
                    font.family: root.fontFamilyMedium
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    renderType: Text.NativeRendering
                }
                Row {
                    spacing: 10
                    Repeater {
                        model: parent.parent.modelData.items
                        delegate: Tile {}
                    }
                }
            }
        }
    }
}
