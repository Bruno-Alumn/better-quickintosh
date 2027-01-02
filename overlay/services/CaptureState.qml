pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
Singleton {
    id:root
    property bool enabled:false
    // What is being chosen ends with the lock. A recording and the pinned pictures go on.
    property bool locked:false
    onLockedChanged:if(locked){if(opened || scrolling)cancel();cameraOpened=false}
    property bool opened:false
    property double quietClipboardUntil:0
    signal screenshotSaved(string path)
    property bool cameraOpened:false
    property string pickedColor:""
    property string resultText:""
    property string resultTitle:""
    property var textHistory:[]
    function rememberText(value){
        if(value.length<=100000)textHistory=[value].concat(textHistory.filter(v=>v!==value)).slice(0,6)
    }
    property var palette:[]
    property string recordFormat:"mp4"
    property bool recording:false
    property double recordingSince:0
    property double recordingEnded:0 // and its video is being made
    // The clock is truncated to whole seconds, so it can be behind recordingSince at first.
    readonly property int recordSeconds:Math.max(0,Math.floor(((recordingEnded || recordClock.date.getTime())-recordingSince)/1000))
    readonly property string recordTime:Math.floor(recordSeconds/60)+":"+String(recordSeconds%60).padStart(2,"0")
    SystemClock {id:recordClock;precision:SystemClock.Seconds;enabled:root.recording && !root.recordingEnded}
    function launch(kind) {
        if (!opened) { open(kind); return }
        // Let the editor unmap before requesting a fresh frame.
        const session=frame.session
        opened=false
        Qt.callLater(() => {
            if (!root.opened && root.frame.session===session) root.open(kind)
        })
    }
    property bool busy:false
    property bool workerReady:false
    property bool workerWanted:false
    property bool restartReady:true
    property string mode:"region"
    // The shortcuts of a Mac: "save" makes a file and "copy" does not, whatever is set for the screenshot
    // menu, and an area is taken as soon as the mouse is let go.
    property string keep:""
    readonly property bool instant:keep!=="" && mode==="region"
    property string pendingMode:""
    property string pendingEditPath:""
    property var pendingQueue:[]
    property var frame:({})
    property var pins:[]
    property string pixelHex:"#000000"
    property var pixelRgb:[0,0,0]
    property int pixelX:0
    property int pixelY:0
    property bool flash:false
    property string flashMonitor:""
    readonly property var options:ShellConfig.options.capture
    signal elementSelected(var box)
    property bool scrolling:false
    property string scrollHint:""
    function beginScroll(rect){
        if(!opened || busy || !workerReady)return
        opened=false
        busy=true
        send({action:"scrollStart",box:[rect.x,rect.y,rect.w,rect.h]})
    }
    function scrollStep(copy){
        if(!scrolling || busy)return
        const session=frame.session
        scrolling=false
        busy=true
        if(copy){announce("copy");send({action:"scrollFinish",config:config()})}
        else Qt.callLater(() => {
            if (root.enabled && root.busy && root.frame.session===session) root.send({action:"scrollNext"})
        })
    }
    signal captured()
    signal taken() // a picture of the screen, not one that was opened for Markup
    function announce(kind){if((kind==="copy" || kind==="save") && !frame.editSelection)taken()}
    signal imagePatch(int id,string path,var box)
    signal error(string message)
    function send(data) {
        if(workerReady){worker.write(JSON.stringify(data)+"\n");return}
        if(!enabled || !data || data.action==="cancel" || data.action==="unpin" || data.action==="stopRecord")return
        workerWanted=true
        pendingQueue=pendingQueue.concat([data])
    }
    function filename(width,height,mode){if(frame.editSelection && frame.filename)return frame.filename;const now=new Date();return options.filenameTemplate.replace('{date}',I18n.date(now,'yyyy-MM-dd')).replace('{time}',I18n.date(now,'hh-mm-ss')).replace('{datetime}',I18n.date(now,'yyyy-MM-dd_hh-mm-ss')).replace('{w}',String(Math.round(width))).replace('{h}',String(Math.round(height))).replace('{mode}',mode)}
    function config() {return {autoSave:keep ? keep==="save" : options.autoSave,screenshotCursor:options.screenshotCursor,directory:options.directory,filenameTemplate:options.filenameTemplate,feedback:options.feedback,ocrLanguages:options.ocrLanguages,recordFormat:recordFormat,recordSystemAudio:options.recordSystemAudio,recordMic:options.recordMic,recordCursor:options.recordCursor,recordMaxSeconds:options.recordMaxSeconds,videoDirectory:options.videoDirectory}}
    function prepare(kind) {
        const screens=Quickshell.screens
        send({action:"prepare",mode:kind,config:config(),
              singleOutput:screens.length===1 ? screens[0].name : ""})
    }
    function open(kind,keeping) {
        if(!enabled || locked)return
        if(opened){cancel();return}
        if(busy || scrolling)return
        flash=false
        quietClipboardUntil=Date.now()+1500;busy=true;resultText="";resultTitle="";palette=[];mode=kind || "region";recordFormat="mp4";keep=keeping || "";pendingEditPath=""
        workerWanted=true
        if(!workerReady || !restartReady){pendingMode=mode;return}
        prepare(mode)
    }
    function editFile(path){
        if(!enabled || locked || busy || scrolling || !path)return
        opened=false;busy=true;resultText="";resultTitle="";palette=[];mode="annotate";keep="";pendingMode=""
        workerWanted=true
        if(!workerReady || !restartReady){pendingEditPath=path;return}
        send({action:"editImage",path:path})
    }
    function cancel() {
        scrolling=false
        const interrupted=busy
        pendingMode="";pendingEditPath="";pendingQueue=[];opened=false;busy=false;frame=({})
        // A synchronous worker cannot read cancel until prepare/finish returns.
        // Stop it so a late prepared event cannot remap a cancelled overlay.
        if(interrupted && !recording && worker.running){workerReady=false;if(pins.length===0)workerWanted=false;restartReady=false;restart.restart()}
        else send({action:"cancel"})
    }
    function abort(message){cancel();error(message)}
    function sample(x,y) {send({action:"sample",x:Math.round(x),y:Math.round(y)})}
    function copyColor(){send({action:"text",text:pixelHex})}
    function pickColor(){send({action:"colorResult"});opened=false}
    function mosaic(id,box,block,effect){send({action:"mosaic",id:id,box:box,block:block,effect:effect || "mosaic"})}
    function finishRaw(kind,box,target){announce(kind);quietClipboardUntil=Date.now()+1500;opened=false;busy=true;send({action:"finishRaw",kind:kind,box:[box.x,box.y,box.w,box.h],width:box.w,height:box.h,target:target || "",config:config()})}
    function finish(kind,path,width,height,target){announce(kind);quietClipboardUntil=Date.now()+1500;opened=false;busy=true;send({action:"finish",kind:kind,path:path,width:width,height:height,target:target || "",config:config()})}
    function unpin(id) {const p=pins.find(p=>p.id===id);if(p)send({action:"unpin",path:p.path});pins=pins.filter(p=>p.id!==id)}
    Process {
        id:worker;running:root.enabled && root.workerWanted && root.restartReady;stdinEnabled:true
        command:["/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3",Quickshell.shellDir+"/capture/backend.py"]
        stdout:SplitParser {onRead:line=>{
            try {
                const event=JSON.parse(line)
                if(event.type==="ready"){
                    root.workerReady=true
                    if(root.pendingMode){const nextMode=root.pendingMode;root.pendingMode="";root.prepare(nextMode)}
                    else if(root.pendingEditPath){const nextPath=root.pendingEditPath;root.pendingEditPath="";root.send({action:"editImage",path:nextPath})}
                    if(root.pendingQueue.length){const queued=root.pendingQueue;root.pendingQueue=[];for(const item of queued)root.send(item)}
                }
                else if(event.type==="element" && root.opened && event.session===root.frame.session)root.elementSelected(event.box)
                else if(event.type==="scroll" && root.enabled){
                    root.scrollHint=event.hint || I18n.tr("%1 px · Scroll down, then add").arg(event.height)
                    root.busy=false
                    root.scrolling=true
                }
                else if(event.type==="prepared"){if(root.locked){root.busy=false;root.cancel();return}root.frame=event;root.busy=false;root.captured();root.opened=true}
                else if(event.type==="sample"){root.pixelHex=event.hex;root.pixelRgb=event.rgb;root.pixelX=event.x;root.pixelY=event.y}
                else if(event.type==="mosaic")root.imagePatch(event.id,event.path,event.box)
                else if(event.type==="pinned"){root.pins=root.pins.concat([event]);root.busy=false;root.frame=({})}
                else if(event.type==="result"){root.resultTitle=event.title;if(event.title==="Text Capture")root.rememberText(event.text);root.resultText=event.text || "";root.palette=event.palette || [];if(event.title==="Pixel color" && root.palette.length)root.pickedColor=root.palette[0];root.busy=false;root.opened=true;}
                else if(event.type==="recording"){root.recordingSince=Date.now();root.recordingEnded=0;root.recording=true;root.busy=false;root.opened=false;root.frame=({})}
                else if(event.type==="saving")root.recordingEnded=Date.now()
                else if(event.type==="recorded"){root.recording=false;if(!root.opened && !root.busy){root.resultTitle="Recording saved";root.resultText=event.path}}
                else if(event.type==="complete"){root.quietClipboardUntil=Date.now()+800;if(event.saved && ["copy","save","fullscreen"].includes(event.action))root.screenshotSaved(event.saved);root.busy=false;root.opened=false;root.frame=({});if(event.flash){root.flashMonitor=event.monitor;root.flash=true;flashEnd.restart()}}
                else if(event.type==="emptyOcr"){root.busy=false;root.opened=true;root.error("No text was found. Select another area or change the OCR language.")}
                else if(event.type==="error"){if(event.recording===false){root.recording=false;if(root.opened || root.busy){root.error(event.message);return}}root.abort(event.message)}
            } catch(e) {console.warn("Capture worker event:",e)}
        }}
        onExited:{const wasRecording=root.recording;root.scrolling=false;root.workerReady=false;root.recording=false;root.busy=Boolean(root.pendingMode || root.pendingEditPath);root.opened=false;root.frame=({});if(wasRecording)root.error("Screen recording stopped unexpectedly.");if(root.enabled && root.workerWanted){root.restartReady=false;restart.restart()}}
    }
    Timer {id:restart;interval:1000;onTriggered:root.restartReady=true}
    Timer {interval:30000;running:root.busy;onTriggered:root.abort("Screenshot operation timed out. Please try again.")}
    Timer {id:flashEnd;interval:100;onTriggered:root.flash=false}
    function maybeReclaim(){if(!enabled && !recording && pins.length===0)workerWanted=false}
    onRecordingChanged:maybeReclaim()
    onPinsChanged:maybeReclaim()
    onEnabledChanged:if(!enabled){textHistory=[];resultTitle="";resultText="";scrolling=false;restart.stop();restartReady=true;pendingMode="";pendingEditPath="";pendingQueue=[];busy=false;opened=false;frame=({});cameraOpened=false;pins=[];maybeReclaim()}
}
