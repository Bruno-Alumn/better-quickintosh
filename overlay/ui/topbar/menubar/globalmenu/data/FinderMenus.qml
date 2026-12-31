pragma Singleton
import QtQuick
import QtQuick.Dialogs
import Quickshell
import Quickshell.Hyprland
import qs.services
import qs.ui.topbar.menubar.globalmenu
Singleton {
 id:root
 readonly property bool desktop:GlobalMenuService.desktopMode
 readonly property bool selected:!desktop || DesktopFiles.selection.length>0
 function command(label,args){return {label:I18n.tr(label),command:args}}
 function item(label,mods,key,action,disabled){return {label:I18n.tr(label),mods:mods,key:key,desktopAction:action || '',disabled:!!disabled}}
 function path(label,value){return command(label,['rice-file-manager',value])}
 readonly property var applicationMenu:[
  {label:I18n.tr('About Quickintosh'),finderAction:'about'},
  command('Settings…',['gapplication','action','org.gnome.Nautilus','preferences']),
  {separator:true},{label:I18n.tr('Desktop & Dock Settings…'),finderAction:'settings'}
 ]
 readonly property var menus:[
  {label:I18n.tr('File'),items:[
   command('New Finder Window',['rice-file-manager']),
   item('New Folder','CTRL SHIFT','N','new-folder'),
   item('New Tab','CTRL','T','',desktop),{separator:true},
   item('Open','CTRL','O','open',!selected),
   item('Close Window','CTRL','W','',desktop),{separator:true},
   item('Get Info','ALT','Return','info',!selected),
   item('Rename','','F2','rename',!selected),
   Object.assign(item('Duplicate','CTRL','D','duplicate',!selected),{chord:[{mods:'CTRL',key:'C'},{mods:'CTRL',key:'V'}]}),
   item('Quick Look','','space','quicklook',!selected),{separator:true},
   item('Move to Trash','','Delete','trash',!selected)
  ]},
  {label:I18n.tr('Edit'),items:[
   item('Undo','CTRL','Z','undo'),item('Redo','CTRL SHIFT','Z','redo'),{separator:true},
   item('Cut','CTRL','X','cut',!selected),item('Copy','CTRL','C','copy',!selected),
   item('Paste','CTRL','V','paste'),{separator:true},
   item('Select All','CTRL','A','select-all')
  ]},
  {label:I18n.tr('View'),items:[
   item('As Icons','CTRL','1','',desktop),item('As List','CTRL','2','',desktop),{separator:true},
   item('Zoom In','CTRL','plus','zoom-in'),item('Zoom Out','CTRL','minus','zoom-out'),
   item('Actual Size','CTRL','0','zoom-reset'),{separator:true},
   item('Show Hidden Files','CTRL','H','hidden'),item('Reload','','F5','reload'),
   item('Clean Up','','','cleanup',!desktop),
   {label:I18n.tr('Show View Options…'),finderAction:'view-options'}
  ]},
  {label:I18n.tr('Go'),items:[
   item('Back','ALT','Left','',desktop),item('Forward','ALT','Right','',desktop),
   item('Enclosing Folder','ALT','Up','',desktop),{separator:true},
   path('Home',Quickshell.env('HOME')),path('Desktop',DesktopFiles.dir),
   {label:I18n.tr('Documents'),userDirectory:'DOCUMENTS'},{label:I18n.tr('Downloads'),userDirectory:'DOWNLOAD'},
   {label:I18n.tr('Pictures'),userDirectory:'PICTURES'},{label:I18n.tr('Music'),userDirectory:'MUSIC'},
   {label:I18n.tr('Videos'),userDirectory:'VIDEOS'},path('Recent Files','recent:///'),
   path('Trash','trash:///'),path('Computer','/'),path('Network','network:///'),{separator:true},
   item('Go to Folder…','CTRL','L','go-folder')
  ]},
  {label:I18n.tr('Window'),items:[
   {label:I18n.tr('Zoom'),windowAction:'maximize',disabled:desktop},
   command('Bring Finder to Front',['rice-file-manager']),
   item('Next Tab','CTRL','Page_Down','',desktop),item('Previous Tab','CTRL','Page_Up','',desktop)
  ]},
  {label:I18n.tr('Help'),items:[
   {label:I18n.tr('Quickintosh Help'),helpAction:'quickintosh'},
   {label:I18n.tr('Finder Help'),helpAction:'finder'}
  ]}
 ]
 FolderDialog{id:goFolder;title:I18n.tr('Go to Folder');currentFolder:'file://'+Quickshell.env('HOME');onAccepted:MenuActions.command(['rice-file-manager',String(selectedFolder)])}
 // When the menu closes, Hyprland gives the keyboard to the window behind: not what was asked for on the desktop.
 Timer{id:back;interval:250;onTriggered:{DesktopFiles.desktopFocused=false;DesktopFiles.desktopFocused=true}}
 function execute(action){
  if(root.desktop && ['undo','redo','cut','copy','paste','duplicate','trash','new-folder','select-all'].includes(action))back.restart()
  const selection=DesktopFiles.selection.slice(),target={path:selection[0] || '',kind:'file'}
  if(action==='quicklook'){if(selection.length)QuickLookState.show(selection,0,'desktop')}
  else if(action==='select-all'){const files=[];for(let i=0;i<DesktopFiles.model.count;i++)files.push(DesktopFiles.model.get(i,'filePath'));DesktopFiles.selectMany(files)}
  else if(action==='zoom-in')WidgetState.resizeDesktopIcons(WidgetState.iconSize+8)
  else if(action==='zoom-out')WidgetState.resizeDesktopIcons(WidgetState.iconSize-8)
  else if(action==='zoom-reset')WidgetState.resizeDesktopIcons(56)
  else if(action==='undo' || action==='redo')DesktopFiles.undoFiles(action==='redo')
  else if(action==='paste')DesktopFiles.pasteSelection()
  else if(action==='copy' || action==='cut')DesktopFiles.fileCommand(action,selection)
  else if(action==='go-folder')goFolder.open()
  else if(action==='about')MenuActions.command(['quickintosh','ipc','call','rice','about'])
  else if(action==='settings')SettingsLauncher.open('desktop')
  else if(action==='view-options'){if(root.desktop)SettingsLauncher.open('desktop');else MenuActions.command(['gapplication','action','org.gnome.Nautilus','preferences'])}
  else if(action==='reload')DesktopFiles.scanLaunchers()
  else DesktopFiles.handle(action,target)
 }
}
