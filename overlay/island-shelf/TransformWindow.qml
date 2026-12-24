import qs.startup as Startup
import qs.components as Tahoe
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.rosa.services
FloatingWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

 id:root;title:'Quickintosh Transform';visible:ShelfState.transformOpen && !IslandBus.locked;color:'transparent'
 implicitWidth:414;implicitHeight:680;minimumSize:Qt.size(380,580)
 property string operation:ShelfState.transformOperation
 property int quality:72
 property int largestSide:0
 property string format:'automatic'
 property bool stripMetadata:true
 property string destination:'downloads'
 property string renamePattern:'{name}-{index}{ext}'
 property string backgroundModel:'u2netp'
 property string selectedPreset:''
 function addInputs(urls){const paths=Array.from(urls).map(u=>decodeURIComponent(String(u).replace(/^file:\/\//,'')));ShelfState.add(urls);ShelfState.transformPaths=Array.from(new Set(ShelfState.transformPaths.concat(paths)))}
 property int targetBytes:0
 property int fps:0
 readonly property bool canTrim:video && ['compress','convert','resize','rotate'].includes(operation)
 readonly property real trimStart:Number(startInput.text || 0)
 readonly property real trimEnd:Number(endInput.text || 0)
 readonly property bool validTrim:!canTrim || (startInput.acceptableInput && (!endInput.text || (endInput.acceptableInput && trimEnd>trimStart)))
 property string pageRange:''
 readonly property bool video:entries.some(e=>String(e.mime).startsWith('video/'))
 readonly property bool pdf:entries.length>0 && entries.every(e=>e.mime==='application/pdf')
 readonly property var formats:video ? ['automatic','mp4','webm','mkv','gif']:['automatic','png','jpeg','webp']
 function settings(){return {trimStart:canTrim ? trimStart:0,trimEnd:canTrim ? trimEnd:0,backgroundModel:backgroundModel,targetBytes:targetBytes,operation:operation,format:formats.includes(format) ? format:'automatic',quality:quality,side:largestSide,fps:fps,pages:pageRange,stripMetadata:stripMetadata,destination:destination}}
 function applyPreset(p){selectedPreset=p.name;const s=p.settings;startInput.text=String(s.trimStart || 0);endInput.text=s.trimEnd ? String(s.trimEnd):'';backgroundModel=s.backgroundModel || 'u2netp';targetBytes=s.targetBytes || 0;operation=s.operation || 'compress';format=s.format || 'automatic';quality=s.quality || 72;largestSide=s.side || 0;fps=s.fps || 0;stripMetadata=s.stripMetadata!==false;destination=s.destination || 'downloads'}

 readonly property var operations:[{key:'compress',label:I18n.tr('Compress'),icon:'minimize-2'},{key:'convert',label:I18n.tr('Convert'),icon:'refresh-cw'},{key:'resize',label:I18n.tr('Resize'),icon:'maximize-2'},{key:'rotate',label:I18n.tr('Rotate'),icon:'rotate-cw'},{key:'metadata',label:I18n.tr('Remove metadata'),icon:'eye-off'},{key:'pdf',label:I18n.tr('Combine into PDF'),icon:'file-text'},{key:'zip',label:I18n.tr('ZIP'),icon:'package'},{key:'background',label:I18n.tr('Remove background'),icon:'background'},{key:'split',label:I18n.tr('Extract pages'),icon:'copy'},{key:'rename',label:I18n.tr('Rename'),icon:'type'}]
 readonly property var entries:ShelfState.items.filter(item=>ShelfState.transformPaths.includes(item.path))
 property int placementAttempts:0
 onVisibleChanged:{if(visible){operation=ShelfState.transformOperation;placementAttempts=0;sizeSoon.restart();ShelfState.send({action:'presets'})}else sizeSoon.stop()}
 Timer{id:sizeSoon;interval:100;repeat:true;onTriggered:{if(!root.visible || ++root.placementAttempts>20){stop();return}if(!placement.running)placement.running=true}}
 Process{id:placement;command:['hyprctl','eval','for _,w in ipairs(hl.get_windows()) do if w.title=="Quickintosh Transform" then if not w.floating then hl.dispatch(hl.dsp.window.float({action="enable",window="address:"..w.address})) end;local m=w.monitor;if m then local width=math.min(414,math.floor(m.width/m.scale)-24);local height=math.min(680,math.floor(m.height/m.scale)-48);hl.dispatch(hl.dsp.window.resize({x=width,y=height,window="address:"..w.address}));hl.dispatch(hl.dsp.window.move({x=m.x+math.floor(m.width/m.scale)-width-8,y=m.y+math.floor(m.height/m.scale)-height-8,window="address:"..w.address})) end;print("qi-transform-placed") end end'];stdout:SplitParser{onRead:data=>{if(data.includes('qi-transform-placed'))sizeSoon.stop()}}}
 ShelfRoundedSurface{anchors.fill:parent;radius:28;color:'transparent'
  ShelfPanelMaterial{anchors.fill:parent;cornerRadius:28}
  Flickable{id:scroll;anchors.fill:parent;anchors.margins:18;anchors.bottomMargin:72;contentHeight:formContent.implicitHeight;clip:true;boundsBehavior:Flickable.StopAtBounds
   ScrollBar.vertical:ShelfScrollBar{}
   ColumnLayout{id:formContent;width:Math.max(0,scroll.width-16);spacing:16
   RowLayout{Layout.fillWidth:true
    ShelfIcon{size:24;icon:'notch/copy.svg'}
    Item{Layout.fillWidth:true;implicitHeight:titleCol.implicitHeight
     ColumnLayout{id:titleCol;anchors.fill:parent;spacing:2
      Text{text:I18n.tr('Transform');color:'white';font.family:ShelfStyle.displayFamily;font.pixelSize:17;font.weight:Font.DemiBold}
      Text{Layout.fillWidth:true;text:root.entries.length===1 ? root.entries[0].name:I18n.plural('%1 file','%1 files',root.entries.length).arg(root.entries.length);elide:Text.ElideRight;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11}
     }
     // Native move uses the pointer grab; controls below remain interactive.
     MouseArea{z:1;anchors.fill:parent;preventStealing:true;acceptedButtons:Qt.LeftButton;onPressed:{sizeSoon.stop();root.startSystemMove()}}
    }
    ShelfButton{icon:'notch/x.svg';onClicked:ShelfState.transformOpen=false}
   }
   ShelfButton{text:I18n.tr('Add files…');icon:'notch/plus.svg';onClicked:inputFiles.open()}
   ListView{Layout.fillWidth:true;Layout.preferredHeight:92;orientation:ListView.Horizontal;spacing:10;clip:true;model:root.entries
    delegate:Column{required property var modelData;width:80;spacing:4
     Image{width:76;height:60;source:ShelfState.filePreviews[modelData.path] || modelData.preview || IconResolver.forFile(modelData.path);fillMode:Image.PreserveAspectFit;sourceSize:Qt.size(152,120);asynchronous:true}
     Text{width:80;text:modelData.name;elide:Text.ElideMiddle;font.family:ShelfStyle.textFamily;font.pixelSize:10;color:'white'}
    }
   }
   GridLayout{Layout.fillWidth:true;columns:4;rowSpacing:10;columnSpacing:8
    Repeater{model:root.operations
     delegate:ColumnLayout{required property var modelData;Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:1;spacing:5
      ShelfButton{Layout.fillWidth:true;Layout.minimumWidth:0;implicitHeight:40;icon:'notch/'+modelData.icon+'.svg';selected:root.operation===modelData.key;onClicked:root.operation=modelData.key}
      Text{Layout.fillWidth:true;Layout.minimumWidth:0;text:modelData.label;color:ShelfStyle.primary;font.family:ShelfStyle.textFamily;font.pixelSize:10;horizontalAlignment:Text.AlignHCenter;wrapMode:Text.WordWrap}
     }
    }
   }
   Rectangle{Layout.fillWidth:true;implicitHeight:form.implicitHeight+24;radius:16;color:'#14ffffff'
    ColumnLayout{id:form;anchors.fill:parent;anchors.margins:12;spacing:12
     TextField{Layout.fillWidth:true;visible:root.operation==='rename';text:root.renamePattern;placeholderText:'{name}-{index}{ext}';onTextChanged:root.renamePattern=text;color:'white';font.family:ShelfStyle.textFamily;background:Rectangle{radius:9;color:'#18ffffff'}}
     Text{Layout.fillWidth:true;visible:root.operation==='rename';text:I18n.tr('Use {name}, {index} and {ext}. Existing files are never overwritten.');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11}
     RowLayout{Layout.fillWidth:true;visible:root.operation==='background'
      Text{Layout.fillWidth:true;text:I18n.tr('Background removal');color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:12}
      ShelfChoice{Layout.preferredWidth:140;model:[I18n.tr('Fast · local'),I18n.tr('Detailed · local')];currentIndex:root.backgroundModel==='u2netp' ? 0:1;onActivated:i=>root.backgroundModel=i ? 'u2net':'u2netp'}
     }
     Text{Layout.fillWidth:true;visible:root.operation==='background';text:I18n.tr('Processed on this computer. The detailed model downloads once on first use.');wrapMode:Text.WordWrap;color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11}
     RowLayout{Layout.fillWidth:true;visible:root.operation==='compress' && !root.pdf
      ShelfButton{Layout.fillWidth:true;text:I18n.tr('Quality');selected:root.targetBytes===0;onClicked:root.targetBytes=0}
      ShelfButton{Layout.fillWidth:true;text:I18n.tr('File size');selected:root.targetBytes>0;onClicked:root.targetBytes=10*1024*1024}
     }
     RowLayout{Layout.fillWidth:true;visible:root.targetBytes>0 && root.operation==='compress'
      Text{Layout.fillWidth:true;text:I18n.tr('Maximum size');color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:12}
      ShelfChoice{Layout.preferredWidth:140;model:['1 MB','5 MB','10 MB','25 MB'];currentIndex:[1048576,5242880,10485760,26214400].indexOf(root.targetBytes);onActivated:i=>root.targetBytes=[1048576,5242880,10485760,26214400][i]}
     }
     RowLayout{Layout.fillWidth:true;visible:!['pdf','zip','background','split','rename'].includes(root.operation)
      Text{Layout.fillWidth:true;text:root.video ? I18n.tr('Video quality'):I18n.tr('Image quality');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      ShelfSlider{Layout.preferredWidth:110;from:1;to:100;stepSize:1;value:root.quality;onMoved:root.quality=value}
      Text{text:root.quality+'%';color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11}
     }
     RowLayout{Layout.fillWidth:true;visible:!['pdf','zip','background','split','rename'].includes(root.operation)
      Text{Layout.fillWidth:true;text:root.video ? I18n.tr('Video format'):I18n.tr('Image format');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      ShelfChoice{Layout.preferredWidth:140;model:root.formats.map(f=>f==='automatic' ? I18n.tr('Automatic'):f.toUpperCase());currentIndex:Math.max(0,root.formats.indexOf(root.format));onActivated:i=>root.format=root.formats[i]}
     }
     RowLayout{Layout.fillWidth:true;visible:!['pdf','zip','background','split','rename'].includes(root.operation)
      Text{Layout.fillWidth:true;text:I18n.tr('Largest side');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      ShelfChoice{Layout.preferredWidth:140;model:[I18n.tr('Keep'),'640 px','1280 px','1920 px','2560 px','3840 px'];currentIndex:[0,640,1280,1920,2560,3840].indexOf(root.largestSide);onActivated:i=>root.largestSide=[0,640,1280,1920,2560,3840][i]}
     }
     RowLayout{Layout.fillWidth:true;visible:!['pdf','zip','background','split','rename'].includes(root.operation)
      Text{Layout.fillWidth:true;text:I18n.tr('Remove metadata');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      Tahoe.TahoeSwitch{checked:root.stripMetadata;onToggled:root.stripMetadata=checked}
     }
     RowLayout {
      Layout.fillWidth:true;visible:root.canTrim
      Text{Layout.fillWidth:true;text:I18n.tr('Trim · seconds');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      TextField {
       id:startInput;Layout.preferredWidth:82;text:'0';color:'white';selectByMouse:true
       validator:DoubleValidator{bottom:0;decimals:3;locale:'C';notation:DoubleValidator.StandardNotation}
       background:Rectangle{radius:9;color:'#18ffffff'}
      }
      Text{text:'–';color:'#aaffffff'}
      TextField {
       id:endInput;Layout.preferredWidth:82;placeholderText:I18n.tr('End');color:'white';selectByMouse:true
       validator:DoubleValidator{bottom:0;decimals:3;locale:'C';notation:DoubleValidator.StandardNotation}
       background:Rectangle{radius:9;color:'#18ffffff';border.color:root.validTrim ? 'transparent':'#ff6655'}
      }
     }
     RowLayout{Layout.fillWidth:true;visible:root.video
      Text{Layout.fillWidth:true;text:I18n.tr('Frame rate');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      ShelfChoice{Layout.preferredWidth:140;model:[I18n.tr('Original'),'24 fps','30 fps','60 fps'];currentIndex:[0,24,30,60].indexOf(root.fps);onActivated:i=>root.fps=[0,24,30,60][i]}
     }
     RowLayout{Layout.fillWidth:true;visible:root.pdf && ['split','convert'].includes(root.operation)
      Text{Layout.fillWidth:true;text:I18n.tr('Pages');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      TextField{Layout.preferredWidth:140;text:root.pageRange;placeholderText:I18n.tr('All · e.g. 1–3,5');onTextChanged:root.pageRange=text;color:'white';font.family:ShelfStyle.textFamily;background:Rectangle{radius:9;color:'#18ffffff'}}
     }
     RowLayout{Layout.fillWidth:true
      Text{Layout.fillWidth:true;text:I18n.tr('Save to');font.family:ShelfStyle.textFamily;font.pixelSize:12;color:'white'}
      ShelfChoice{Layout.preferredWidth:140;model:[I18n.tr('Downloads'),I18n.tr('Next to original')];currentIndex:root.destination==='beside' ? 1:0;onActivated:i=>root.destination=i ? 'beside':'downloads'}
     }
    }
   }
   Text{Layout.fillWidth:true;text:ShelfState.notice || I18n.tr('Originals stay unchanged. Results are added to Files.');wrapMode:Text.WordWrap;color:ShelfState.notice ? '#ff9f8f':ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11}
   RowLayout{Layout.fillWidth:true
    ShelfChoice{Layout.fillWidth:true;model:[I18n.tr('Saved presets')].concat(ShelfState.transformPresets.map(p=>p.name));onActivated:i=>{if(i>0)root.applyPreset(ShelfState.transformPresets[i-1])}}
    ShelfButton{icon:'notch/trash-2.svg';accessibleLabel:I18n.tr('Remove selected preset');enabled:!!root.selectedPreset;onClicked:{ShelfState.send({action:'removePreset',name:root.selectedPreset});root.selectedPreset=''}}
    ShelfButton{icon:'notch/plus.svg';accessibleLabel:I18n.tr('Save preset');onClicked:presetName.open()}
   }
   RowLayout{Layout.fillWidth:true
    ShelfButton{Layout.fillWidth:true;text:I18n.tr('Web ready');onClicked:{root.quality=72;root.largestSide=1920;root.format=root.video ? 'mp4':'webp'}}
    ShelfButton{Layout.fillWidth:true;text:I18n.tr('Full resolution');onClicked:{root.quality=92;root.largestSide=0;root.format='automatic'}}
   }
   }
  }
   ShelfButton{visible:ShelfState.busy;anchors.right:parent.right;anchors.bottom:parent.bottom;anchors.margins:18;implicitWidth:76;implicitHeight:38;text:I18n.tr('Cancel');onClicked:ShelfState.cancelTransform()}
   ShelfButton{anchors.left:parent.left;anchors.right:parent.right;anchors.bottom:parent.bottom;anchors.margins:18;anchors.rightMargin:ShelfState.busy ? 104:18;implicitHeight:38;selected:true;text:ShelfState.busy ? I18n.tr('Processing…'):root.operations.find(item=>item.key===root.operation)?.label || I18n.tr('Transform');enabled:root.entries.length>0 && !ShelfState.busy && root.validTrim
    onClicked:root.operation==='rename' ? ShelfState.send({action:'renameMany',paths:ShelfState.transformPaths,pattern:root.renamePattern}):ShelfState.send(Object.assign({action:'transform',paths:ShelfState.transformPaths},root.settings()))
   }
 }
 FileDialog{id:inputFiles;title:I18n.tr('Add files to Transform');fileMode:FileDialog.OpenFiles;onAccepted:root.addInputs(selectedFiles)}
 DropArea{anchors.fill:parent;keys:['text/uri-list'];onDropped:drop=>{root.addInputs(drop.urls);drop.acceptProposedAction()}}
 function savePreset(){if(!nameInput.text.trim())return;ShelfState.send({action:'savePreset',name:nameInput.text,settings:root.settings()});presetName.close()}
 Popup{id:presetName;anchors.centerIn:parent;width:300;padding:16;modal:true;focus:true
  onOpened:{nameInput.clear();nameInput.forceActiveFocus()}
  background:Rectangle{radius:16;color:MenuBarMetrics.darkPopupFill;border.color:ShelfStyle.outline}
  contentItem:ColumnLayout{spacing:12
   TextField{id:nameInput;Layout.fillWidth:true;placeholderText:I18n.tr('Preset name');onAccepted:root.savePreset();color:'white';font.family:ShelfStyle.textFamily;background:Rectangle{radius:9;color:'#18ffffff'}}
   ShelfButton{text:I18n.tr('Save preset');enabled:nameInput.text.trim().length>0;onClicked:root.savePreset()}
  }
 }
 Shortcut{sequence:'Escape';enabled:!presetName.visible;onActivated:ShelfState.transformOpen=false}
}
