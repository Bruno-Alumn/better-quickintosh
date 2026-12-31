import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import Quickshell
import qs.services
import qs.components
import qs.tahoedock

ScrollView {
    id: root
    clip: true
    contentWidth: availableWidth
    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
    ScrollBar.vertical: SettingsScrollBar {
        parent: root
        x: root.width - width
        height: root.height
        z: 20
    }
    component MoreRow: AbstractButton {
        id: more
        required property int total
        required property int limit
        signal resizeList(int count)
        visible: total > 15
        Layout.fillWidth: true
        Layout.topMargin: 4
        implicitHeight: 36
        hoverEnabled: true
        readonly property bool expanded: limit >= total
        text: I18n.tr(expanded ? 'Show Less' : 'Show More')
        onClicked: resizeList(expanded ? 15 : limit + 20)
        background: Rectangle {
            radius: 8
            color: more.down ? Theme.fillControl : more.hovered ? Theme.fillHover : 'transparent'
            border.width: more.visualFocus ? 2 : 0
            border.color: Theme.accent
            Rectangle {
                anchors.top: parent.top
                width: parent.width
                height: 1
                color: Qt.alpha(Theme.textPrimary,.09)
                visible: !more.hovered && !more.visualFocus
            }
        }
        contentItem: Item {
          Row {
            anchors.centerIn: parent
            spacing: 6
            Text {
                id: title
                anchors.verticalCenter: parent.verticalCenter
                text: more.text
                font.family: 'SF Pro Text'
                font.pixelSize: 13
                font.weight: Font.Medium
                color: Theme.accent
            }
            Text {
                id: arrow
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr('›')
                rotation: more.expanded ? -90 : 90
                font.pixelSize: 18
                color: Theme.accent
            }
          }
        }
    }
    property int period: 0
    property date anchor: new Date()
    property string selectedApp: ""
    property string search: ""
    property int appLimit: 15
    property int sessionLimit: 15
    property bool preferencesOpen: false
    property bool pendingRefresh: false
    property string exportNotice: ""
    readonly property var prefs: SettingsPreferences.activity
    readonly property string dateKey: I18n.date(anchor,"yyyy-MM-dd")
    readonly property int dayCount: [1,7,30][period]
    property var reports:({})
    readonly property string reportKey:dateKey+':'+dayCount+':'+selectedApp
    readonly property var report:reports[reportKey] || ({})
    property var lastReport:({})
    function acceptReport(){
        const value=SettingsState.data['activity-details']
        if(!value || !value.date || !value.days?.length)return
        const next=Object.assign({},reports)
        for(const report of [value,...(value.periodReports || [])]){
            const key=report.date+':'+report.days.length+':'+report.selectedApp
            next[key]=report
        }
        const keys=Object.keys(next);while(keys.length>36)delete next[keys.shift()]
        reports=next
        if(next[reportKey])lastReport=next[reportKey]
    }
    readonly property var stats:report.date ? report:lastReport
    readonly property var applications: (stats.apps || []).filter(item=>!search || (item.name || appName(item.app)).toLowerCase().includes(search.toLowerCase()))
    readonly property var bars:stats.days?.length===1 ? (stats.hours || []).map((value,index)=>({label:String(index).padStart(2,'0')+':00',seconds:value})): (stats.days || []).map(day=>({label:day.date,seconds:day.seconds}))
    readonly property real maximum: Math.max(1,...bars.map(item=>item.seconds))
    readonly property var colors:['#0a84ff','#bf5af2','#ff9f0a','#8e8e93']
    function duration(value){const seconds=Math.max(0,Math.round(value || 0)),hours=Math.floor(seconds/3600),minutes=Math.floor(seconds%3600/60);return hours ? hours+' '+I18n.tr('hr')+' '+minutes+' '+I18n.tr('min'):minutes ? minutes+' '+I18n.tr('min'):seconds+' '+I18n.tr('sec')}
    function appName(id){return AppRegistry.name(id)}
    function appIcon(id,icon){return LayeredIcons.resolve(DockIcons.forAppId(id) || (icon ? DockIcons.byName(icon):'') || Quickshell.shellDir+'/assets/icons/settings/launchpad.svg',id,true)}
    function categoryName(key){return I18n.tr(({work:'Work',communication:'Communication',entertainment:'Entertainment',other:'Other'})[key] || 'Other')}
    function categoryIndex(key){return Math.max(0,['work','communication','entertainment','other'].indexOf(key))}
    function load(force){if(!SettingsState.ready)return;if(!force && report.date){lastReport=report;return}if(SettingsState.loading['activity-details']){pendingRefresh=true;return}pendingRefresh=false;SettingsState.query('activity-details',true,{date:dateKey,days:dayCount,app:selectedApp,includePeriods:true})}
    function moveDate(direction){const next=new Date(anchor);next.setDate(next.getDate()+direction*dayCount);if(next>new Date())next.setTime(Date.now());anchor=next}
    function selectApp(id){selectedApp=id;sessionLimit=15;load()}
    function privacyChanged(){privacyDelay.restart()}
    onPeriodChanged:{appLimit=15;Qt.callLater(root.load)}
    onDateKeyChanged:Qt.callLater(root.load)
    Component.onCompleted:{acceptReport();load()}
    Connections {
        target:SettingsState
        function onDataChanged(){root.acceptReport()}
        function onReadyChanged(){if(SettingsState.ready)root.load()}
        function onLoadingChanged(){if(root.pendingRefresh && !SettingsState.loading['activity-details'])Qt.callLater(root.load)}
        function onCompleted(name,result){
            if(name==='activity-clear' || name==='activity-privacy'){root.reports=({});root.lastReport=({});root.load(true)}
            if(name==='activity-export')root.exportNotice=I18n.tr('Export saved')+' · '+result.path
        }
    }
    Timer{interval:30000;repeat:true;running:root.visible && SettingsState.ready;onTriggered:root.load(true)}
    Timer{id:privacyDelay;interval:500;onTriggered:SettingsState.change('activity-privacy',{})}
    Dialogs.FileDialog {
        id:exportFile
        title:I18n.tr('Export Activity')
        fileMode:Dialogs.FileDialog.SaveFile
        nameFilters:['ActivityWatch JSON (*.json)']
        defaultSuffix:'json'
        onAccepted:SettingsState.change('activity-export',{path:decodeURIComponent(selectedFile.toString().replace(/^file:\/\//,'')),date:root.dateKey,days:root.dayCount})
    }
    SettingsTaskDialog {
        id:clearDialog
        owner:root;
        modal:true
        title:I18n.tr('Clear Activity History?')
        width:360
        standardButtons:Dialog.Cancel | Dialog.Ok
        onAccepted:SettingsState.change('activity-clear',{})
        contentItem:Text{width:320;text:I18n.tr('This removes all locally recorded app activity.');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textPrimary;wrapMode:Text.WordWrap}
        background:Rectangle{radius:16;color:Theme.isLight ? '#f5f5f7':'#2a2a2e';border.width:1;border.color:Theme.isLight ? '#18000000':'#22ffffff'}
    }
    ColumnLayout {
        width:root.availableWidth
        spacing:20
        Item{Layout.preferredHeight:0}
        SettingsCard {
            Layout.leftMargin:24;Layout.rightMargin:24
            SettingsRow{label:I18n.tr('App Activity');description:I18n.tr('Measure foreground app use on this device.');kind:'switch';checked:root.prefs.enabled;onToggled:value=>{root.prefs.enabled=value;root.privacyChanged()}}
            SettingsRow{visible:root.prefs.enabled;label:I18n.tr('Pause Recording');kind:'switch';checked:root.prefs.paused;onToggled:value=>root.prefs.paused=value;separator:false}
        }
        RowLayout {
            Layout.fillWidth:true;Layout.leftMargin:24;Layout.rightMargin:24;spacing:10
            TahoeButton { settingsAction:true;visible:!!root.selectedApp;text:'‹ '+I18n.tr('All Apps');onClicked:root.selectApp('')}
            TabBar {
                id:periodTabs
                Layout.preferredWidth:200
                currentIndex:root.period
                onCurrentIndexChanged:root.period=currentIndex
                background:Rectangle{radius:9;color:Theme.isLight ? '#e6e6eb':'#343438'}
                Repeater{model:[I18n.tr('Day'),I18n.tr('Week'),I18n.tr('Month')];delegate:TabButton{required property string modelData;text:modelData;implicitHeight:30;contentItem:Text{text:parent.text;color:Theme.textPrimary;font.family:'SF Pro Text';font.pixelSize:12;horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter}
background:Rectangle{anchors.fill:parent;anchors.margins:2;radius:7;color:parent.checked ? (Theme.isLight ? '#ffffff':'#59595e'):'transparent'}}}
            }
            Item{Layout.fillWidth:true}
            TahoeButton { settingsAction:true;Layout.preferredWidth:30;implicitWidth:30;text:I18n.tr('‹');Accessible.name:I18n.tr('Previous Period');onClicked:root.moveDate(-1)}
            Text{Layout.maximumWidth:150;text:root.period===0 ? I18n.date(root.anchor,'ddd, d MMM'):I18n.date(root.anchor,'d MMM yyyy');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;elide:Text.ElideRight}
            TahoeButton { settingsAction:true;Layout.preferredWidth:30;implicitWidth:30;text:I18n.tr('›');Accessible.name:I18n.tr('Next Period');enabled:root.dateKey<I18n.date(new Date(),'yyyy-MM-dd');onClicked:root.moveDate(1)}
            TahoeButton { settingsAction:true;text:I18n.tr('Today');onClicked:root.anchor=new Date()}
        }
        SettingsCard {
            Layout.leftMargin:24;Layout.rightMargin:24
            Text{visible:!(root.stats.total>0);Layout.fillWidth:true;Layout.topMargin:34;Layout.bottomMargin:34;horizontalAlignment:Text.AlignHCenter;wrapMode:Text.WordWrap;text:SettingsState.loading['activity-details'] ? I18n.tr('Loading…'):root.prefs.enabled ? I18n.tr('No activity in this period'):I18n.tr('Turn on App Activity to start recording');font.family:'SF Pro Text';font.pixelSize:13;color:Theme.textSecondary}
            Item {
                visible:root.stats.total>0
                Layout.fillWidth:true;Layout.topMargin:6;implicitHeight:285
                ColumnLayout {
                    anchors.fill:parent;spacing:14
                    RowLayout {
                        Layout.fillWidth:true
                        ColumnLayout{spacing:3;Text{text:root.selectedApp ? root.appName(root.selectedApp):I18n.tr('App Usage');font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.DemiBold;color:Theme.textSecondary;elide:Text.ElideRight;Layout.maximumWidth:300}
                            Text{text:root.duration(root.stats.total);font.family:'SF Pro Display';font.pixelSize:34;font.weight:Font.Bold;color:Theme.textPrimary}}
                        Item{Layout.fillWidth:true}
                        ColumnLayout{spacing:5;Text{text:I18n.tr('Daily Average');font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary;Layout.alignment:Qt.AlignRight}Text{text:root.duration(root.stats.average);font.family:'SF Pro Text';font.pixelSize:15;font.weight:Font.DemiBold;color:Theme.textPrimary;Layout.alignment:Qt.AlignRight}}
                    }
                    Item {
                        id:chart
                        Layout.fillWidth:true;Layout.fillHeight:true
                        Repeater{model:3;delegate:Rectangle{required property int index;x:0;width:chart.width;height:1;y:index*(chart.height-22)/2;color:Theme.isLight ? '#13000000':'#16ffffff'}}
                        Row {
                            anchors{fill:parent;bottomMargin:22}
spacing:4
                            Repeater {
                                model:root.bars
                                delegate:Item {
                                    id:bar;required property var modelData;required property int index
                                    width:Math.max(1,(chart.width-Math.max(0,root.bars.length-1)*4)/Math.max(1,root.bars.length));height:parent.height
                                    Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:Math.max(modelData.seconds>0 ? 2:0,parent.height*modelData.seconds/root.maximum);radius:Math.min(4,width/3);color:Theme.accent;opacity:barHover.hovered ? 1:.85}
                                    HoverHandler{id:barHover}
                                    SettingsTip { visible:barHover.hovered; text:modelData.label+' · '+root.duration(modelData.seconds) }
                                    Text{anchors.top:parent.bottom;anchors.topMargin:6;anchors.horizontalCenter:parent.horizontalCenter;text:root.stats.days?.length===1 ? (index%6===0 ? String(index).padStart(2,'0'):''):root.stats.days?.length===7 ? I18n.date(new Date(modelData.label+'T12:00:00'),'ddd'):(index%7===0 ? modelData.label.slice(8):'');font.family:'SF Pro Text';font.pixelSize:10;color:Theme.textSecondary}
                                    TapHandler{enabled:root.period!==0;onTapped:{root.anchor=new Date(modelData.label+'T12:00:00');root.period=0}}
                                }
                            }
                        }
                    }
                    Flow {
                        Layout.fillWidth:true
                        spacing:10
                        Repeater {
                            model:root.stats.categories || []
                            delegate:Row {
                                required property var modelData
                                required property int index
                                spacing:5
                                Rectangle{width:7;height:7;radius:3.5;anchors.verticalCenter:parent.verticalCenter;color:root.colors[index]}
                                Text{text:root.categoryName(modelData.id);font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary}
                                Text{text:Math.round(modelData.percent || 0)+'% · '+root.duration(modelData.seconds);font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textPrimary}
                            }
                        }
                    }
                }
            }
        }
        SettingsCard {
            Layout.leftMargin:24;Layout.rightMargin:24
            title:I18n.tr('Most Used Apps')
            Item {
                Layout.fillWidth:true;implicitHeight:appsColumn.implicitHeight
                ColumnLayout {
                    id:appsColumn;width:parent.width;spacing:0
                    TahoeField{visible:!root.selectedApp;Layout.fillWidth:true;placeholderText:I18n.tr('Search Apps');onTextChanged:{root.search=text;root.appLimit=15}}
                    Repeater {
                        model:root.applications.slice(0,root.appLimit)
                        delegate:Item {
                            id:appRow;required property var modelData;required property int index
                            Layout.fillWidth:true;implicitHeight:67
                            Rectangle{anchors.fill:parent;radius:7;color:appMouse.containsMouse ? Theme.fillHover:'transparent'}
                            RowLayout {
                                anchors.fill:parent;anchors.leftMargin:5;anchors.rightMargin:5;spacing:10
                                Image{property bool failed:false;readonly property string candidate:root.appIcon(modelData.app,modelData.icon);onCandidateChanged:failed=false;onStatusChanged:if(status===Image.Error && !failed)failed=true;Layout.preferredWidth:30;Layout.preferredHeight:30;source:failed ? Quickshell.shellDir+'/assets/icons/settings/launchpad.svg':candidate;sourceSize:Qt.size(128,128);smooth:true;mipmap:true;fillMode:Image.PreserveAspectFit;asynchronous:true}
                                ColumnLayout{Layout.fillWidth:true;spacing:5
                                    Text{Layout.fillWidth:true;textFormat:Text.PlainText;text:modelData.name || root.appName(modelData.app);font.family:'SF Pro Text';font.pixelSize:13;font.weight:Font.DemiBold;color:Theme.textPrimary;elide:Text.ElideMiddle}
                                    Rectangle{Layout.fillWidth:true;implicitHeight:5;radius:2.5;color:Theme.isLight ? '#10000000':'#18ffffff';Rectangle{width:parent.width*Math.min(1,appRow.modelData.seconds/Math.max(1,root.applications[0]?.seconds || 1));height:parent.height;radius:2.5;color:root.colors[root.categoryIndex(appRow.modelData.category)]}}
                                }
                                Text{text:root.duration(modelData.seconds);font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;Layout.preferredWidth:90;horizontalAlignment:Text.AlignRight}
                                Text{visible:!root.selectedApp;text:I18n.tr('›');font.pixelSize:20;color:Theme.textSecondary}
                            }
                            MouseArea{id:appMouse;anchors.fill:parent;enabled:!root.selectedApp;hoverEnabled:true;cursorShape:Qt.PointingHandCursor;onClicked:root.selectApp(appRow.modelData.app)}
                            KeyTarget{name:appRow.modelData.name || root.appName(appRow.modelData.app);details:root.duration(appRow.modelData.seconds);radius:7;enabled:!root.selectedApp;onActivated:root.selectApp(appRow.modelData.app)}
                        }
                    }
                    Text{visible:!root.applications.length;text:I18n.tr('No apps recorded');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;Layout.topMargin:16;Layout.bottomMargin:12}
                    MoreRow { total: root.applications.length; limit: root.appLimit; onResizeList: count => root.appLimit=count }
                }
            }
            SettingsRow{visible:!!root.selectedApp;label:I18n.tr('Category');kind:'choice';choices:['work','communication','entertainment','other'].map(root.categoryName);selection:root.categoryIndex(root.prefs.categories[root.selectedApp] || root.applications.find(app=>app.app===root.selectedApp)?.category || 'other');onPicked:index=>{const next=Object.assign({},root.prefs.categories);next[root.selectedApp]=['work','communication','entertainment','other'][index];root.prefs.categories=next;root.privacyChanged()}}
            SettingsRow{visible:!!root.selectedApp;label:I18n.tr('Exclude This App');kind:'switch';checked:root.prefs.excludedApps.includes(root.selectedApp);onToggled:value=>{root.prefs.excludedApps=value ? root.prefs.excludedApps.concat([root.selectedApp]):root.prefs.excludedApps.filter(app=>app!==root.selectedApp);root.privacyChanged()}
separator:false}
        }
        SettingsCard {
            Layout.leftMargin:24;Layout.rightMargin:24
            title:I18n.tr('Activity Timeline')
            Item {
                Layout.fillWidth:true;implicitHeight:timelineColumn.implicitHeight
                ColumnLayout{id:timelineColumn;width:parent.width;spacing:0
                    Repeater{model:(root.stats.timeline || []).slice(0,root.sessionLimit);delegate:Item{
                        required property var modelData;Layout.fillWidth:true;implicitHeight:modelData.title ? 64:45
                        RowLayout{anchors.fill:parent;spacing:12
                            Text{Layout.preferredWidth:105;text:I18n.date(new Date(modelData.start*1000),(root.period===0 ? '':'d MMM ')+ShellConfig.timeFormat);font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary}
                            ColumnLayout{Layout.fillWidth:true;spacing:3;Text{Layout.fillWidth:true;textFormat:Text.PlainText;text:modelData.name || root.appName(modelData.app);font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textPrimary;elide:Text.ElideRight}Text{visible:!!modelData.title;Layout.fillWidth:true;textFormat:Text.PlainText;text:modelData.title;font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary;elide:Text.ElideRight}}
                            Text{text:root.duration(modelData.seconds);font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary}
                        }
                    }}
                    Text{visible:!(root.stats.timeline || []).length;text:I18n.tr('Sessions will appear here as you use apps.');font.family:'SF Pro Text';font.pixelSize:12;color:Theme.textSecondary;wrapMode:Text.WordWrap;Layout.fillWidth:true;Layout.topMargin:8;Layout.bottomMargin:8}
                    MoreRow { total: (root.stats.timeline || []).length; limit: root.sessionLimit; onResizeList: count => root.sessionLimit=count }
                    Text{visible:root.stats.timelineLimited || false;text:I18n.tr('Showing the latest 200 sessions. Export to see all events.');font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary;wrapMode:Text.WordWrap;Layout.fillWidth:true}
                }
            }
            SettingsRow{label:I18n.tr('Sessions');value:String(root.stats.sessions || 0);separator:true}
            SettingsRow{label:I18n.tr('Idle Time');value:root.duration(root.stats.idle);separator:false}
        }
        Text{visible:root.stats.legacySeconds>0;Layout.leftMargin:28;Layout.rightMargin:28;Layout.fillWidth:true;text:I18n.tr('Older activity includes daily totals only; it has no session timeline.');font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary;wrapMode:Text.WordWrap}
        SettingsCard {
            Layout.leftMargin:24;Layout.rightMargin:24
            SettingsRow{label:I18n.tr('Activity Options');kind:'button';buttonText:root.preferencesOpen ? I18n.tr('Hide'):I18n.tr('Options…');onActivated:root.preferencesOpen=!root.preferencesOpen;separator:root.preferencesOpen}
            SettingsRow{visible:root.preferencesOpen;label:I18n.tr('Ignore Idle After');kind:'choice';choices:[I18n.tr('1 minute'),I18n.tr('2 minutes'),I18n.tr('5 minutes')];selection:Math.max(0,[60,120,300].indexOf(root.prefs.idleSeconds));onPicked:index=>root.prefs.idleSeconds=[60,120,300][index]}
            SettingsRow{visible:root.preferencesOpen;label:I18n.tr('Keep Activity For');kind:'choice';choices:[I18n.tr('30 days'),I18n.tr('90 days'),I18n.tr('1 year')];selection:Math.max(0,[30,90,365].indexOf(root.prefs.retentionDays));onPicked:index=>{root.prefs.retentionDays=[30,90,365][index];root.privacyChanged()}}
            SettingsRow{visible:root.preferencesOpen;label:I18n.tr('Record Window Titles');description:I18n.tr('Off by default. Disabling removes saved titles.');kind:'switch';checked:root.prefs.recordTitles;onToggled:value=>{root.prefs.recordTitles=value;root.privacyChanged()}}
            Repeater{model:root.preferencesOpen ? root.prefs.excludedApps:[];delegate:SettingsRow{required property string modelData;label:root.appName(modelData);kind:'button';buttonText:I18n.tr('Allow Recording');onActivated:{root.prefs.excludedApps=root.prefs.excludedApps.filter(app=>app!==modelData);root.privacyChanged()}}}
            SettingsRow{visible:root.preferencesOpen;label:I18n.tr('Export Activity');description:I18n.tr('ActivityWatch-compatible JSON for the selected period.');kind:'button';buttonText:I18n.tr('Export…');onActivated:exportFile.open()}
            SettingsRow{visible:root.preferencesOpen;label:I18n.tr('Activity History');kind:'button';buttonText:I18n.tr('Clear History…');onActivated:clearDialog.present();separator:false}
        }
        Text{Layout.leftMargin:28;Layout.rightMargin:28;Layout.fillWidth:true;text:I18n.tr('Stored only on this device. Locked and idle time do not count as app use. No website URLs are collected.');wrapMode:Text.WordWrap;font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary}
        Text{visible:!!root.exportNotice;Layout.leftMargin:28;Layout.rightMargin:28;Layout.fillWidth:true;text:root.exportNotice;wrapMode:Text.WrapAnywhere;font.family:'SF Pro Text';font.pixelSize:11;color:Theme.textSecondary}
        Item{Layout.preferredHeight:16}
    }
}
