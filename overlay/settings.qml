//@ pragma AppId org.quickintosh.Settings
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.components
import qs.components.glass
import qs.services
import qs.settingsapp
FloatingWindow{
 id:window
 property var renderPolicy:RenderingState
 visible:true;title:I18n.tr('Settings');implicitWidth:Math.min(1000,(window.screen?.width || 1040)-40);implicitHeight:Math.min(740,(window.screen?.height || 780)-40);minimumSize:Qt.size(Math.max(320,Math.min(820,(window.screen?.width || 1040)-40)),Math.max(240,Math.min(560,(window.screen?.height || 780)-40)));color:'transparent'
 property string route:'general'
 property string query:''
 property var history:['general']
 property int historyIndex:0
 property bool initialized:false
 readonly property bool nativeGlass: nativeGlassAvailable && !Theme.plainSurfaces &&
     !SettingsPreferences.accessibility.reduceTransparency
 property bool nativeGlassAvailable: false
 Process {
  running: true
  command: ['hyprctl','-j','hyprglass','status']
  stdout: StdioCollector {
   onStreamFinished: {
    try { window.nativeGlassAvailable=JSON.parse(text).versionCheck==='match' }
    catch (_) { window.nativeGlassAvailable=false }
   }
  }
 }
 readonly property var page:SettingsCatalog.page(route)
 readonly property bool canBack:historyIndex>0
 readonly property bool canForward:historyIndex<history.length-1
 function navigate(id,record){
  const next=SettingsCatalog.resolve(id)
  if(route===next && !query)return
  if(record!==false && next!==route){const stack=history.slice(0,historyIndex+1);stack.push(next);history=stack;historyIndex=stack.length-1}
  SettingsState.beginPage();route=next;query='';search.text='';SettingsPreferences.lastPage=next;Qt.callLater(()=>{const index=SettingsCatalog.sidebar.findIndex(p=>p.id===SettingsCatalog.parentPage(next));if(index>=0)sidebar.positionViewAtIndex(index,ListView.Contain)})
 }
 function back(){if(canBack){historyIndex--;navigate(history[historyIndex],false)}}
 function forward(){if(canForward){historyIndex++;navigate(history[historyIndex],false)}}
 function initialize(){if(initialized || !SettingsPreferences.ready || !SettingsCatalog.pages.length)return;initialized=true;const wanted=Quickshell.env('QUICKINTOSH_PAGE') || SettingsPreferences.lastPage;route=SettingsCatalog.resolve(wanted);history=[route];historyIndex=0}
 Component.onCompleted:{Quickshell.watchFiles=false;Theme.applyToCompositor=false;initialize()}
 Connections{target:SettingsPreferences;function onReadyChanged(){window.initialize()}}
 Connections{target:SettingsCatalog;function onPagesChanged(){window.initialize()}}
 IpcHandler{
  target:'settingsWindow'
  function menu(action:string):void{if(action==='back')window.back();else if(action==='forward')window.forward();else if(action==='search')search.forceActiveFocus();else if(action==='close')window.visible=false;else if(action==='minimize')settingsWindowControls.minimize();else if(action==='about')window.navigate('about')}
  function open(page:string):void{if(page)window.navigate(page);settingsWindowControls.restore();window.visible=false;Qt.callLater(()=>{window.visible=true;Qt.callLater(()=>settingsWindowControls.focusWindow())})}
  function navigate(page:string):void{window.navigate(page)}
  function state():string{return JSON.stringify({page:window.route,title:window.page?.title,history:window.history,position:window.historyIndex,search:window.query,loaded:loader.status===Loader.Ready,error:SettingsState.error,loadError:loader.status===Loader.Error,glassReady:window.nativeGlass,owner:SettingsState.ownerPid,pages:SettingsCatalog.pages.map(p=>p.id)})}
 }
 Shortcut{sequence:'Ctrl+F';onActivated:search.forceActiveFocus()}
 Shortcut{sequence:'Alt+Left';onActivated:window.back()}
 Shortcut{sequence:'Alt+Right';onActivated:window.forward()}
 Shortcut{sequence:'Escape';enabled:!!window.query;onActivated:{search.text='';window.query=''}}

 Rectangle{
  width:window.width/scale;height:window.height/scale;scale:SettingsPreferences.accessibility.textScale;transformOrigin:Item.TopLeft;radius:18;color:window.nativeGlass ? 'transparent' : Theme.isLight ? '#fafafa':'#1c1c1e';clip:true
  RowLayout{
   anchors.fill:parent;spacing:0
   Rectangle{
    Layout.preferredWidth:232;Layout.fillHeight:true;Layout.margins:0;Layout.rightMargin:0;radius:0
    color:window.nativeGlass ? (Theme.isLight ? '#80e9e9ed':'#70202022') : (Theme.isLight ? '#e9e9ed':'#222326');border.width:0
    Rectangle{anchors{right:parent.right;top:parent.top;bottom:parent.bottom}width:1;color:Theme.isLight ? '#16000000':'#12ffffff'}
    ColumnLayout{
     anchors.fill:parent;anchors.margins:11;anchors.rightMargin:4;spacing:10
     Item{
      Layout.fillWidth:true;Layout.preferredHeight:33
      MouseArea{anchors.fill:parent;onPressed:window.startSystemMove()}
      WindowControls{id:settingsWindowControls;window:window;buttonSize:12;anchors.left:parent.left;anchors.leftMargin:6;anchors.verticalCenter:parent.verticalCenter;onCloseRequested:window.visible=false}
     }
     TahoeField{id:search;Layout.fillWidth:true;implicitHeight:28;leftPadding:11;rightPadding:10;
      background:Rectangle{radius:7;color:Theme.isLight ? '#18000000':'#15ffffff';border.width:search.activeFocus ? 2:0;border.color:Qt.rgba(Theme.accent.r,Theme.accent.g,Theme.accent.b,.6)}
      placeholderText:I18n.tr('Search');text:window.query;onTextEdited:window.query=text;Accessible.name:I18n.tr('Search settings')
      function openFirst(){const found=SettingsCatalog.search(window.query);if(window.query && found.length)window.navigate(found[0].id)}
      Keys.onReturnPressed:openFirst()
      Keys.onEnterPressed:openFirst()}
     Rectangle{
      Layout.fillWidth:true;Layout.preferredHeight:62;radius:8
      color:window.route==='account' ? Theme.accent:accountMouse.containsMouse ? Theme.fillHover:'transparent'
      RowLayout{anchors.fill:parent;anchors.margins:7;spacing:10
       ProfileAvatar{visible:status===Image.Ready;Layout.preferredWidth:38;Layout.preferredHeight:38;source:ProfileState.avatarUrl}
       ColumnLayout{Layout.fillWidth:true;spacing:3
        Text{Layout.fillWidth:true;text:ProfileState.displayName || I18n.tr('Your Account');font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.DemiBold;color:window.route==='account' ? Theme.onAccent:Theme.textPrimary;elide:Text.ElideRight}
        Text{text:I18n.tr('Local Account');font.family:'SF Pro Text';font.pixelSize:11;color:window.route==='account' ? Qt.rgba(Theme.onAccent.r,Theme.onAccent.g,Theme.onAccent.b,0.78):Theme.textSecondary}
       }
      }
      MouseArea{id:accountMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:window.navigate('account')}
     }
     ListView{
      id:sidebar;Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:1;cacheBuffer:100;reuseItems:true
      model:SettingsCatalog.sidebar
      Item{id:sidebarScrollHost;anchors.fill:parent;z:20}
      ScrollBar.vertical:SettingsScrollBar{parent:sidebarScrollHost;x:sidebar.width-width;y:16;height:Math.max(0,sidebar.height-32);implicitWidth:10;padding:3}
      delegate:Item{
       id:entry;required property var modelData;required property int index;width:Math.max(0,sidebar.width-14);height:(index>0 && SettingsCatalog.sidebar[index-1].group!==modelData.group ? 12:0)+(modelData.id==='account' ? 64:33)
       readonly property bool selected:SettingsCatalog.parentPage(window.route)===modelData.id && !window.query
       Rectangle{
        anchors{left:parent.left;right:parent.right;bottom:parent.bottom}height:modelData.id==='account' ? 60:33;radius:6;color:entry.selected ? Theme.accent:itemMouse.containsMouse ? Theme.isLight ? '#10000000':'#15ffffff':'transparent'
        RowLayout{anchors.fill:parent;anchors.leftMargin:7;anchors.rightMargin:7;spacing:9
         ProfileAvatar{id:sidebarAvatar;visible:modelData.id==='account' && status===Image.Ready;Layout.maximumWidth:visible ? 40:0;Layout.preferredWidth:40;Layout.preferredHeight:40;source:ProfileState.avatarUrl}
         SettingsSidebarIcon{objectName:'settings-sidebar-icon-'+modelData.id;visible:modelData.id!=='account';Layout.preferredWidth:modelData.id==='account' ? 40:AppearanceState.sidebarIconSize;Layout.preferredHeight:width;source:modelData.id==='account' && SettingsPreferences.profile.avatar ? QuickLookState.urlFor(SettingsPreferences.profile.avatar):Quickshell.shellDir+'/assets/icons/settings/'+modelData.icon}
         ColumnLayout{Layout.fillWidth:true;spacing:3
          Text{Layout.fillWidth:true;text:modelData.id==='account' ? ProfileState.displayName || I18n.tr('Your Account'):modelData.title;font.family:'SF Pro Text';font.pixelSize:AppearanceState.sidebarFontSize;font.weight:entry.selected || modelData.id==='account' ? Font.DemiBold:Font.Normal;color:entry.selected ? Theme.onAccent:Theme.textPrimary;wrapMode:Text.WordWrap;maximumLineCount:2}
          Text{visible:modelData.id==='account';text:I18n.tr('Local Account');font.pixelSize:10;color:entry.selected ? Qt.rgba(Theme.onAccent.r,Theme.onAccent.g,Theme.onAccent.b,.87):Theme.textSecondary}
         }
        }
        MouseArea{id:itemMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:window.navigate(modelData.id)}
       }
      }
     }
    }
   }
   Rectangle{
    Layout.fillWidth:true;Layout.fillHeight:true
    color:Theme.isLight ? '#fafafa':'#1c1c1e';radius:0
    ColumnLayout{
     anchors.fill:parent;spacing:0
     Item{
      Layout.fillWidth:true;Layout.preferredHeight:52
      MouseArea{anchors.fill:parent;onPressed:window.startSystemMove()}
      RowLayout{anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:22;spacing:16
       SettingsNavigation{objectName:'settings-history';Layout.preferredWidth:implicitWidth;Layout.preferredHeight:implicitHeight;canBack:window.canBack;canForward:window.canForward;onBack:window.back();onForward:window.forward()}
       Text{Layout.fillWidth:true;text:window.query ? I18n.tr('Search Results'):window.page?.title || I18n.tr('Settings');font.family:'SF Pro Text';font.pixelSize:16;font.weight:Font.DemiBold;color:Theme.textPrimary;elide:Text.ElideRight}
      }
     }
     Rectangle{Layout.fillWidth:true;Layout.leftMargin:24;Layout.rightMargin:24;radius:10;visible:!!SettingsState.error;implicitHeight:errorLabel.implicitHeight+24;color:Theme.isLight ? '#18ff453a':'#28ff453a'
      Text{id:errorLabel;anchors{left:parent.left;right:parent.right;top:parent.top;margins:12;rightMargin:42}text:I18n.tr(SettingsState.error);color:Theme.textPrimary;font.pixelSize:12;wrapMode:Text.WordWrap}
      ToolButton{
       id:dismissError;width:26;height:26
       anchors{right:parent.right;rightMargin:8;verticalCenter:parent.verticalCenter}
       Accessible.name:I18n.tr('Dismiss error')
       onClicked:SettingsState.error=''
       background:Rectangle{
        radius:13
        color:dismissError.down ? (Theme.isLight ? '#36ff453a':'#48ff453a') : dismissError.hovered ? (Theme.isLight ? '#1aff453a':'#28ff453a') : 'transparent'
        border.width:dismissError.hovered ? 1:0
        border.color:Theme.isLight ? '#20c72929':'#38ff7878'
       }
       contentItem:Text{text:I18n.tr('×');font.family:'SF Pro Text';font.pixelSize:16;font.weight:Font.Medium;color:Theme.textSecondary;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter}
      }
     }
     Loader{
      id:loader;Layout.fillWidth:true;Layout.fillHeight:true;Layout.bottomMargin:0;active:!window.query;visible:!window.query;asynchronous:false
      source:window.route==='accounts' ? Quickshell.shellDir+'/settingsapp/CloudDrivesPage.qml':window.route==='activity' ? Quickshell.shellDir+'/settingsapp/ActivityPage.qml':window.route==='about' ? Quickshell.shellDir+'/settingsapp/AboutPage.qml':window.route==='glass' ? Quickshell.shellDir+'/settingsapp/NativeGlassPage.qml':window.route==='compositor' ? Quickshell.shellDir+'/settingsapp/CompositorPage.qml':!window.page ? '':window.route==='weather' ? Quickshell.shellDir+'/settingsapp/WeatherPage.qml':window.page.legacy ? Quickshell.shellDir+'/ui/settings/pages/'+window.page.legacy+'.qml':Quickshell.shellDir+'/settingsapp/SettingsContent.qml'
      onLoaded:{if(item.hasOwnProperty('pageId'))item.pageId=Qt.binding(()=>window.route);if(item.navigate && item.navigate.connect)item.navigate.connect(id=>window.navigate(id));if(item.hasOwnProperty('goToControlCenterPage'))item.goToControlCenterPage.connect(()=>window.navigate('controlcenter'))}
     }
     ColumnLayout{
      visible:loader.status===Loader.Error && !window.query;Layout.fillWidth:true;Layout.fillHeight:true;spacing:12
      Item{Layout.fillHeight:true}
      Text{Layout.alignment:Qt.AlignHCenter;text:I18n.tr('Unable to open this page');color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:16;font.weight:Font.DemiBold}
      TahoeButton{Layout.alignment:Qt.AlignHCenter;text:I18n.tr('Try Again');onClicked:{loader.active=false;Qt.callLater(()=>loader.active=!window.query)}}
      Item{Layout.fillHeight:true}
     }
     ListView{
      Layout.fillWidth:true;Layout.fillHeight:true;Layout.leftMargin:24;Layout.rightMargin:24;visible:!!window.query;clip:true;spacing:7
      id:searchResults
      model:SettingsCatalog.search(window.query)
      Text{anchors.centerIn:parent;visible:searchResults.count===0;text:I18n.tr("No settings found");color:Theme.textSecondary;font.pixelSize:14}
      delegate:Rectangle{
       required property var modelData;width:ListView.view.width;height:66;radius:11;color:resultMouse.containsMouse ? Theme.fillHover:Theme.card
       Column{anchors{left:parent.left;right:parent.right;verticalCenter:parent.verticalCenter;leftMargin:14;rightMargin:30}spacing:4
        Text{text:modelData.title;font.pixelSize:14;font.family:'SF Pro Text';color:Theme.textPrimary}
        Text{width:parent.width;text:modelData.parent ? (SettingsCatalog.page(modelData.parent)?.title || '')+' › '+modelData.title:modelData.keywords;font.pixelSize:11;color:Theme.textSecondary;elide:Text.ElideRight}
       }
       Text{anchors{right:parent.right;verticalCenter:parent.verticalCenter;rightMargin:12}text:I18n.tr('›');font.pixelSize:22;color:Theme.textSecondary}
       MouseArea{id:resultMouse;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:window.navigate(modelData.id)}
      }
     }
    }
   }
  }
 }
}
