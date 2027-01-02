import qs.startup as Startup
import QtQuick.Window
import qs.services as RenderPolicy
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs.components
import qs.components.glass
import qs.services
import qs.ui.topbar.statusarea
import "AiText.js" as AiText

Scope {
    id: root

    property bool opened: false
    signal closing()
    property string pendingDraft: ""
    property bool startVoice: false

    AiSession { id: savedSession }

    Presence {
        id: presence
        wanted: root.opened
        exitDuration: ShellMotion.fade()
    }
    FocusedScreen { id: panelScreen; held: presence.present }

    Loader {
        active: presence.present
        sourceComponent: Component {
            PanelWindow {
    Binding on visible { when: Startup.Gate.pending; value: false }

                id: win
                screen: panelScreen.screen
                onClosed: if (root.opened) root.closing()
                mask: Region {x:0;y:32;width:win.width;height:root.opened ? Math.max(0,win.height-32):0}

                anchors.top:    true
                anchors.right:  true
                anchors.bottom: true
                anchors.left:   true

                WlrLayershell.namespace:     "quickshell:ai"
                WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
                WlrLayershell.layer:         WlrLayer.Overlay

                color:         "transparent"
                exclusiveZone: -1

                readonly property var pendingItem: conversation.tools.current
                // Its buttons go, the keyboard would stay with them.
                onPendingItemChanged: if (!pendingItem && (rejectButton.activeFocus || approveButton.activeFocus)) inputArea.forceActiveFocus()

                property real showProgress: 0
                Behavior on showProgress {
                    NumberAnimation { duration: ShellMotion.fade(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.effectsCurve }
                }
                Connections {
                    target: root
                    function onOpenedChanged() { win.showProgress = root.opened ? 1 : 0 }
                }

                property bool   slashMenuOpen: false
                property var    slashFiltered: []
                property int    slashSelected: 0

                AiConversation {
                    id: conversation
                    session: savedSession
                    onReplyGrew: Qt.callLater(chatView.follow)
                    onKeyNeeded: provider => Qt.callLater(function() { win.promptKeyFor(provider) })
                }

                AiSpeech {
                    id: speech
                    resultCallback: function(text) {
                        inputArea.text = (inputArea.text.length > 0 ? inputArea.text + " " : "") + text
                        inputArea.cursorPosition = inputArea.text.length
                    }
                    errorCallback: function(msg) { conversation.note(msg) }
                }

                Component.onCompleted: {
                    win.showProgress = 1
                    Qt.callLater(function() {
                        if (root.pendingDraft) inputArea.text = root.pendingDraft
                        root.pendingDraft = ""
                        if (root.startVoice && root.opened) speech.start()
                        root.startVoice = false
                        inputArea.forceActiveFocus()
                    })
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.closing()
                }

                Item {
                    id: panelViewport
                    anchors.top:         parent.top
                    anchors.right:       parent.right
                    anchors.topMargin:   37
                    anchors.rightMargin: 10
                    width: 320
                    height: Math.min(panelCol.implicitHeight, parent.height - anchors.topMargin - 10)
                    z: 1
                    opacity: win.showProgress
                    scale: 0.95 + 0.05 * win.showProgress
                    transformOrigin: Item.TopRight

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                        onPressed:  function(mouse) { mouse.accepted = true }
                    }

                    ScrollView {
                        id: panelScroll
                        anchors.fill: parent
                        contentWidth: panelCol.width
                        contentHeight: panelCol.height
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ScrollBar.vertical.policy:   ScrollBar.AsNeeded
                        clip: true

                        Column {
                            id: panelCol
                            width:   320
                            spacing: 6

                    ListView {
                        id: chatView
                        width:   parent.width
                        height:  contentHeight > 0 ? Math.min(contentHeight, 420) : 0
                        visible: height > 0
                        model:   conversation.entries
                        spacing: 6
                        clip:    true
                        ScrollBar.vertical: ScrollBar {
                            policy: ScrollBar.AsNeeded
                            onPressedChanged: chatView.following = !pressed && chatView.atEnd()
                        }
                        // Who scrolled up to read is not pulled down by every new word.
                        property bool following: true
                        function atEnd() { return originY + contentHeight - contentY - height < 8 }
                        function follow() { if (chatView.following) chatView.positionViewAtEnd() }
                        onMovementStarted: following = false
                        onMovementEnded: following = atEnd()

                        footer: Item {
                            width:  chatView.width
                            height: conversation.loading ? 40 : 0
                            visible: conversation.loading

                            Row {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Image {
        // Keep icon textures above physical resolution without reducing the existing 64px budget.
        sourceSize: Qt.size(Math.max(1,Math.ceil(width*Screen.devicePixelRatio*2)), Math.max(1,Math.ceil(height*Screen.devicePixelRatio*2)))

                                    width: 18
                                    height: 18
                                    anchors.verticalCenter: parent.verticalCenter
                                    source: Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/settings-png/assistant-menubar.png")
                                    fillMode: Image.PreserveAspectFit; smooth: true; mipmap: true

                                    SequentialAnimation on opacity {
 paused:running && !RenderPolicy.RenderingState.ambientAnimations

                                        running: conversation.loading
                                        loops:   Animation.Infinite
                                        NumberAnimation { to: 0.25; duration: 500; easing.type: Easing.InOutSine }
                                        NumberAnimation { to: 1.0;  duration: 500; easing.type: Easing.InOutSine }
                                    }
                                }

                                Text {
                                    text: I18n.tr("…")
                                    color: Theme.ink(parent, true)
                                    font.pixelSize: 18
                                    renderType: Text.NativeRendering
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    objectName: "ai-stop"
                                    text: I18n.tr("Stop")
                                    color: Theme.ink(parent, !stopHover.hovered)
                                    font.pixelSize: 12
                                    renderType: Text.NativeRendering
                                    anchors.verticalCenter: parent.verticalCenter
                                    HoverHandler { id: stopHover; cursorShape: Qt.PointingHandCursor }
                                    TapHandler { onTapped: conversation.stop() }
                                }
                            }
                        }

                        onCountChanged: {
                            if (count === 0 || conversation.entries.get(count - 1).role === "user") chatView.following = true
                            Qt.callLater(chatView.follow)
                        }

                        delegate: Item {
                            required property string role
                            required property string content

                            readonly property int  maxBubbleW: Math.floor(chatView.width * 0.80)
                            readonly property bool isTool:     role === "tool"
                            readonly property bool isUser:     role === "user"

                            width:  chatView.width
                            height: bubble.height + 4

                            BoxGlass {
                                id: bubble
                                anchors.right: isUser ? parent.right : undefined
                                anchors.left:  isUser ? undefined : parent.left

                                width: isTool
                                ? parent.width
                                : Math.min(innerText.implicitWidth + 24, maxBubbleW)
                                height: innerText.implicitHeight + 16
                                radius: 14

                                color: isUser
                                ? Qt.rgba(0.15, 0.38, 0.90, 0.45)
                                : isTool
                                ? Qt.rgba(1, 1, 1, 0.03)
                                : Qt.rgba(1, 1, 1, 0.07)
                                light: isUser
                                ? Qt.rgba(0.5, 0.75, 1.0, 0.55)
                                : Qt.rgba(1, 1, 1, 0.25)
                                lightDir: isUser
                                ? Qt.vector2d(-1.0, -1.0)
                                : Qt.vector2d(1.0, -1.0)
                                rimStrength: 0.7

                                TextEdit {
                                    id: innerText
                                    anchors {
                                        fill: parent
                                        topMargin: 8
                                        bottomMargin: 8
                                        leftMargin: 12
                                        rightMargin: 12
                                    }
                                    width:             maxBubbleW - 24
                                    text:              isUser ? content : AiText.safeMarkdown(content)
                                    color: Theme.ink(parent, false)
                                    font.pixelSize:    13
                                    renderType:        Text.NativeRendering
                                    wrapMode:          Text.WrapAtWordBoundaryOrAnywhere
                                    readOnly:          true
                                    selectByMouse:     true
                                    textFormat:        isUser ? TextEdit.PlainText : TextEdit.MarkdownText
                                    onLinkActivated:   link => { if (AiText.isLink(link)) Qt.openUrlExternally(link) }
                                    HoverHandler { cursorShape: innerText.hoveredLink ? Qt.PointingHandCursor : Qt.IBeamCursor }
                                    selectedTextColor: "#FFFFFF"
                                    selectionColor:    "#3B6FCC"
                                }
                            }
                        }
                    }

                    BoxGlass {
                        width:   parent.width
                        height:  win.pendingItem !== null ? confirmCol.implicitHeight + 20 : 0
                        visible: win.pendingItem !== null
                        radius:  14
                        color:   Qt.rgba(0.8, 0.4, 0.1, 0.18)
                        light:   Qt.rgba(1.0, 0.7, 0.3, 0.45)
                        lightDir: Qt.vector2d(0.0, -1.0)
                        rimStrength: 0.7
                        clip: true
                        Behavior on height { NumberAnimation { duration: ShellMotion.spatial(); easing.type: Easing.BezierSpline; easing.bezierCurve: ShellMotion.spatialCurve } }

                        Column {
                            id: confirmCol
                            anchors {
                                top: parent.top
                                left: parent.left
                                right: parent.right
                                topMargin: 10
                                leftMargin: 12
                                rightMargin: 12
                            }
                            spacing: 8

                            Row {
                                width: parent.width
                                spacing: 6

                                Text {
                                    text: {
                                        if (!win.pendingItem) return ""
                                        var t = win.pendingItem.type
                                        if (t === "run")   return I18n.tr("Exécuter")
                                        if (t === "read")  return I18n.tr("Lire le fichier")
                                        if (t === "write") return I18n.tr("Écrire (remplace le fichier)")
                                        if (t === "edit")  return I18n.tr("Modifier le fichier")
                                        return t
                                    }
                                    color: "#FFAA44"
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                    renderType: Text.NativeRendering
                                }

                                Item { width: parent.width - 140; height: 1 }

                                Text {
                                    visible: conversation.tools.queue.length > 1
                                    text: I18n.tr("+") + (conversation.tools.queue.length - 1) + I18n.tr(" en attente")
                                    color: "#CC8844"
                                    font.pixelSize: 10
                                    renderType: Text.NativeRendering
                                }
                            }

                            Rectangle {
                                visible: win.pendingItem && (win.pendingItem.type === "run" || win.pendingItem.type === "read")
                                width: parent.width
                                height: cmdText.implicitHeight + 12
                                radius: 8
                                color: Qt.rgba(0, 0, 0, 0.35)

                                Text {
                                    id: cmdText
                                    textFormat: Text.PlainText // as it will run, not as HTML
                                    anchors { fill: parent; margins: 6 }
                                    text: win.pendingItem ? (win.pendingItem.cmd || "") : ""
                                    color: "#FFDD88"
                                    font.pixelSize: 12
                                    font.family: "SF Mono"
                                    renderType: Text.NativeRendering
                                    wrapMode: Text.Wrap
                                }
                            }

                            Column {
                                visible: win.pendingItem && win.pendingItem.type === "write"
                                width: parent.width
                                spacing: 4

                                Text {
                                    // All of it: "/a/long/path/../../.ssh/config" would show only its harmless start.
                                    width: parent.width
                                    wrapMode: Text.WrapAnywhere
                                    text: (win.pendingItem && win.pendingItem.path) ? win.pendingItem.path : ""
                                    textFormat: Text.PlainText
                                    color: "#FFDD88"
                                    font.pixelSize: 12
                                    font.family: "SF Mono"
                                    renderType: Text.NativeRendering
                                }
                                Rectangle {
                                    width: parent.width
                                    height: Math.min(writeText.implicitHeight + 12, 200)
                                    radius: 8
                                    color: Qt.rgba(0, 0, 0, 0.35)
                                    clip: true
                                    Flickable {
                                        anchors.fill: parent
                                        anchors.margins: 6
                                        contentHeight: writeText.implicitHeight
                                        clip: true
                                        Text {
                                            id: writeText
                                            textFormat: Text.PlainText // as it will run, not as HTML
                                            width: parent.width
                                            text: (win.pendingItem && win.pendingItem.newContent) ? win.pendingItem.newContent : ""
                                            color: "#88DD88"
                                            font.pixelSize: 11
                                            font.family: "SF Mono"
                                            renderType: Text.NativeRendering
                                            wrapMode: Text.Wrap
                                        }
                                    }
                                }
                            }

                            Column {
                                visible: win.pendingItem && win.pendingItem.type === "edit"
                                width: parent.width
                                spacing: 6

                                Text {
                                    // All of it: "/a/long/path/../../.ssh/config" would show only its harmless start.
                                    width: parent.width
                                    wrapMode: Text.WrapAnywhere
                                    text: (win.pendingItem && win.pendingItem.path) ? win.pendingItem.path : ""
                                    textFormat: Text.PlainText
                                    color: "#FFDD88"
                                    font.pixelSize: 12
                                    font.family: "SF Mono"
                                    renderType: Text.NativeRendering
                                }
                                Repeater {
                                    model: win.pendingItem && win.pendingItem.type === "edit" ? win.pendingItem.edits : []
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: confirmCol.width
                                        height: diffCol.implicitHeight + 12
                                        radius: 8
                                        color: Qt.rgba(0, 0, 0, 0.35)
                                        Column {
                                            id: diffCol
                                            anchors { fill: parent; margins: 6 }
                                            spacing: 3
                                            Text {
                                                width: parent.width
                                                text: I18n.tr("- ") + modelData.oldText
                                                textFormat: Text.PlainText
                                                color: "#FF8888"
                                                font.pixelSize: 11
                                                font.family: "SF Mono"
                                                renderType: Text.NativeRendering
                                                wrapMode: Text.Wrap
                                            }
                                            Text {
                                                width: parent.width
                                                text: I18n.tr("+ ") + modelData.newText
                                                textFormat: Text.PlainText
                                                color: "#88DD88"
                                                font.pixelSize: 11
                                                font.family: "SF Mono"
                                                renderType: Text.NativeRendering
                                                wrapMode: Text.Wrap
                                            }
                                        }
                                    }
                                }
                            }

                            Row {
                                spacing: 8
                                anchors.right: parent.right

                                // The keyboard goes back to the field: the same key must not answer the next request too.
                                TahoeButton {
                                    id: rejectButton
                                    objectName: "ai-reject"
                                    settingsAction: true
                                    text: conversation.tools.busy ? I18n.tr("Stop") : I18n.tr("Rejeter")
                                    KeyNavigation.tab: approveButton.enabled ? approveButton : inputArea
                                    KeyNavigation.backtab: inputArea
                                    Keys.onReturnPressed: click()
                                    Keys.onEnterPressed: click()
                                    Keys.onEscapePressed: inputArea.forceActiveFocus()
                                    onClicked: { inputArea.forceActiveFocus(); conversation.tools.rejectCurrent() }
                                }

                                TahoeButton {
                                    id: approveButton
                                    objectName: "ai-approve"
                                    settingsAction: true
                                    highlighted: true
                                    enabled: !conversation.tools.busy
                                    text: I18n.tr("Approuver")
                                    KeyNavigation.tab: inputArea
                                    KeyNavigation.backtab: rejectButton
                                    Keys.onReturnPressed: click()
                                    Keys.onEnterPressed: click()
                                    Keys.onEscapePressed: inputArea.forceActiveFocus()
                                    onClicked: { inputArea.forceActiveFocus(); conversation.tools.approveCurrent() }
                                }
                            }

                            Item { width: 1; height: 2 }
                        }
                    }

                    SlashMenu {
                        id: slashMenu
                        width: parent.width
                        anchors.horizontalCenter: parent.horizontalCenter
                        items: win.slashFiltered
                        selectedIndex: win.slashSelected
                        active: win.slashMenuOpen
                        onItemChosen: function(item) { win.applySlashChoice(item) }
                    }

                    BoxGlass {
                        width:  parent.width
                        height: Math.min(inputArea.implicitHeight + 0, 160)
                        radius: 26
                        color:  Qt.rgba(1, 1, 1, inputArea.activeFocus ? 0.12 : 0.07)
                        light:  Qt.rgba(1, 1, 1, inputArea.activeFocus ? 0.50 : 0.28)
                        lightDir: Qt.vector2d(0.0, -1.0)
                        rimStrength: 0.6

                        RowLayout {
                            anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
                            spacing: 4

                            Item {
                                Layout.preferredWidth: 34
                                Layout.fillHeight: true

                                Image {
        // Keep icon textures above physical resolution without reducing the existing 64px budget.
        sourceSize: Qt.size(Math.max(1,Math.ceil(width*Screen.devicePixelRatio*2)), Math.max(1,Math.ceil(height*Screen.devicePixelRatio*2)))

                                    anchors.centerIn: parent
                                    width: 22
                                    height: 22
                                    source: Qt.resolvedUrl(Quickshell.shellDir + "/assets/icons/settings-png/assistant-menubar.png")
                                    fillMode: Image.PreserveAspectFit; smooth: true; mipmap: true
                                }
                            }

                            ScrollView {
                                id: inputScroll
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumWidth: 0
                                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                                ScrollBar.vertical.policy:   ScrollBar.AsNeeded
                                clip: true

                                TextArea {
                                    id: inputArea
                                    width:               inputScroll.width
                                    placeholderText:     conversation.loading ? I18n.tr("Thinking…") : (speech.recording ? I18n.tr("Écoute…") : I18n.tr("Ask AI… (/ pour les commandes)"))
                                    placeholderTextColor: Theme.ink(parent, true)
                                    color: Theme.ink(parent, false)
                                    background:          null
                                    font.pixelSize:      13
                                    renderType:          Text.NativeRendering
                                    readOnly:            conversation.loading // disabled, it would not hear Escape
                                    focus:               true
                                    wrapMode:            TextArea.Wrap
                                    padding:             0
                                    topPadding:          16
                                    bottomPadding:       16

                                    onTextChanged: win.updateSlashMenu(text)

                                    Keys.onEscapePressed: {
                                        if (win.slashMenuOpen) { win.slashMenuOpen = false; return }
                                        root.closing()
                                    }
                                    Keys.onUpPressed: function(event) {
                                        if (win.slashMenuOpen) {
                                            win.slashSelected = Math.max(0, win.slashSelected - 1)
                                            event.accepted = true
                                        }
                                    }
                                    Keys.onDownPressed: function(event) {
                                        if (win.slashMenuOpen) {
                                            win.slashSelected = Math.min(win.slashFiltered.length - 1, win.slashSelected + 1)
                                            event.accepted = true
                                        }
                                    }
                                    Keys.onTabPressed: function(event) {
                                        if (win.slashMenuOpen && win.slashFiltered.length > 0) win.applySlashChoice(win.slashFiltered[win.slashSelected])
                                        else if (win.pendingItem) rejectButton.forceActiveFocus(Qt.TabFocusReason)
                                    }
                                    Keys.onReturnPressed: function(event) {
                                        // Held on Approve, whose focus came here: it must not send what stands here.
                                        if (event.isAutoRepeat && !(event.modifiers & Qt.ShiftModifier)) return
                                        var txt0 = inputArea.text.trim()
                                        if (win.slashMenuOpen && win.slashFiltered.length > 0) {
                                            var sel = win.slashFiltered[win.slashSelected]
                                            if (sel.nonInsertable) { event.accepted = true; return }
                                            if (sel.freeform && AiCommands.isSlashCommand(txt0) && AiCommands.validate(txt0).ok) {
                                                inputArea.text = ""
                                                win.slashMenuOpen = false
                                                conversation.send(txt0)
                                                event.accepted = true
                                                return
                                            }
                                            win.applySlashChoice(sel)
                                            event.accepted = true
                                            return
                                        }
                                        if (event.modifiers & Qt.ShiftModifier) {
                                            inputArea.insert(inputArea.cursorPosition, "\n")
                                            event.accepted = true
                                        } else {
                                            if (txt0 === "" || conversation.loading) { event.accepted = true; return }
                                            if (AiCommands.isSlashCommand(txt0) && !AiCommands.validate(txt0).ok) {
                                                conversation.note(AiCommands.validate(txt0).error)
                                                event.accepted = true
                                                return
                                            }
                                            inputArea.text = ""
                                            conversation.send(txt0)
                                            event.accepted = true
                                        }
                                    }
                                }
                            }

                            Item {
                                Layout.preferredWidth: 34
                                Layout.fillHeight: true

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 26; height: 26; radius: 13
                                    color: speech.recording ? Qt.rgba(0.9, 0.2, 0.2, 0.55)
                                         : speech.transcribing ? Qt.rgba(1,1,1, 0.14)
                                         : Qt.rgba(1,1,1, micMa.containsMouse ? 0.14 : 0.07)
                                    Behavior on color { ColorAnimation { duration: 100 } }
                                    SequentialAnimation on scale {
 paused:running && !RenderPolicy.RenderingState.ambientAnimations

                                        running: speech.recording
                                        loops: Animation.Infinite
                                        NumberAnimation { to: 1.15; duration: 500; easing.type: Easing.InOutSine }
                                        NumberAnimation { to: 1.0;  duration: 500; easing.type: Easing.InOutSine }
                                    }
                                    Shape {
                                        anchors.centerIn: parent
                                        width: 16
                                        height: 16
                                        visible: !speech.transcribing
                                        preferredRendererType: Shape.CurveRenderer
                                        ShapePath {
                                            fillColor: speech.recording ? "#FFFFFF" : "#888888"
                                            strokeWidth: -1
                                            PathSvg { path: "M8,0.5 C9.66,0.5 11,1.84 11,3.5 L11,7.5 C11,9.16 9.66,10.5 8,10.5 C6.34,10.5 5,9.16 5,7.5 L5,3.5 C5,1.84 6.34,0.5 8,0.5 Z M3,7 L4,7 C4,9.76 6.24,12 9,11.9 C11.6,11.8 13,9.5 13,7 L14,7 C14,10.14 11.64,12.73 8.6,13.08 L8.6,15 L11,15 L11,16 L5,16 L5,15 L7.4,15 L7.4,13.08 C4.36,12.72 2,10.08 2,7 L3,7 Z" }
                                        }
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        visible: speech.transcribing
                                        text: I18n.tr("…")
                                        color: Theme.ink(parent, true)
                                        font.pixelSize: 13
                                        renderType: Text.NativeRendering
                                    }
                                    MouseArea {
                                        id: micMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        enabled: !speech.transcribing
                                        onClicked: speech.recording ? speech.stop() : speech.start()
                                    }
                                }
                            }
                        }
                    }


                        }
                    }
                }

                function updateSlashMenu(text) {
                    win.slashMenuOpen = AiCommands.isSlashCommand(text) || text === "/"
                    if (!win.slashMenuOpen) return
                    win.slashFiltered = AiCommands.suggest(text)
                    win.slashSelected = 0
                    Qt.callLater(function() {
                        panelScroll.ScrollBar.vertical.position = 1.0 - panelScroll.ScrollBar.vertical.size
                    })
                }

                function applySlashChoice(item) {
                    if (item.nonInsertable) return
                    if (item.submitNow) {
                        var txt = inputArea.text.trim()
                        inputArea.text = ""
                        win.slashMenuOpen = false
                        conversation.send(txt)
                        return
                    }
                    var text = inputArea.text
                    var endsWithSpace = /\s$/.test(text)
                    var lastSpace = text.lastIndexOf(" ")
                    var base = endsWithSpace ? text : text.substring(0, lastSpace + 1)
                    if (base === "") base = "/"
                    const chat = /^\/chat\s+(?:load|delete)\s+/i.exec(text) // a title has several words
                    if (chat && item.terminal) base = chat[0]

                    if (item.terminal) {
                        inputArea.text = ""
                        win.slashMenuOpen = false
                        conversation.send(base + item.value)
                        return
                    }

                    inputArea.text = base + item.value + (item.insertSuffix !== undefined ? item.insertSuffix : " ")
                    inputArea.cursorPosition = inputArea.text.length
                    win.updateSlashMenu(inputArea.text)
                }

                function promptKeyFor(providerId) {
                    inputArea.text = "/key set " + providerId + " "
                    inputArea.cursorPosition = inputArea.text.length
                    win.updateSlashMenu(inputArea.text)
                    inputArea.forceActiveFocus()
                }

                GlassBackdrop { element: "ai" }
            }
        }
    }
}
