import qs.components as Tahoe
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import qs.services
Item {
 id:root
 property var item:({})
 property string date:''
 property var lists:[]
 readonly property var selectableLists: item.external ? lists : lists.filter(agenda=>!agenda.external || !item.id)
 property bool busy:false
 property string error:''
 property bool confirming:false
 signal save(var value)
 signal remove(var value)
 signal cancel()
 function reset(){confirming=false;kind.currentIndex=item.kind==='task' ? 1:0;title.text=item.title || '';dateField.text=item.undated ? '':item.day || date;timeField.text=item.time || '09:00';endDate.text=item.end_day || date;endTime.text=item.end_time || '10:00';notes.text=item.notes || '';priority.currentIndex=item.priority || 0;list.currentIndex=Math.max(0,selectableLists.findIndex(x=>x.id===item.list_id));allDay.checked=item.all_day===true}
 onVisibleChanged:if(visible)reset()
 function payload(){return {operation:'save',id:item.id || '',revision:item.revision,kind:kind.currentIndex===1 ? 'task':'event',title:title.text,day:dateField.text,time:timeField.text,endDay:endDate.text,endTime:endTime.text,allDay:allDay.checked,listId:selectableLists[list.currentIndex]?.id || 'personal',priority:priority.currentIndex,notes:notes.text}}
 ColumnLayout{anchors.fill:parent;spacing:10
  Text{text:root.item.id ? I18n.tr('Edit calendar item'):I18n.tr('New calendar item');color:ShelfStyle.primary;font.family:ShelfStyle.displayFamily;font.pixelSize:18;font.weight:Font.DemiBold}
  GridLayout{Layout.fillWidth:true;columns:2;columnSpacing:12;rowSpacing:10
   Label{text:I18n.tr('Type');color:ShelfStyle.secondary}ShelfChoice{id:kind;enabled:!root.item.external;objectName:'calendar-kind';Layout.fillWidth:true;model:[I18n.tr('Event'),I18n.tr('Task')]}
   Label{text:I18n.tr('Title');color:ShelfStyle.secondary}Field{id:title;objectName:'calendar-title';placeholderText:I18n.tr('Title')}
   Label{text:I18n.tr('Calendar');color:ShelfStyle.secondary}ShelfChoice{id:list;enabled:!root.item.external;objectName:'calendar-list';Layout.fillWidth:true;model:root.selectableLists.map(x=>x.name)}
   Label{text:I18n.tr('Date');color:ShelfStyle.secondary}Field{id:dateField;objectName:'calendar-date';placeholderText:'YYYY-MM-DD'}
   Label{visible:kind.currentIndex===0;text:I18n.tr('All day');color:ShelfStyle.secondary}Tahoe.TahoeSwitch{id:allDay;visible:kind.currentIndex===0;Accessible.name:I18n.tr('All day')}
   Label{visible:kind.currentIndex===0 && !allDay.checked;text:I18n.tr('Starts at');color:ShelfStyle.secondary}Field{id:timeField;objectName:'calendar-time';visible:kind.currentIndex===0 && !allDay.checked;placeholderText:'09:00'}
   Label{visible:kind.currentIndex===0;text:I18n.tr('End date');color:ShelfStyle.secondary}Field{id:endDate;objectName:'calendar-end-date';visible:kind.currentIndex===0;placeholderText:'YYYY-MM-DD'}
   Label{visible:kind.currentIndex===0 && !allDay.checked;text:I18n.tr('Ends at');color:ShelfStyle.secondary}Field{id:endTime;objectName:'calendar-end-time';visible:kind.currentIndex===0 && !allDay.checked;placeholderText:'10:00'}
   Label{visible:kind.currentIndex===1;text:I18n.tr('Priority');color:ShelfStyle.secondary}ShelfChoice{id:priority;visible:kind.currentIndex===1;Layout.fillWidth:true;model:[I18n.tr('None'),I18n.tr('Low'),I18n.tr('Medium'),I18n.tr('High')]}
  }
  TextArea{id:notes;objectName:'calendar-notes';Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:45;placeholderText:I18n.tr('Notes');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:13;wrapMode:TextEdit.Wrap;background:Rectangle{radius:8;color:'#12ffffff';border.color:ShelfStyle.outline}}
  Text{visible:!!root.error;text:root.error;color:'#ffb4aa';Layout.fillWidth:true;wrapMode:Text.WordWrap;font.family:ShelfStyle.textFamily;font.pixelSize:12}
  RowLayout{Layout.fillWidth:true;spacing:8
   ShelfButton{visible:!!root.item.id;objectName:'calendar-delete';text:root.confirming ? I18n.tr('Confirm delete'):I18n.tr('Delete');foreground:root.confirming ? '#ffb4aa':ShelfStyle.primary;enabled:!root.busy;onClicked:{if(root.confirming)root.remove({operation:'delete',id:root.item.id,revision:root.item.revision});else root.confirming=true}}
   Item{Layout.fillWidth:true}
   ShelfButton{text:I18n.tr('Cancel');onClicked:root.cancel()}
   ShelfButton{objectName:'calendar-save';text:I18n.tr('Save');enabled:!!title.text.trim() && !root.busy;onClicked:root.save(root.payload())}
  }
 }
 component Field:TextField{Layout.fillWidth:true;color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:13;leftPadding:10;rightPadding:10;background:Rectangle{radius:8;color:'#12ffffff';border.color:ShelfStyle.outline}}
}
