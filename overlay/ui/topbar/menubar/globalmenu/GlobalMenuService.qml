pragma Singleton
import QtQuick
import qs.services
import qs.components.glass
import "DesktopFocus.js" as DesktopFocus
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.ui.topbar.menubar.globalmenu.data

Item {
    id: root

    readonly property var currentToplevel: Hyprland.activeToplevel
    // Foreign-toplevel tracking may omit browser/Electron windows after reload.
    // Query compositor focus on events rather than keeping the last tracked app.
    property var windowSnapshot:({})
    property bool focusQueryAgain:false
    readonly property var currentWayland:({appId:root.windowSnapshot.class || "",title:root.windowSnapshot.title || ""})
    function acceptWindowSnapshot(next){
        if(!next.address && MenuCoordinator.owner && root.windowSnapshot.address)return
        if(JSON.stringify(next)!==JSON.stringify(root.windowSnapshot))root.windowSnapshot=next
    }
    Connections{target:MenuCoordinator;function onOwnerChanged(){if(!MenuCoordinator.owner)focusRefresh.restart()}}
    function refreshFocus(){if(focusQuery.running)root.focusQueryAgain=true;else focusQuery.running=true}
    Timer{id:focusRefresh;interval:16;onTriggered:root.refreshFocus()}
    CompositorQuery{id:focusQuery;queries: ["activewindow"];command:[(Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? "/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query" : "hyprctl"),"activewindow","-j"]
        onFinished:text=>{try{const next=JSON.parse(text);root.acceptWindowSnapshot(next)}catch(error){console.warn("Menubar focus query:",error)}}
        onExited:{
            if(root.focusQueryAgain){root.focusQueryAgain=false;focusRefresh.restart();return}
            if(!focusRefresh.running && root.workspaceSettling){root.workspaceSettling=false;root.syncDesktopFocus()}
        }
    }
    property var workspaceHint:null
    property var specialHint:null
    property bool workspaceSettling:false
    readonly property var focusedMonitor:GlassTracker.monitorSnapshots.find(m=>m.name===Hyprland.focusedMonitor?.name) || null
    readonly property bool currentWindowVisible:DesktopFocus.windowVisible(root.windowSnapshot,root.focusedMonitor,root.workspaceHint,root.specialHint)
    // Only what this knows late: DesktopFiles hears itself which window is active, and at once. An answer that
    // came after a click on the desktop took the keyboard from it again. While a workspace change is in flight,
    // windowSnapshot still names the previous Space; do not hand keyboard focus to the desktop until it settles.
    function syncDesktopFocus(){
        if(root.workspaceSettling)return
        if(!root.currentWindowVisible)DesktopFiles.desktopFocused=true
        else if(!DesktopFiles.clicked)DesktopFiles.desktopFocused=false
    }
    onCurrentWindowVisibleChanged:root.syncDesktopFocus()
    readonly property bool desktopMode:DesktopFiles.desktopFocused || (!root.workspaceSettling && !root.currentWindowVisible)
    readonly property bool hasWindow: true
    readonly property string appId: root.currentWayland ? (root.currentWayland.appId ? root.currentWayland.appId : "") : ""
    readonly property string category:root.desktopMode ? "filemanager":root.currentWayland?.title==="Quickintosh Calculator" ? "calculator":root.classify(root.appId)
    readonly property list<var> menus: !root.desktopMode && NativeAppMenus.menus.length ? NativeAppMenus.menus : root.menusFor(root.category)

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            Hyprland.refreshToplevels()
        }
        function onRawEvent(event) {
            if(["activewindow","activewindowv2","windowtitle","windowtitlev2","workspace","workspacev2","activespecial","activespecialv2","focusedmon","closewindow"].includes(event.name))focusRefresh.restart()
            if(event.name==='workspacev2'){root.workspaceSettling=true;const fields=String(event.data).split(',');root.workspaceHint={id:fields[0],name:fields[1],address:fields[0]};GlassTracker.refreshMonitorSnapshot()}
            else if(event.name==='focusedmon'){root.workspaceSettling=true;root.workspaceHint=null;root.specialHint=null;GlassTracker.refreshMonitorSnapshot()}
            else if(event.name==='activespecial' || event.name==='activespecialv2'){
                const hint=DesktopFocus.specialEvent(event.name,event.data,Hyprland.focusedMonitor?.name);
                if(hint!==null){root.workspaceSettling=true;root.specialHint=hint;root.workspaceHint=null;}
                GlassTracker.refreshMonitorSnapshot();Hyprland.refreshToplevels()
            }
            if (event.name === "openwindow" || event.name === "activewindow" || event.name === "activewindowv2") {
                Hyprland.refreshToplevels()
            }
        }
    }

    Component.onCompleted:{root.refreshFocus();GlassTracker.inventoryUsers++;GlassTracker.refreshMonitorSnapshot();Hyprland.refreshToplevels()}
    Component.onDestruction:GlassTracker.inventoryUsers=Math.max(0,GlassTracker.inventoryUsers-1)

    function classify(id) {
        if (id === "org.quickintosh.Installer" ||
            (id === "io.github.kolunmi.Bazaar" && root.windowSnapshot.initialTitle === "App Store"))
            return "quickintoshWindow"
        if (/^org\.quickintosh\.settings$/i.test(id)) return "settings"
        if (!id) return "fallback"
        if (/^(ardia|dev\.ardia\.Ardia)$/i.test(id)) return "ardia"
        for (var i = 0; i < Categories.matchers.length; i++) {
            var m = Categories.matchers[i]
            var re = new RegExp(m.pattern, "i")
            if (re.test(id)) return m.category
        }
        return "fallback"
    }

    function menusFor(cat) {
        switch (cat) {
        case "settings": return SettingsMenus.menus
        case "calculator": return CalculatorMenus.menus
        case "ardia": return ArdiaMenus.menus
        case "browser": return Browser.menus
        case "vscode": return VsCode.menus
        case "ide": return Ide.menus
        case "terminal": return Terminal.menus
        case "filemanager": return FinderMenus.menus
        case "chat": return Chat.menus
        case "office": return Office.menus
        case "design": return Design.menus
        case "media": return Media.menus
        case "pdf": return Pdf.menus
        case "zathura": return Zathura.menus
        case "mail": return Mail.menus
        case "texteditor": return TextEditor.menus
        case "imageviewer": return ImageViewer.menus
        case "quickintoshWindow":
            return Fallback.menus.concat([{label:I18n.tr("Window"),items:[
                {label:I18n.tr("Zoom"),windowAction:"maximize"}
            ]}])
        default: return Fallback.menus
        }
    }
}
