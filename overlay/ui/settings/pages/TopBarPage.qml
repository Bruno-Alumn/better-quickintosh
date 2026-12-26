import "../../../components/logo/LogoCatalog.js" as LogoCatalog
import qs.settingsapp
import "../../../island-shelf" as Shelf
import QtQuick
import QtQuick.Controls
import Quickshell
import qs.rosa.services as Rosa
import QtQuick.Layouts
import qs.services
import qs.components
import qs.ui.settings.widgets

ContentPage {
    id: root
    signal navigate(string page)
    SettingsCard {
        SettingsRow { routeIcon:"../settings-png/hide-bar.png";
            label: I18n.tr("Automatically hide and show the menu bar")
            kind: "choice"
            choices: [I18n.tr("Always"), I18n.tr("On Desktop Only"), I18n.tr("In Full Screen Only"), I18n.tr("Never")]
            selection: MenuBarMetrics.hideModes.indexOf(MenuBarMetrics.hideMode)
            onPicked: index => {
                const mode = MenuBarMetrics.hideModes[index]
                if (!mode) return
                ShellConfig.options.menuBar.hideMode = mode
                ShellConfig.options.menuBar.autoHide = mode === 'always' || mode === 'desktop'
            }
        }
    }

    ContentSection {
        title: I18n.tr("Éléments affichés")

        MenuIndicatorRow { routeIcon:"../settings-png/bluetooth.png";
            text: I18n.tr("Bluetooth")
            rule: "bluetoothActiveOnly"
            checked: ShellConfig.options.topbar.showBluetooth
            onToggled: function(v) { ShellConfig.options.topbar.showBluetooth = v }
        }

        MenuIndicatorRow { routeIcon:"../settings-png/wifi.png";
            text: I18n.tr("Wi-Fi")
            rule: "wifiActiveOnly"
            checked: ShellConfig.options.topbar.showWifi
            onToggled: function(v) { ShellConfig.options.topbar.showWifi = v }
        }

        MenuIndicatorRow { routeIcon:"../settings-png/ethernet.png";
            objectName: "menubar-ethernet-visibility"
            text: "Ethernet"
            rule: "ethernetActiveOnly"
            checked: ShellConfig.options.topbar.showEthernet
            onToggled: value => ShellConfig.options.topbar.showEthernet = value
        }

        MenuIndicatorRow { routeIcon:"../settings-png/displays.png";
            objectName: "menubar-brightness-visibility"
            text: I18n.tr("Display")
            checked: ShellConfig.options.topbar.brightnessVisible
            onToggled: value => ShellConfig.options.topbar.brightnessVisible = value
        }

        MenuIndicatorRow { routeIcon:"../settings-png/sound.png";
            objectName: "menubar-volume-visibility"
            text: I18n.tr("Sound")
            rule: "soundActiveOnly"
            checked: ShellConfig.options.topbar.volumeVisible
            onToggled: value => ShellConfig.options.topbar.volumeVisible = value
        }

        MenuIndicatorRow { routeIcon:"../settings-png/tray.png";
            text: I18n.tr("Icônes système (tray)")
            checked: ShellConfig.options.topbar.showSystemTray
            onToggled: function(v) { ShellConfig.options.topbar.showSystemTray = v }
        }

        MenuIndicatorRow { routeIcon:"../settings-png/reveal-tray.png";
            objectName: "menubar-tray-reveal"
            text: I18n.tr("Show system tray icons only on arrow click")
            description: I18n.tr("Keep the arrow visible even with few icons.")
            enabled: ShellConfig.options.topbar.showSystemTray
            checked: ShellConfig.options.topbar.trayOnArrowOnly
            onToggled: value => ShellConfig.options.topbar.trayOnArrowOnly = value
        }

        MenuIndicatorRow { routeIcon:"../settings-png/controlcenter.png";
            text: I18n.tr("Control Center")
            checked: ShellConfig.options.topbar.showControlCenter
            onToggled: function(v) { ShellConfig.options.topbar.showControlCenter = v }
        }

        MenuIndicatorRow { routeIcon:"../settings-png/siri.png";
            text: I18n.tr("IA")
            checked: ShellConfig.options.topbar.showAI
            onToggled: function(v) { ShellConfig.options.topbar.showAI = v }
        }


        MenuIndicatorRow { routeIcon:"../settings-png/island.png";
            objectName: "menu-island-setting"
            text: I18n.tr("Show Dynamic Island")
            checked: MenuBarMetrics.islandInUse
            onToggled: value => MenuBarMetrics.setIslandVisible(value)
        }

        MenuIndicatorRow { routeIcon:"../settings-png/weather.png";
            text:I18n.tr("Weather")
            checked:ShellConfig.options.topbar.weatherVisible
            onToggled:value=>ShellConfig.options.topbar.weatherVisible=value
        }
        MenuIndicatorRow { routeIcon:"../settings-png/spotlight.png";
            text: I18n.tr("Spotlight")
            checked: ShellConfig.options.topbar.showSpotlight
            onToggled: function(v) { ShellConfig.options.topbar.showSpotlight = v }
        }
    }
    ContentSection {
        title: I18n.tr("Horloge")

        MenuIndicatorRow { routeIcon:"../settings-png/clock.png";
            text: I18n.tr("Afficher l'horloge")
            checked: ShellConfig.options.topbar.clockVisible
            onToggled: function(v) { ShellConfig.options.topbar.clockVisible = v }
        }

        MenuIndicatorRow { routeIcon:"../settings-png/calendar.png";
            text: I18n.tr("Afficher la date")
            enabled: ShellConfig.options.topbar.clockVisible
            checked: ShellConfig.options.topbar.clockTextVisible
            onToggled: function(v) { ShellConfig.options.topbar.clockTextVisible = v }
        }
    }
    ContentSection {
        title: I18n.tr("Batterie")

        MenuIndicatorRow { routeIcon:"../settings-png/battery.png";
            text: I18n.tr("Afficher la batterie")
            checked: ShellConfig.options.topbar.batteryVisible
            onToggled: function(v) { ShellConfig.options.topbar.batteryVisible = v }
        }

        MenuIndicatorRow { routeIcon:"../settings-png/battery-text.png";
            text: I18n.tr("Afficher le texte")
            enabled: ShellConfig.options.topbar.batteryVisible
            checked: ShellConfig.options.topbar.batteryTextVisible
            onToggled: function(v) { ShellConfig.options.topbar.batteryTextVisible = v }
        }

        MenuIndicatorRow { routeIcon:"../settings-png/battery-icon.png";
            text: I18n.tr("Afficher l'icône")
            enabled: ShellConfig.options.topbar.batteryVisible
            checked: ShellConfig.options.topbar.batteryIconVisible
            onToggled: function(v) { ShellConfig.options.topbar.batteryIconVisible = v }
        }
    }
    ContentSection {
        title: I18n.tr("Workspace Manager")
        ConfigSwitch { routeIcon:"../settings-png/workspace-manager.png";
            objectName: "menu-workspace-setting"
            text: I18n.tr("Show Workspace Manager")
            description: MenuBarMetrics.islandInUse ? I18n.tr("Turn off Dynamic Island to use the Workspace Manager.") : ""
            enabled: !MenuBarMetrics.islandInUse
            opacity: enabled ? 1 : 0.55
            checked: MenuBarMetrics.showWorkspaceManager
            onToggled: value => { if (enabled) ShellConfig.options.topbar.showWorkspaceManager = value }
        }
        ConfigSwitch { routeIcon:"../settings-png/keyboard.png";
            objectName: "menu-workspace-numbers"
            text: I18n.tr("Show workspace numbers")
            enabled: !MenuBarMetrics.islandInUse
            opacity: enabled ? 1 : 0.55
            checked: ShellConfig.options.topbar.workspaceNumbers
            onToggled: value => { if (enabled) ShellConfig.options.topbar.workspaceNumbers = value }
        }
        SettingsRow { routeIcon:"../settings-png/wallpaper.png";
            objectName: "menu-workspace-color-mode"
            label: I18n.tr("Indicator color")
            kind: "choice"
            property var modes: ["bar", "light", "dark", "custom"]
            choices: [I18n.tr("Follow menu bar"), I18n.tr("Light"), I18n.tr("Dark"), I18n.tr("Custom color")]
            selection: Math.max(0, modes.indexOf(ShellConfig.options.topbar.workspaceColorMode))
            onPicked: index => { if (modes[index]) ShellConfig.options.topbar.workspaceColorMode = modes[index] }
        }
        ColorSetting { routeIcon:"../settings-png/app-icons.png";
            objectName: "menu-workspace-custom-color"
            visible: ShellConfig.options.topbar.workspaceColorMode === "custom"
            label: I18n.tr("Custom color")
            value: ShellConfig.options.topbar.workspaceCustomColor
            onPicked: value => ShellConfig.options.topbar.workspaceCustomColor = String(value)
        }
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 8
            Layout.bottomMargin: 10
            implicitWidth: sample.implicitWidth + 28
            implicitHeight: 34
            radius: 12
            color: sample.lightInk ? "#343439" : "#ebebef"
            Shelf.MenuWorkspaces {
                id: sample
                objectName: "menu-workspace-preview"
                anchors.centerIn: parent
                output: root.Window.window?.screen ?? Quickshell.screens[0]
                preview: true
                numbered: ShellConfig.options.topbar.workspaceNumbers
            }
        }
    }
    ContentSection{title:I18n.tr("Menu bar background")
        ConfigSwitch{ routeIcon:"../settings-png/background.png";enabled:!ShellConfig.options.topbar.liquidGlassEnabled;text:I18n.tr("Show background");checked:ShellConfig.options.topbar.backgroundEnabled;onToggled:value=>ShellConfig.options.topbar.backgroundEnabled=value}
        ColorSetting{ routeIcon:"../settings-png/bg-color.png";visible:ShellConfig.options.topbar.backgroundEnabled;enabled:!ShellConfig.options.topbar.liquidGlassEnabled;label:I18n.tr("Background color");value:ShellConfig.options.topbar.backgroundColor;onPicked:value=>ShellConfig.options.topbar.backgroundColor=String(value)}
        ConfigSlider{ routeIcon:"../settings-png/opacity.png";visible:ShellConfig.options.topbar.backgroundEnabled;enabled:!ShellConfig.options.topbar.liquidGlassEnabled;text:I18n.tr("Color opacity");from:0;to:1;decimals:2;value:ShellConfig.options.topbar.backgroundOpacity;onMoved:value=>ShellConfig.options.topbar.backgroundOpacity=value}
        ConfigSwitch{ routeIcon:"../settings-png/corners.png";visible:ShellConfig.options.topbar.liquidGlassEnabled || ShellConfig.options.topbar.backgroundEnabled || ShellConfig.options.topbar.blurEnabled;text:I18n.tr("Round outside corners");checked:ShellConfig.options.edges.roundMenuBackground;onToggled:value=>ShellConfig.options.edges.roundMenuBackground=value}
        ConfigSlider{ routeIcon:"../settings-png/radius.png";visible:(ShellConfig.options.topbar.liquidGlassEnabled || ShellConfig.options.topbar.backgroundEnabled || ShellConfig.options.topbar.blurEnabled) && ShellConfig.options.edges.roundMenuBackground;text:I18n.tr("Corner radius");from:0;to:24;decimals:0;value:ShellConfig.options.edges.menuCornerRadius;onMoved:value=>ShellConfig.options.edges.menuCornerRadius=Math.round(value)}

        ConfigSwitch{ routeIcon:"../settings-png/desktop.png";text:I18n.tr("Liquid Glass");checked:ShellConfig.options.topbar.liquidGlassEnabled
            onToggled:value=>{
                const bar=ShellConfig.options.topbar
                const inputs=Object.assign({},SettingsPreferences.inputOverrides)
                inputs["native-glass:menubar:liquid"]=value
                inputs["native-glass:menubar:enabled"]=value || bar.blurEnabled
                SettingsPreferences.inputOverrides=inputs
                bar.liquidGlassEnabled=value
            }
        }
        ConfigSwitch{ routeIcon:"../settings-png/blur.png";enabled:!ShellConfig.options.topbar.liquidGlassEnabled;text:I18n.tr("Blur background");checked:ShellConfig.options.topbar.blurEnabled;onToggled:value=>{ShellConfig.options.topbar.blurEnabled=value;SettingsPreferences.input('native-glass:menubar:enabled',value);if(value && SettingsPreferences.inputOverrides['native-glass:menubar:preset']===undefined)SettingsPreferences.input('native-glass:menubar:preset','subtle')}}
        ConfigSlider{ routeIcon:"../settings-png/strength.png";visible:ShellConfig.options.topbar.blurEnabled && !ShellConfig.options.topbar.liquidGlassEnabled;text:I18n.tr("Blur strength");from:0;to:8;decimals:2;value:SettingsPreferences.inputOverrides['native-glass:menubar:blur_strength'] ?? 1;onMoved:value=>SettingsPreferences.input('native-glass:menubar:blur_strength',value)}


    }

    ContentSection {
        title: I18n.tr("Menu bar colors")
        SettingsFormRow {
            SettingsSidebarIcon{Layout.preferredWidth:22;Layout.preferredHeight:22;source:Quickshell.shellDir+"/assets/icons/settings/../settings-png/appearance.png"}
            CFText {font.pixelSize:13;font.family:'SF Pro Text'; text:I18n.tr("Text and icons");color:Theme.textPrimary;Layout.fillWidth:true }
            TahoeCombo {
                model:["Automatic contrast","Light foreground","Dark foreground","Custom color"]
                currentIndex:["auto","light","dark","custom"].indexOf(ShellConfig.options.topbar.foregroundMode)
                onActivated:i=>ShellConfig.options.topbar.foregroundMode=["auto","light","dark","custom"][i]
            }
        }
        ColorSetting{ routeIcon:"../settings-png/fg-color.png";visible:ShellConfig.options.topbar.foregroundMode==="custom";label:I18n.tr("Text and icons");value:ShellConfig.options.topbar.foregroundColor;onPicked:value=>ShellConfig.options.topbar.foregroundColor=String(value)}
        
    }

    SettingsCard{title:I18n.tr("Menu bar logo")
        SettingsRow{ routeIcon:"../settings-png/logo-visible.png";label:I18n.tr("Show logo");kind:"switch";checked:ShellConfig.options.topbar.logoVisible;onToggled:value=>ShellConfig.options.topbar.logoVisible=value}
        SettingsRow{ routeIcon:"../settings-png/logo-select.png";label:I18n.tr('Logo');kind:'button';buttonText:'Change…';onActivated:root.navigate('desktop')}
    }



    
}
