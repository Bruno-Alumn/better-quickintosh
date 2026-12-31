import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Controls.impl as Impl
import QtQuick.Effects
import Quickshell
import qs.components
import qs.services
import "SpotlightQuery.js" as Query
import "SpotlightRank.js" as Rank

FocusScope {
    id: panel
    required property var store
    signal dismiss()
    signal category(string name)
    property string selectedId: ""
    readonly property color accent: AppearanceState.wallpaperAccent
    readonly property color ink: Theme.textPrimary
    readonly property color secondary: Qt.alpha(Theme.textPrimary,.68)
    readonly property color accentInk: {
        const c = accent
        return .2126 * linear(c.r) + .7152 * linear(c.g) + .0722 * linear(c.b) > .179 ? "black" : "white"
    }
    readonly property var rows: {
        const query = field.text.trim()
        if (!query) return store.entries
        return store.entries.filter(row => Rank.has([title(row), kind(row), row.domain, row.sourceApp].join(" "), query))
    }
    readonly property int selection: selectedId ? rows.findIndex(row => row.id === selectedId) : -1
    readonly property var current: selection < 0 ? null : rows[selection]
    readonly property bool previewing: !!current && !field.inputMethodComposing
    readonly property int rowHeight: 42
    readonly property int headerHeight: 60
    implicitHeight: headerHeight + 7 + (rows.length ? Math.min(7, rows.length) * rowHeight + 5 : 48)

    function linear(c) { return c <= .04045 ? c/12.92 : Math.pow((c+.055)/1.055, 2.4) }
    function kind(row) {
        if (row.type === "url") return "URL"
        if (row.type === "image") return I18n.tr("Image")
        return row.type === "file" ? I18n.tr("File") : I18n.tr("Text")
    }
    function title(row) { return row.preview || (row.type === "image" ? I18n.tr("Image copied") : kind(row)) }
    function details(row) {
        return kind(row) + (row.domain ? " · " + row.domain : "") + " · " +
            I18n.tr("Copied", "clipboard") + ": " + I18n.date(row.copied, ShellConfig.timeFormat)
    }
    function badge(source) {
        if (!source) return ""
        const app = AppRegistry.lookup(source)
        const name = app?.desktopId || app?.id || source
        const override = LayeredIcons.customIcon(name)
        if (override) return override
        const path = LayeredIcons.lookup(Theme.isLight ? "light" : "dark", app?.icon || source, name)
        return path && path.endsWith(".png") ? "file://" + path : ""
    }
    function begin() {
        field.clear()
        selectedId = ""
        list.positionViewAtBeginning()
        focusSearch()
        store.refresh()
    }
    function focusSearch() { field.forceActiveFocus() }
    function select(index) {
        if (!rows.length) return
        const i = Math.max(0, Math.min(rows.length - 1, index))
        selectedId = rows[i].id
        list.positionViewAtIndex(i, ListView.Contain)
        focusSearch()
    }
    function request(action) {
        if (action === "clear") {
            confirm.parent = panel.Overlay.overlay
            confirm.open()
        }
        else if (current) store.run(action, current.id)
    }
    onRowsChanged: {
        if (selectedId && !rows.some(row => row.id === selectedId)) {
            itemMenu.close()
            selectedId = ""
        }
    }
    onVisibleChanged: if (!visible) {
        itemMenu.close()
        moreMenu.close()
        confirm.close()
        field.clear()
        selectedId = ""
    }
    Keys.onEscapePressed: panel.dismiss()
    component SymbolImage: Impl.IconImage {
        required property color tint
        mipmap: true
        fillMode: Image.PreserveAspectFit
        color: tint
    }
    SymbolImage {
        objectName: "clipboard-symbol"
        x: 17; y: 19; width: 26; height: 26
        source: "icons/files.png"
        tint: panel.ink
        opacity: .78
    }
    TextField {
        id: field
        objectName: "clipboard-field"
        x: 52; y: 4; width: panel.width - 104; height: panel.headerHeight - 4
        padding: 0
        background: null
        focus: true
        selectByMouse: true
        font.family: "SF Pro Text"
        font.pixelSize: 26
        font.weight: Font.Medium
        placeholderText: I18n.tr("Clipboard", "clipboard")
        placeholderTextColor: panel.previewing ? "transparent" : Qt.alpha(panel.ink, .5)
        color: panel.previewing ? "transparent" : panel.ink
        selectionColor: panel.previewing ? "transparent" : panel.accent
        selectedTextColor: panel.previewing ? "transparent" : panel.accentInk
        cursorVisible: activeFocus && !panel.previewing
        onTextEdited: { panel.selectedId = ""; list.positionViewAtBeginning() }
        TapHandler { onTapped: panel.selectedId = "" }
        SearchEditMenu { id: editorMenu; field: field; parent: Overlay.overlay }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onPressed: event => { panel.selectedId = ""; editorMenu.openAt(field, event.x, event.y) }
        }
        Keys.onPressed: event => {
            if (inputMethodComposing || preeditText.length) return
            if (Query.heldLetter(event)) { event.accepted = true; return }
            const key = event.key
            const ctrl = event.modifiers & Qt.ControlModifier
            if (key === Qt.Key_Escape) panel.dismiss()
            else if (ctrl && key >= Qt.Key_1 && key <= Qt.Key_4)
                panel.category(["applications", "files", "actions", "clipboard"][key-Qt.Key_1])
            else if (key === Qt.Key_Down || key === Qt.Key_Up)
                panel.select(panel.selection + (key === Qt.Key_Down ? 1 : -1))
            else if (key === Qt.Key_Enter || key === Qt.Key_Return) {
                if (!panel.current) panel.select(0)
                panel.request("paste")
            } else if (ctrl && key === Qt.Key_C && panel.current) panel.request("copy")
            else if (key === Qt.Key_Delete && panel.current) panel.request("remove")
            else if ((key === Qt.Key_Menu || (key === Qt.Key_F10 && event.modifiers & Qt.ShiftModifier)) && panel.current)
                itemMenu.showAt(panel, panel.width - itemMenu.width - 14, list.y + (panel.selection + .5) * panel.rowHeight - list.contentY)
            else {
                if (panel.current && (event.text || [Qt.Key_Left, Qt.Key_Right, Qt.Key_Backspace, Qt.Key_Home, Qt.Key_End].includes(key)))
                    panel.selectedId = ""
                return
            }
            event.accepted = true
        }
    }
    Rectangle {
        visible: panel.previewing
        x: field.x - 2; y: 14
        width: Math.min(field.width + 2, label.implicitWidth + 10)
        height: 36; radius: 9
        color: Theme.isLight ? Qt.alpha(Theme.card,.73) : Theme.controlTrack
        Text {
            id: label
            anchors.fill: parent
            anchors.leftMargin: 4; anchors.rightMargin: 4
            verticalAlignment: Text.AlignVCenter
            text: panel.current ? panel.title(panel.current) : ""
            textFormat: Text.PlainText
            font.family: field.font.family
            font.pixelSize: field.font.pixelSize
            font.letterSpacing: -0.4
            color: panel.ink
            elide: Text.ElideRight
        }
        TapHandler { onTapped: { panel.selectedId = ""; panel.focusSearch() } }
    }
    Button {
        id: more
        objectName: "clipboard-more"
        x: parent.width - 44; y: 16; width: 32; height: 32
        padding: 5
        Accessible.name: I18n.tr("More", "clipboard")
        background: Rectangle { radius: 16; color: more.hovered || more.visualFocus ? Qt.alpha(panel.ink, .09) : "transparent" }
        contentItem: SymbolImage { source: "icons/more.png"; tint: panel.ink; opacity: .78 }
        onClicked: moreMenu.showAt(more, width - moreMenu.width - 4, height)
    }
    Rectangle {
        x: 15; y: panel.headerHeight; width: parent.width - 30; height: 1
        color: Qt.alpha(panel.ink, .13)
    }
    Text {
        visible: !panel.rows.length
        x: 14; y: panel.headerHeight + 1; width: parent.width - 28; height: 46
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        color: panel.secondary
        font.family: "SF Pro Text"; font.pixelSize: 13
        text: !panel.store.options.enabled ? I18n.tr("Clipboard history is off")
            : panel.store.failed ? I18n.tr("Couldn't update clipboard history.")
            : field.text ? I18n.tr("No matching items") : I18n.tr("No clipboard items")
    }
    ListView {
        id: list
        objectName: "clipboard-history"
        x: 8; y: panel.headerHeight + 7; width: panel.width - 16; height: panel.height - y - 5
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: panel.rows
        // Keep row artwork and selection inside the bottom corners while scrolling.
        layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: roundedMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1
        }
        Item {
            id: roundedMask
            parent: panel
            width: list.width
            height: list.height
            visible: false
            layer.enabled: true
            Rectangle {
                width: parent.width
                height: parent.height
                bottomLeftRadius: 22
                bottomRightRadius: 22
            }
        }
        currentIndex: panel.selection
        delegate: Item {
            id: row
            required property int index
            required property var modelData
            readonly property bool chosen: panel.selectedId === modelData.id
            readonly property color foreground: chosen ? panel.accentInk : panel.ink
            readonly property string application: panel.badge(modelData.sourceApp)
            width: list.width; height: panel.rowHeight
            Accessible.role: Accessible.ListItem
            Accessible.name: panel.title(modelData) + ", " + panel.details(modelData)
            Accessible.selected: chosen
            Accessible.onPressAction: panel.select(index)
            Rectangle {
                anchors.fill: parent
                radius: 12
                color: row.chosen ? panel.accent : hit.containsMouse ? Qt.alpha(panel.ink, .07) : "transparent"
            }
            MouseArea {
                id: hit
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: event => {
                    panel.select(row.index)
                    if (event.button === Qt.RightButton) itemMenu.showAt(row, event.x, event.y)
                }
                onDoubleClicked: event => {
                    if (event.button === Qt.LeftButton) { panel.select(row.index); panel.request("paste") }
                }
            }
            Image {
                id: artwork
                x: 4; y: 6; width: 30; height: 30
                asynchronous: true
                sourceSize: Qt.size(84, 84)
                mipmap: true
                fillMode: Image.PreserveAspectFit
                source: row.modelData.image || (row.modelData.type === "url" ?
                    (row.application || "icons/globe.png") : row.modelData.type === "file" ?
                    (row.modelData.fileIcon === "image" ? "icons/picture.png" : row.modelData.fileIcon === "folder" ? "icons/folder.png" : "icons/page.png") : "icons/page.png")
            }
            Image {
                anchors.fill: artwork
                visible: artwork.status !== Image.Ready
                source: visible ? (row.modelData.image ? "icons/picture.png" : "icons/page.png") : ""
                fillMode: Image.PreserveAspectFit
                mipmap: true
            }
            Image {
                x: 23; y: 24; width: 14; height: 14
                source: row.modelData.type === "url" ? "" : row.application
                mipmap: true
                fillMode: Image.PreserveAspectFit
            }
            Text {
                x: 45; y: 5; width: parent.width - 82; height: 17
                verticalAlignment: Text.AlignVCenter
                text: panel.title(row.modelData)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: row.foreground
                font.family: "SF Pro Text"; font.pixelSize: 13; font.letterSpacing: -0.28
            }
            Text {
                x: 45; y: 22; width: parent.width - 82; height: 14
                text: panel.details(row.modelData)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: row.chosen ? Qt.alpha(panel.accentInk, .83) : panel.secondary
                font.family: "SF Pro Text"; font.pixelSize: 11
            }
            Button {
                id: copier
                x: parent.width - 32; y: 5; width: 32; height: 32
                padding: 6
                Accessible.name: I18n.tr("Copy") + " " + panel.title(row.modelData)
                background: Item {
                    Rectangle {
                        anchors.centerIn: parent
                        width: 26; height: 26; radius: 13
                        color: Qt.alpha(row.foreground, copier.hovered || copier.visualFocus ? .24 : Theme.isGlass ? .10 : .14)
                    }
                }
                contentItem: SymbolImage { source: "icons/copy.png"; tint: row.chosen ? row.foreground : Theme.textPrimary; opacity: copier.hovered || copier.visualFocus ? 1 : .78 }
                onClicked: panel.store.run("copy", row.modelData.id)
            }
        }
    }
    ClipboardMenu {
        id: itemMenu
        objectName: "clipboard-item-menu"
        globalMenu: false
        parent: Overlay.overlay
        accent: panel.accent; accentInk: panel.accentInk
        onChosen: action => panel.request(action)
        onClosed: if (panel.visible) panel.focusSearch()
    }
    ClipboardMenu {
        id: moreMenu
        objectName: "clipboard-more-menu"
        globalMenu: true
        parent: Overlay.overlay
        accent: panel.accent; accentInk: panel.accentInk
        onChosen: action => panel.request(action)
        onClosed: if (!confirm.visible && panel.visible) panel.focusSearch()
    }
    ClipboardClear {
        id: confirm
        objectName: "clipboard-confirmation"
        onConfirmed: panel.store.run("clear", "")
        onClosed: if (panel.visible) panel.focusSearch()
    }
}
