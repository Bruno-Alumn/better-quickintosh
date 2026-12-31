import qs.startup as Startup
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
Scope {
    id:root
    required property var request
    required property var client
    property var target:null
    property var frozenTarget:null
    property var snapshot:null
    property bool animationStarted:false
    property bool motionStarted:false
    property bool useScale:false
    property bool hideRequested:false
    property int presentedFrames:0
    property bool prepared:false
    property bool emitted:false
    property bool captureFinished:false
    property real progress:request?.restoring ? 1:0
    readonly property var monitor:Hyprland.monitors.values.find(m=>m.id===client?.monitor)
    readonly property var screen:Quickshell.screens.find(s=>s.name===monitor?.name) || Quickshell.screens[0]
    readonly property var frame:{const at=client?.at || [0,0],size=client?.size || [640,480];return Qt.rect(at[0]-(monitor?.x || 0),at[1]-(monitor?.y || 0),size[0],size[1])}
    readonly property real shadowRange:Math.max(0,Math.min(128,client?.quickintoshFrame?.shadowRange || 0))
    readonly property var shadowOffset:{const value=client?.quickintoshFrame?.shadowOffset || [0,0];return value.every(n=>Number.isFinite(n) && Math.abs(n)<=512)?value:[0,0]}
    readonly property real padding:shadowRange>0 ? Math.ceil(shadowRange+Math.max(Math.abs(shadowOffset[0]),Math.abs(shadowOffset[1]))+2):0
    readonly property var renderFrame:Qt.rect(frame.x-padding,frame.y-padding,frame.width+padding*2,frame.height+padding*2)
    readonly property var destination:frozenTarget ? Qt.rect(frozenTarget.x-(monitor?.x || 0),frozenTarget.y-(monitor?.y || 0),frozenTarget.width,frozenTarget.height):Qt.rect((screen?.width || 800)/2-24,(screen?.height || 600)-58,48,48)
    readonly property var captureSource:screen
    readonly property real captureRadius:client?.quickintoshFrame?.radius || 0
    signal captured(var image)
    signal hidden()
    signal done(bool restoring)
    signal failed()
    function start(){
        if(motionStarted)return
        useScale=ShellConfig.options.dockAppearance.minimizeEffect==='scale'
        if(!frozenTarget)frozenTarget=target && (!target.monitor || target.monitor===screen?.name) ? Object.assign({},target):null
        animationStarted=true;motionStarted=true
        motion.start()
    }
    function begin(){
        if(prepared)return
        prepared=true
        if(request.restoring){captureFinished=true;animationStarted=true;return}
        captureTexture.scheduleUpdate()
        captureTexture.grabToImage(function(result){
            if(root.captureFinished)return
            if(!result || !result.url.toString()){root.failed();return}
            root.captureFinished=true;root.snapshot=result;root.captured(result)
            // Capture is immutable before hiding the client. The overlay remains input transparent.
            root.frozenTarget=root.target && (!root.target.monitor || root.target.monitor===root.screen?.name) ? Object.assign({},root.target):null;root.animationStarted=true
        })
    }
    Component.onCompleted:if(request?.restoring)Qt.callLater(begin)
    Timer{interval:1500;running:!root.captureFinished;onTriggered:{root.captureFinished=true;root.failed()}}
    Connections {
        target:overlay.contentItem.Window.window
        function onFrameSwapped(){
            if(!root.request)return // a last frame, when it is done
            if(root.request.restoring && root.captureFinished && !root.motionStarted && snapshotImage.status===Image.Ready){root.start();return}
            if(!root.request.restoring && root.captureFinished && root.animationStarted && !root.hideRequested && snapshotImage.status===Image.Ready){
                if(++root.presentedFrames>=3){root.hideRequested=true;root.hidden()}else overlay.contentItem.Window.window.update()
            }
        }
    }
    PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

        id:overlay
        screen:root.screen
        visible:!SettingsPreferences.locked
        anchors{top:true;bottom:true;left:true;right:true}
        color:'transparent';exclusionMode:ExclusionMode.Ignore
        WlrLayershell.namespace:'quickintosh:window-genie'
        // The Dock's level, ordered beneath it by its layer rule: the window passes behind the Dock.
        WlrLayershell.layer:WlrLayer.Top
        WlrLayershell.keyboardFocus:WlrKeyboardFocus.None
        mask:Region{}
        Item {
            id:captureFrame
            x:-8192-root.frame.width;y:-8192-root.frame.height;width:root.frame.width;height:root.frame.height
            clip:true;visible:true
            ScreencopyView {
                id:copy
                x:-root.frame.x;y:-root.frame.y;width:root.screen?.width || 1;height:root.screen?.height || 1
                captureSource:!root.request?.restoring && !root.hideRequested ? root.captureSource:null
                live:false;paintCursor:false
                onHasContentChanged:if(hasContent)Qt.callLater(root.begin)
            }
        }
        ShaderEffectSource {
            id:captureTexture
            x:-8192-root.frame.width;y:-8192-root.frame.height
            width:root.frame.width;height:root.frame.height
            sourceItem:captureFrame
            hideSource:true
            live:false
            visible:false
            textureSize:Qt.size(root.frame.width,root.frame.height)
        }
        Image{id:snapshotImage;source:root.snapshot?.url || '';visible:false;cache:false}
        ShaderEffect {
            anchors.fill:parent
            visible:!!root.snapshot && snapshotImage.status===Image.Ready && root.animationStarted
            property variant source:snapshotImage
            property vector4d windowRect:Qt.vector4d(root.renderFrame.x,root.renderFrame.y,root.renderFrame.width,root.renderFrame.height)
            property vector4d dockRect:Qt.vector4d(root.destination.x,root.destination.y,root.destination.width,root.destination.height)
            property vector4d contentRect:Qt.vector4d(root.padding,root.padding,root.frame.width,root.frame.height)
            property vector4d shadowColor:{const c=root.client?.quickintoshFrame?.shadowColor || [0,0,0,0];return Qt.vector4d(c[0],c[1],c[2],c[3])}
            property vector4d shadowParams:Qt.vector4d(root.shadowRange,root.client?.quickintoshFrame?.shadowPower || 3,root.shadowOffset[0],root.shadowOffset[1])
            property real progress:root.progress
            property real radius:root.captureRadius
            property real scaleEffect:root.useScale ? 1:0
            property real direction:root.frozenTarget?.position==='left' ? 1:root.frozenTarget?.position==='right' ? 2:0
            mesh:GridMesh{resolution:Qt.size(36,56)}
            vertexShader:Qt.resolvedUrl('genie.vert.qsb')
            fragmentShader:Qt.resolvedUrl('genie.frag.qsb')
        }
    }
    NumberAnimation {
        id:motion;target:root;property:'progress';from:root.request?.restoring ? 1:0;to:root.request?.restoring ? 0:1
        duration:root.useScale ? 280:480;easing.type:Easing.Linear
        onFinished:{if(!root.emitted){root.emitted=true;root.done(!!root.request?.restoring)}}
    }
}
