import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
Scope {
 id:root
 property bool enabled:false
 readonly property string wallpaper:{const w=ShellConfig.options.wallpaper;const still=Theme.isLight ? w.pathLight:w.pathDark;return WallpaperSettings.primaryFrame || still || w.videoPath || w.path}
 readonly property string mode:Theme.isLight ? 'light' : 'dark'
 readonly property bool wallpaperGtk:ShellConfig.options.appearance.wallpaperGtk
 readonly property bool wallpaperFileIcons:ShellConfig.options.appearance.wallpaperFileIcons || WidgetState.widgetStyle==='tinted'
 onWallpaperGtkChanged:delay.restart()
 onWallpaperFileIconsChanged:delay.restart()
 // Palette output can also change through other Matugen integrations. Follow
 // the published palette, not just the wallpaper setting that initiated it.
 property bool profilePending:false
 FileView{id:paletteFile;property bool seen:false;path:Quickshell.env('HOME')+'/.local/state/quickintosh/theming/palette.json';preload:true;watchChanges:true;onFileChanged:reload();onLoaded:{seen=true;profileDelay.restart()}}
 Timer{id:profileDelay;interval:140;onTriggered:{if(!root.enabled)return;if(profile.running){root.profilePending=true;return}profile.command=['quickintosh-desktop-profile','mode',root.mode];profile.running=true}}
 Process{id:profile;onExited:{if(root.profilePending){root.profilePending=false;profileDelay.restart()}}}
 property bool pending:false
 onWallpaperChanged:delay.restart()
 onModeChanged:delay.restart()
 onEnabledChanged:if(enabled)delay.restart()
 Component.onCompleted:if(enabled)delay.restart()
 Timer {id:delay;interval:350;onTriggered:{if(!root.enabled || !root.wallpaper)return;if(worker.running){root.pending=true;return}worker.command=['/nix/store/vq4nai7cxppipd3qgirdnma27hxm0m8y-python3-3.14.7-env/bin/python3',Quickshell.shellDir+'/theming/apply.py','/nix/store/9zhf60ans3kyy4i9hhkjpskbk00512f2-noctalia-shell-2026-08-29_a08ff36/share/noctalia-shell',root.wallpaper,root.mode];worker.running=true}}
 Process {id:worker;onExited:(code,status)=>{AppearanceState.paletteMade();if(!paletteFile.seen){paletteFile.watchChanges=false;paletteFile.watchChanges=true;paletteFile.reload()}if(code)console.warn('Wallpaper application themes failed: see ~/.local/state/quickintosh/theming/apply.log');if(root.pending){root.pending=false;delay.restart()}}}
}
