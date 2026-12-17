pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
Singleton {
 id:root
 property var targets:[]
 property var baselineTargets:[]
 // Always route ALL shell overlays, widgets, menus, dock stacks, and notifications
 // through Hyprland's native GPU hyprglass so every Liquid Glass surface refracts
 // live windows underneath instead of static wallpaper.
 readonly property var permanentTargets:["menus","banners","notifications","cc","osd","spotlight","power","assistant","widgets","editor","menubar","dock"]
 function applied(target){return !!target}
 Timer{id:reload;interval:20;onTriggered:file.reload()}
 FileView {
  id:file;watchChanges:true
  path:(Quickshell.env('XDG_STATE_HOME') || Quickshell.env('HOME')+'/.local/state')+'/quickintosh/settings/native-glass-runtime.json'
  onFileChanged:reload.restart()
  onLoaded:{try{const data=JSON.parse(text());root.targets=data.instance===Quickshell.env('HYPRLAND_INSTANCE_SIGNATURE') ? data.targets || []:[]}catch(_){root.targets=[]}}
  onLoadFailed:root.targets=[]
 }
 FileView{
  id:baseline;watchChanges:true
  path:(Quickshell.env('XDG_STATE_HOME') || Quickshell.env('HOME')+'/.local/state')+'/quickintosh/settings/native-glass-baseline.json'
  onFileChanged:baseline.reload()
  onLoaded:{try{const data=JSON.parse(text());root.baselineTargets=data.instance===Quickshell.env('HYPRLAND_INSTANCE_SIGNATURE') ? data.targets || []:[]}catch(_){root.baselineTargets=[]}}
  onLoadFailed:root.baselineTargets=[]
 }
}
