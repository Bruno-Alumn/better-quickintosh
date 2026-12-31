import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import qs.services
import qs.rosa.services
Item{
 id:root;objectName:'shelf-transcribe'
 property string phase:'idle'
 readonly property var languages:['auto','pt','en','es','fr','de','it','ja','ko','zh','ru','ar','hi','nl','pl','tr','uk','sv','da','fi','el','he']
 readonly property string language:ShelfState.utilityPreferences.voiceLanguage || 'auto'
 property string transcript:''
 property string error:''
 property var request:({})
 property bool held:false
 function begin(event){if(job.running || startJob.running || !visible || IslandBus.locked)return;request=Object.assign({},event,{language:language});error='';transcript='';phase='starting';startJob.restart()}
 function cancelCapture(){startJob.stop();job.running=false;if(phase==='starting' || phase==='recording')phase='idle'}
 Timer{id:startJob;interval:0;onTriggered:{if(root.visible && !IslandBus.locked)job.running=true;else root.phase='idle'}}
 // Closing the island hides its window, and this item stays visible in it.
 readonly property bool shown:visible && !!QsWindow.window?.visible
 onShownChanged:if(!shown && ['starting','recording'].includes(phase))cancelCapture()
 Connections{target:IslandBus;function onLockedChanged(){if(IslandBus.locked)root.cancelCapture()}}
 Process{id:job;command:[ShelfState.pythonExecutable,Quickshell.shellPath('island-shelf/transcribe_backend.py')];stdinEnabled:true
  onStarted:{if(root.request.action==='record' && (!root.visible || IslandBus.locked)){root.cancelCapture();return}write(JSON.stringify(root.request)+'\n')}
  stdout:SplitParser{onRead:line=>{try{const e=JSON.parse(line);if(e.type==='phase'){if(e.value==='recording' && (!root.visible || IslandBus.locked)){root.cancelCapture();return}root.phase=e.value}else if(e.type==='transcript'){root.transcript=e.text;root.phase='done'}else if(e.type==='error'){root.error=e.text;root.phase='error'}}catch(_){}}}
  onRunningChanged:{if(root.held!==running){root.held=running;ShelfState.interaction(running)}if(!running && ['starting','recording','processing'].includes(root.phase))root.phase='idle'}
 }
 Component.onDestruction:if(held)ShelfState.interaction(false)
 FileDialog{id:audio;title:I18n.tr('Transcribe an audio file');nameFilters:[I18n.tr('Audio (*.wav *.mp3 *.m4a *.ogg *.flac *.opus)'),I18n.tr('All files (*)')];onAccepted:root.begin({action:'file',path:decodeURIComponent(String(selectedFile).replace('file://',''))})}
 ColumnLayout{anchors.fill:parent;spacing:10
  RowLayout{Layout.fillWidth:true
   Text{Layout.fillWidth:true;text:I18n.tr('Voice Transcription');color:'white';font.family:ShelfStyle.displayFamily;font.pixelSize:18;font.weight:Font.DemiBold}
   ShelfChoice{Layout.preferredWidth:105;model:[I18n.tr('Automatic'),'Português','English','Español','Français','Deutsch','Italiano','日本語','한국어','中文','Русский','العربية','हिन्दी','Nederlands','Polski','Türkçe','Українська','Svenska','Dansk','Suomi','Ελληνικά','עברית'];currentIndex:Math.max(0,root.languages.indexOf(root.language));enabled:!job.running;onActivated:ShelfState.send({action:'utilityPreferences',values:{voiceLanguage:root.languages[currentIndex]}})}
   ShelfButton{flat:true;text:I18n.tr('Audio file');enabled:!job.running;onClicked:audio.open()}
   ShelfButton{text:root.phase==='recording' ? I18n.tr('Stop & transcribe'):job.running ? I18n.tr('Cancel'):I18n.tr('Record');selected:true;icon:'notch/mic.svg';onClicked:{if(root.phase==='recording'){job.write('stop\n');root.phase='processing'}else if(job.running)job.running=false;else root.begin({action:'record'})}}
  }
  ScrollView{clip:true;rightPadding:16;contentWidth:availableWidth;ScrollBar.horizontal.policy:ScrollBar.AlwaysOff;ScrollBar.vertical:ShelfScrollBar{} Layout.fillWidth:true;Layout.fillHeight:true
   ShelfTextArea{text:root.transcript;readOnly:true;selectByMouse:true;wrapMode:TextEdit.Wrap;color:'white';placeholderText:root.phase==='recording' ? I18n.tr('Listening… up to 60 seconds'):root.phase==='processing' ? I18n.tr('Transcribing on this computer…'):I18n.tr('Record your voice or choose an audio file. Audio stays on this computer.');font.family:ShelfStyle.textFamily;font.pixelSize:14;}
  }
  RowLayout{Layout.fillWidth:true
   Text{Layout.fillWidth:true;text:root.error || I18n.tr('Local multilingual model · audio files up to 5 minutes');elide:Text.ElideRight;color:root.error ? '#ff827b':'#9999a3';font.family:ShelfStyle.textFamily;font.pixelSize:11}
   ShelfButton{flat:true;text:I18n.tr('Copy');enabled:root.transcript.length>0;onClicked:ShelfState.send({action:'copyText',text:root.transcript})}
  }
 }
}
