import QtQuick
import qs.services
import QtQuick.Controls.Basic
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickintosh.Render
Item{
 id:root;objectName:'shelf-vault'
 property string note:''
 property string modified:''
 property bool dirty:false
 property string sent:'' // what is being saved
 property bool loading:false
 property bool held:false
 property bool sourceMode:false
 readonly property bool compact:width<480 || height<260
 // Bullets under a number lose their place in rich text, and code in a list its end.
 function needsSource(text){return /^[ \t]*\d+[.)][ \t].*\n(?:[ \t]+[^\s*+\-\d].*\n|[ \t]*\n)*[ \t]+[-*+][ \t]|^[ \t]+(?:```|~~~)|\[\[|<!--[\s\S]*|<\/?[A-Za-z][^>]*>|^>\s*\[!|\^[-\w]+\s*$|^---\s*$|\$[^\n]+\$|\[\^[^\]]+\]/m.test(text)}
 // Rich text also breaks each paragraph before the 80th letter: those lines are one again, unless
 // the break was typed (Shift+Return). After a typed one it still counts from the start of the paragraph.
 // The tag of "#tag" needs no backslash; "# " and what was typed with a backslash do.
 function written(){
  if(sourceMode)return editor.text
  const letters=text=>text.replace(/\]\([^)]*\)/g,']').replace(/[\s\\*_~`\[\]()<>#+\-.!|:]/g,'')
  const typed=[]
  for(const paragraph of editor.getText(0,editor.length).split(/[\n\u2029]/)){
   const lines=paragraph.split('\u2028').map(letters)
   for(let i=1;i<lines.length;i++)typed.push([lines[i-1],lines[i]])
  }
  const isTyped=(last,line)=>{const a=letters(last.replace(/^\s*(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s)?/,'')),all=letters(last),b=letters(line);return typed.some(([x,y])=>(x===a || x===all) && y.startsWith(b))}
  const out=[];let code=false,width=0,after=false
  // In a later paragraph of a list item a typed break is written as the character it is.
  for(let line of editor.text.replace(/^([ \t]*)(.*\u2028.*)$/gm,(all,indent,text)=>indent+text.split('\u2028').join('\n'+indent)).split('\n')){
   const last=out.length ? out[out.length-1]:'',fence=/^\s*(```|~~~)/.test(line)
   const length=line.replace(/ +$/,'').length
   if(!code && !fence)line=line.replace(/(^|[^\\])((?:\\\\)*)\\#(?!#{0,5}(?:\s|$))/g,'$1$2#')
   if(!line.trim() || fence || /^\s*([-*+]|\d+[.)])\s/.test(line))after=false
   if(!code && !fence && line.trim() && last.trim() && typed.length && isTyped(last,line)){after=true;out.push(line)}
   else if(!code && !fence && line.trim() && last.trim() && (after || width+1+line.trim().match(/^!?\[[^\]]*\]\([^)]*\)|^\S+/)[0].length>=80) && !/^\s*(```|~~~|\||#{1,6}\s|>)|(  |\\)$/.test(last) && !/^\s*(([-*+]|\d+[.)]|#{1,6})(\s|$)|[|>]|[-*_=]{3,}\s*$)/.test(line))out[out.length-1]=last.replace(/ $/,'')+' '+line.trim()
   else{out.push(line);after=false}
   width=length
   if(fence)code=!code
  }
  return out.join('\n')
 }
 // Without what may differ: empty lines, spaces (two of them break a line), the lines of a table.
 function plain(text){return text.replace(/( {2,}|\\)\n(?=\S)/g,'\\\n').split('\n').map(line=>line.replace(/\s+/g,' ').replace(/ ?\| ?/g,'|').replace(/-{2,}/g,'-').trim()).filter(line=>line).join('\n')}
 property string textOnly:'' // what rich text would change
 function loadText(text,asText){loading=true;formatting.resetDocument();sourceMode=!!asText || needsSource(text);editor.text=text
  // Rich text writes a note its own way: lines run together, tags get a backslash. Such a note stays as it is.
  if(!sourceMode && plain(written())!==plain(text)){formatting.resetDocument();sourceMode=true;editor.text=text;textOnly=text}
  loading=false}
 function switchMode(){const text=written();loadText(text,!sourceMode)}
 function saveNote(){
  if(!sourceMode && needsSource(editor.getText(0,editor.length))){
   const text=written().replace(/\\(?=\[\[|!\[\[|<!--|<\/?[A-Za-z])/g,'')
   loadText(text,true);return
  }
  sent=written()
  ShelfState.send({action:'vaultSave',name:note,text:sent,modified:modified})
 }
 MarkdownEditor{id:formatting;editor:root.sourceMode && !root.loading ? null:editor;onEdited:if(root.note && !root.loading)root.dirty=true}
 onDirtyChanged:{if(held!==dirty){held=dirty;ShelfState.interaction(held)}}
 Component.onDestruction:{if(dirty)ShelfState.vaultDraft={name:note,text:written(),sent:sent,modified:modified,source:sourceMode};if(held)ShelfState.interaction(false)}
 function open(name){if(dirty)return;loading=true;ShelfState.send({action:'vaultRead',name:name})}
 Component.onCompleted:{ShelfState.send({action:'vaultList'})
  const draft=ShelfState.vaultDraft // typed before the screen was locked, for one
  if(!draft)return
  ShelfState.vaultDraft=null;note=draft.name;modified=draft.modified
  loading=true;formatting.resetDocument();sourceMode=draft.source;editor.text=draft.text;loading=false;dirty=true
 }
 Connections{target:ShelfState;function onFailed(){root.loading=false}
  function onVaultNote(name,text,modified){
   // Typed while the answer was on its way.
   if(root.dirty && name!==root.note){root.loading=false;return}
   if(root.dirty && text===root.sent && root.written()!==text){root.modified=modified;return}
   root.note=name;root.modified=modified;root.loadText(text);root.dirty=false;root.loading=false}
  function onVaultUpdate(name,text,modified){if(root.dirty || root.loading || root.note!==name)return;root.modified=modified;root.loadText(text);root.dirty=false}
 }
 Timer{interval:2000;repeat:true;running:root.visible && !!root.note && !root.dirty && !root.loading && ShelfState.ready;onTriggered:ShelfState.send({action:'vaultPoll',name:root.note,modified:root.modified})}
 FolderDialog{id:folder;title:I18n.tr('Choose your Obsidian vault');onAccepted:ShelfState.send({action:'vaultSelect',path:String(selectedFolder)})}
 ColumnLayout{anchors.fill:parent;spacing:8
  RowLayout{Layout.fillWidth:true
   Text{Layout.fillWidth:true;text:root.note || I18n.tr('Obsidian · Markdown vault');elide:Text.ElideMiddle;color:'white';font.family:ShelfStyle.displayFamily;font.pixelSize:root.compact ? 14:16;font.weight:Font.DemiBold}
   ShelfButton{visible:!root.compact || !root.note;flat:true;text:I18n.tr('Choose vault');enabled:!root.dirty;onClicked:folder.open()}
   ShelfButton{visible:root.compact && !!root.note;flat:true;text:I18n.tr('Back');enabled:!root.dirty;onClicked:{root.note='';formatting.clearTypingStyle()}}
   ShelfButton{visible:root.note!=='';flat:true;text:root.sourceMode ? I18n.tr('Rich text'):I18n.tr('Source');enabled:!root.sourceMode || (editor.text!==root.textOnly && !root.needsSource(editor.text));onClicked:root.switchMode()}
   ShelfButton{visible:root.note!=='';text:I18n.tr('Save');selected:true;enabled:root.dirty;onClicked:root.saveNote()}
  }
  RowLayout{Layout.fillWidth:true;Layout.fillHeight:true;spacing:12
   ListView{id:notes;visible:!root.compact || !root.note;Layout.preferredWidth:root.compact ? -1:170;Layout.fillWidth:root.compact;
    ScrollBar.vertical:ShelfScrollBar{}Layout.fillHeight:true;clip:true;spacing:4;model:ShelfState.vaultInfo.notes || []
    delegate:ItemDelegate{required property var modelData;width:Math.max(0,notes.width-16);height:34;enabled:!root.dirty;onClicked:root.open(modelData.name)
     contentItem:Text{text:parent.modelData.name.replace(/\.md$/,'');elide:Text.ElideMiddle;color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:12;verticalAlignment:Text.AlignVCenter}
     background:Rectangle{radius:9;color:root.note===parent.modelData.name ? '#307aff':'#15ffffff'}
    }
   }
   ColumnLayout{visible:!root.compact || !!root.note;Layout.fillWidth:true;Layout.fillHeight:true;spacing:8
    ShelfMarkdownFormat{visible:root.note!=='' && !root.sourceMode;Layout.preferredWidth:170;formatter:formatting}
    ScrollView{clip:true;contentWidth:availableWidth;rightPadding:16;ScrollBar.horizontal.policy:ScrollBar.AlwaysOff;ScrollBar.vertical:ShelfScrollBar{} Layout.fillWidth:true;Layout.fillHeight:true
     ShelfTextArea{id:editor;enabled:root.note!=='';textFormat:root.sourceMode ? TextEdit.PlainText:TextEdit.MarkdownText;wrapMode:TextEdit.Wrap;selectByMouse:true;placeholderText:ShelfState.vaultInfo.path ? I18n.tr('Choose a note'):I18n.tr('Choose a vault. Files remain in your existing Markdown folder.');color:'white';font.family:ShelfStyle.textFamily;font.pixelSize:14;onTextEdited:if(root.note && !root.loading)root.dirty=true}
    }
   }
  }
  RowLayout{Layout.fillWidth:true
   Text{Layout.fillWidth:true;text:root.dirty ? I18n.tr('Unsaved changes'):ShelfState.vaultInfo.path || I18n.tr('No vault selected');elide:Text.ElideMiddle;color:'#aaaab3';font.family:ShelfStyle.textFamily;font.pixelSize:11}
   ShelfButton{visible:root.dirty;flat:true;text:I18n.tr('Discard');onClicked:{root.dirty=false;root.open(root.note)}}
   ShelfButton{visible:!root.dirty && !!ShelfState.vaultInfo.path;flat:true;text:I18n.tr('Refresh');onClicked:ShelfState.send({action:'vaultList'})}
  }
 }
}
