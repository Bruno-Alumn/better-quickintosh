import qs.startup as Startup
import qs as PadUI
import qs.services as PadServices
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components
import "DockMenuModel.js" as Model
import "../components/MenuKeys.js" as MenuKeys

// The menu of one Dock icon. Geometry comes from the resting Dock, because the
// magnified icons settle back while the menu is open.
Loader {
    id: menu
    required property var controller
    required property var surface
    readonly property var entry: controller.menuEntry
    active: controller.menuVisible && !!entry
    onActiveChanged: if (active) snapshot()

    property var items: []
    property var player: null
    function syncLiveApp() {
        if (!menu.active || !menu.entry || menu.entry.kind !== 'app' || menu.entry.window) return
        const live = menu.surface.entries.find(e => e.kind === 'app' && !e.window && e.key === menu.entry.key)
        if (!live) return
        const windows = Array.from(live.instances || [])
        menu.controller.menuInstances = windows
        const open = windows.some(w => Model.native(w) && !Model.hidden(w) && !Model.minimized(w))
        const next = !open && windows.some(Model.hidden) ? Model.item('show', 'Show') : Model.item('hide', 'Hide', {enabled: open})
        const idx = menu.items.findIndex(r => r && (r.id === 'hide' || r.id === 'show'))
        if (idx >= 0 && (menu.items[idx].id !== next.id || menu.items[idx].enabled !== next.enabled)) {
            const copy = menu.items.slice()
            copy[idx] = next
            menu.items = copy
        }
    }
    Connections {
        target: menu.controller
        enabled: menu.active && !!menu.entry && menu.entry.kind === 'app' && !menu.entry.window
        function onGroupedClientsChanged() { menu.syncLiveApp() }
    }
    function desktopEntry() {
        return Model.appKind(entry.key) === 'launchpad' ? null : surface.desktopOf(entry)
    }
    // Looked up by identity: a minimized window's own tile is not marked as pinned.
    function pin() { return controller.pinnedApps.find(p => controller.pinnedKey(p) === entry.key) || null }
    function playerFor(application) {
        const names = [entry.key, application?.id, application?.startupClass].filter(Boolean).map(v => String(v).toLowerCase())
        return MprisState.players.find(p => names.includes(String(p.desktopEntry || '').toLowerCase())
            || (!p.desktopEntry && String(p.identity || '').toLowerCase() === String(entry.name || '').toLowerCase())) || null
    }
    // Built once per opening: a title change must not move rows under the pointer.
    function snapshot() {
        if (entry.kind === 'separator') {
            items = Model.separatorMenu(surface.options)
            return
        }
        const mode = entry.kind === 'trash' ? 'trash' : entry.kind === 'file' ? 'file' : entry.window ? 'window' : 'app'
        const application = mode === 'app' ? desktopEntry() : null
        player = mode === 'app' ? playerFor(application) : null
        items = Model.build({
            mode: mode, key: entry.key, name: entry.name, pinned: !!pin(), recent: !!entry.recent,
            windows: Array.from(entry.instances || []), trashCount: surface.trashCount,
            assignment: SettingsPreferences.spaceAssignments[WorkspaceOverviewState.assignmentKey(application?.id || entry.key)],
            currentSpace: WorkspaceOverviewState.current?.id,
            autostart: !!pin()?.autostart,
            desktopId: application?.id || '', newWindow: /TerminalEmulator/.test(String(application?.categories || '')),
            actions: application ? Array.from(application.actions).map(a => ({id: a.id, name: a.name})) : [],
            player: player ? {playing: player.isPlaying, canToggle: player.canTogglePlaying, canNext: player.canGoNext, canPrevious: player.canGoPrevious} : null,
            settingsPages: SettingsCatalog.sidebar.map(p => ({id: p.id, title: p.title}))
        })
    }
    function perform(row) {
        const target = entry, application = target.kind === 'app' ? desktopEntry() : null, media = player
        controller.closeContextMenu()
        const value = row.value, windows = Array.from(controller.menuInstances || target.instances || [])
        if (['launch', 'action', 'finder', 'calculator', 'ardia'].includes(row.id)) surface.expectWindow(target)
        switch (row.id) {
        case 'toggle-hiding': surface.options.hoverToReveal = !surface.options.hoverToReveal; break
        case 'toggle-magnification': surface.options.magnificationEnabled = !surface.options.magnificationEnabled; break
        case 'dock-position': surface.options.position = value; break
        case 'minimize-effect': surface.options.minimizeEffect = value; break
        case 'window': { // To the front, whatever a click on the icon does.
            const chosen = windows.find(w => w.address === value)
            if (chosen) controller.showWindow(chosen, windows)
            break
        }
        case 'open': surface.activate(target, 0, null); break
        case 'launch': surface.launchApplication(target); break
        case 'action': {
            const action = application ? Array.from(application.actions).find(a => a.id === value) : null
            if (action) action.execute()
            break
        }
        case 'finder': {
            const places = {home: Quickshell.env('HOME'), desktop: DesktopFiles.dir, network: 'network:///'}
            const names = {documents: 'DOCUMENTS', downloads: 'DOWNLOAD'}
            if (names[value]) Quickshell.execDetached(['sh', '-c', 'exec rice-file-manager "$(xdg-user-dir "$1")"', '_', names[value]])
            else Quickshell.execDetached(['rice-file-manager'].concat(places[value] ? [places[value]] : []))
            break
        }
        case 'settings': SettingsLauncher.open(value); break
        case 'calculator': Quickshell.execDetached(['quickintosh-calculator', value]); break
        case 'ardia': Quickshell.execDetached([Quickshell.env('QUICKINTOSH_ARDIA_CLI') || Quickshell.env('HOME') + '/.local/bin/ardia', 'run', value]); break
        case 'player':
            if (!media) break
            if (value === 'toggle') media.togglePlaying()
            else if (value === 'next') media.next()
            else media.previous()
            break
        case 'keep': controller.toggleKeepInDock(); break
        case 'login': controller.toggleAutostart(); break
        case 'reveal': Quickshell.execDetached(['sh', '-c', 'IFS=:; for d in "${XDG_DATA_HOME:-$HOME/.local/share}" $XDG_DATA_DIRS; do f="$d/applications/$1.desktop"; [ -e "$f" ] && exec quickintosh-finder --select "$f"; done', '_', value]); break
        case 'assign':
            if (value === 'all') controller.assignAllDesktops()
            else controller.assignThisDesktop()
            WorkspaceOverviewState.assign(application?.id || target.key, value, windows)
            break
        case 'forget': surface.removeRecent(target.key, target.name, false); break
        case 'block': surface.removeRecent(target.key, target.name, true); break
        case 'overview': {
            // The overview has no place for minimized and hidden windows.
            const open = windows.filter(w => Model.native(w) && !Model.minimized(w) && !Model.hidden(w))
            if (open.length) WorkspaceOverviewState.openApp(open.map(w => w.address))
            else if (windows.length) surface.bring(Object.assign({}, target, {instances: windows}))
            break
        }
        case 'hide': controller.hideWindows(); break
        case 'show': controller.unhideWindows(); break
        case 'quit': controller.quitWindows(); break
        case 'trash-open': Quickshell.execDetached(['quickintosh-finder', 'trash:///']); break
        case 'trash-remove': ShellConfig.options.dockAppearance.showTrash = false; break
        case 'trash-empty': controller.emptyTrash(); break
        case 'file-open': surface.activate(target, 0, null); break
        case 'file-reveal': Quickshell.execDetached(['quickintosh-finder', '--select', target.path]); break
        case 'file-copy': Quickshell.execDetached(['wl-copy', target.path]); break
        case 'file-remove': controller.unpinFile(target.path); break
        }
    }

    sourceComponent: PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

        id: win
        screen: menu.surface.menuScreen
        anchors { left: true; right: true; top: true; bottom: true }
        exclusionMode: ExclusionMode.Ignore
        color: 'transparent'
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: 'quickshell:dockmenu'
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        property var openRow: null
        property var openItem: null
        function expand(row, entry) { openRow = row; openItem = entry; if (!entry) inside = false }
        // The keys go to the submenu once Right went into it or the pointer is there.
        property bool inside: false
        readonly property MenuPointer pointer: MenuPointer {}
        readonly property var keyPanel: sub.visible && (inside || sub.hoveredRow) ? sub : main
        function step(by) {
            pointer.byKeys = true
            if (keyPanel === main && openItem) { main.hoveredRow = main.selectedRow; expand(null, null) }
            keyPanel.step(by)
        }
        function enter() {
            const row = keyPanel.selectedRow
            if (!row) return
            pointer.byKeys = true
            row.padActivate()
            if (!row.expandable) return
            inside = true
            sub.hoveredRow = null
            Qt.callLater(sub.step, 1)
        }
        function leave() {
            if (keyPanel !== sub) return
            const row = openRow
            expand(null, null)
            main.hoveredRow = row
        }

        BackgroundEffect.blurRegion: Region {
            Region { item: MenuBarMetrics.blurMenus ? main : null; radius: 12 }
            Region { item: MenuBarMetrics.blurMenus ? main.frame.tipBase : null }
            Region { item: MenuBarMetrics.blurMenus ? main.frame.tipEnd : null }
            Region { item: MenuBarMetrics.blurMenus && sub.visible ? sub : null; radius: 12 }
        }
        Shortcut { sequence: 'Escape'; onActivated: menu.controller.closeContextMenu() }
        Shortcut { sequence: 'Down'; onActivated: win.step(1) }
        Shortcut { sequence: 'Up'; onActivated: win.step(-1) }
        Shortcut { sequences: ['Return', 'Enter', 'Space']; onActivated: win.enter() }
        Shortcut { sequence: 'Right'; onActivated: if (win.keyPanel.selectedRow?.expandable) win.enter() }
        Shortcut { sequence: 'Left'; onActivated: win.leave() }
        // A full click: the release that follows the opening press must not close it.
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: menu.controller.closeContextMenu() }

        component Panel: Item {
            id: panel
            property var rows: []
            property bool nested: false
            property var hoveredRow: null
            readonly property var selectedRow: hoveredRow || (nested ? null : win.openRow)
            property alias frame: background
            signal picked(var entry)
            function step(by) {
                const from = selectedRow ? selectedRow.index : -1
                const next = MenuKeys.step(list.count, from, by, i => !!list.itemAt(i)?.usable)
                if (next < 0) return
                hoveredRow = list.itemAt(next)
                viewport.contentY = MenuKeys.scroll(viewport.contentY, hoveredRow.y, hoveredRow.height, viewport.height)
            }
            readonly property real scrollOffset: viewport.contentY
            // Rows align their labels when any of them can carry a mark.
            readonly property bool marks: rows.some(r => r.mark !== undefined || r.checked !== undefined)
            width: Math.min(win.width - 16, MenuBarMetrics.menuWidth(column, 180, 340))
            readonly property real limitY: main.side === 'bottom' ? main.centerY - 11 : win.height - 8
            height: Math.min(limitY - MenuBarMetrics.panelTop, column.height + 12)
            DockMenuFrame {
                id: background
                anchors.fill: parent
                side: panel.nested ? '' : main.side
                anchorOffset: vertical ? main.centerY - panel.y : main.centerX - panel.x
            }
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
            Flickable {
                id: viewport
                anchors { fill: parent; margins: 6 }
                clip: true
                contentWidth: width; contentHeight: column.height
                boundsBehavior: Flickable.StopAtBounds
                Column {
                    id: column
                    width: viewport.width
                    Repeater {
                        id: list
                        model: panel.rows
                        delegate: Item {
                            id: row

readonly property bool padAvailable: usable
                            function padActivate() {
                                if (!usable) return
                                delay.stop()
                                if (expandable) win.expand(row, modelData)
                                else panel.picked(modelData)
                            }
                            required property var modelData
                            required property int index
                            objectName: 'dock-menu-' + (modelData.id || '')
                            readonly property bool action: !modelData.separator && !modelData.header
                            readonly property bool usable: action && modelData.enabled !== false
                            readonly property bool expandable: !!modelData.submenu
                            readonly property string caption: modelData.separator ? '' : modelData.literal ? modelData.label : I18n.tr(modelData.label, modelData.context || '')
                            readonly property bool selected: usable && panel.selectedRow === row
                            width: column.width
                            implicitWidth: label.implicitWidth + label.anchors.leftMargin + label.anchors.rightMargin
                            height: modelData.separator ? 9 : MenuBarMetrics.menuRowHeight
                            Accessible.role: Accessible.MenuItem
                            Accessible.name: caption
                            Rectangle {
                                visible: !!row.modelData.separator
                                anchors.centerIn: parent
                                width: parent.width - 12; height: 1
                                color: MenuBarMetrics.menuBorder
                            }
                            Rectangle {
                                anchors.fill: parent
                                anchors.topMargin: 1
                                anchors.bottomMargin: 1
                                radius: 6
                                color: row.selected ? MenuBarMetrics.menuHighlight : 'transparent'
                            }
                            GalleryPngIcon {
                                anchors { left: parent.left; leftMargin: 7; verticalCenter: parent.verticalCenter }
                                visible: row.modelData.mark === 'active' || row.modelData.checked === true
                                iconName: 'check'; size: 13; foreground: label.color
                            }
                            Rectangle {
                                anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                                visible: row.modelData.mark === 'minimized'
                                width: 6; height: 6; rotation: 45; antialiasing: true
                                color: label.color
                            }
                            // Keep the glyphs in sync with the highlight on the first hover frame.
                            Text {
                                renderType: Text.NativeRendering
                                font.family: "SF Pro Display"
                                id: label
                                anchors {
                                    left: parent.left; leftMargin: panel.marks ? 25 : 10
                                    right: parent.right; rightMargin: row.expandable ? 30 : 10
                                    verticalCenter: parent.verticalCenter
                                }
                                text: row.caption
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.pixelSize: row.modelData.header ? 11 : 13
                                font.weight: row.modelData.header ? Font.DemiBold : Font.Normal
                                color: row.selected ? background.selectionText : row.usable ? Theme.textPrimary : Theme.textSecondary
                            }
                            GalleryPngIcon {
                                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                                visible: row.expandable
                                iconName: 'back'; size: 14; foreground: label.color
                            }
                            Timer {
                                id: delay
                                interval: 110
                                onTriggered: if (area.containsMouse && !panel.nested) win.expand(row.expandable ? row : null, row.expandable ? row.modelData : null)
                            }
                            MouseArea {
                                id: area
                                anchors.fill: parent
                                enabled: row.usable
                                hoverEnabled: true
                                function choose() {
                                    const keys = win.pointer.byKeys
                                    if (!win.pointer.moved(area) || (!keys && panel.hoveredRow === row)) return
                                    panel.hoveredRow = row
                                    if (panel.nested) return
                                    win.inside = false
                                    delay.restart()
                                }
                                onEntered: choose()
                                onPositionChanged: choose()
                                onExited: {
                                    delay.stop()
                                    if (panel.hoveredRow === row && !win.pointer.byKeys) panel.hoveredRow = null
                                }
                                onClicked: row.padActivate()
                            }
                        }
                    }
                }
            }
        }

        Panel {
            id: main

PadUI.ControllerScope {
        area: "dockMenu"
        scope: main
        priority: 82
        active: win.visible && !sub.visible
        onDismissed: { menu.controller.closeContextMenu() }
        wrap:true
    }
            objectName: 'dock-menu'
            rows: menu.items
            readonly property string side: menu.surface.options.position
            readonly property real centerX: menu.controller.menuX
            readonly property real centerY: menu.controller.menuY
            x: Math.round(Math.max(8, Math.min(win.width - width - 8, side === 'left' ? centerX + 11 : side === 'right' ? centerX - width - 11 : centerX - width / 2)))
            y: Math.round(Math.max(MenuBarMetrics.panelTop, Math.min(win.height - height - 8, side === 'bottom' ? limitY - height : centerY - height / 2)))
            onPicked: entry => menu.perform(entry)
        }
        Panel {
            id: sub

PadUI.ControllerScope {
        area: "dockSubmenu"
        scope: sub
        priority: 83
        active: win.visible && sub.visible
        onDismissed: { win.expand(null, null) }
        wrap:true
    }
            objectName: 'dock-submenu'
            nested: true
            visible: !!win.openItem
            rows: win.openItem ? win.openItem.submenu : []
            x: Math.max(8, Math.min(win.width - width - 8,
                main.x + main.width + width + 6 <= win.width ? main.x + main.width - 2 : main.x - width + 2))
            // Beside its row, but never lower than the main panel: that would cover the Dock.
            readonly property real lowest: limitY - height
            y: Math.round(Math.max(MenuBarMetrics.panelTop, Math.min(lowest, main.y + (win.openRow ? win.openRow.y - main.scrollOffset : 0))))
            onPicked: entry => menu.perform(entry)
        }
    }
}
