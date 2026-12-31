import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.services
import Quickintosh.Render
Item{
 id:root
 objectName:'shelf-notes'
 property string selectedId:''
 property bool composing:false
 property string originalText:''
 readonly property var selected:NotesState.notes.find(n=>n.id===selectedId) || null
 readonly property bool editing:composing || selected!==null
 // Rich text writes a note its own way: single line breaks go, tags get a backslash. A note that it would
 // change is shown as it was typed, and nothing is saved that was only looked at.
 property bool plainNote:false
 property bool loading:false
 property string shown:'' // the text as the editor writes it when nothing was changed: its menu (Paste, Cut) tells nobody
 function sameText(a,b){const tidy=text=>text.replace(/\r/g,'').split('\n').map(line=>line.replace(/\s+$/,'')).join('\n').trim();return tidy(a)===tidy(b)}
 function edited(){if(editing && !loading)autoSave.restart()}
 function show(text){
  loading=true;plainNote=false;formatting.resetDocument();editor.text=text
  if(text && !sameText(editor.text,text)){formatting.resetDocument();plainNote=true;editor.text=text}
  shown=editor.text;loading=false
 }
 MarkdownEditor{id:formatting;editor:root.plainNote && !root.loading ? null:editor;onEdited:root.edited()}
 property bool searching:false
 readonly property string query:search.text.trim().toLocaleLowerCase()
 readonly property var results:query ? NotesState.notes.filter(note=>note.text.toLocaleLowerCase().includes(query)):NotesState.notes
 function toggleSearch(){
  searching=!searching
  if(searching)search.forceActiveFocus()
  else{search.clear();searchButton.forceActiveFocus()}
 }
 function openNote(note){
  originalText=note.text;selectedId=note.id;formatting.clearTypingStyle()
  show(note.text);editor.forceActiveFocus();restoreView.restart()
 }
 property bool held:false
 function syncHold(){const needed=editing || search.activeFocus;if(held!==needed){held=needed;ShelfState.interaction(held)}}
 onEditingChanged:syncHold()
 Component.onDestruction:{saveDraft();saveView();if(held)ShelfState.interaction(false)}
 function saveView(){if(selectedId && editing)NotesState.updateNoteView(selectedId,{cursor:editor.cursorPosition,scrollY:Math.max(0,editorScroll.contentItem.contentY)})}
 Timer{id:restoreView;interval:40;onTriggered:{if(!root.selected)return;const view=root.selected.view || {};editor.cursorPosition=Math.max(0,Math.min(editor.length,Number(view.cursor)||0));editorScroll.contentItem.contentY=Math.max(0,Math.min(Math.max(0,editorScroll.contentItem.contentHeight-editorScroll.contentItem.height),Number(view.scrollY)||0))}}
 function saveDraft(){if(!editing)return;if(!selectedId){if(!editor.text.trim())return;selectedId=NotesState.addNote(editor.text)}else if(selected && editor.text!==shown){shown=editor.text;NotesState.updateNote(selectedId,shown)}}
 Timer{id:autoSave;interval:300;onTriggered:root.saveDraft()}
 onVisibleChanged:if(!visible){saveDraft();saveView()}
 function save(){saveDraft();saveView();autoSave.stop();composing=false;selectedId=''}
 function cancel(){saveView();autoSave.stop();if(composing && selectedId)NotesState.removeNote(selectedId);else if(selected && selected.text!==originalText)NotesState.updateNote(selectedId,originalText);composing=false;selectedId=''}

 ColumnLayout{anchors.fill:parent;spacing:9
  RowLayout {
   Layout.fillWidth:true
   ShelfButton {
    id:searchButton;objectName:'notes-search-toggle';visible:!root.editing
    icon:root.searching ? 'x':'search'
    accessibleLabel:root.searching ? I18n.tr('Close search'):I18n.tr('Search notes')
    onClicked:root.toggleSearch()
   }
   Text {
    visible:root.editing;Layout.fillWidth:true
    text:I18n.tr('Notes');font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.title
    font.weight:Font.DemiBold;color:ShelfStyle.primary
   }
   Item {visible:!root.editing && !root.searching;Layout.fillWidth:true}
   TextField {
    id:search;objectName:'notes-search';visible:root.searching && !root.editing
    Layout.fillWidth:true;Layout.minimumWidth:0;implicitHeight:32
    placeholderText:I18n.tr('Search notes');placeholderTextColor:ShelfStyle.secondary
    Accessible.name:placeholderText
    font.family:ShelfStyle.textFamily;font.pixelSize:13;color:ShelfStyle.primary
    leftPadding:12;rightPadding:12;selectByMouse:true
    background:Rectangle{radius:16;color:ShelfStyle.surface;border.width:1;border.color:search.activeFocus ? '#88ffd60a':ShelfStyle.outline}
    onActiveFocusChanged:root.syncHold()
    onTextChanged:list.positionViewAtBeginning()
    Keys.onEscapePressed:root.toggleSearch()
    onAccepted:if(root.results.length)root.openNote(root.results[0])
   }
   ShelfButton {
    objectName:'notes-compose'
    icon:root.editing ? 'check':'edit'
    foreground:'#ffd60a';selected:true;selectedColor:'#35ffd60a'
    accessibleLabel:root.editing ? I18n.tr('Save note'):I18n.tr('New note')
    onClicked:{
     if(root.editing)root.save()
     else{
      if(root.searching)root.toggleSearch()
      root.originalText='';root.composing=true;root.show('');editor.forceActiveFocus()
     }
    }
   }
  }
  ListView {
   id:list;objectName:'notes-list'
   ScrollBar.vertical:ShelfScrollBar{}
   visible:!root.editing;Layout.fillWidth:true;Layout.fillHeight:true;clip:true
   model:root.results;spacing:5;boundsBehavior:Flickable.StopAtBounds
   delegate:Rectangle {
    id:noteRow
    required property var modelData
    readonly property var lines:modelData.text.trim().split(/\n+/)
    readonly property double stamp:modelData.updatedAt || modelData.createdAt || 0
    width:Math.max(0,list.width-(list.contentHeight>list.height ? 16:0));height:46;radius:15
    color:area.containsMouse || activeFocus ? ShelfStyle.surfaceHover:'#14ffffff'
    activeFocusOnTab:true
    Accessible.role:Accessible.Button;Accessible.name:title.text
    Accessible.onPressAction:root.openNote(modelData)
    Keys.onReturnPressed:root.openNote(modelData)
    ColumnLayout {
     anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:12;anchors.topMargin:6;anchors.bottomMargin:6;spacing:2
     Text {
      id:title;Layout.fillWidth:true
      text:noteRow.lines[0].replace(/^#{1,6}\s+/,'') || I18n.tr('Untitled')
      textFormat:Text.PlainText;elide:Text.ElideRight;color:ShelfStyle.primary
      font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;font.weight:Font.DemiBold
     }
     RowLayout {
      Layout.fillWidth:true;spacing:7
      Text {
       visible:noteRow.stamp>0
       text:visible ? I18n.date(new Date(noteRow.stamp),'dd MMM yyyy'):''
       color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:11
      }
      Text {
       Layout.fillWidth:true;text:noteRow.lines.slice(1).join(' ') || I18n.tr('No additional text')
       textFormat:Text.PlainText;elide:Text.ElideRight;color:ShelfStyle.secondary
       font.family:ShelfStyle.textFamily;font.pixelSize:11
      }
     }
    }
    MouseArea{id:area;anchors.fill:parent;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:root.openNote(noteRow.modelData)}
   }
   Text {
    objectName:'notes-empty';visible:list.count===0;anchors.centerIn:parent;width:parent.width
    horizontalAlignment:Text.AlignHCenter;wrapMode:Text.WordWrap
    text:root.query ? I18n.tr('No matching notes'):I18n.tr('Your quick notes appear here.')
    font.family:ShelfStyle.textFamily;font.pixelSize:ShelfStyle.body;color:ShelfStyle.secondary
   }
  }
  ShelfMarkdownFormat{visible:root.editing && !root.plainNote;Layout.preferredWidth:170;formatter:formatting}
  ScrollView{id:editorScroll;visible:root.editing;contentWidth:availableWidth;rightPadding:16;clip:true;ScrollBar.horizontal.policy:ScrollBar.AlwaysOff;ScrollBar.vertical:ShelfScrollBar{}Layout.fillWidth:true;Layout.fillHeight:true
   TextArea{id:editor;textFormat:root.plainNote ? TextEdit.PlainText:TextEdit.MarkdownText;onTextChanged:root.edited();wrapMode:TextEdit.Wrap;color:ShelfStyle.primary;selectionColor:'#66888888';font.family:ShelfStyle.textFamily;font.pixelSize:14;placeholderText:I18n.tr('Write a note…');background:Rectangle{radius:16;color:ShelfStyle.surface}}
  }
  RowLayout{visible:root.editing;Layout.fillWidth:true
   ShelfButton{flat:true;text:I18n.tr('Cancel');onClicked:root.cancel()}
   Item{Layout.fillWidth:true}
   ShelfButton{visible:!root.composing;flat:true;icon:'notch/trash-2.svg';accessibleLabel:I18n.tr('Delete note');onClicked:{autoSave.stop();if(root.selected)NotesState.removeNote(root.selected.id);root.composing=false;root.selectedId=''}}
  }
 }
}
