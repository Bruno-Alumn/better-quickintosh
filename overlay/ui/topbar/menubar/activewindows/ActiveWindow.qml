import qs.services
import QtQuick
import qs.ui.topbar.menubar.globalmenu
import qs.ui.topbar.menubar.globalmenu.data
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

Text {
    id: activeWindowText

    property string hostname: "Linux"
    readonly property var currentToplevel: Hyprland.activeToplevel
    readonly property var currentWayland:GlobalMenuService.currentWayland
    readonly property string currentAppId: activeWindowText.currentWayland ? (activeWindowText.currentWayland.appId ? activeWindowText.currentWayland.appId : "") : ""
    readonly property string currentTitle: activeWindowText.currentWayland ? (activeWindowText.currentWayland.title ? activeWindowText.currentWayland.title : I18n.tr("")) : ""
    property string appName:GlobalMenuService.desktopMode ? "Finder":currentTitle==="Quickintosh Calculator" ? I18n.tr("Calculator"):formatName(currentAppId, currentTitle)
    property bool appMenuOpen:false
    function closeMenus(){appMenuOpen=false}
    onAppMenuOpenChanged:if(!appMenuOpen)MenuCoordinator.release(activeWindowText)
    Connections{target:GlobalMenuService;function onAppIdChanged(){activeWindowText.appMenuOpen=false}}
    MouseArea{
        anchors.fill:parent;enabled:['filemanager','settings','calculator'].includes(GlobalMenuService.category) || String(currentAppId).toLowerCase()==='org.quickintosh.activitymonitor'
        cursorShape:Qt.PointingHandCursor
        onClicked:{if(activeWindowText.appMenuOpen)activeWindowText.appMenuOpen=false;else{MenuCoordinator.claim(activeWindowText);const p=activeWindowText.mapToItem(null,0,activeWindowText.height);appMenu.xPos=p.x;appMenu.yPos=MenuBarMetrics.panelTop;appMenu.items=GlobalMenuService.category==='filemanager' ? FinderMenus.applicationMenu:GlobalMenuService.category==='settings' ? [SettingsMenus.item('About Quickintosh','about'),{separator:true},SettingsMenus.item('Close Window','close')]:GlobalMenuService.category==='calculator' ? [CalculatorMenus.item('Close Window','close')]:NativeAppMenus.menus.flatMap(menu=>menu.submenu || menu.items || []).filter(item=>item.label===I18n.tr('Close Window'));activeWindowText.appMenuOpen=true}}
    }
    PopupMenu{id:appMenu;opened:activeWindowText.appMenuOpen;onCloseRequested:activeWindowText.appMenuOpen=false}

    Process {
        id: hostnameProc
        command: ["hostname", "-s"]
        running: true
        stdout: SplitParser {
            onRead: data => hostname = data.trim()
        }
    }

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            Hyprland.refreshToplevels()
        }
        function onRawEvent(event) {
            if (event.name === "openwindow" || event.name === "activewindow" || event.name === "activewindowv2") {
                Hyprland.refreshToplevels()
            }
        }
    }

    Component.onCompleted: Hyprland.refreshToplevels()

    function findCommonWord(classStr, titleStr) {
        if (!classStr || !titleStr) return null

        const classWords = classStr.toLowerCase().split(/[\s_.-]+/)
        const titleWords = titleStr.toLowerCase().split(/[\s_.-]+/)

        const common = classWords.filter(word =>
        word.length > 1 && titleWords.includes(word)
        )

        return common.length > 0 ? common[0] : null
    }

    function formatName(winClass, winTitle) {
        const entry=AppRegistry.lookup(winClass);if(entry?.name)return entry.name
        const own = {'org.quickintosh.activitymonitor':'Activity Monitor','org.quickintosh.settings':'Settings','org.quickintosh.calculator':'Calculator','org.quickintosh.quicklook':'Quick Look','org.quickintosh.about':'About Quickintosh','org.quickintosh.finder':'Finder'}
        const id = String(winClass || '').toLowerCase()
        if (own[id]) return I18n.tr(own[id])

        if (/^(org\.)?quickshell$/i.test(String(winClass || ""))) return "Quickintosh"
        if(String(winClass).toLowerCase()==="org.quickintosh.settings")return I18n.tr("Réglages")
        if(String(winClass).toLowerCase()==="org.gnome.nautilus" || String(winTitle).startsWith("Quickintosh Quick Look"))return "Finder"
        if (!winClass && !winTitle) return activeWindowText.hostname

        const commonWord = activeWindowText.findCommonWord(winClass, winTitle)
        if (commonWord) {
            return commonWord.charAt(0).toUpperCase() + commonWord.slice(1)
        }

        let targetName = ""

        if (winClass && winClass !== "") {
            targetName = winClass.charAt(0).toUpperCase() + winClass.slice(1)
        } else if (winTitle && winTitle !== "") {
            let segments = winTitle.split(/[-·]/)
            targetName = segments[segments.length - 1].trim()
        }

        return targetName === "" ? activeWindowText.hostname : targetName
    }

    text: appName
    leftPadding: 6
    rightPadding: 6
    verticalAlignment: Text.AlignVCenter
    color: TopBarStyle.colorFor(QsWindow.window ? QsWindow.window.screen : null,"left")
    font.family: "SF Pro Text"
    font.pixelSize: 14
    font.bold: true
    renderType: Text.NativeRendering
}
