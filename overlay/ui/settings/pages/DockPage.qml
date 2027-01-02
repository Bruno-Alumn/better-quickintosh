import "../../../tahoedock/DockPolicy.js" as DockPolicy
import qs.settingsapp
import Quickshell
import QtQuick
import qs.tahoedock as Dock
import QtQuick.Layouts
import QtQuick.Controls
import qs.services
import qs.components
import qs.ui.settings.widgets

ContentPage {
    id: root
    signal navigate(string page)
    DockSettingsPreview{}
    ContentSection {
        id: desktopOptions
        title: I18n.tr("Windows & Apps")
        readonly property var prefs: SettingsPreferences.stageManager
        readonly property string http: "x-scheme-handler/http"
        readonly property var browsers: (SettingsState.data.apps?.apps || []).filter(a => a.browser)
        readonly property int browserIndex: browsers.findIndex(a => a.id === SettingsState.data.apps?.defaults?.[http])
        function refresh() { if (visible && SettingsState.ready) SettingsState.query("apps", true) }
        Component.onCompleted: refresh()
        onVisibleChanged: refresh()
        Connections {
            target: SettingsState
            function onReadyChanged() { desktopOptions.refresh() }
            function onCompleted(name, result) {
                if (name !== "default-app") return
                const next = Object.assign({}, SettingsPreferences.defaultApps)
                next[result.mime] = result.app
                SettingsPreferences.defaultApps = next
                desktopOptions.refresh()
            }
            function onFailed(name, message) { if (name === "default-app") desktopOptions.refresh() }
        }
        Connections {
            target: DesktopEntries
            ignoreUnknownSignals: true
            function onApplicationsChanged() { desktopOptions.refresh() }
        }
        RowLayout {
            Layout.fillWidth: true
            ConfigSwitch {
                text: "Stage Manager"
                checked: desktopOptions.prefs.enabled
                onToggled: v => SettingsPreferences.requestStageManager(v)
            }
            TahoeButton { settingsAction:true;
                objectName: "customize-stage"
                property bool dialogVisible: customize.visible
                text: I18n.tr("Customize…")
                onClicked: customize.present()
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Text {
                text: I18n.tr("Default web browser")
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.family: "SF Pro Text"
                font.pixelSize: 13
                color: Theme.textPrimary
            }
            TahoeCombo {
                Layout.maximumWidth: 230
                iconSources: desktopOptions.browsers.map(browser => {
                    const custom = Dock.DockIcons.overrideFor(browser.id)
                    if (custom || browser.iconPng) return custom || browser.iconPng
                    const path = Dock.DockIcons.forApp(browser)
                    return /\.png$/i.test(path) ? path : ""
                })
                objectName: "desktop-browser"
                model: desktopOptions.browsers.map(a => a.name)
                currentIndex: desktopOptions.browserIndex
                displayText: currentIndex >= 0 ? currentText : I18n.tr("Not selected")
                enabled: count > 0 && !SettingsState.changing
                onActivated: i => {
                    const browser = desktopOptions.browsers[i]
                    if (browser) SettingsState.change("default-app", {mime: desktopOptions.http, app: browser.id})
                }
            }
        }
        StageManagerDialog {
            id: customize
            owner: desktopOptions
        }
    }
    ContentSection{title:I18n.tr("Dock")
SettingsFormRow {
            Layout.fillWidth:true
            Text {font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr("Position on screen");color:Theme.textPrimary;Layout.fillWidth:true}
            TahoeCombo {model:['Bottom','Left','Right'];currentIndex:['bottom','left','right'].indexOf(ShellConfig.options.dockAppearance.position);onActivated:i=>ShellConfig.options.dockAppearance.position=['bottom','left','right'][i]}
        }
ConfigSwitch {
            text: I18n.tr("Show Dock")
            checked: ShellConfig.options.dockAppearance.enable
            onToggled: function(v) { ShellConfig.options.dockAppearance.enable = v }
        }
ConfigSwitch {
            text: I18n.tr("Show Dock pin button")
            checked: ShellConfig.options.dockAppearance.showPinButton
            onToggled: function(v) { ShellConfig.options.dockAppearance.showPinButton = v }
        }
        SettingsRow {
            objectName: "dock-position-visibility-reset"
            label: I18n.tr("Position and visibility")
            kind: "button"; buttonText: I18n.tr("Reset")
            onActivated: {
                const dock = ShellConfig.options.dockAppearance
                // The vertical preview above the form shrinks when moving to the bottom.
                const view = root.contentItem
                const previousHeight = root.contentHeight
                dock.position = "bottom"
                dock.enable = true
                dock.showPinButton = true
                Qt.callLater(() => {
                    if (view && view.visible)
                        view.contentY = Math.max(0, view.contentY + root.contentHeight - previousHeight)
                })
            }
        }
    }
    ContentSection{title:I18n.tr("Size & Magnification")
ConfigSlider {
            text: I18n.tr("Taille")
            value: ShellConfig.options.dockAppearance.iconSize
            from: 32
            to: 84
            decimals: 0
            valueSuffix: " px"
            onMoved: function(v) { ShellConfig.options.dockAppearance.iconSize = Math.round(v) }
        }
ConfigSwitch {
            text: I18n.tr("Grossissement à l'approche du curseur")
            checked: ShellConfig.options.dockAppearance.magnificationEnabled
            onToggled: function(v) { ShellConfig.options.dockAppearance.magnificationEnabled = v }
        }
ConfigSlider {
            text: I18n.tr("Niveau de grossissement")
            visible: ShellConfig.options.dockAppearance.magnificationEnabled
            value: ShellConfig.options.dockAppearance.magnification
            from: 1.0
            to: 2.0
            decimals: 2
            onMoved: function(v) { ShellConfig.options.dockAppearance.magnification = v }
        }
    }


            SettingsCard {
        id: spacingCard
        objectName: "dock-spacing"
        title: I18n.tr("Spacing")
        readonly property var prefs: ShellConfig.options.dockAppearance
        SettingsRow {
            label: I18n.tr("Inner padding")
            kind: "slider"; minimum: 4; maximum: 24; step: 1
            number: spacingCard.prefs.innerPadding; value: number + " px"
            onCommitted: v => spacingCard.prefs.innerPadding = Math.round(v)
        }
        SettingsRow {
            label: I18n.tr("Space between icons")
            kind: "slider"; minimum: 0; maximum: 20; step: 1
            number: spacingCard.prefs.iconSpacing; value: number + " px"
            onCommitted: v => spacingCard.prefs.iconSpacing = Math.round(v)
        }
        SettingsRow {
            label: I18n.tr("Distance from edge")
            kind: "slider"; minimum: 0; maximum: 32; step: 1
            number: spacingCard.prefs.edgeDistance; value: number + " px"
            onCommitted: v => spacingCard.prefs.edgeDistance = Math.round(v)
        }
        SettingsRow {
            label: I18n.tr("Dock spacing"); kind: "button"; buttonText: I18n.tr("Reset")
            onActivated: {
                spacingCard.prefs.innerPadding = 8
                spacingCard.prefs.iconSpacing = 3
                spacingCard.prefs.edgeDistance = 4
            }
        }
    }
    SettingsCard {
        id: clickCard
        objectName: "dock-actions"
        title: I18n.tr("App icon clicks")
        readonly property var prefs: ShellConfig.options.dockAppearance
        readonly property var names: [I18n.tr("macOS default"), I18n.tr("Minimize and restore"),
            I18n.tr("Focus"), I18n.tr("Restore"), I18n.tr("New window"), I18n.tr("Cycle windows")]
        readonly property var apps: SettingsState.data.apps?.apps || []
        function edit(id, index) {
            prefs.clickOverrides = index < 0
                ? prefs.clickOverrides.filter(rule => rule.id !== id)
                : prefs.clickOverrides.map(rule => rule.id === id
                    ? {id:id, action:DockPolicy.actions[index]} : rule)
        }
        SettingsRow {
            label: I18n.tr("Default action"); kind: "choice"
            choices: clickCard.names
            selection: Math.max(0,DockPolicy.actions.indexOf(clickCard.prefs.clickAction))
            onPicked: i => clickCard.prefs.clickAction = DockPolicy.actions[i]
        }
        SettingsRow {
            label: I18n.tr("Customize by app"); kind: "apps"
            value: clickCard.prefs.clickOverrides.map(rule => clickCard.apps.find(a => DockPolicy.appKey(a.id)===rule.id)?.id || rule.id).join(", ")
            onEdited: ids => {
                const old = clickCard.prefs.clickOverrides
                const keys = [...new Set(ids.split(",").map(id=>DockPolicy.appKey(id.trim())).filter(Boolean))]
                clickCard.prefs.clickOverrides = keys.map(id => old.find(o=>o.id===id) || {id:id,action:clickCard.prefs.clickAction})
            }
        }
        Repeater {
            model: clickCard.prefs.clickOverrides
            delegate: SettingsRow {
                required property var modelData
                label: clickCard.apps.find(a => DockPolicy.appKey(a.id)===modelData.id)?.name || modelData.id
                kind: "choice"
                choices: [I18n.tr("Use default")].concat(clickCard.names)
                selection: DockPolicy.actions.indexOf(modelData.action)+1
                onPicked: i => clickCard.edit(modelData.id,i-1)
            }
        }
    }

    ContentSection{title:I18n.tr("Behavior")
ConfigSwitch {text:I18n.tr("Show recent applications");checked:ShellConfig.options.dockAppearance.showRecentApps;onToggled:v=>ShellConfig.options.dockAppearance.showRecentApps=v}
ConfigSwitch {text:I18n.tr("Minimize windows into application icon");checked:ShellConfig.options.dockAppearance.minimizeToAppIcon;onToggled:v=>ShellConfig.options.dockAppearance.minimizeToAppIcon=v}
ConfigSwitch {text:I18n.tr("Animate opening applications");checked:ShellConfig.options.dockAppearance.animateOpening;onToggled:v=>ShellConfig.options.dockAppearance.animateOpening=v}
ConfigSwitch {text:I18n.tr("Show indicators for open applications");checked:ShellConfig.options.dockAppearance.showIndicators;onToggled:v=>ShellConfig.options.dockAppearance.showIndicators=v}
ConfigSlider {text:I18n.tr("Auto-hide delay");from:400;to:1500;decimals:0;valueSuffix:" ms";value:ShellConfig.options.dockAppearance.hideDelay;onMoved:v=>ShellConfig.options.dockAppearance.hideDelay=Math.round(v)}
ConfigSwitch {
            text: I18n.tr("Masquer et afficher automatiquement le Dock")
            checked: ShellConfig.options.dockAppearance.hoverToReveal
            onToggled: function(v) { ShellConfig.options.dockAppearance.hoverToReveal = v }
        }
    }
    ContentSection{title:I18n.tr("Folders & Trash")
ConfigSwitch {text:I18n.tr("Show Trash");checked:ShellConfig.options.dockAppearance.showTrash;onToggled:v=>ShellConfig.options.dockAppearance.showTrash=v}
ConfigSwitch {text:I18n.tr("Ask before emptying Trash");checked:ShellConfig.options.dockAppearance.confirmEmptyTrash;onToggled:v=>ShellConfig.options.dockAppearance.confirmEmptyTrash=v}
ConfigSwitch {text:I18n.tr("Show Downloads stack");checked:ShellConfig.options.dockAppearance.showDownloads;onToggled:v=>ShellConfig.options.dockAppearance.showDownloads=v}
SettingsFormRow {
            Layout.fillWidth:true
            Text {font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr("Display folders as");color:Theme.textPrimary;Layout.fillWidth:true}
            TahoeCombo {model:['Stack of files','Folder'];currentIndex:ShellConfig.options.dockAppearance.stackDisplay==='folder' ? 1 : 0;onActivated:i=>ShellConfig.options.dockAppearance.stackDisplay=i===1 ? 'folder' : 'stack'}
        }
ConfigSwitch {text:I18n.tr("Show Recent Files stack");checked:ShellConfig.options.dockAppearance.showRecentFiles;onToggled:v=>ShellConfig.options.dockAppearance.showRecentFiles=v}
SettingsFormRow {
            Layout.fillWidth:true
            Text {font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr("View stack contents as");color:Theme.textPrimary;Layout.fillWidth:true}
            TahoeCombo {model:['Automatic','Fan','Grid','List'];currentIndex:['automatic','fan','grid','list'].indexOf(ShellConfig.options.dockAppearance.stackView);onActivated:i=>ShellConfig.options.dockAppearance.stackView=['automatic','fan','grid','list'][i]}
        }
SettingsFormRow {
            Layout.fillWidth:true
            Text {font.family:'SF Pro Text';font.pixelSize:13;text:I18n.tr("Sort folders by");color:Theme.textPrimary;Layout.fillWidth:true}
            TahoeCombo {model:['Date modified','Date added','Date created','Name','Kind','Size'];currentIndex:['modified','added','created','name','kind','size'].indexOf(ShellConfig.options.dockAppearance.stackSort);onActivated:i=>ShellConfig.options.dockAppearance.stackSort=['modified','added','created','name','kind','size'][i]}
        }
    }
    ContentSection{title:I18n.tr("Recent Applications")
ConfigSlider {text:I18n.tr("Recent application count");from:1;to:6;decimals:0;value:ShellConfig.options.dockAppearance.recentAppCount;onMoved:v=>ShellConfig.options.dockAppearance.recentAppCount=Math.round(v)}
    }
    ContentSection{title:I18n.tr("Apps excluded from Recents")

Text {font.family:'SF Pro Text';Layout.fillWidth:true;visible:ShellConfig.options.dockAppearance.recentAppBlacklist.length===0;text:I18n.tr("No excluded apps.");color:Theme.textSecondary;wrapMode:Text.WordWrap;font.pixelSize:12}
Repeater {
            model:ShellConfig.options.dockAppearance.recentAppBlacklist
            RowLayout {
                required property var modelData
                Layout.minimumHeight:48
                Layout.fillWidth:true
                Text {font.pixelSize:13;font.family:'SF Pro Text';Layout.fillWidth:true;text:parent.modelData.name || parent.modelData.key || String(parent.modelData);color:Theme.textPrimary;elide:Text.ElideRight}
                TahoeButton { settingsAction:true;text:I18n.tr("Allow again");onClicked:{const key=parent.modelData.key || parent.modelData;ShellConfig.options.dockAppearance.recentAppBlacklist=ShellConfig.options.dockAppearance.recentAppBlacklist.filter(app=>(app.key || app)!==key)}}
            }
        }
    }
    ContentSection{title:I18n.tr("Icon Treatment")
ConfigSlider {
            text: I18n.tr("Échelle du Dock")
            value: ShellConfig.options.dockAppearance.iconScale
            from: 0.8
            to: 1.6
            decimals: 2
            onMoved: function(v) { ShellConfig.options.dockAppearance.iconScale = v }
        }
ConfigSlider {
            text: I18n.tr("Débordement des icônes")
            value: ShellConfig.options.dockAppearance.iconOverflow
            from: -4
            to: 14
            decimals: 0
            valueSuffix: " px"
            onMoved: function(v) { ShellConfig.options.dockAppearance.iconOverflow = Math.round(v) }
        }
    }
    ContentSection {
        title:I18n.tr("Desktop")
        ConfigSlider{text:I18n.tr("Icon size");from:32;to:128;decimals:0;value:WidgetState.iconSize;onMoved:v=>WidgetState.resizeDesktopIcons(v)}
        ConfigSlider{text:I18n.tr("Grid spacing");from:16;to:96;decimals:0;value:WidgetState.iconSpacing;onMoved:v=>WidgetState.iconSpacing=Math.round(v)}
    }
    LogoSettings{}
    SettingsCard{title:I18n.tr("Widgets")
   SettingsRow{label:I18n.tr("Desktop Widgets");kind:'navigate';onActivated:root.navigate('widgets');separator:false}
  }

    

    

    HotCornersSettings{Layout.topMargin:0;Layout.bottomMargin:0}
}
