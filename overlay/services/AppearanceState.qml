pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
Singleton {
 id:root
 readonly property var options:ShellConfig.options.appearance
 readonly property color highlight:options.highlightMode==='custom' ? options.highlightColor:Theme.accent
 readonly property int sidebarIconSize:options.sidebarSize==='small' ? 19:options.sidebarSize==='large' ? 27:23
 readonly property int sidebarFontSize:options.sidebarSize==='small' ? 12:options.sidebarSize==='large' ? 15:13
 property var palette:({})
 readonly property color wallpaperAccent:palette[Theme.isLight ? 'light':'dark']?.primary || '#0a84ff'
 function applyAppearance(mode) {
     if (mode!=='light' && mode!=='dark') return
     if (Theme.mode!==mode) Theme.setMode(mode)
     const style=mode==='dark' ? 'dark':'auto'
     if (WidgetState.widgetStyle!==style) WidgetState.widgetStyle=style
 }
 function updateSchedule(time,dawn,dusk,force) {
     const mode=time>=dawn && time<dusk ? 'light':'dark'
     // A manual icon choice lasts until the next actual day/night change.
     if (force || Theme.mode!==mode) applyAppearance(mode)
 }
 function followSun(time,force) {
     const minutes=(value,fallback)=>{
         const parts=String(value || '').split(':')
         const h=Number(parts[0]), m=Number(parts[1])
         return h>=0 && h<24 && m>=0 && m<60 ? h*60+m:fallback
     }
     const dawn=WeatherState.available ? minutes(WeatherState.sunrise,420):420
     const dusk=WeatherState.available ? minutes(WeatherState.sunset,1140):1140
     updateSchedule(time,dawn,dusk,force)
 }
 function chooseAppearance(mode) {
     SettingsPreferences.profile.autoAppearance=mode==='auto'
     if (mode==='auto') {
         const now=new Date()
         followSun(now.getHours()*60+now.getMinutes(),true)
     } else applyAppearance(mode)
 }
 readonly property string iconStyle:WidgetState.widgetStyle
 readonly property bool iconDark:iconStyle==='tinted' || (iconStyle==='auto' && !Theme.isLight)
     || (iconStyle==='dark' && (!options.darkIconsAutomatic || !Theme.isLight))
     || (iconStyle==='clear' && (options.iconAppearance==='dark' || (options.iconAppearance==='auto' && !Theme.isLight)))
 readonly property var iconPalette:palette[iconDark ? 'dark':'light'] || ({})
 readonly property string paletteRole:options.iconPaletteRole || 'primary'
 readonly property color iconColor:options.iconTintMode==='auto' ? (iconPalette[paletteRole] || wallpaperAccent):(iconDark ? options.iconDarkColor:options.iconLightColor)
 readonly property bool tinted:iconStyle==='tinted'
 readonly property real treatment:tinted ? 3:iconStyle==='clear' ? 2:iconDark ? 1:0
 readonly property real strength:options.iconTreatmentStrength
 readonly property color tintInk:iconColor.hslLightness<0.61 ? Qt.hsla(iconColor.hslHue,iconColor.hslSaturation,0.68,1):iconColor
 readonly property color iconLow:tinted ? tintInk:(iconDark ? '#242428':'#e4e4e9')
 readonly property color iconHigh:tinted ? '#151519':(iconDark ? '#eeeeef':'#202024')
 function syncAccent(){if(options.accentMode==='auto' && String(Theme.accent)!==String(wallpaperAccent))Theme.setAccent(String(wallpaperAccent))}
 Connections{target:root.options;function onAccentModeChanged(){root.syncAccent()}}
 onWallpaperAccentChanged:syncAccent()
 // The folder is made by the first run of theming/apply.py, and could not be watched before.
 function paletteMade(){if(!paletteFile.seen){paletteFile.watchChanges=false;paletteFile.watchChanges=true;paletteFile.reload()}}
 FileView{id:paletteFile;property bool seen:false;path:Quickshell.env('HOME')+'/.local/state/quickintosh/theming/palette.json';watchChanges:true;onFileChanged:reload();onLoaded:{seen=true;try{root.palette=JSON.parse(text());root.syncAccent()}catch(error){}}}
}
