pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.services
import qs.components
import qs.settingsapp

FocusScope {
    id: panel
    property bool embedded: true
    property bool consoleMode: false
    property string backdrop: ""
    property var catalog:[]
    property string gameFocus:""
    readonly property var studio:consoleLoader.item
    readonly property alias controls:options
    Binding {
        target:Controllers
        property:"consolePanel"
        when:panel.consoleMode && panel.visible && panel.activeClient
        value:panel
    }
    property bool zoomed:false
    readonly property bool details: !embedded && !overview && !!device && capabilities.some(r=>r.key===section)
    readonly property bool railVisible:!consoleMode && details && width>=Math.max(926,790+145*factor)
    readonly property real railWidth:railVisible ? Math.min(width*.252,Math.max(236,226*factor)):0
    readonly property var photo:consoleMode ? studio?.photo : heroPhoto
    onActiveClientChanged: if(activeClient) {
        ControllerPhotos.reload()
        Qt.callLater(initialFocus)
    }
    component ProductRow:ControllerRow {
        label:"Controller photos"
        description:ControllerPhotos.failed ? "Some photos are unavailable. You can keep using the controls." :
            "Download all product photos for offline use. No device information is sent."
        kind:"button"
        buttonText:ControllerPhotos.busy?"Downloading…":ControllerPhotos.failed?"Retry":"Download"
        available:!ControllerPhotos.busy
        onActivated:ControllerPhotos.install()
    }
    property bool inLibraryTabs:false
    signal cycleLibrary(bool next)
    implicitHeight: header.implicitHeight + content.implicitHeight + 77 +
                    (notification.visible ? notification.implicitHeight+8 : 0) +
                    (keys.visible ? keys.implicitHeight+12 : 0)
    readonly property alias navigator:nav
    readonly property real scrollY:viewport.contentY
    property bool activeClient: visible
    property string section: "overview"
    property bool returnOnBack:false
    property int button: 0
    property string fileAction: ""
    readonly property alias filePicker: picker.item
    onFileActionChanged: if(!fileAction && visible)forceActiveFocus()
    property var typing: null
    readonly property var textEditor:consoleKeys.item
    function renameController() {
        if(!consoleMode || section!=="general" || !controlsEnabled || !device || typing)return
        typing={rename:true,id:device.id,text:device.name,maximumLength:60}
    }
    property string message: ""
    property var trail: []
    property int lastDevice: 0
    property bool capture: false
    readonly property alias profiles:options.profiles
    Connections {
        target:options.profiles
        function onTabChanged() {if(panel.section==="profiles")Qt.callLater(panel.checkSelection)}
        function onHasProfilesChanged() {if(panel.section==="profiles")Qt.callLater(panel.checkSelection)}
    }
    function checkSelection() {
        if(section!=="profiles" || typing || Controllers.method!=="controller" || nav.targets().includes(nav.current))return
        nav.current=null
        initialFocus()
    }
    readonly property alias editor:mapping
    readonly property alias tester:calibration
    readonly property alias assistant:wizard
    readonly property var device: Controllers.pad
    readonly property bool overview: section==="overview" || (!device && !["advanced","pair","gaming"].includes(section))
    readonly property bool controlsEnabled: !Controllers.busy && Controllers.connected && !Controllers.locked && !Controllers.protectedGame
    readonly property real factor: SettingsPreferences.accessibility.textScale
    readonly property string heading: overview ? I18n.tr("Game Controllers") :
        section==="device" ? device?.name || I18n.tr("Game Controllers") :
        section==="setup" ? I18n.tr("Set up controller") :
        section==="gaming" ? "QuickGaming" :
        section==="pair" ? I18n.tr("Connect a controller") :
        I18n.tr(capabilities.find(r=>r.key===section)?.name || "")
    readonly property var icons: ({general:"general",buttons:"keyboard",test:"games",feedback:"sound",
        lighting:"display",motion:"trackpad",profiles:"users",navigation:"desktop",access:"accessibility",routing:"shortcuts",advanced:"activity"})
    readonly property string summary: device ? ["P"+device.player,device.name,device.connection ? I18n.tr(device.connection) : "",
        device.battery>=0 ? device.battery+"%" : ""].filter(Boolean).join("  ·  ") : ""
    readonly property alias diagnostics: diagnosticPage
    readonly property bool canGoBack: !overview || !!typing || !!fileAction
    readonly property bool preferences: section==="general"
    readonly property bool axesAvailable: !capture && !mapping.listening && !mapping.settling &&
        !Controllers.preview && !calibration.measuring && !options.sampling && !studio?.tuning?.measuring &&
        (section!=="setup" || wizard.step<2 || wizard.step>4)
    Binding {
        target:Controllers
        property:"panelAxes"
        when:panel.visible && panel.activeClient && Controllers.controlPage
        value:panel.axesAvailable
    }
    Binding {
        target:Controllers
        property:"listeningForInput"
        when:panel.visible && panel.activeClient && Controllers.controlPage
        value:panel.capture || mapping.listening || mapping.settling
    }
    readonly property var capabilities: [
        {key:"general",name:"General",visible:true},
        {key:"buttons",name:"Buttons",visible:true},
        {key:"test",name:device?.mapped===false?"Axis calibration":"Sticks and triggers",visible:device?.axes?.length>0 || device?.standard===false && device?.rawAxes>0},
        {key:"feedback",name:"Vibration and feedback",visible:Controllers.supportsFeedback(device)},
        {key:"lighting",name:"Lighting",visible:!!(device?.led || device?.playerLed) && !device?.conflict},
        {key:"motion",name:"Motion and touchpad",visible:!!(device?.gyro || device?.accelerometer || device?.touchpads>0)},
        {key:"profiles",name:"Profiles",visible:true},
        {key:"navigation",name:"Navigation",visible:true},
        {key:"access",name:"Accessibility",visible:true},
        {key:"routing",name:"Input and Steam Input",visible:panel.consoleMode && !!device},
        {key:"advanced",name:"Diagnostics",visible:true}
    ].filter(row=>row.visible)
    signal navigate(string id)
    signal closeRequested()
    signal libraryRequested()
    signal exitRequested()
    signal artworkCleared()
    onSectionChanged: {
        capture=false
        typing=null
        fileAction=""
        nav.current=null
        nav.engaged=false
        viewport.contentY=0
        studio?.enterPage()
        if(section==="setup") wizard.restart()
        if(section==="buttons")selectAvailable()
        Qt.callLater(initialFocus)
    }
    function selectAvailable() {
        const list=device?.buttons
        if(list?.length && !list.includes(button))button=list[0]
    }
    function initialFocus() {
        if(consoleMode && !studio)return
        if(!visible || !activeClient || studio?.ownsPage || (!consoleMode && (Controllers.method!=="controller" || !Controllers.pad)) || typing || nav.current || Controllers.preview) return
        const first=section==="setup" && wizard.step===0 ? wizard.nextAction : nav.targets()[0]
        if(first)nav.select(first)
    }
    Component.onCompleted: Qt.callLater(initialFocus)
    function restoreFocus() {
        forceActiveFocus()
        if(!studio?.ownsPage && (consoleMode || Controllers.method==="controller") && !nav.select(nav.current)) Qt.callLater(initialFocus)
    }
    function open(name) {
        if(section===name) return
        trail=trail.concat([{name:section,focus:nav.current,y:viewport.contentY}])
        section=name
    }
    function back() {
        if(fileAction) {picker.item?.navigate(1);return}
        if(typing) {typing=null;return}
        if(section==="setup" && wizard.submitting && !Controllers.preview) return
        if(mapping.listening) {mapping.stopListening();return}
        if(capture) {capture=false;return}
        if(studio?.trial){studio.trial.navigate(1);return}
        if(Controllers.preview) {Controllers.send({type:"confirm",id:Controllers.preview,save:false});return}
        if(section==="profiles" && !consoleMode && options.importPreview){options.cancelFiles();return}
        if(studio?.dismiss())return
        if(trail.length) {
            const saved=trail[trail.length-1]
            trail=trail.slice(0,-1)
            section=saved.name
            Qt.callLater(()=>{
                viewport.contentY=Math.max(0,Math.min(saved.y,viewport.contentHeight-viewport.height))
                if(saved.focus && (consoleMode || Controllers.method==="controller") && nav.targets().includes(saved.focus)) nav.select(saved.focus)
            })
        } else if (!overview && !returnOnBack) section="overview"
        else closeRequested()
    }
    function editButton(code) {
        const assign=section==="buttons" && device?.mapped===false && mapping.canEdit
        button=code
        open("buttons")
        if(assign)mapping.mapInput("b"+code)
    }
    function select(id) {
        Controllers.selected=id
        lastDevice=id
        open("device")
    }
    function fail(text) { message=text; clearMessage.restart() }
    function showKeys(field) { typing=field;Qt.callLater(()=>nav.reveal(field)) }
    function padAction(code) {
        if(fileAction) {picker.item?.navigate(code);return}
        if(typing) {if(consoleMode)consoleKeys.item?.navigate(code);else keys.item?.navigate(code);return}
        if(studio?.trial){studio.trial.navigate(code);return}
        if(!studio?.ownsPage && panelCursor.handle(code))return
        if(Controllers.preview) {
            if(code===0 || code===1) Controllers.send({type:"confirm",id:Controllers.preview,save:code===0})
            return
        }
        if(capture) {if(code===1) capture=false;return}
        if(studio?.handle(code))return
        if(section==="test" && calibration.step>=0 && Controllers.method==="controller") {
            if(code===6 && calibration.canAdvance && calibration.step<3) calibration.next()
            else if(calibration.step>0 && code===1) calibration.cancel()
            else if(calibration.step>0 && (code===0 || (code>=11 && code<=14))) nav.navigate(code)
            return
        }
        if(section==="setup" && wizard.testingButtons && Controllers.method==="controller") {
            if(code===6) wizard.advance()
            return
        }
        if(code===1) {if(nav.adjusting) nav.adjusting=false;else back();return}
        if(code===5 && !embedded && !["setup","buttons"].includes(section)) {
            Controllers.open("overlay")
            return
        }
        if(code===6 && device) {
            if(section==="setup") wizard.advance()
            else open("device")
            return
        }
        if(code===9 || code===10) {
            if((overview || section==="gaming") && inLibraryTabs) {cycleLibrary(code===10);return}
            if(section==="gaming")return
            if(section==="setup") {if(code===9) wizard.previous();else wizard.advance();return}
            if(!device) return
            const index=capabilities.findIndex(r=>r.key===section)
            if(index<0) open(capabilities[0].key)
            else section=capabilities[(index+capabilities.length+(code===10?1:-1))%capabilities.length].key
            return
        }
        if(code===3 && device && !device.conflict && section!=="setup") {open("setup");return}
        nav.navigate(code)
    }
    TapHandler { onTapped:{Controllers.method="pointer";nav.engaged=false} }
    Keys.onEscapePressed: back()
    Keys.onPressed: event=>{
        Controllers.method="keyboard"
        if(fileAction || typing)return
        if(nav.current instanceof TextInput || nav.current instanceof TextEdit) {
            if(!consoleMode || ![Qt.Key_Up,Qt.Key_Down].includes(event.key))return
        }
        let action=[Qt.Key_Return,Qt.Key_Escape].indexOf(event.key)
        if(event.key===Qt.Key_Down) action=12
        if(event.key===Qt.Key_Up) action=11
        if(event.key===Qt.Key_Left) action=13
        if(event.key===Qt.Key_Right) action=14
        if(consoleMode) {
            if(event.key===Qt.Key_Enter) action=0
            if(event.key===Qt.Key_F) action=2
            if(event.key===Qt.Key_S) action=3
            if(event.key===Qt.Key_Menu) action=6
            if(event.key===Qt.Key_Q) action=9
            if(event.key===Qt.Key_E) action=10
        }
        if(consoleMode && event.key===Qt.Key_Space)action=0
        if(action>=0) {
            if(!consoleMode || !event.isAutoRepeat || action>=11) padAction(action)
            event.accepted=true
        }
    }
    onCaptureChanged: if(capture) captureTimeout.restart();else captureTimeout.stop()
    Timer { id:captureTimeout;interval:10000;onTriggered:panel.capture=false }
    Timer { id:clearMessage; interval:4600; onTriggered:panel.message="" }
    Connections {
        target: Controllers
        enabled: panel.visible && panel.activeClient
        function onScroll(value) {
            if(panel.studio?.ownsPage || !panel.axesAvailable || panel.fileAction || panel.typing || Controllers.route!=="test")return
            viewport.contentY=Math.max(0,Math.min(viewport.contentHeight-viewport.height,viewport.contentY+value*42))
        }
        function onRawMove(code) {
            if(!panel.capture && !mapping.listening && !mapping.settling) panel.padAction(code)
        }
        function onRawButton(code,down) {
            if(!down && (code===0 || code===1 || code===2))panel.studio?.tuning?.stopTest(code)
            if(down && panel.capture && panel.section==="buttons") {
                panel.button=code
                panel.capture=false
            }
        }
        function onReturnRequested() {
            if(panel.section==="setup" && wizard.testingButtons) wizard.stopTest()
            else if(panel.capture)panel.capture=false
            else panel.back()
        }
        function onFailure() {
            const reasons={assignment:"Players changed. Choose again.",removed:"Controller disconnected",storage:"The profile file could not be read.",
                           inactive:"Another panel is using the controller.",limited:"Please wait before testing again.",
                           unsupported:"This controller does not support this action."}
            panel.fail(I18n.tr(reasons[Controllers.lastFailure] || "Action unavailable"))
        }
        function onDevicesChanged() {
            // Finish the repeater update before choosing a replacement for a
            // removed focused item. Never move selection on a battery update.
            if(panel.section==="buttons")panel.selectAvailable()
            Qt.callLater(panel.initialFocus)
        }
        function onDeviceIdChanged() {
            if(panel.lastDevice && Controllers.deviceId!==panel.lastDevice && !["advanced","pair","gaming"].includes(panel.section)) {
                panel.trail=[]
                panel.section="overview"
                panel.lastDevice=0
            }
        }
    }
    SpatialFocus {
        id: nav
        scope: content
        outline: panel.consoleMode ? "white":Theme.accent
        duration: ShellMotion.duration(120)
        enabled: panel.visible && panel.activeClient && !panel.fileAction && !panel.studio?.ownsPage
        onTextRequested: field=>panel.showKeys(field)
        onReturned: panel.back()
    }
    ControllerCursor {
        id:panelCursor
        navigator:nav
        active:nav.enabled && Controllers.route==="test" && panel.axesAvailable && !panel.typing
    }
    component Tool: Button {
        id: tool
        required property string symbol
        implicitWidth:36
        implicitHeight:36
        hoverEnabled:true
        Accessible.name:text
        ToolTip.visible:hovered
        ToolTip.delay:450
        ToolTip.text:text
        background:Rectangle {
            radius:height/2
            color:Qt.alpha(Theme.textPrimary,tool.down ? .2 : tool.hovered ? .15 : .085)
            border.width:tool.visualFocus ? 2:1
            border.color:tool.visualFocus ? Theme.accent : Theme.separator
            Behavior on color {ColorAnimation {duration:ShellMotion.duration(120)}}
        }
        contentItem:Image {
            source:Quickshell.shellDir+"/assets/icons/"+tool.symbol+".svg"
            sourceSize:Qt.size(48,48)
            fillMode:Image.PreserveAspectFit
            layer.enabled:true
            layer.effect:MultiEffect {colorization:1;colorizationColor:Theme.textPrimary}
        }
    }
    Loader {
        id:railLoader
        readonly property var host:panel
        active:panel.railVisible
        width:panel.railWidth
        height:parent.height
        sourceComponent:PadSidebar {panel:railLoader.host}
    }
    Loader {
        id:consoleLoader
        anchors.fill:parent
        active:panel.consoleMode
        sourceComponent:GamePads {host:panel}
    }
    ColumnLayout {
        anchors.fill: parent
        visible:!panel.studio?.ownsPage || !!panel.typing
        anchors.leftMargin:panel.consoleMode ? panel.width*(panel.studio?.split ? .45:.065) : panel.railWidth
        anchors.rightMargin:panel.consoleMode ? panel.width*.048 : 0
        anchors.topMargin:panel.consoleMode ? panel.height*.145 : 0
        anchors.bottomMargin:panel.consoleMode ? panel.height*.113 : 0
        spacing: 8
        RowLayout {
            id:header
            visible:!panel.embedded && !panel.consoleMode
            Layout.fillWidth:true
            Layout.leftMargin:panel.railVisible ? 14:24
            Layout.rightMargin:24
            Layout.topMargin:17
            Layout.bottomMargin:4
            spacing:12
            Tool {
                visible:!panel.overview
                symbol:"chevron-left-bold"
                padding:6
                text:I18n.tr("Back")
                onClicked:panel.back()
            }
            GameBrand {
                visible: panel.overview
                wordmark: false
                size: Math.round(30 * panel.factor)
            }
            ColumnLayout {
                Layout.fillWidth:true
                spacing:2
                Text {
                    Layout.fillWidth:true
                    font.family:"SF Pro Display"
                    font.pixelSize:Math.round(23*panel.factor)
                    font.weight:Font.DemiBold
                    color: Theme.textPrimary
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text:panel.heading
                }
                Text {
                    visible:!!panel.device && !panel.overview && !["device","pair","gaming"].includes(panel.section)
                    Layout.fillWidth:true
                    color:Theme.textSecondary
                    font.family:"SF Pro Text"
                    font.pixelSize:Math.round(13*panel.factor)
                    textFormat:Text.PlainText
                    elide:Text.ElideRight
                    text:panel.railVisible ? "P"+panel.device?.player+"  ·  "+(panel.device?.name || "") : panel.summary
                }
            }
            Tool {
                symbol:"x"
                padding:6
                text:I18n.tr("Close")
                onClicked:panel.closeRequested()
            }
        }
        Rectangle {
            id:notification
            Layout.fillWidth:true
            Layout.leftMargin:24;Layout.rightMargin:24
            visible: !panel.consoleMode && (!!Controllers.preview || !!panel.message || Controllers.busy || !Controllers.storageReady)
            radius: 12
            color: Qt.alpha(Theme.accent,.15)
            implicitHeight: notice.implicitHeight+20
            RowLayout {
                id: notice
                anchors.verticalCenter:parent.verticalCenter
                width:parent.width-26
                x:13
                Text {
                    Layout.fillWidth:true
                    color:Theme.textPrimary
                    font.family:"SF Pro Text";font.pixelSize:Math.round(13*panel.factor)
                    wrapMode:Text.WordWrap
                    text: Controllers.preview ? (Controllers.status.originalButtons ?
                        I18n.tr("Use your previous buttons to confirm or go back.")+" " : "")+
                        I18n.tr("Keep changes? Automatic reset after 15 seconds.") :
                        Controllers.busy ? I18n.tr("Another panel is using the controller.") :
                        !Controllers.storageReady ? I18n.tr("The profile file could not be read.") : panel.message
                }
                TahoeButton { visible:!!Controllers.preview; text:I18n.tr("Cancel"); onClicked:panel.padAction(1) }
                TahoeButton { visible:!!Controllers.preview; highlighted:true; text:I18n.tr("Save"); onClicked:panel.padAction(0) }
            }
        }
        Flickable {
            id: viewport
            Layout.fillWidth:true
            Layout.fillHeight:true
            contentWidth:width
            contentHeight:content.y+content.implicitHeight+(panel.consoleMode ? 8:24)
            clip:true
            Layout.bottomMargin:panel.embedded || panel.consoleMode ? 0:14
            boundsBehavior:Flickable.StopAtBounds
            ScrollBar.vertical: SettingsScrollBar{}
            ColumnLayout {
                id: content
                // A page can be selected before its first layout has a size.
                // Revisit focus after layout without polling or moving a valid selection.
                onImplicitHeightChanged: if(!nav.current && panel.visible)Qt.callLater(panel.initialFocus)
                onWidthChanged: if(!nav.current && panel.visible)Qt.callLater(panel.initialFocus)
                x:24
                y:panel.consoleMode ? Math.max(8,(viewport.height-implicitHeight)/2) : 8
                spacing:panel.consoleMode ? 12 : panel.embedded ? 16 : 18
                width: Math.max(120,viewport.width-48)
                enabled: !Controllers.preview && !panel.typing
                ControllerCard {
                    visible: panel.overview && !Controllers.devices.length
                    ColumnLayout {
                        Layout.fillWidth:true
                        spacing:12
                        Item { Layout.preferredHeight:6 }
                        PadView {
                            Layout.alignment:Qt.AlignHCenter
                            Layout.preferredWidth:Math.min(230,content.width-46)
                            Layout.preferredHeight:112
                            device:null;live:false;family:"PlayStation"
                        }
                        Text {
                            Layout.fillWidth:true
                            horizontalAlignment:Text.AlignHCenter
                            color:Theme.textPrimary
                            font.family:"SF Pro Text";font.pixelSize:Math.round(16*panel.factor);font.weight:Font.DemiBold
                            text:I18n.tr(!Controllers.connected && !slow.gone?"Connecting…":!Controllers.connected || Controllers.status.ready===false?"Controller service unavailable":
                                Controllers.status.permissions>0?"Controller access denied":"No controllers connected")
                        }
                        Text {
                            visible:Controllers.connected && Controllers.status.ready!==false
                            Layout.fillWidth:true
                            Layout.leftMargin:12;Layout.rightMargin:12
                            horizontalAlignment:Text.AlignHCenter
                            wrapMode:Text.WordWrap
                            color:Theme.textSecondary
                            font.family:"SF Pro Text";font.pixelSize:Math.round(13*panel.factor)
                            text:I18n.tr(Controllers.status.permissions>0?"Check device permissions in Diagnostics.":
                                 "Connect a USB cable or put your controller in pairing mode and open Bluetooth.")
                        }
                        RowLayout {
                            Layout.alignment:Qt.AlignHCenter
                            spacing:12
                            Timer {id:slow;property bool gone:false;readonly property bool there:Controllers.connected;onThereChanged:if(there)gone=false;interval:6000;running:panel.visible && !Controllers.connected;onTriggered:gone=true}
                            TahoeButton {settingsAction:panel.embedded;text:I18n.tr("Connection help");onClicked:panel.open("pair")}
                            TahoeButton {settingsAction:panel.embedded;text:I18n.tr("Open Bluetooth");highlighted:true;onClicked:panel.navigate("bluetooth")}
                        }
                        Item { Layout.preferredHeight:6 }
                    }
                }
                ControllerCard {
                    visible:panel.section==="pair"
                    title:I18n.tr("Connection help")
                    ProductRow {visible:panel.embedded && !ControllerPhotos.complete}
                    ControllerRow {label:"USB";description:"Use a cable that carries data. Connect it directly to this computer."}
                    ControllerRow {label:"Bluetooth";description:"Put the controller in pairing mode, then choose its name in Bluetooth.";kind:"button";buttonText:"Open Bluetooth";onActivated:panel.navigate("bluetooth")}
                    ControllerRow {label:"Wireless receiver";description:"Connect the receiver, then press the pairing buttons on the receiver and controller."}
                    ControllerRow {
                        readonly property var modes:["separate","together","external"]
                        label:"Joy-Con controllers"
                        kind:"choice"
                        choices:["Separate","Pair with SDL","External service"]
                        selection:Math.max(0,modes.indexOf(Controllers.status.joycons))
                        description:Controllers.status.activeJoycons!==Controllers.status.joycons ?
                            "The new setting takes effect the next time Quickintosh starts." :
                            "Choose an external service if joycond or InputPlumber already pairs the controllers."
                        available:panel.controlsEnabled && Controllers.storageReady && !!Controllers.status.joycons
                        onPicked:i=>Controllers.send({type:"joycons",mode:modes[i]})
                    }
                    ControllerRow {label:"Diagnostics";kind:"navigate";routeIcon:"../settings-png/activity.png";onActivated:panel.open("advanced")}
                }
                ControllerCard {
                    visible: panel.overview && Controllers.devices.length>0
                    title: I18n.tr("Connected controllers")
                    Repeater {
                        model: Controllers.playerRows
                        delegate: RowLayout {
                            id: row
                            required property int padId
                            readonly property var dataSource:Controllers.devices.find(d=>d.id===padId) || ({})
                            Layout.fillWidth:true
                            Layout.minimumHeight:64
                            spacing:12
                            PadView {
                                Layout.preferredWidth:76
                                Layout.preferredHeight:48
                                device:row.dataSource
                                live:false
                            }
                            ColumnLayout {
                                Layout.fillWidth:true
                                spacing:4
                                Text {
                                    Layout.fillWidth:true
                                    textFormat:Text.PlainText
                                    text:row.dataSource.name
                                    elide:Text.ElideRight
                                    font.family:"SF Pro Text";font.pixelSize:Math.round(13*panel.factor);font.weight:Font.DemiBold
                                    color:Theme.textPrimary
                                }
                                Text {
                                    Layout.fillWidth:true
                                    textFormat:Text.PlainText
                                    text:["P"+row.dataSource.player,row.dataSource.connection ? I18n.tr(row.dataSource.connection) : "",row.dataSource.battery>=0?row.dataSource.battery+"%":"",Controllers.named(row.dataSource.profile)].filter(Boolean).join("  ·  ")
                                    elide:Text.ElideRight
                                    font.family:"SF Pro Text";font.pixelSize:Math.round(12*panel.factor);color:Theme.textSecondary
                                }
                            }
                            TahoeButton {
                                visible:row.dataSource.mapped===false && !row.dataSource.conflict
                                highlighted:true
                                text:I18n.tr("Set up")
                                onClicked:{panel.select(row.padId);panel.open("setup")}
                            }
                            TahoeButton {
                                property int controllerId:row.padId
                                text:I18n.tr("Configure")
                                Accessible.name:I18n.tr("Configure")+" · "+row.dataSource.name+" · P"+row.dataSource.player
                                onClicked:panel.select(row.padId)
                            }
                        }
                    }
                }
                ControllerCard {
                    visible: panel.overview
                    title: panel.embedded ? I18n.tr("Navigation") : "QuickGaming"
                    ControllerRow { visible:!panel.embedded; label:"Continue Playing"; kind:"button"; buttonText:"Open"; onActivated:panel.libraryRequested() }
                    ControllerRow {
                        label:"Navigate Quickintosh with a controller"
                        kind:"switch"
                        checked:SettingsPreferences.accessibility.controllerNavigation
                        onToggled: value=>SettingsPreferences.accessibility.controllerNavigation=value
                    }
                    ControllerRow {
                        visible:!panel.embedded
                        label:"QuickGaming"
                        description:"Artwork, previews, notifications and display"
                        routeIcon:"../settings-png/games.png"
                        kind:"navigate"
                        onActivated:panel.open("gaming")
                    }
                }
                Loader {
                    active:panel.section==="gaming"
                    visible:active
                    Layout.fillWidth:true
                    sourceComponent:GamePreferences {
                        canExit: !panel.embedded && GameMode.quickGaming
                        onLeave:panel.exitRequested()
                        onRefreshed:panel.artworkCleared()
                        Component.onCompleted:Qt.callLater(panel.initialFocus)
                    }
                }
                ControllerCard {
                    visible:panel.overview
                    ProductRow {visible:!panel.embedded && !ControllerPhotos.complete}
                    ControllerRow { visible:Controllers.devices.length>0;label:"Connect a controller";routeIcon:"../settings-png/bluetooth.png";kind:"navigate";onActivated:panel.open("pair") }
                    ControllerRow { label:"Diagnostics";routeIcon:"../settings-png/activity.png";kind:"navigate";onActivated:panel.open("advanced") }
                }
                ColumnLayout {
                    visible: !panel.consoleMode && !panel.overview && ["device","buttons","general","feedback","motion","lighting"].includes(panel.section)
                    Layout.fillWidth:true
                    spacing:7
                    PadView {
                        id:heroPhoto
                        Layout.fillWidth:true
                        annotations:panel.section==="buttons" || panel.section==="device"
                        Layout.preferredHeight:panel.embedded ? Math.min(278,content.width*.54) :
                            Math.max(178,Math.min(panel.railVisible ? 425:302,content.width*.415,panel.height*(panel.section==="buttons" ? .427:.36)))
                        Layout.bottomMargin:panel.railVisible && panel.section==="buttons" ? -17:0
                        selected:panel.section==="buttons"?panel.button:-1
                        onPicked: code=>panel.editButton(code)
                        onTune:group=>{panel.open("test");calibration.choose(group)}
                        onTouchRequested:panel.open("motion")
                    }
                    Text {
                        visible:panel.embedded || panel.section==="device"
                        Layout.fillWidth:true
                        textFormat:Text.PlainText
                        horizontalAlignment:Text.AlignHCenter
                        font.family:"SF Pro Text"
                        font.pixelSize:Math.round(13*panel.factor)
                        color:Theme.textSecondary
                        text: ["P"+(panel.device?.player || 1),I18n.tr(panel.device?.family || "Generic"),I18n.tr(panel.device?.connection),
                               panel.device?.battery>=0?panel.device.battery+"%":"",Controllers.named(panel.device?.profile)].filter(Boolean).join("  ·  ")
                        elide:Text.ElideRight
                    }
                }
                ControllerCard {
                    visible: !panel.overview && panel.section==="device"
                    ControllerRow {
                        visible:!panel.consoleMode && !panel.device?.conflict
                        label:"Set up controller";routeIcon:"../settings-png/shortcuts.png";kind:"navigate";onActivated:panel.open("setup")
                        description:panel.device?.mapped===false?"Assign buttons for Quickintosh navigation.":""
                    }
                    Repeater {
                        model: panel.capabilities.length
                        delegate: ControllerRow {
                            required property int index
                            readonly property var entry: panel.capabilities[index] || ({name:"",key:"general"})
                            label:entry.name
                            value:panel.consoleMode && (entry.key==="buttons" || entry.key==="profiles") ? Controllers.named(panel.device?.profile) : ""
                            routeIcon:"../settings-png/"+panel.icons[entry.key]+".png"
                            kind:"navigate"
                            onActivated:panel.open(entry.key)
                        }
                    }
                }
                ControllerCard {
                    visible: !panel.overview && panel.section==="general"
                    enabled: panel.controlsEnabled
                    ProductRow {visible:!ControllerPhotos.source(heroPhoto.artwork)}
                    ControllerRow {
                        label:"Name";kind:panel.consoleMode?"navigate":"field"
                        maximumLength:60;value:panel.device?.name || ""
                        onActivated:panel.renameController()
                        onEdited:text=>Controllers.device({alias:text})
                    }
                    ControllerRow { label:"Player number";kind:"choice";choices:Array.from({length:Math.max(4,Controllers.devices.length)},(_,i)=>"P"+(i+1));selection:(panel.device?.player || 1)-1;onPicked:i=>panel.studio ? panel.studio.assignTo(panel.device,i+1):Controllers.device({player:i+1}) }
                    ControllerRow { label:"Connection";value:I18n.tr(panel.device?.connection || "Unknown") }
                    ControllerRow { label:"Battery";value:panel.device?.battery>=0?panel.device.battery+"%":I18n.tr("Unavailable") }
                    ControllerRow { label:"Controller layout";kind:"choice";choices:Controllers.layouts.map(row=>row[1]);selection:Controllers.layoutIndex(panel.device);onPicked:i=>Controllers.device({layout:Controllers.layouts[i][0]}) }
                    ControllerRow {
                        visible:panel.consoleMode && !!panel.studio?.canTest
                        label:"Identify controller";kind:"button";buttonText:""
                        onActivated:panel.studio?.test(panel.device)
                    }
                    ControllerRow {
                        visible:panel.consoleMode && !panel.device?.conflict
                        label:"Setup assistant";kind:"navigate"
                        onActivated:panel.open("setup")
                    }
                    ControllerRow {
                        visible:panel.consoleMode && !!panel.studio?.paired
                        available:!!panel.studio?.paired && !BluetoothState.isBusy(panel.studio.paired)
                        label:"Disconnect";kind:"button";buttonText:"";onActivated:panel.studio?.disconnect()
                    }
                    ControllerRow { visible:!panel.consoleMode;label:"Profiles";kind:"navigate";value:Controllers.named(panel.device?.profile);onActivated:panel.open("profiles") }
                }
                ControllerButtons {
                    id:mapping
                    Layout.fillWidth:true
                    visible: !panel.overview && panel.section==="buttons"
                    enabled: panel.controlsEnabled
                    selected:panel.button
                    compactReset:!panel.embedded && panel.height<842
                    capturing:panel.capture
                    onSelect: code=>panel.button=code
                    onCapture: panel.capture=!panel.capture
                }
                Calibration {
                    id:calibration
                    Layout.fillWidth:true
                    visible: !panel.overview && panel.section==="test"
                    enabled: panel.controlsEnabled
                    ink: panel.consoleMode ? "white" : Theme.textPrimary
                    wash: panel.consoleMode ? "#25ffffff" : Qt.alpha(Theme.textPrimary,.10)
                    labels: Controllers.labels
                    onSave: fields=>Controllers.configure(fields)
                    onEditButton: code=>panel.editButton(code)
                    onEditTouch:panel.open("motion")
                }
                ControllerDiagnostics {
                    id:diagnosticPage
                    active:["advanced","routing"].includes(panel.section) && panel.visible && panel.activeClient && !panel.fileAction && !panel.typing
                    visible:panel.section==="advanced"
                    available:panel.activeClient && panel.controlsEnabled && Controllers.remote==="test"
                    onReport:{options.report()}
                }
                ControllerOptions {
                    id:options
                    bindingCatalog:mapping.semantic
                    onSelectFile: operation=>panel.fileAction=operation
                    Layout.fillWidth:true
                    visible: !panel.overview && ["feedback","lighting","motion","navigation","access","profiles"].includes(panel.section)
                    enabled: panel.controlsEnabled
                    section: panel.section
                    onNotice: text=>panel.fail(text)
                }
                ControllerWizard {
                    id: wizard
                    Layout.fillWidth:true
                    visible: !panel.overview && panel.section==="setup"
                    enabled: panel.controlsEnabled
                    onFinished: {
                        if(panel.consoleMode)wizard.restart()
                        panel.back()
                    }
                    onStepped: {nav.current=null;nav.engaged=false;viewport.contentY=0;Qt.callLater(panel.initialFocus)}
                }
            }
        }
        Loader {
            id: keys
            active: !panel.consoleMode && !!panel.typing && panel.visible
            visible: active
            Layout.fillWidth:true
            Layout.leftMargin:16
            Layout.rightMargin:16
            Layout.bottomMargin:12
            sourceComponent: GameKeys {
                keyHeight: Math.max(22,Math.min(42,panel.height*.052))
                field: panel.typing
                onDone: { panel.typing=null; nav.current?.forceActiveFocus() }
            }
        }
    }
    Loader {
        id:consoleKeys
        anchors.fill:parent
        z:465
        active:panel.consoleMode && !!panel.typing && panel.visible
        visible:active
        focus:active
        sourceComponent:GameTextEntry {
            inset:true
            scene:panel.backdrop
            context:I18n.tr("Controllers")
            title:panel.typing?.rename ? I18n.tr("Controller name") : panel.typing?.Accessible.name || panel.heading
            nameForm:!!panel.typing?.rename
            fieldIcon:nameForm?"edit":"search"
            acceptLabel:I18n.tr("Save")
            placeholder:panel.typing?.rename ? panel.device?.original || "" : ""
            initial:panel.typing?.text || ""
            limit:panel.typing?.maximumLength || 60
            allowEmpty:true
            onCanceled:{panel.typing=null;panel.restoreFocus()}
            onAccepted:value=>{
                const target=panel.typing
                panel.typing=null
                if(target?.rename) {
                    if(panel.activeClient && panel.controlsEnabled && target.id===panel.device?.id &&
                        panel.section==="general" && !Controllers.preview && target.text!==value)
                        Controllers.device({alias:value})
                } else if(target && target.text!==value) {
                    target.clear()
                    target.insert(0,value)
                    target.editingFinished()
                }
                panel.restoreFocus()
            }
        }
    }
    Loader {
        anchors.fill:parent
        z:450
        active:!!panel.studio?.dialog
        visible:active
        focus:active
        sourceComponent:GameSheet {
            readonly property var model:panel.studio?.dialog
            title:model?.title || ""
            description:model?.description || ""
            heading:panel.heading
            symbol:model?.icon || "sliders"
            rows:model?.rows || []
            breadcrumb:I18n.tr("Controllers")
            statusText:panel.studio?.player || ""
            columnFraction:.478
            rowHeight:54
            centered:!!model?.decision
            dismissOnBackground:!centered
            decisionAspect:model?.photos?.length===2?.342:.5
            decisionWidth:model?.photos?.length===2?.61:.44
            accept:centered ? selected?.label || "":""
            inheritBackground:true
            full:true
            visualFraction:model?.binding?.132:.29
            feature:model?.binding?buttonMark:model?.photos?.length?portraits:null
            Component {
                id:portraits
                Row {
                    id:pictures
                    spacing:panel.studio?.unit*22 || 18
                    Repeater {
                        model:panel.studio?.dialog?.photos || []
                        delegate:Image {
                            required property string modelData
                            width:(pictures.width-((panel.studio?.dialog?.photos?.length || 1)-1)*pictures.spacing)/(panel.studio?.dialog?.photos?.length || 1)
                            height:pictures.height
                            source:ControllerPhotos.source(modelData)
                            sourceSize.width:540
                            fillMode:Image.PreserveAspectFit
                            asynchronous:true
                        }
                    }
                }
            }
            Component {
                id:buttonMark
                GamePadGlyph {
                    device:panel.device;code:panel.button;unit:panel.studio?.unit || 1
                    prefix:{
                        if(!panel.studio?.dialog?.pair)return mapping.prefix
                        const i=panel.studio.modal?.index ?? -1
                        return (mapping.gesture==="layer"?mapping.freeModifiers[i-1]:mapping.otherButtons[i]) ?? -1
                    }
                }
            }
            artwork:!model?.binding && panel.device ? ControllerPhotos.source(panel.photo?.artwork || "") : ""
            onDismissed:panel.studio?.dismiss()
            onChoose:(key,delta)=>panel.studio?.commit(key,delta)
            Component.onCompleted: {
                index=selectable(model?.index || 0)
                panel.studio.modal=this
            }
        }
    }
    Loader {
        id: picker
        z: 500
        anchors.fill: parent
        active: panel.visible && !!panel.fileAction
        visible: active
        focus: active
        sourceComponent: ControllerFilePicker {
            consoleMode:panel.consoleMode
            backdrop:panel.backdrop
            kind: panel.fileAction==="import" ? "file" : "save"
            title: I18n.tr(panel.fileAction==="report" ? "Export diagnostics" : panel.fileAction==="export" ? "Export profile" : "Import profile")
            filters: ["*.json"]
            suggested: panel.fileAction==="report" ? "Quickintosh.json" : "Gamepad.json"
            onCanceled: panel.fileAction=""
            onAccepted: path=>{
                options.selectedFile(panel.fileAction,path,replaceExisting)
                panel.fileAction=""
            }
        }
    }
}
