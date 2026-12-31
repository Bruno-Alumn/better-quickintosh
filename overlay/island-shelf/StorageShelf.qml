import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import Quickshell
import QtQuick.Layouts
import qs.services
Item{
 id:root
 objectName:'shelf-storage'
 property alias reviewPopup:confirm
 property var selectedApp:null
 property bool appList:false
 property bool removeData:false
 property var cleanupSelection:[]
 property string cleanupMessage:''
 property var cleanupProjects:[]
 property bool pendingProjectReview:false
 function reviewChosenProjects(){if(!pendingProjectReview || ShelfState.cleanupBusy)return;pendingProjectReview=false;ShelfState.reviewCleanup(cleanupProjects)}
 readonly property bool projectSelected:cleanupSelection.some(path=>(ShelfState.cleanupReview.items || []).some(row=>row.path===path && row.scope==='project'))
 function addCleanupProject(path){cleanupProjects=cleanupProjects.includes(String(path)) ? cleanupProjects:cleanupProjects.concat([String(path)]);cleanupMessage='';pendingProjectReview=true;reviewChosenProjects()}
 function openCleanup(){pendingProjectReview=false;cleanupSelection=[];cleanupProjects=[];cleanupMessage='';ShelfState.reviewCleanup();cleanup.open()}
 Connections{target:ShelfState
  function onCleanupBusyChanged(){root.reviewChosenProjects()}
  function onCleanupReviewChanged(){root.cleanupSelection=(ShelfState.cleanupReview.items || []).filter(row=>row.scope==='project' || row.newest<Date.now()/1000-7*86400).map(row=>row.path)} // what was in use this week is there to choose, not chosen
  function onCleanupFinished(result){root.cleanupSelection=[];root.cleanupMessage=result.failed.length ? I18n.tr('%1 moved to Trash · %2 could not be moved').arg(result.moved.length).arg(result.failed.length):I18n.tr('%1 moved to Trash').arg(result.moved.length)}
 }
 function review(app){selectedApp=app;removeData=false;ShelfState.appDataReview=({});ShelfState.send({action:'applicationData',id:app.id});confirm.open()}
 Connections{target:ShelfState;function onApplicationSuggested(id){const app=ShelfState.installedApps.find(a=>a.id===id);if(app?.removable)root.review(app)}}
 readonly property var storage:ShelfState.storageInfo
 function gb(value){return (Number(value || 0)/1073741824).toFixed(1)+' GB'}
 Component.onCompleted:ShelfState.send({action:'storage'})
 onVisibleChanged:if(visible)ShelfState.send({action:'storage'})
 ColumnLayout{anchors.fill:parent;spacing:18
  RowLayout{Layout.fillWidth:true;spacing:8
   ColumnLayout{Layout.fillWidth:true;spacing:4
    Text{text:root.gb(root.storage.used);font.family:ShelfStyle.displayFamily;font.pixelSize:26;font.weight:Font.DemiBold;color:'white'}
    Text{text:I18n.tr('%1 available').arg(root.gb(root.storage.free));font.family:ShelfStyle.textFamily;font.pixelSize:13;color:ShelfStyle.secondary}
   }
   Text{text:I18n.tr('of %1').arg(root.gb(root.storage.total));font.family:ShelfStyle.textFamily;font.pixelSize:13;color:ShelfStyle.secondary}
   ShelfButton{icon:'notch/refresh-cw.svg';accessibleLabel:I18n.tr('Refresh storage');onClicked:ShelfState.send({action:'storage'})}
  }
  Rectangle{Layout.fillWidth:true;Layout.preferredHeight:50;radius:14;color:'#101012'
   Grid{anchors.fill:parent;anchors.margins:8;columns:64;rows:6;columnSpacing:3;rowSpacing:3
    Repeater{model:384
     Rectangle{required property int index;width:Math.max(2,(parent.width-63*3)/64);height:3;radius:1;color:index<384*(root.storage.used/Math.max(1,root.storage.total)) ? '#79797f':'#303034'}
    }
   }
  }
  RowLayout{Layout.fillWidth:true
   ShelfIcon{icon:'notch/hard-drive.svg';size:18}
   Text{Layout.fillWidth:true;text:I18n.tr('System and files');font.family:ShelfStyle.textFamily;font.pixelSize:13;color:ShelfStyle.secondary}
   Text{text:root.gb(root.storage.used);font.family:ShelfStyle.textFamily;font.pixelSize:13;color:'white'}
  }
  RowLayout{Layout.fillWidth:true
   Text{Layout.fillWidth:true;text:ShelfState.appBusy ? I18n.tr('Removing application…'):I18n.tr('Applications');font.family:ShelfStyle.textFamily;font.pixelSize:13;color:'white'}
   ShelfButton{text:root.appList ? I18n.tr('Hide'):I18n.tr('Manage…');onClicked:{root.appList=!root.appList;if(root.appList)ShelfState.send({action:'applications'})}}
  }
  ListView{id:apps;visible:root.appList;Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:4;model:ShelfState.installedApps
   ScrollBar.vertical:ShelfScrollBar{}
   delegate:Rectangle{required property var modelData;width:Math.max(0,apps.width-16);height:44;radius:12;color:'#10ffffff'
    RowLayout{anchors.fill:parent;anchors.margins:8;spacing:10
     Image{Layout.preferredWidth:24;Layout.preferredHeight:24;source:IconResolver.forAppId(modelData.icon || modelData.id);sourceSize:Qt.size(48,48);asynchronous:true}
     Text{Layout.fillWidth:true;text:modelData.name;elide:Text.ElideRight;color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:12}
     Text{text:modelData.size || modelData.kind;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:10}
     ShelfButton{icon:'notch/trash-2.svg';enabled:modelData.removable && !ShelfState.appBusy;accessibleLabel:I18n.tr('Uninstall %1').arg(modelData.name);onClicked:{root.review(modelData)}}
    }
   }
   Text{anchors.centerIn:parent;visible:apps.count===0;text:I18n.tr('No user-managed applications');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:12}
  }
  DropArea{Layout.fillWidth:true;Layout.preferredHeight:root.appList ? 0:38;visible:!root.appList;keys:['text/uri-list']
   Rectangle{anchors.fill:parent;radius:12;color:parent.containsDrag ? '#250a84ff':'transparent';border.width:parent.containsDrag ? 1:0;border.color:'#0a84ff'}
   Text{anchors.centerIn:parent;text:I18n.tr('Drop an app to manage it');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:12}
   onDropped:drop=>{ShelfState.send({action:'applications',path:String(drop.urls[0] || '')});root.appList=true;drop.acceptProposedAction()}
  }
  Item{Layout.fillHeight:true;visible:!root.appList}
  RowLayout{Layout.fillWidth:true
   ColumnLayout{Layout.fillWidth:true;spacing:4
    Text{text:I18n.tr('Caches and build outputs');font.family:ShelfStyle.textFamily;font.pixelSize:13;color:'white'}
    Text{text:I18n.tr('Review rebuildable files before moving to Trash');font.family:ShelfStyle.textFamily;font.pixelSize:11;color:ShelfStyle.secondary;Layout.fillWidth:true;wrapMode:Text.WordWrap}
   }
   ShelfButton{objectName:'cleanup-open';text:I18n.tr('Review…');onClicked:root.openCleanup()}
  }
  RowLayout{Layout.fillWidth:true
   ColumnLayout{Layout.fillWidth:true;spacing:4
    Text{text:I18n.tr('Generated previews');font.family:ShelfStyle.textFamily;font.pixelSize:13;color:'white'}
    Text{text:I18n.tr('%1 · originals are preserved').arg(root.gb(root.storage.cache));font.family:ShelfStyle.textFamily;font.pixelSize:11;color:ShelfStyle.secondary}
   }
   ShelfButton{icon:'notch/trash-2.svg';accessibleLabel:I18n.tr('Clear generated preview cache');enabled:root.storage.cache>0;onClicked:ShelfState.send({action:'cleanPreviews'})}
  }
 }
 Popup{id:cleanup;objectName:'cleanup-review-popup';anchors.centerIn:parent;width:Math.min(root.width,440);height:Math.min(root.height,430);padding:16;modal:false
  onOpened:ShelfState.interaction(true)
  onClosed:{root.pendingProjectReview=false;projectFolder.close();ShelfState.interaction(false)}
  background:Rectangle{radius:18;color:MenuBarMetrics.darkPopupFill;border.color:ShelfStyle.outline}
  contentItem:ColumnLayout{spacing:10
   RowLayout{Layout.fillWidth:true
    Text{Layout.fillWidth:true;text:I18n.tr('Review cleanup');font.family:ShelfStyle.displayFamily;font.pixelSize:17;color:'white'}
    ShelfButton{objectName:'cleanup-add-project';text:I18n.tr('Add project…');enabled:!ShelfState.cleanupBusy && root.cleanupProjects.length<8;onClicked:projectFolder.open()}
   }
   Text{Layout.fillWidth:true;text:I18n.tr('Only caches, logs and chosen project outputs are listed. Selected items go to Trash.');wrapMode:Text.WordWrap;font.family:ShelfStyle.textFamily;font.pixelSize:12;color:ShelfStyle.secondary}
   ListView{id:cleanupItems;objectName:'cleanup-items';Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:6;model:ShelfState.cleanupReview.items || []
    ScrollBar.vertical:ShelfScrollBar{}
    delegate:ShelfButton{id:cleanupChoice;required property var modelData;width:Math.max(0,cleanupItems.width-16);implicitHeight:Math.max(56,pathLabel.implicitHeight+20);flat:true;selected:root.cleanupSelection.includes(modelData.path);accessibleLabel:modelData.path
     RowLayout{anchors.fill:parent;anchors.margins:8;spacing:8
      ShelfIcon{icon:cleanupChoice.selected ? 'notch/check.svg':'notch/trash-2.svg';size:18}
      Text{id:pathLabel;Layout.fillWidth:true;text:modelData.path;textFormat:Text.PlainText;wrapMode:Text.WrapAnywhere;font.family:ShelfStyle.textFamily;font.pixelSize:11;color:'white'}
      Text{text:modelData.size<1048576 ? (modelData.size/1024).toFixed(1)+' KB':(modelData.size/1048576).toFixed(1)+' MB';font.family:ShelfStyle.textFamily;font.pixelSize:11;color:ShelfStyle.secondary}
     }
     onClicked:root.cleanupSelection=selected ? root.cleanupSelection.filter(path=>path!==modelData.path):root.cleanupSelection.concat([modelData.path])
    }
    Text{anchors.centerIn:parent;visible:cleanupItems.count===0;text:ShelfState.cleanupBusy ? I18n.tr('Reviewing files…'):root.cleanupMessage || I18n.tr('No eligible files');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:12}
   }
   Text{Layout.fillWidth:true;visible:(ShelfState.cleanupReview.skipped || 0)>0;text:I18n.tr('Some linked or large folders were skipped.');wrapMode:Text.WordWrap;font.family:ShelfStyle.textFamily;font.pixelSize:11;color:ShelfStyle.secondary}
   Text{Layout.fillWidth:true;visible:ShelfState.cleanupError!=='';text:ShelfState.cleanupError;wrapMode:Text.WordWrap;font.family:ShelfStyle.textFamily;font.pixelSize:11;color:'#ff9f0a'}
   Text{Layout.fillWidth:true;text:I18n.tr('Weekly cleanup applies to selected caches and logs unused for seven days. Project outputs always require manual review.');wrapMode:Text.WordWrap;font.family:ShelfStyle.textFamily;font.pixelSize:11;color:ShelfStyle.secondary}
   ShelfButton{objectName:'cleanup-schedule';Layout.fillWidth:true;text:ShelfState.cleanupSchedule.enabled ? I18n.tr('Disable weekly cleanup'):I18n.tr('Enable weekly cleanup for selection');enabled:!ShelfState.cleanupBusy && (ShelfState.cleanupSchedule.enabled || (root.cleanupSelection.length>0 && !root.projectSelected));onClicked:ShelfState.scheduleCleanup(!ShelfState.cleanupSchedule.enabled,root.cleanupSelection)}
   RowLayout{Layout.fillWidth:true
    ShelfButton{text:I18n.tr('Refresh');enabled:!ShelfState.cleanupBusy;onClicked:{root.cleanupMessage='';ShelfState.reviewCleanup(root.cleanupProjects)}}
    Item{Layout.fillWidth:true}
    ShelfButton{text:I18n.tr('Done');onClicked:cleanup.close()}
    ShelfButton{objectName:'cleanup-apply';text:I18n.tr('Move to Trash');enabled:!ShelfState.cleanupBusy && root.cleanupSelection.length>0;onClicked:ShelfState.applyCleanup(root.cleanupSelection)}
   }
  }
 }
 FolderDialog{id:projectFolder;title:I18n.tr('Choose a project folder');onAccepted:root.addCleanupProject(selectedFolder)}
 Popup{id:confirm;anchors.centerIn:parent;width:Math.min(root.width,360);padding:18;modal:false
  onOpened:ShelfState.interaction(true)
  onClosed:ShelfState.interaction(false)
  background:Rectangle{radius:18;color:MenuBarMetrics.darkPopupFill;border.color:ShelfStyle.outline}
  contentItem:ColumnLayout{spacing:12
   Text{Layout.fillWidth:true;text:I18n.tr('Uninstall %1?').arg(root.selectedApp?.name || '');wrapMode:Text.WordWrap;color:'white';font.family:ShelfStyle.displayFamily;font.pixelSize:17}
   Text{Layout.fillWidth:true;text:root.selectedApp?.kind==='flatpak' ? root.removeData ? I18n.tr('The application will be removed and its selected personal data moved to Trash.'):I18n.tr('The application will be removed. Its personal data is kept.'):I18n.tr('The local launcher and AppImage will be moved to Trash.');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:12}
   ShelfButton{objectName:'application-remove-data';visible:ShelfState.appDataReview.id===root.selectedApp?.id && (ShelfState.appDataReview.items || []).length>0;Layout.fillWidth:true;flat:true;selected:root.removeData;icon:root.removeData ? 'notch/check.svg':'notch/trash-2.svg';text:I18n.tr('Also move personal data to Trash');onClicked:root.removeData=!root.removeData}
   ListView{id:appDataPaths;visible:ShelfState.appDataReview.id===root.selectedApp?.id;Layout.fillWidth:true;Layout.preferredHeight:Math.min(120,contentHeight);clip:true;spacing:6;model:ShelfState.appDataReview.id===root.selectedApp?.id ? ShelfState.appDataReview.items || []:[]
    ScrollBar.vertical:ShelfScrollBar{}
    delegate:Text{required property var modelData;width:Math.max(0,appDataPaths.width-16);text:modelData.path+' · '+(modelData.size/1024).toFixed(1)+' KB';wrapMode:Text.WrapAnywhere;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:10}
   }
   Text{Layout.fillWidth:true;visible:ShelfState.appDataReview.id===root.selectedApp?.id && (ShelfState.appDataReview.skipped || 0)>0;text:I18n.tr('Linked or large locations were skipped and will be kept.');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11}
   RowLayout{Layout.alignment:Qt.AlignRight
    ShelfButton{text:I18n.tr('Cancel');onClicked:confirm.close()}
    ShelfButton{objectName:'application-confirm-uninstall';text:I18n.tr('Uninstall');onClicked:{ShelfState.send({action:'uninstall',id:root.selectedApp.id,confirmed:true,removeData:root.removeData});confirm.close()}}
   }
  }
 }
}
