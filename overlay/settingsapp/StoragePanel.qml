import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

ColumnLayout {
    id: panel
    spacing: 12
    property var volumes: []
    property int selected: 0
    readonly property var volume: volumes[selected] || {}
    property var disk: SettingsState.data.storage || {}
    property string task: ''
    property string section: ''
    property string category: ''
    property string message: ''
    property string token: ''
    property var items: []
    property var confirm: null
    property int offset: 0
    property int sortIndex: 0
    property bool pendingSummary: false
    property bool filesNext: false // Large Files was asked for before the disk was measured
    property bool cancelled: false
    readonly property bool analyzing: worker.running && task==='scan'
    readonly property bool local: !!volume.path && !volume.remote
    readonly property bool fileMode: section==='files'
    readonly property var sorts: ['size','path','category','date']
    readonly property var filtered: {
        if (fileMode) return items
        const q = search.text.toLowerCase()
        return items.filter(row=>[row.name,row.path,row.kind].join(' ').toLowerCase().includes(q))
    }
    function run(action, fields) {
        if (worker.running) return
        task=action
        message=''
        cancelled=false
        confirm=null
        const args=Object.assign({action,root:volume.path || '/'},fields || {})
        worker.command=['/nix/store/7avy6l58kq4s32i5v4s5mijq5pdypj1s-python3-3.14.7-env/bin/python3',Quickshell.shellPath('settingsapp/storage.py'),JSON.stringify(args)]
        worker.running=true
    }
    function list(action, fields) {
        if (worker.running) return
        items=[]
        token=''
        section=action
        search.clear()
        offset=0
        if (action==='files') loadFiles()
        else run(action,fields)
    }
    function loadFiles() {
        run('files',{category,search:search.text,sort:sorts[sortIndex],offset})
    }
    function choose(index) {
        selected=index
        section=''
        items=[]
        disk=volume.path==='/' ? SettingsState.data.storage || {} : {}
        if (local && worker.running) pendingSummary=true
        else if (local) run('summary')
        else message=I18n.tr('Remote volume excluded')
    }
    function size(row) {
        return typeof row.size==='number' ? SettingsState.bytes(row.size) : row.size || ''
    }
    function accept(result) {
        if (cancelled) return
        if (result.error) {message=I18n.tr(result.error);return}
        if (result.volumes) {
            volumes=result.volumes
            choose(Math.max(0,volumes.findIndex(v=>v.path==='/')))
        } else if (result.disk) {
            disk=result.disk
        } else if (result.progress) {
            disk=Object.assign({},disk,{folders:result.folders,errors:result.errors,count:result.progress,scanned:0})
        } else if (result.done) {
            section=''
            items=[]
            disk=Object.assign({},disk,{scanned:0,folders:[],count:0,allocated:0})
            message=I18n.tr('Completed. Scan again to update sizes.')
        } else if (task==='preview') {
            confirm={action:'trash',path:result.path,size:result.size,token:result.token}
        } else {
            token=result.token || ''
            items=result.items || []
            if (task==='nix' && items.length) confirm={action:'collect',path:items.length+' · Nix Store',size:result.size,token}
            if (result.skipped) message=I18n.tr('Skipped')+' · '+result.skipped
        }
    }
    Component.onCompleted: run('volumes')
    Process {
        id:worker
        stdout: SplitParser { onRead: line => panel.accept(JSON.parse(line)) }
        onExited: code => {
            const files=panel.filesNext && !panel.cancelled && !panel.pendingSummary && code===0 && !!panel.disk.scanned
            panel.filesNext=false
            if (panel.cancelled || panel.pendingSummary) {
                panel.pendingSummary=false
                Qt.callLater(()=>panel.run('summary'))
            } else if (code!==0) panel.message=I18n.tr('Storage analysis failed')
            else if (files) Qt.callLater(()=>panel.list('files'))
        }
    }
    FolderDialog {
        id: folder
        onAccepted: panel.list('cleanup',{project:String(selectedFolder)})
    }
    RowLayout {
        Layout.fillWidth:true
        TahoeCombo {
            Layout.fillWidth:true
            Layout.minimumWidth:80
            enabled:!worker.running
            model:panel.volumes.map(v=>[v.path,v.device===v.fs ? '':v.device,v.fs,v.encrypted ? I18n.tr('Encrypted'):'',
                v.external ? I18n.tr('External'):'',v.remote ? I18n.tr('Remote'):''].filter(Boolean).join(' · '))
            currentIndex:panel.selected
            Accessible.name:I18n.tr('Storage')
            onActivated:i=>panel.choose(i)
        }
        TahoeButton { settingsAction:true;
            enabled:panel.local && (!worker.running || panel.analyzing)
            text:I18n.tr(panel.analyzing ? 'Cancel' : panel.disk.scanned ? 'Rescan':'Calculate Sizes')
            onClicked:{
                if (panel.analyzing) {panel.cancelled=true;worker.running=false}
                else {panel.section='';panel.items=[];panel.run('scan')}
            }
        }
    }
    StorageBreakdown { visible:panel.local; disk:panel.disk }
    Text {
        visible:panel.local && !!panel.disk.count
        Layout.fillWidth:true
        wrapMode:Text.Wrap
        color:Theme.textSecondary
        font.pixelSize:12
        text:[panel.disk.scanned ? new Date(panel.disk.scanned*1000).toLocaleString() : I18n.tr('Calculating…'),
              (panel.disk.count || 0)+' '+I18n.tr('Files'),
              panel.disk.errors || panel.disk.skipped ? I18n.tr('Partial results')+' · '+((panel.disk.errors||0)+(panel.disk.skipped||0)):'',
              panel.disk.allocated>panel.disk.used ? I18n.tr('Shared blocks')+' · '+SettingsState.bytes(panel.disk.allocated-panel.disk.used):''].filter(Boolean).join('  ·  ')
    }
    SettingsCard {
        visible:panel.local
        title:I18n.tr('Manage Storage')
        enabled:!worker.running
        SettingsRow { label:I18n.tr('Large Files'); kind:'navigate'; onActivated:{
            panel.category=''
            if (panel.disk.scanned) panel.list('files')
            else {panel.section='';panel.items=[];panel.run('scan');panel.filesNext=true}
        } }
        SettingsRow { label:I18n.tr('Caches and Logs'); kind:'navigate'; onActivated:panel.list('cleanup') }
        SettingsRow { label:I18n.tr('Project outputs'); kind:'navigate'; onActivated:folder.open() }
        SettingsRow { label:I18n.tr('Applications'); kind:'navigate'; onActivated:panel.list('apps') }
        SettingsRow { label:I18n.tr('Trash'); kind:'navigate'; onActivated:SettingsState.open(['quickintosh-finder','trash:///']) }
        SettingsRow { label:I18n.tr('Nix generations'); kind:'navigate'; onActivated:panel.list('generations') }
    }
    Text {
        Layout.fillWidth:true
        visible:!!text
        text:worker.running && !panel.analyzing ? I18n.tr('Calculating…'):panel.message
        textFormat:Text.PlainText
        wrapMode:Text.Wrap
        color:Theme.textSecondary
    }
    SettingsCard {
        visible:!!panel.section
        title:panel.category && panel.fileMode ? I18n.tr(panel.category) :
            I18n.tr(({files:'Large Files',cleanup:'Review cleanup',apps:'Applications',generations:'Nix generations',nix:'Nix Store'})[panel.section] || '')
        RowLayout {
            Layout.fillWidth:true
            TahoeField {
                id:search
                Layout.fillWidth:true
                placeholderText:I18n.tr('Search')
                Accessible.name:placeholderText
                onTextEdited:if(panel.fileMode)debounce.restart()
                Timer {
                    id:debounce;interval:250
                    onTriggered:if(panel.fileMode){if(worker.running)restart();else{panel.offset=0;panel.loadFiles()}}
                }
            }
            TahoeCombo {
                visible:panel.fileMode
                model:['Size','Location','Category','Date'].map(label=>I18n.tr(label))
                currentIndex:panel.sortIndex
                enabled:!worker.running
                onActivated:i=>{panel.sortIndex=i;panel.offset=0;panel.loadFiles()}
            }
            TahoeButton { settingsAction:true; text:I18n.tr('Close');enabled:!worker.running;onClicked:{panel.section='';panel.confirm=null} }
        }
        TahoeButton { settingsAction:true;
            visible:panel.section==='generations'
            text:I18n.tr('Review unused Nix paths')
            enabled:!worker.running
            onClicked:panel.list('nix')
        }
        ColumnLayout {
            visible:!!panel.confirm
            Layout.fillWidth:true
            Text {
                Layout.fillWidth:true
                textFormat:Text.PlainText
                wrapMode:Text.WrapAnywhere
                color:Theme.textPrimary
                text:panel.confirm ? panel.confirm.path+' · '+panel.size(panel.confirm)+'\n'+I18n.tr(
                    panel.confirm.action==='collect' ? 'Permanently delete reviewed unused paths? Estimated archive size.' :
                    panel.confirm.action==='uninstall' ? 'Remove application and keep user data?' : 'Move to Trash?') : ''
            }
            RowLayout {
                TahoeButton { settingsAction:true; text:I18n.tr('Cancel'); onClicked:panel.confirm=null }
                TahoeButton { settingsAction:true;
                    highlighted:true;text:I18n.tr('Confirm')
                    enabled:!worker.running
                    onClicked:panel.run(panel.confirm.action,Object.assign({},panel.confirm,{confirmed:true}))
                }
            }
        }
        Text { visible:!worker.running && !panel.filtered.length; text:I18n.tr('No results');color:Theme.textSecondary }
        ListView {
            Layout.fillWidth:true
            Layout.preferredHeight:Math.min(300,count*60)
            clip:true
            reuseItems:true
            model:panel.filtered
            ScrollBar.vertical: SettingsScrollBar { sidebar: true }
            delegate:RowLayout {
                id:item
                required property var modelData
                width:ListView.view.width-12
                height:60
                enabled:!worker.running
                ColumnLayout {
                    Layout.fillWidth:true
                    spacing:3
                    Text {
                        Layout.fillWidth:true
                        color:Theme.textPrimary
                        font.pixelSize:13
                        elide:Text.ElideMiddle
                        textFormat:Text.PlainText
                        text:item.modelData.name || item.modelData.path || ''
                        HoverHandler {id:hover}
                        SettingsTip {visible:parent.truncated && hover.hovered;text:parent.text}
                    }
                    Text {
                        Layout.fillWidth:true
                        color:Theme.textSecondary
                        font.pixelSize:11
                        elide:Text.ElideMiddle
                        text:[I18n.tr(item.modelData.category || item.modelData.kind || item.modelData.scope || ''),
                            item.modelData.date,panel.size(item.modelData),item.modelData.shared ? I18n.tr('Shared blocks'):''].filter(Boolean).join(' · ')
                    }
                }
                TahoeButton { settingsAction:true;
                    visible:!!item.modelData.path
                    text:I18n.tr('Finder')
                    onClicked:SettingsState.open(['quickintosh-finder',item.modelData.path])
                }
                TahoeButton { settingsAction:true;
                    visible:panel.fileMode || panel.section==='cleanup' || !!item.modelData.removable
                    text:I18n.tr(item.modelData.removable ? 'Remove':'Trash')
                    onClicked:{
                        const row=item.modelData
                        if(panel.fileMode)panel.run('preview',{path:row.path})
                        else panel.confirm={action:row.removable ? 'uninstall':'clean',token:panel.token,path:row.path || row.name,id:row.id,size:row.size}
                    }
                }
            }
        }
        RowLayout {
            visible:panel.fileMode
            enabled:!worker.running
            TahoeButton { settingsAction:true;text:I18n.tr('‹');Accessible.name:I18n.tr('Previous');enabled:panel.offset>0;onClicked:{panel.offset-=80;panel.loadFiles()}}
            Text {text:panel.items.length ? (panel.offset+1)+' – '+(panel.offset+panel.items.length):'0'; color:Theme.textPrimary}
            TahoeButton { settingsAction:true;text:I18n.tr('›');Accessible.name:I18n.tr('Next');enabled:panel.items.length===80;onClicked:{panel.offset+=80;panel.loadFiles()}}
        }
    }
    SettingsCard {
        visible:!!panel.disk.scanned && !panel.section
        title:I18n.tr('Storage Categories')
        Repeater {
            model:panel.disk.folders || []
            delegate:SettingsRow {
                required property var modelData
                label:I18n.tr(modelData.name)+' · '+SettingsState.bytes(modelData.size)
                kind:'navigate'
                onActivated:{panel.category=modelData.name;panel.list('files')}
            }
        }
    }
}
