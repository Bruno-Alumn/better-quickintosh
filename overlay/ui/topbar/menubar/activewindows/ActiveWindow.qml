import qs.services
import QtQuick
import qs.ui.topbar.menubar.globalmenu
import qs.ui.topbar.menubar.globalmenu.data
import Quickshell
import Quickshell.Io
import "../globalmenu/AppMenu.js" as AppMenu

Text {
    id: activeWindowText
    textFormat: Text.PlainText

    property string hostname: "Linux"
    readonly property var currentWayland:GlobalMenuService.currentWayland
    readonly property string currentAppId: activeWindowText.currentWayland ? (activeWindowText.currentWayland.appId ? activeWindowText.currentWayland.appId : "") : ""
    readonly property string currentTitle: activeWindowText.currentWayland ? (activeWindowText.currentWayland.title ? activeWindowText.currentWayland.title : I18n.tr("")) : ""
    property string appName:GlobalMenuService.desktopMode ? "Finder":currentTitle==="Quickintosh Calculator" ? I18n.tr("Calculator"):formatName(currentAppId, currentTitle)
    property bool appMenuOpen:false
    function closeMenus(){appMenuOpen=false}
    onAppMenuOpenChanged:if(!appMenuOpen)MenuCoordinator.release(activeWindowText)
    Connections{target:GlobalMenuService;function onAppIdChanged(){activeWindowText.appMenuOpen=false}}
    // What this app adds to its own menu, above Hide and Quit.
    function ownItems(){
        if(String(currentAppId).toLowerCase()==='org.quickintosh.activitymonitor')return [].concat(...NativeAppMenus.menus.map(menu=>menu.submenu || menu.items || [])).filter(item=>item.label===I18n.tr('Close Window'))
        switch(GlobalMenuService.category){
        case 'filemanager':return FinderMenus.applicationMenu
        case 'settings':return [SettingsMenus.item('About Quickintosh','about'),{separator:true},SettingsMenus.item('Close Window','close')]
        case 'calculator':return [CalculatorMenus.item('Close Window','close')]
        }
        return []
    }
    readonly property bool hasMenu:GlobalMenuService.desktopMode || !!GlobalMenuService.windowSnapshot.address
    signal leaving(int direction)
    function enter(){if(!visible || !hasMenu)return false;openAppMenu();return true}
    function openAppMenu(){
        MenuCoordinator.claim(activeWindowText)
        const p=activeWindowText.mapToItem(null,0,activeWindowText.height)
        appMenu.xPos=p.x;appMenu.yPos=MenuBarMetrics.panelTop
        appMenu.items=GlobalMenuService.desktopMode ? FinderMenus.applicationMenu:AppMenu.applicationItems(ownItems(),appName,I18n.tr,I18n.lang)
        activeWindowText.appMenuOpen=true
    }
    MouseArea{
        anchors.fill:parent;enabled:activeWindowText.hasMenu
        cursorShape:Qt.PointingHandCursor
        onClicked:if(activeWindowText.appMenuOpen)activeWindowText.appMenuOpen=false;else activeWindowText.openAppMenu()
    }
    PopupMenu{id:appMenu;hostScreen:activeWindowText.QsWindow.window ? activeWindowText.QsWindow.window.screen:null;opened:activeWindowText.appMenuOpen;onStepRequested:direction=>activeWindowText.leaving(direction);onCloseRequested:activeWindowText.appMenuOpen=false}

    Process {
        id: hostnameProc
        command: ["hostname", "-s"]
        running: true
        stdout: SplitParser {
            onRead: data => hostname = data.trim()
        }
    }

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
        // Quick Look is a window of the shell's own class, which has a desktop file.
        if (String(winTitle).startsWith("Quickintosh Quick Look")) return "Finder"
        const entry=AppRegistry.lookup(winClass);if(entry?.name)return entry.name
        const own = {'org.quickintosh.activitymonitor':'Activity Monitor','org.quickintosh.settings':'Settings','org.quickintosh.calculator':'Calculator','org.quickintosh.quicklook':'Quick Look','org.quickintosh.about':'About Quickintosh','org.quickintosh.finder':'Finder'}
        const id = String(winClass || '').toLowerCase()
        if (own[id]) return I18n.tr(own[id])

        if (/^(org\.)?quickshell$/i.test(String(winClass || ""))) return "Quickintosh"
        if(String(winClass).toLowerCase()==="org.quickintosh.settings")return I18n.tr("Réglages")
        if(String(winClass).toLowerCase()==="org.gnome.nautilus")return "Finder"
        if (!winClass && !winTitle) return activeWindowText.hostname

        // "com.example.Notes" without a desktop file is Notes, not Com.
        const reverse=/^(com|org|net|io|dev|app|me|page|de|es|fr|br|co)\.[^.]+\.(?:.+\.)?([^.]+)$/i.exec(String(winClass || ""))
        if(reverse)return reverse[2].charAt(0).toUpperCase()+reverse[2].slice(1)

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
