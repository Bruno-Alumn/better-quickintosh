import qs.settingsapp
import qs.services as RenderPolicy
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.components
import qs.components.glass
import qs.services
import qs.ui.settings.widgets

ContentPage {
    id: root
    signal navigate(string page)
    // The screen is locked by hyprlock (hypr/lock-screen.sh), which has a look of its own. What only the
    // shell's lock screen knows is shown where that one is used.
    property bool shellLock: false
    Process {
        command: ["test", "-x", "/usr/bin/hyprlock"]
        running: true
        onExited: code => root.shellLock = code !== 0
    }
    ContentSection {
        visible: root.shellLock
        title: I18n.tr("Aperçu");compactPreview:true

        LockPreview{
            wallpaper:root.previewPath ? QuickLookState.urlFor(root.previewPath):''
            largeClock:root.cfg.clockLarge;notifications:root.cfg.showNotifications;mediaPlayer:root.cfg.showMediaPlayer
            clockStyle:root.cfg.clockStyle;clockWeight:root.cfg.clockWeight
        }
    }

    ContentSection {
        visible: root.shellLock
        title: I18n.tr("Apparence de l'horloge")

        ConfigSwitch {
            text: I18n.tr("Afficher l'horloge en grand")
            checked: root.cfg.clockLarge
            onToggled: function(v) { root.cfg.clockLarge = v }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8

            CFText {
                text: I18n.tr("Style")
                font.pixelSize: 14
                color: Theme.textPrimary
            }

            Flow {
                Layout.fillWidth: true
                spacing: 8

                Repeater {
                    model: LockClockStyle.styles

                    delegate: Rectangle {
                        id: tile

                        required property int index
                        required property var modelData

                        readonly property bool selected: root.cfg.clockStyle === tile.index

                        width: 56
                        height: 52
                        radius: 10
                        color: tile.selected ? "#30ffffff" : (Theme.isLight ? '#10000000':'#18ffffff')
                        border.width: tile.selected ? 2 : 1
                        border.color: tile.selected ? Theme.accent : (Theme.isLight ? '#10000000':'#18ffffff')

                        Text {
                            anchors.centerIn: parent
                            text: I18n.tr("12")
                            color: Theme.textPrimary
                            font.family: tile.modelData.family
                            font.italic: tile.modelData.italic
                            font.letterSpacing: tile.modelData.spacing
                            font.weight: LockClockStyle.weightFor(root.cfg.clockWeight, tile.modelData.family)
                            font.pixelSize: 24
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.cfg.clockStyle = tile.index
                        }
                        KeyTarget { name: tile.modelData.name; toggles: true; on: tile.selected; radius: 10; onActivated: root.cfg.clockStyle = tile.index }
                    }
                }
            }
        }

        ConfigSlider {
            text: I18n.tr("Épaisseur")
            from: 0
            to: 100
            decimals: 0
            valueSuffix: " %"
            value: root.cfg.clockWeight * 100
            onMoved: function(v) { root.cfg.clockWeight = v / 100 }
        }
    }
    readonly property var cfg: ShellConfig.options.lockscreen

    readonly property string previewPath: {
        return ShellConfig.options.wallpaper.lockscreenPath
    }

    ContentSection {
        visible: root.shellLock
        title: I18n.tr("Notifications")

        ConfigSwitch {
            text: I18n.tr("Afficher les notifications sur l'écran de verrouillage")
            checked: root.cfg.showNotifications
            onToggled: function(v) { root.cfg.showNotifications = v }
        }

        ConfigSwitch {
            text: I18n.tr("Afficher l'aperçu du contenu")
            enabled: root.cfg.showNotifications
            checked: root.cfg.showNotificationPreviews
            onToggled: function(v) { root.cfg.showNotificationPreviews = v }
        }
    }

    ContentSection {
        title: I18n.tr("Mini lecteur")

        ConfigSwitch {
            text: I18n.tr("Afficher le mini lecteur multimédia")
            checked: root.cfg.showMediaPlayer
            onToggled: function(v) { root.cfg.showMediaPlayer = v }
        }
    }

    ContentSection {
        visible: root.shellLock
        title: I18n.tr("Centre de contrôle")

        ConfigSwitch {
            text: I18n.tr("Accès au centre de contrôle minimal (Wi-Fi, Bluetooth, luminosité, volume)")
            checked: root.cfg.showControlCenter
            onToggled: function(v) { root.cfg.showControlCenter = v }
        }
    }

    ContentSection{title:I18n.tr("Lock Screen Message")
        ConfigSwitch{text:I18n.tr("Show a message when locked");checked:root.cfg.showOwnerMessage;onToggled:value=>root.cfg.showOwnerMessage=value}
        TahoeField{visible:root.cfg.showOwnerMessage;Layout.fillWidth:true;text:root.cfg.ownerMessage;maximumLength:160;placeholderText:I18n.tr("Message");onEditingFinished:root.cfg.ownerMessage=text}
    }

    ContentSection{title:I18n.tr("Automatic Locking");SettingsRow{iconIndex:-1;label:I18n.tr('Automatic Locking');kind:'navigate';onActivated:root.navigate('auto-lock')}}

    ContentSection {
        title: I18n.tr("Démarrage")

        ConfigSwitch {
            text: I18n.tr("Verrouiller l'écran au démarrage de la session")
            description: I18n.tr("Le verrouillage n'est lancé qu'une fois par session, pas à chaque rechargement du shell.")
            checked: root.cfg.lockAtStartup
            onToggled: function(v) { root.cfg.lockAtStartup = v }
        }
    }
}
