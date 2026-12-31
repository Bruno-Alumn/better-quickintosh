import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import Quickshell
import Quickshell.Io
import qs.rosa.services
import qs.services
Item {
 id:root
 objectName:'shelf-calendar'
 property bool detailView:false
 signal requestDetailHeight(int height)
 // The week begins as in the calendar widget: on Sunday or Monday, as the language has it.
 readonly property int firstDay:Qt.locale(I18n.lang).firstDayOfWeek%7
 readonly property int monthOffset:(new Date(monthDate.getFullYear(),monthDate.getMonth(),1).getDay()-firstDay+7)%7
 readonly property int monthRows:Math.ceil((monthOffset+new Date(monthDate.getFullYear(),monthDate.getMonth()+1,0).getDate())/7)
 readonly property int preferredDetailHeight:detailView ? editing ? 540:listMode ? 320:120+Math.max(165,16+monthRows*36):0
 onPreferredDetailHeightChanged:if(detailView)requestDetailHeight(preferredDetailHeight)
 readonly property string region: SettingsPreferences.holidayRegion!=='auto' ? SettingsPreferences.holidayRegion :
   (ShellConfig.options.general.language==='auto' || !ShellConfig.options.general.language ? Qt.locale(I18n.localeName).name : I18n.localeName).split('_')[1] || 'US'
 property var holidays:({})
 readonly property string holidayKey:[region,I18n.lang,monthDate.getFullYear()].join('/')
 onHolidayKeyChanged:{holidays=({});holidayTimer.restart()}
 Timer{id:holidayTimer;interval:50;running:true;onTriggered:if(!loader.running)loader.running=true;else restart()}
 Process{
  id:loader
  property string key
  command:[ShelfState.pythonExecutable,Quickshell.shellPath('island-shelf/holiday_dates.py'),...root.holidayKey.split('/')]
  onStarted:key=root.holidayKey
  stdout:StdioCollector{onStreamFinished:if(loader.key===root.holidayKey && text.trim())root.holidays=JSON.parse(text)}
 }
 function dayKey(d){return [d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-')}
 function goToday(){today=new Date();selectedDay=today;monthDate=new Date(today.getFullYear(),today.getMonth(),1)}
 function refreshToday(){
  const follow=isoDay===dayKey(today) && monthDate.getMonth()===today.getMonth() && monthDate.getFullYear()===today.getFullYear()
  today=new Date()
  if(follow && isoDay!==dayKey(today))goToday()
 }
 // The dashboard is built ahead: its pages count as visible in a closed window.
 readonly property bool shown:visible && !!QsWindow.window?.visible
 onShownChanged:if(shown){refreshToday();refresh()}
 property date today:new Date()
 property date selectedDay:new Date()
 property date monthDate:new Date()
 property var localEntries:[]
 property var lists:[]
 property string error:''
 property var request:({operation:'query'})
 property var managedEventUids:[]
 property bool canSync:false
 property bool editing:false
 property var edited:({})
 property bool listMode:false
 readonly property string isoDay:I18n.date(selectedDay,'yyyy-MM-dd')
 function refresh(){if(!worker.running){request={operation:'query'};worker.running=true}}
 property var queued:[]
 readonly property bool saving:worker.running && request.operation!=='query'
 function mutate(value){if(saving)return;if(worker.running){queued=queued.concat([value]);return}request=value;worker.running=true}
 function next(){if(worker.running || !queued.length)return;const value=queued[0];queued=queued.slice(1);mutate(value)}
 // With a list that there is: a translated name is not one.
 function example(text){const list=lists.find(l=>l.id==='personal') || lists[0];return text.replace(/@\S+/,()=>'@'+(list ? list.name:'Personal'))}
 function capture(){if(quickTask.text.trim())mutate({operation:'capture',text:quickTask.text})}
 function begin(item){if(!detailView){ShelfState.openDetail('calendar');return}edited=item || {};editing=true;listMode=false}
 Process{id:worker;onExited:if(root.queued.length)Qt.callLater(root.next);stdinEnabled:true;command:[ShelfState.pythonExecutable,Quickshell.shellPath('island-shelf/calendar_store.py')]
  onStarted:write(JSON.stringify(root.request)+'\n')
  stdout:StdioCollector{onStreamFinished:{try{const result=JSON.parse(text);if(result.error){root.error=result.error;return}root.managedEventUids=result.managedEventUids || [];root.canSync=result.canSync;if(root.request.operation==='sync')CalendarState.refresh();root.localEntries=result.entries;root.lists=result.lists;root.error='';if(root.request.operation==='save' || root.request.operation==='delete')root.editing=false;if(root.request.operation==='capture'){quickTask.clear();if(result.capturedDay){const parts=result.capturedDay.split('-').map(Number);root.selectedDay=new Date(parts[0],parts[1]-1,parts[2]);root.monthDate=new Date(parts[0],parts[1]-1,1)}}}catch(_){root.error=I18n.tr('Calendar is unavailable')}}}
 }
 Component.onCompleted:{refresh();if(detailView)requestDetailHeight(preferredDetailHeight)}
 Timer{interval:30000;repeat:true;running:root.shown;onTriggered:root.refresh()}

 readonly property bool monthView:width>440 && !editing && !listMode
 readonly property string agendaDay: detailView ? isoDay : I18n.date(today,'yyyy-MM-dd')
 function belongsToAgenda(item) {
  if (item.kind === 'task')
   return (!item.completed && item.day <= agendaDay) || (detailView && item.day === agendaDay)
  return item.day <= agendaDay && item.end_day >= agendaDay
 }
 readonly property var scheduled: localEntries.filter(item => belongsToAgenda(item))
  .map(item => Object.assign({}, item, {
   displayTime: item.all_day ? I18n.tr('All day') : item.kind === 'task' ? (item.undated ? '' : item.day) : ShellConfig.eventTime(item.time+'–'+item.end_time)
  })).concat(CalendarState.available
   ? CalendarState.events.filter(item => item.day === agendaDay && !root.managedEventUids.includes(item.uid)).map(item => Object.assign({},item,{external:true,displayTime:item.allDay ? I18n.tr('All day') : ShellConfig.eventTime(item.time)})) : [])
 readonly property string holiday:holidays[agendaDay] || ''
 readonly property var upcoming:holiday && !scheduled.some(e=>String(e.title).trim().toLowerCase()===holiday.toLowerCase()) ?
  [{external:true,kind:'holiday',title:holiday,displayTime:I18n.tr('Holiday'),color:'#ff858b'}].concat(scheduled):scheduled
 function week(){const d=new Date(Date.UTC(selectedDay.getFullYear(),selectedDay.getMonth(),selectedDay.getDate()));d.setUTCDate(d.getUTCDate()+4-(d.getUTCDay() || 7));return Math.ceil(((d-new Date(Date.UTC(d.getUTCFullYear(),0,1)))/86400000+1)/7)}
 Timer{interval:60000;repeat:true;running:root.shown;onTriggered:root.refreshToday()}
 ColumnLayout{visible:!root.editing && !root.listMode;anchors.fill:parent;anchors.bottomMargin:errorLabel.visible ? errorLabel.height+8:0;spacing:10
  RowLayout{Layout.fillWidth:true;spacing:5
   ShelfButton{objectName:'calendar-add';implicitWidth:24;implicitHeight:24;flat:true;icon:'plus';accessibleLabel:I18n.tr('New calendar item');enabled:!worker.running;onClicked:root.begin(null)}
   ShelfButton{visible:root.detailView;objectName:'calendar-lists';implicitWidth:24;implicitHeight:24;flat:true;icon:'list';accessibleLabel:I18n.tr('Calendar lists');onClicked:root.listMode=true}

   Item{visible:!root.monthView;Layout.fillWidth:true}
   Text{text:I18n.date(root.selectedDay,'ddd').toUpperCase();font.family:ShelfStyle.textFamily;font.pixelSize:18;font.weight:Font.DemiBold;color:'#ff5d69'}
   Text{text:root.selectedDay.getDate();font.family:ShelfStyle.textFamily;font.pixelSize:18;font.weight:Font.DemiBold;color:'white'}
   Button{
    id:todayButton
    visible:root.detailView && root.monthView
    text:I18n.tr('Today')
    implicitHeight:24;implicitWidth:contentItem.implicitWidth+16
    background:Rectangle{radius:8;color:todayButton.hovered ? '#44ffffff':'#20ffffff'}
    contentItem:Text{text:todayButton.text;font.pixelSize:12;color:'white';horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter}
    onClicked:root.goToday()
   }
   Text{text:'W'+root.week();font.family:ShelfStyle.textFamily;font.pixelSize:14;font.weight:Font.DemiBold;color:'#89444b'}
   Item{visible:root.monthView;Layout.fillWidth:true}
   ShelfButton{objectName:'calendar-previous-month';visible:root.detailView && root.monthView;implicitWidth:24;implicitHeight:24;flat:true;icon:'chevron-left';accessibleLabel:I18n.tr('Previous month');onClicked:root.monthDate=new Date(root.monthDate.getFullYear(),root.monthDate.getMonth()-1,1)}
   Text{visible:root.monthView;text:I18n.date(root.monthDate,'MMM yyyy').toUpperCase();font.family:ShelfStyle.textFamily;font.pixelSize:18;font.weight:Font.DemiBold;color:'#ff453a'}
   ShelfButton{objectName:'calendar-next-month';visible:root.detailView && root.monthView;implicitWidth:24;implicitHeight:24;flat:true;icon:'chevron-right';accessibleLabel:I18n.tr('Next month');onClicked:root.monthDate=new Date(root.monthDate.getFullYear(),root.monthDate.getMonth()+1,1)}
  }
  Item{id:calendarBody;Layout.fillWidth:true;Layout.fillHeight:true
  readonly property real monthWidth:Math.min(240,width*.46)
  ListView{id:events;anchors.left:parent.left;anchors.top:parent.top;anchors.bottom:parent.bottom;width:calendarBody.width-(root.monthView ? calendarBody.monthWidth+18:0);spacing:6;clip:true;reuseItems:true;ScrollBar.vertical:ShelfScrollBar{}
   boundsBehavior:Flickable.StopAtBounds;model:root.upcoming
   delegate:Rectangle{required property var modelData;required property int index;width:Math.max(0,events.width-12);height:49;radius:7;color:['#66102d49','#663b2909','#66241b49'][index%3]
    readonly property color labelColor:modelData.color || ['#5dadff','#ffc16a','#b49bff'][index%3]
    opacity:modelData.completed ? .5:1
    TapHandler{onTapped:if(!modelData.external || !!modelData.id)root.begin(modelData)}
    Rectangle{anchors.left:parent.left;anchors.top:parent.top;anchors.bottom:parent.bottom;anchors.margins:4;width:3;radius:2;color:['#168fff','#ffb23e','#9a79ff'][index%3]}
    ColumnLayout{anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:modelData.kind==='task' && !modelData.repeats ? 34:8;anchors.topMargin:4;anchors.bottomMargin:4;spacing:1
     Text{Layout.fillWidth:true;text:(modelData.priority>0 ? ['','! ','!! ','!!! '][modelData.priority]:'')+(modelData.title || '');textFormat:Text.PlainText;elide:Text.ElideRight;color:parent.parent.labelColor;font.family:ShelfStyle.textFamily;font.pixelSize:root.detailView ? 15:18;font.weight:Font.DemiBold}
     Text{Layout.fillWidth:true;text:modelData.displayTime || modelData.time || '';textFormat:Text.PlainText;elide:Text.ElideRight;color:parent.parent.labelColor;opacity:.8;font.family:ShelfStyle.textFamily;font.pixelSize:16}
    }
    ShelfButton{visible:modelData.kind==='task' && !modelData.repeats;anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;implicitWidth:28;implicitHeight:28;flat:true;icon:modelData.completed ? 'check-circle':'circle';accessibleLabel:I18n.tr('Toggle task completion');enabled:!worker.running;onClicked:root.mutate({operation:'complete',id:modelData.id,revision:modelData.revision,completed:!modelData.completed})}
   }
   Text{anchors.centerIn:parent;width:parent.width;visible:!root.upcoming.length;text:root.agendaDay===root.dayKey(root.today) ? I18n.tr('Nothing planned today'):I18n.tr('No events');color:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:13;wrapMode:Text.WordWrap}
  }
  GridLayout{objectName:'calendar-month-grid';visible:root.monthView;anchors.right:parent.right;anchors.top:parent.top;width:calendarBody.monthWidth;height:implicitHeight;columns:7;columnSpacing:6;rowSpacing:4
   Repeater{model:[0,1,2,3,4,5,6].map(d=>Qt.locale(I18n.localeName).dayName((d+root.firstDay)%7,Locale.ShortFormat).slice(0,1).toUpperCase());delegate:Text{required property string modelData;Layout.fillWidth:true;Layout.minimumHeight:16;Layout.preferredHeight:16;Layout.maximumHeight:16;text:modelData;horizontalAlignment:Text.AlignHCenter;color:'#86868d';font.family:ShelfStyle.textFamily;font.pixelSize:10}}
   Repeater{model:root.monthRows*7
    delegate:Item{required property int index;readonly property int number:index-root.monthOffset+1;objectName:'calendar-day-'+number;readonly property bool valid:number>0 && number<=new Date(root.monthDate.getFullYear(),root.monthDate.getMonth()+1,0).getDate();Layout.fillWidth:true;Layout.minimumHeight:32;Layout.preferredHeight:32;Layout.maximumHeight:32;implicitHeight:32;readonly property bool selected:valid && number===root.selectedDay.getDate() && root.monthDate.getMonth()===root.selectedDay.getMonth() && root.monthDate.getFullYear()===root.selectedDay.getFullYear()
     readonly property string dateKey:valid ? root.dayKey(new Date(root.monthDate.getFullYear(),root.monthDate.getMonth(),number)):''
     readonly property bool current:valid && dateKey===root.dayKey(root.today)
     readonly property bool festive:valid && !!root.holidays[dateKey]
     readonly property bool busy:valid && (root.localEntries.some(e=>e.day<=dateKey && (e.end_day || e.day)>=dateKey && !e.completed) || (CalendarState.available && CalendarState.events.some(e=>e.day===dateKey)))
     HoverHandler{id:over;enabled:parent.valid}
     Rectangle{id:highlight;objectName:'calendar-day-highlight';anchors.horizontalCenter:parent.horizontalCenter;anchors.top:parent.top;width:Math.min(parent.width,parent.height,26);height:width;radius:width/2;antialiasing:true;color:parent.current ? '#ff5d69':parent.selected ? '#44ffffff':over.hovered ? '#26ffffff':'transparent';border.width:parent.selected && !parent.current ? 1:0;border.color:'#bbffffff'}
     Rectangle{anchors.horizontalCenter:parent.horizontalCenter;anchors.top:highlight.bottom;anchors.topMargin:2;width:4;height:4;radius:2;visible:parent.busy || parent.festive;color:parent.festive ? '#ffb779':'#73c8ff'}
     TapHandler{enabled:root.detailView && parent.valid;onTapped:root.selectedDay=new Date(root.monthDate.getFullYear(),root.monthDate.getMonth(),parent.number)}
     Text{anchors.centerIn:highlight;text:parent.valid ? parent.number:'';font.family:ShelfStyle.textFamily;font.pixelSize:11;color:parent.festive && !parent.current ? '#ffb779':'white'}
    }
   }
  }
  }
  RowLayout{visible:root.detailView;Layout.fillWidth:true;spacing:8
   TextField{id:quickTask;objectName:'calendar-quick-task';Layout.fillWidth:true;enabled:!root.saving;placeholderText:root.example(I18n.tr('Read tomorrow @Personal'));color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:13;leftPadding:10;rightPadding:10;implicitHeight:32;onAccepted:root.capture();background:Rectangle{radius:8;color:'#12ffffff';border.color:ShelfStyle.outline}}
   ShelfButton{objectName:'calendar-capture';icon:'plus';accessibleLabel:I18n.tr('Add task');enabled:!!quickTask.text.trim() && !root.saving;onClicked:root.capture()}
  }
 }
 CalendarEditor{anchors.fill:parent;visible:root.editing;item:root.edited;date:root.isoDay;lists:root.lists;busy:worker.running;error:root.error;onSave:value=>root.mutate(value);onRemove:value=>root.mutate(value);onCancel:root.editing=false}
 ColumnLayout{anchors.fill:parent;anchors.bottomMargin:errorLabel.visible ? errorLabel.height+8:0;visible:root.listMode;spacing:12
  RowLayout{Layout.fillWidth:true;Text{Layout.fillWidth:true;text:I18n.tr('Calendars and lists');color:ShelfStyle.primary;font.family:ShelfStyle.displayFamily;font.pixelSize:18}ShelfButton{visible:root.canSync;text:worker.running && root.request.operation==='sync' ? I18n.tr('Syncing…'):I18n.tr('Sync calendars');enabled:!worker.running;onClicked:root.mutate({operation:'sync'})}ShelfButton{objectName:'calendar-lists-close';icon:'x';flat:true;accessibleLabel:I18n.tr('Close lists');onClicked:root.listMode=false}}
  ListView{Layout.fillWidth:true;Layout.fillHeight:true;clip:true;model:root.lists;spacing:6;ScrollBar.vertical:ShelfScrollBar{}
   delegate:RowLayout{required property var modelData;width:Math.max(0,(parent?.width || 0)-16);height:38
    ShelfButton{objectName:'calendar-list-toggle-'+modelData.name;implicitWidth:30;implicitHeight:30;icon:modelData.visible ? 'check-circle':'circle';accessibleLabel:I18n.tr('Toggle calendar visibility');enabled:!worker.running;onClicked:root.mutate({operation:'visibility',id:modelData.id,visible:!modelData.visible})}
    Text{Layout.fillWidth:true;text:modelData.name;color:modelData.color;font.family:ShelfStyle.textFamily;font.pixelSize:14}
   }
  }
  RowLayout{Layout.fillWidth:true
   TextField{id:newList;objectName:'calendar-list-name';Layout.fillWidth:true;placeholderText:I18n.tr('New list name');color:ShelfStyle.primary;placeholderTextColor:ShelfStyle.secondary;font.family:ShelfStyle.textFamily;font.pixelSize:13;background:Rectangle{radius:8;color:'#12ffffff';border.color:ShelfStyle.outline}}
   ShelfButton{objectName:'calendar-list-add';text:I18n.tr('Add');enabled:!!newList.text.trim() && !worker.running;onClicked:{root.mutate({operation:'saveList',name:newList.text,color:'#5dadff'});newList.clear()}}
  }
 }
 Text{id:errorLabel;visible:!!root.error && !root.editing;anchors.left:parent.left;anchors.right:parent.right;anchors.bottom:parent.bottom;text:root.error;color:'#ffb4aa';font.family:ShelfStyle.textFamily;font.pixelSize:12;wrapMode:Text.WordWrap;maximumLineCount:3;elide:Text.ElideRight}

}
