import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.services
import qs.components
import "ShortcutGroups.js" as Groups

ColumnLayout {
    id: page
    spacing: 8
    readonly property var dataSet: SettingsState.data.shortcuts || {}
    readonly property bool classic: dataSet.profile === 'legacy'
    readonly property var catalog: Groups.buildIndex(dataSet.items || [], !classic, label => I18n.tr(label))
    property var folded: ({})
    property var editing: null
    property var conflict: null
    readonly property var rows: {
        const result = []
        for (const group of Groups.filterIndex(catalog, search.text.trim())) {
            result.push({header: group.title})
            if (!search.text && folded[group.title]) continue
            result.push(...group.items)
            if (group.title === 'Super Workspaces' && group.items.some(item => item.name.startsWith('Stream:')))
                result.push({scope: true})
        }
        return result
    }
    function save(item, value, swap) {
        const other = [].concat(...catalog.map(group => group.items)).find(row =>
            row.name !== item.name && row.signature === Groups.chord(value))
        conflict = other && !swap ? {item, other, value} : null
        if (!conflict) SettingsState.change('shortcut-save', {label:item.name, value, swap:swap || ''})
        editing = null
    }
    onDataSetChanged: { conflict = null; editing = null }
    SettingsRow {
        label: I18n.tr('Shortcut Profile')
        available: !SettingsState.changing && !!page.dataSet.profile
        kind: 'choice'
        choices: ['macOS', I18n.tr('Quickintosh Classic')]
        selection: page.classic ? 1 : 0
        onPicked: i => SettingsState.change('keyboard-profile', {profile:i ? 'legacy':'macos'})
    }
    RowLayout {
        TahoeField {
            id: search
            objectName: 'shortcut-search'
            Layout.fillWidth: true
            placeholderText: I18n.tr('Search by action or shortcut')
            Accessible.name: placeholderText
            Keys.onEscapePressed: clear()
            onTextChanged: list.positionViewAtBeginning()
        }
        TahoeButton { settingsAction:true;
            text: I18n.tr('Restore Defaults')
            enabled: !!page.dataSet.customized
            onClicked: SettingsState.change('shortcut-save', {reset:true})
        }
    }
    RowLayout {
        visible: !!page.conflict || !!page.editing
        Text {
            Layout.fillWidth: true
            text: page.conflict ? I18n.tr('Already used by')+' '+page.conflict.other.caption : page.editing?.caption || ''
            color: Theme.textPrimary
            wrapMode: Text.Wrap
        }
        Loader {
            active: !!page.editing
            sourceComponent: ShortcutRecorder {
                Component.onCompleted: { recording = true; forceActiveFocus() }
                onRecorded: chord => page.save(page.editing, chord)
                onRecordingChanged: if (!recording) Qt.callLater(() => { if (!recording) page.editing = null })
            }
        }
        TahoeButton { settingsAction:true;
            visible: !!page.conflict?.other.editable && !!page.conflict?.item.key
            text: I18n.tr('Swap')
            onClicked: page.save(page.conflict.item,page.conflict.value,page.conflict.other.name)
        }
        TahoeButton { settingsAction:true; text: I18n.tr('Cancel'); onClicked: {page.editing = null; page.conflict = null} }
    }
    ListView {
        id: list
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        reuseItems: true
        model: page.rows
        ScrollBar.vertical: SettingsScrollBar { sidebar: true }
        Text { anchors.centerIn: parent; visible: !list.count; text: I18n.tr('No matching shortcuts'); color: Theme.textSecondary }
        delegate: RowLayout {
            id: entry
            required property var modelData
            width: list.width-12
            height: scope.active ? scope.implicitHeight : 40
            Loader {
                id: scope
                active: !!entry.modelData.scope
                visible: active
                Layout.fillWidth: true
                Layout.leftMargin: 8
                sourceComponent: SettingsRow {
                    objectName: 'shortcut-stream-scope'
                    label: I18n.tr('Hide during screen sharing')
                    kind: 'choice'
                    choices: [I18n.tr('Only the active workspace'),I18n.tr('All special workspaces')]
                    selection: SettingsPreferences.session.streamHideScope === 'all' ? 1 : 0
                    onPicked: i => SettingsPreferences.session.streamHideScope = i ? 'all':'active'
                }
            }
            AbstractButton {
                visible: !scope.active
                id: button
                Layout.fillWidth: true
                Layout.fillHeight: true
                enabled: !!entry.modelData.header || !!entry.modelData.editable
                hoverEnabled: true
                Accessible.name: caption.text+' '+(entry.modelData.key || '')
                background: Rectangle { radius: 8; color: button.hovered || button.visualFocus ? Qt.alpha(Theme.accent,.13) : 'transparent' }
                contentItem: RowLayout {
                    Text {
                        id: caption
                        Layout.leftMargin: 8
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        font.pixelSize: 13
                        font.weight: entry.modelData.header ? Font.DemiBold : Font.Normal
                        color: entry.modelData.header ? Theme.textSecondary : Theme.textPrimary
                        text: entry.modelData.header ? ((page.folded[entry.modelData.header] && !search.text ? '›  ':'⌄  ')+I18n.tr(entry.modelData.header)) : entry.modelData.caption || ''
                        SettingsTip { visible: caption.truncated && button.hovered && !button.down && !list.moving; text: caption.text }
                    }
                    Text {
                        visible: !entry.modelData.header && !entry.modelData.key
                        text: I18n.tr('None')
                        font.pixelSize: 13
                        color: Theme.textSecondary
                    }
                    Repeater {
                        model: (entry.modelData.key || '').split('+').filter(Boolean)
                        Rectangle {
                            required property string modelData
                            implicitHeight: 24
                            implicitWidth: Math.max(24, glyph.implicitWidth+12)
                            radius: 6
                            color: Qt.alpha(Theme.textPrimary,.08)
                            Text {
                                id: glyph
                                anchors.centerIn: parent
                                color: entry.modelData.customized ? Theme.accent : Theme.textPrimary
                                text: ({super:'⌘',shift:'⇧',alt:'⌥',ctrl:'⌃',slash:'/'})[parent.modelData.trim().toLowerCase()] || parent.modelData
                            }
                        }
                    }
                }
                onClicked: {
                    const row = entry.modelData
                    if (row.header) page.folded = Object.assign({},page.folded,{[row.header]:!page.folded[row.header]})
                    else {page.conflict = null; page.editing = row}
                }
            }
            TahoeButton { settingsAction:true;
                visible: !!entry.modelData.customized
                text: I18n.tr('↶')
                Accessible.name: I18n.tr('Restore Defaults')+' '+(entry.modelData.caption || '')
                onClicked: SettingsState.change('shortcut-save',{reset:true,label:entry.modelData.name})
            }
        }
    }
}
