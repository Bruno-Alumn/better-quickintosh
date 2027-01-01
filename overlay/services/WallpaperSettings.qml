pragma Singleton
import QtQuick
import Quickshell
import qs.services
import "WallpaperShuffle.js" as Shuffle
Singleton{
 id:root
 readonly property var options:ShellConfig.options.wallpaper
 readonly property var folders:options.folders
 readonly property var favorites:options.favorites
 readonly property var perDisplay:options.perDisplay
 property var sharedVideos: ({})
 function shareVideo(output,path){
    if ((sharedVideos[output] || "")===path) return
    sharedVideos=Object.assign({},sharedVideos,{[output]:path})
 }
 property var frames: ({})
 function frame(output,path){frames=Object.assign({},frames,{[output]:path})}
 readonly property string primaryFrame: frames[Quickshell.screens[0]?.name] || ""
 function independent(name){
    const c=itemFor(name)
    return !!(c.path || c.videoPath || c.pathLight || c.pathDark || c.engine?.path)
 }
 function profile(name){return independent(name) ? itemFor(name):options}
 function projectFor(name){
    const c=profile(name), themed=Theme.isDark ? c.pathDark:c.pathLight, path=themed || c.path
    if (!c.engine || (!themed && c.videoPath)) return null
    const slot=(Theme.isDark ? c.pathDark:c.pathLight) ? (Theme.isDark ? "pathDark":"pathLight"):"path"
    const p=c.engine[slot]
    return p && p.preview===path ? p:null
 }
 function controls(name,path){return itemFor(name).engineControls?.[path] || options.engineControls[path] || {}}
 function configure(name,path,key,value){
    const next=Object.assign({},controls(name,path),{[key]:value})
    set(name,'engineControls',Object.assign({},itemFor(name).engineControls,{[path]:next}))
 }
 function selectProject(name,key,item){
    const selected=Object.assign({},profile(name).engine)
    if(item.renderer!==undefined){
        const {path,preview,renderer,assets,dependency,base,error,id,name:title}=item
        selected[key]={path,preview,renderer,assets,dependency,base,error,id,name:title}
    }else delete selected[key]
    set(name,'engine',selected)
 }
 // The output, never the focused desktop, selects the wallpaper profile.
 function itemFor(name){return perDisplay[name] || {}}
 function pictureFor(name){
    const c=profile(name)
    return (Theme.isDark ? c.pathDark:c.pathLight) || c.path || options.path || ""
 }
 function pathFor(name){const c=itemFor(name);return frames[name] || (Theme.isDark ? c.pathDark:c.pathLight) || c.path || ''}
 function videoFor(name){if(sharedVideos[name])return sharedVideos[name];const c=itemFor(name);return (Theme.isDark ? c.pathDark:c.pathLight) ? '' : (c.videoPath || '')}
 function isVideo(path){return /\.(mp4|webm|mkv|mov|m4v)$/i.test(path || '')}
 // Bundled images are kept in the user's home, so the same image can have several paths: there, in the shell as
 // tools/deploy.sh installs it, and in the package.
 function bundledName(path){return (/^(?:(?:\/nix\/store\/[^/]+|.*\/\.local\/share\/quickintosh\/overlay)-quickintosh-source-[^/]+\/assets\/(?:wallpapers|colors)|.*\/\.local\/share\/quickintosh\/wallpapers)\/([^/]+)$/.exec(path || '') || [])[1] || ''}
 function sameWallpaper(a,b){return !!a && (a===b || !!bundledName(a) && bundledName(a)===bundledName(b))}
 function previewPath(name,target){
  if(target==='lockscreen')return options.lockscreenPath || ''
  const c=profile(name)
  const themed=target==='desktopLight' ? c.pathLight:target==='desktopDark' ? c.pathDark:(Theme.isDark ? c.pathDark:c.pathLight)
  return themed || c.videoPath || c.path || (name ? previewPath('',target):'')
 }
 function set(name,key,value){if(!name){options[key]=value;return}const all=Object.assign({},perDisplay),entry=Object.assign({},all[name] || {});entry[key]=value;all[name]=entry;options.perDisplay=all}
 function apply(name,target,item){
  const key=target==='lockscreen' ? 'lockscreenPath':target==='desktopLight' ? 'pathLight':target==='desktopDark' ? 'pathDark':'path'
  const path=item.renderer!==undefined ? item.preview:item.path
  if(key==='lockscreenPath'){options.lockscreenPath=path;return}
  selectProject(name,key,item)
  if(key!=='path' && item.renderer!==undefined)set(name,'videoPath','')
  if(item.video){set(name,'videoPath',item.path);set(name,'pathLight','');set(name,'pathDark','')}
  else{if(key==='path'){set(name,'videoPath','');set(name,'pathLight','');set(name,'pathDark','')}set(name,key,path)}
 }
 function advance(name,now){
    const c=profile(name), list=c.playlist || []
    if(!c.cycling || list.length<2)return
    if(c.schedule){
        const [start,end]=c.schedule.split("-")
        const time=I18n.date(now,"hh:mm")
        if(start<end ? time<start || time>=end:time<start && time>=end)return
    }
    const current=list.findIndex(item=>item.path===projectFor(name)?.path)
    const jump=c.randomize ? 1+Math.floor(Math.random()*(list.length-1)):1
    apply(name,"desktop",list[(current+jump)%list.length])
 }
 function inherit(name){
    const all=Object.assign({},perDisplay);delete all[name];options.perDisplay=all}
 function favorite(path){options.favorites=favorites.includes(path) ? favorites.filter(p=>p!==path):favorites.concat([path])}
 function addFolder(path){if(!folders.includes(path))options.folders=folders.concat([path])}
 function removeFolder(path){options.folders=folders.filter(p=>p!==path)}
 function next(){
  if(!WallpaperLibrary.loaded)return
  const now=Date.now()
  // Switched on for the first time, or the clock was set back: from now on.
  if(!options.shuffleLast || options.shuffleLast>now){options.shuffleLast=now;return}
  if(!Shuffle.due(options.shuffleLast,now,options.shuffleSeconds))return
  const list=Shuffle.candidates(WallpaperLibrary.personal,WallpaperLibrary.shipped,favorites,options.shuffleFavorites)
  const item=Shuffle.pick(list,previewPath('','desktop'),options.shuffleRandom ? Math.random():-1,sameWallpaper)
  if(!item)return
  options.shuffleLast=now
  apply('','desktop',item)
 }
 // The Settings app has this service too; only the shell changes the picture. A day is longer than most
 // computers are on: look at least once a minute whether the time is up.
 Timer{interval:Math.max(15,Math.min(60,root.options.shuffleSeconds))*1000;repeat:true;triggeredOnStart:true;running:ShellConfig.ready && WallpaperLibrary.loaded && root.options.shuffleEnabled && FocusState.primary;onTriggered:root.next()}
}
