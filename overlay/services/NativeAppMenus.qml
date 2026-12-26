pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.ui.topbar.menubar.globalmenu
Singleton {
 id:root
 property var menus:[]
 property int actionSerial:0
 readonly property int focusedPid:GlobalMenuService.desktopMode ? 0:Number(GlobalMenuService.windowSnapshot?.pid || 0)
 function send(data){if(worker.running)worker.write(JSON.stringify(data)+'\n')}
 onFocusedPidChanged:{menus=[];send({focus:focusedPid})}
 function invoke(owner,id,targetPid){send({action:'invoke',owner:owner,id:id,targetPid:targetPid || root.focusedPid,token:++root.actionSerial})}
 function open(owner,id){send({action:'open',owner:owner,id:id})}
 Timer{id:again;interval:2000;onTriggered:{interval=Math.min(interval*2,60000);worker.running=true}}
 Process{id:worker;running:true;stdinEnabled:true;command:['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellPath('services/appmenu-broker.py')]
  onStarted:root.send({focus:root.focusedPid})
  onExited:{root.menus=[];again.restart()}
  stdout:SplitParser{onRead:line=>{again.interval=2000;try{const result=JSON.parse(line);if(result.actionResult!==undefined){if(!result.ok)MenuActions.report(result.error || 'Action failed')}else if(result.pid===root.focusedPid)root.menus=result.menus}catch(error){console.warn('App menu response:',error)}}}
 }
}
