import qs.services
pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Singleton {
    id: root

    property var monitorSnapshots: []
    property var clientsSnapshot: []
    property int workspaceEpoch: 0
    property var workspaceInventory: ({epoch: 0, clients: []})
    readonly property var workspaceInventoryEvents: ["workspace", "workspacev2", "focusedmon", "movewindow", "movewindowv2", "openwindow", "closewindow", "minimized", "pin", "changefloatingmode"]

    IpcHandler{target:"performance";function status():string{return JSON.stringify({captureUsers:root.captureUsers,inventoryUsers:root.inventoryUsers,precisionUsers:root.precisionUsers,nativeRefreshes:root.nativeRefreshes,clientQueries:root.clientQueries,fast:root.fast})}}
    property string clientsSignature:""
    property bool pairedInventory: false
    property string latestGeometry:""
    property string nativeGeometry:""
    property bool nativePending:false
    property int nativeRefreshes:0
    property int clientQueries:0
    function geometrySignature(data){return JSON.stringify(data.map(c=>[c.address,c.pid,c.class,c.at,c.size,c.monitor,c.workspace?.id,c.workspace?.name,c.hidden,c.mapped,c.floating,c.pinned,c.fullscreen,c.focusHistoryID]))}
    function refreshNativeIfChanged(){
        if(!nativePending || !latestGeometry || nativeGeometry===latestGeometry)return
        nativePending=false;nativeGeometry=latestGeometry;nativeRefreshes++;Hyprland.refreshToplevels()
    }
    property int snapshotSerial:0
    property bool snapshotAgain:false
    property double clientsUpdated:0
    function captureSnapshot() {
        if (Date.now()-clientsUpdated < 120 && snapshotSerial > 0) return snapshotSerial
        if(clientsQuery.running) {snapshotAgain=true;return snapshotSerial+1}
        clientsQuery.running=true
        return snapshotSerial+1
    }
    CompositorQuery {
        id:clientsQuery
        queries: ["clients"]
        property int workspaceQueryEpoch: 0
        onRunningChanged: if (running) workspaceQueryEpoch = root.workspaceEpoch

        command:[(Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? "/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query" : "hyprctl"),"clients","-j"]
        onFinished:text=>{
                try{
                    const data=JSON.parse(text),signature=JSON.stringify(data)
                    if (clientsQuery.workspaceQueryEpoch === root.workspaceEpoch) {
                        if (root.workspaceInventory.epoch !== root.workspaceEpoch || signature !== root.clientsSignature)
                            root.workspaceInventory = {epoch: root.workspaceEpoch, clients: data}
                    } else root.snapshotAgain = true

                    if(signature!==root.clientsSignature){
                        root.clientsSignature=signature
                        root.clientsSnapshot=data
                        root.latestGeometry=root.geometrySignature(data)
                    }
                    root.refreshNativeIfChanged()
                }catch(_){if(root.pairedInventory)root.snapshotAgain=true}
                root.pairedInventory=false
                root.clientQueries++;root.clientsUpdated=Date.now();root.snapshotSerial++
            }
        onExited:if(root.snapshotAgain){root.snapshotAgain=false;Qt.callLater(function(){clientsQuery.running=true})}
    }
    property bool monitorQueryAgain:false
    CompositorQuery {
        id: monitorQuery
        queries: ["monitors"]
        onExited:if(root.monitorQueryAgain){root.monitorQueryAgain=false;Qt.callLater(function(){monitorQuery.running=true})}
        command: [(Quickshell.env("QUICKINTOSH_ISOLATED")==="1" ? "/nix/store/3wb1qkzr90r0hwcss26kgl8ncp11pfnk-quickintosh-query/bin/quickintosh-query" : "hyprctl"), "monitors", "-j"]
        onFinished:text=>{
                try { const data=JSON.parse(text);if(JSON.stringify(data)!==JSON.stringify(root.monitorSnapshots))root.monitorSnapshots=data }
                catch (error) { console.warn("Glass monitor query:", error) }
            }
    }
    Component.onCompleted: monitorQuery.running = true

    // The pixels a display really has. `screen.devicePixelRatio` is a whole number of Wayland's times our own
    // scale: 2.2 at a scale of 1.2, where a wallpaper would be blown up to 3201x1800 for a display of 1920x1080.
    function pixels(screen) {
        if (!screen) return Qt.size(1, 1)
        const m = root.monitorSnapshots.find(m => m.name === screen.name)
        if (!m || !m.width) return Qt.size(Math.round(screen.width * screen.devicePixelRatio), Math.round(screen.height * screen.devicePixelRatio))
        return m.transform % 2 ? Qt.size(m.height, m.width) : Qt.size(m.width, m.height)
    }

    function refreshMonitorSnapshot() {
        if (!monitorQuery.running) monitorQuery.running = true;else root.monitorQueryAgain=true
        Hyprland.refreshMonitors()
    }
    property int inventoryUsers:0
    property int captureUsers: 0
    property int captureRequestSerial:0
    onCaptureUsersChanged: {
        if (captureUsers > 0) { refreshMonitorSnapshot(); captureRequestSerial=refreshWindows() || 0 }
    }
    property int precisionUsers: 0
    onInventoryUsersChanged:if(inventoryUsers>0){root.refreshMonitorSnapshot();root.captureSnapshot()}
    property bool fast: false
    property bool expectFocusV2: false
    function clearFocusPair() { root.expectFocusV2=false }
    function refreshFocusInventory(name) {
        // Only share a query started by the immediately preceding v1 event
        // in this dispatch. An older in-flight read still needs a follow-up.
        const paired = name === "activewindowv2" && root.expectFocusV2 && clientsQuery.running
        root.clearFocusPair()
        if (paired) {
            root.pairedInventory=true
            return
        }
        const fresh = name === "activewindow" && !clientsQuery.running
        root.refreshWindows()
        if (fresh && clientsQuery.running) {
            root.expectFocusV2=true
            Qt.callLater(root.clearFocusPair)
        }
    }
    property bool workspaceTextureTransition:false
    Timer{id:workspaceTextureRelease;interval:900;onTriggered:root.workspaceTextureTransition=false}
    property int transitionEpoch: 0
    property string closingAddress: ""
    property bool sessionLocked: false
    property bool closing: false
    readonly property bool captureBlocked: sessionLocked || unlockSettle.running

    onSessionLockedChanged: {
        if (!sessionLocked){
            root.clientsUpdated=0;root.refreshInventory();root.refreshMonitorSnapshot()
            unlockSettle.restart()
        }
    }

    Timer {
        id: unlockSettle
        interval: 1500
    }
    property string lastSignature: ""

    property int captureFastInterval: 40
    property int captureIdleInterval: 500
    property real captureMargin: 200
    property real backdropScale: RenderingState.textureScale

    readonly property var transitionEvents: ["workspace", "workspacev2", "activespecial", "activespecialv2"]
    readonly property var geometryEvents: ["openwindow", "closewindow", "movewindow", "movewindowv2", "fullscreen", "changefloatingmode", "workspace", "workspacev2", "activespecial", "activespecialv2", "pin", "minimized"]

    function signature() {
        var v = Hyprland.toplevels.values
        var parts = []
        for (var i = 0; i < v.length; i++) {
            var o = v[i].lastIpcObject
            if (!o)
                continue
            parts.push((o.address ?? "") + ":" + (o.at ? o.at.join(",") : "") + ":" + (o.size ? o.size.join(",") : "") + ":" + (o.hidden ? 1 : 0) + ":" + (o.workspace ? o.workspace.id : ""))
        }
        return parts.join("|")
    }

    function markActive() {
        root.fast = true
        fastOff.restart()
    }

    function refreshWindows() {
        if(root.precisionUsers>0 || root.fast){root.nativeGeometry="";root.nativeRefreshes++;Hyprland.refreshToplevels();return}
        root.nativePending=true
        const serial=root.captureSnapshot()
        if(!clientsQuery.running)root.refreshNativeIfChanged()
        return serial
    }
    // Native precision refresh bypasses IPC. Other modes already requested it.
    function refreshInventory() {
        return root.refreshWindows() || root.captureSnapshot()
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            var n = event.name
            if (root.workspaceInventoryEvents.indexOf(n) !== -1) {
                root.workspaceEpoch++
                root.clientsUpdated = 0
                if (root.inventoryUsers > 0) windowSettle.restart()
            }

            if(n !== "activewindowv2")root.expectFocusV2=false
            if(root.geometryEvents.indexOf(n)!==-1 || n === "activewindow" || n === "activewindowv2")root.clientsUpdated=0
            if (root.transitionEvents.indexOf(n) !== -1 || n === "focusedmon" || n.indexOf("monitor") === 0)
                root.refreshMonitorSnapshot()
            if (n === "closewindow") {
                root.closingAddress = String(event.data).split(",")[0].replace(/^0x/i, "").toLowerCase()
                root.closing = true
                closingOff.restart()
            }
            if(n === "activewindow" || n === "activewindowv2") {
                if((root.inventoryUsers>0 || root.captureUsers>0) && !root.precisionUsers && !root.fast)
                    root.refreshFocusInventory(n)
                else if(root.captureUsers>0 || root.inventoryUsers>0)root.refreshWindows()
                if(root.captureUsers>0)RenderingState.updateGeometry()
                return
            }
            if (root.geometryEvents.indexOf(n) === -1)
                return
            if (root.transitionEvents.indexOf(n) !== -1)
                {root.workspaceTextureTransition=true;workspaceTextureRelease.restart();root.transitionEpoch++}
            root.markActive()
            windowSettle.restart()
        }
    }

    Timer {
        id: windowSettle
        interval: 25
        onTriggered: {
            if(root.captureUsers>0 && root.inventoryUsers>0)root.refreshInventory()
            else if(root.captureUsers>0)root.refreshWindows()
            else if(root.inventoryUsers>0)root.captureSnapshot()
        }
    }

    Timer {
        id: closingOff
        interval: 700
        onTriggered: {
            root.closing = false
            root.closingAddress = ""
        }
    }

    Timer {
        id: fastOff
        interval: 900
        onTriggered: {
            root.fast = false
            // The final animation frame can be the last damaged compositor
            // frame. Refresh settled visibility even if no more frames arrive.
            root.refreshMonitorSnapshot()
            if(root.captureUsers>0 || root.inventoryUsers>0)root.captureSnapshot()
            if(root.captureUsers>0){RenderingState.updateGeometry();Hyprland.refreshToplevels()}
        }
    }

    property double lastNativeInventory:0
    property double lastGeometryFrame:0
    FrameAnimation{
        running:root.captureUsers>0 && !RenderingState.geometryAvailable && (root.precisionUsers>0 || root.fast)
        onTriggered:{
            const now=Date.now(),fps=RenderingState.geometryFps
            if(fps>0 && now-root.lastGeometryFrame<1000/fps-.5)return
            root.lastGeometryFrame=now
            const signature=root.signature();if(signature!==root.lastSignature){root.lastSignature=signature;root.markActive()}
            RenderingState.updateGeometry()
            if(!RenderingState.geometryAvailable || now-root.lastNativeInventory>250){root.lastNativeInventory=now;root.refreshWindows()}
        }
    }
    Timer{
        interval:root.captureUsers>0 ? root.captureIdleInterval : 30000
        running:(root.captureUsers>0 || root.inventoryUsers>0) && !(root.captureUsers>0 && (root.precisionUsers>0 || root.fast))
        repeat:true
        onTriggered:{const signature=root.signature();if(signature!==root.lastSignature){root.lastSignature=signature;root.markActive()}if(root.captureUsers>0){RenderingState.updateGeometry();root.refreshWindows()}else root.captureSnapshot()}
    }
}
