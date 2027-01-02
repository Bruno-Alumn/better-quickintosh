pragma Singleton
import qs.rosa.services as Rosa
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Notifications
import qs.services
import "../../../../services/NotificationRouter.js" as NotificationRouter

Singleton {
    id: root

    readonly property var systemApps: ["NetworkManager", "udisks", "udisks2", "systemd", "polkit", "upower", "gnome-power-manager"]

    function isSystemNotif(n) {
        if (!n) return false
        if (n.urgency === NotificationUrgency.Critical) return true
        for (var i = 0; i < root.systemApps.length; i++) {
            if (n.appName === root.systemApps[i]) return true
        }
        return false
    }

    function findDefaultAction(n) {
        return NotificationRouter.findPrimaryAction(n)
    }

    function fileTargetFor(n) {
        return NotificationRouter.extractLocalPath(n, Quickshell.env("HOME") || "")
    }

    // Any app (or a website via the browser) chooses a notification's text,
    // and the path is parsed out of it. Opening it with its default handler
    // would let a sender launch .desktop/.sh/.html/.jar files with one click,
    // so only passive document/media types are opened; anything else is
    // revealed in Finder instead.
    readonly property var safeOpenExts: ({
        png: true, jpg: true, jpeg: true, webp: true, gif: true, bmp: true, avif: true, tif: true, tiff: true,
        mp4: true, mkv: true, webm: true, mov: true, mp3: true, m4a: true, flac: true, wav: true, ogg: true, opus: true,
        pdf: true, txt: true, md: true, log: true, csv: true
    })

    function openFileTarget(ft) {
        if (!ft || !ft.path) return false
        if (ft.canQuickLook && QuickLookState.enabled) {
            QuickLookState.show([ft.path], 0, "notification")
        } else if (root.safeOpenExts[ft.ext] === true) {
            Quickshell.execDetached(["xdg-open", ft.path])
        } else {
            Quickshell.execDetached(["quickintosh-finder", "--select", ft.path])
        }
        return true
    }

    function revealFileTarget(ft) {
        if (!ft || !ft.path) return false
        Quickshell.execDetached(["quickintosh-finder", "--select", ft.path])
        return true
    }

    function groupByApp(list) {
        var keys   = []
        var groups = {}
        for (var i = list.length - 1; i >= 0; i--) {
            var n   = list[i]
            var key = n.appName || "Unknown"
            if (!groups[key]) { groups[key] = []; keys.push(key) }
            groups[key].push(n)
        }
        var out = []
        for (var j = 0; j < keys.length; j++) {
            out.push({ appName: keys[j], items: groups[keys[j]] })
        }
        return out
    }

    property int  trackedCount:     0
    property var unread:[]
    readonly property int unreadCount:unread.length
    function markRead(){unread=[]}
    function forgetUnread(notification){unread=unread.filter(item=>item!==notification)}
    property var  systemGroupsList: []
    property var  appGroupsList:    []

    readonly property alias systemGroupModel:sysGroups
    readonly property alias appGroupModel:appGroups
    ListModel{id:sysGroups}
    ListModel{id:appGroups}
    function syncGroups(model,groups){
        const names=groups.map(group=>group.appName)
        for(let i=model.count-1;i>=0;i--)if(!names.includes(model.get(i).groupName))model.remove(i)
        for(let i=0;i<names.length;i++){let found=-1;for(let j=i;j<model.count;j++)if(model.get(j).groupName===names[i]){found=j;break}if(found<0)model.insert(i,{groupName:names[i]});else if(found!==i)model.move(found,i,1)}
    }
    function rebuild() {
        var allArr = []
        for (var k = 0; k < _centerModel.count; k++) {
            allArr.push(_centerModel.get(k).notifObj)
        }
        root.trackedCount = allArr.length
        root.gameMessages = allArr.slice().reverse()
        var sys = []
        var app = []
        for (var i = 0; i < allArr.length; i++) {
            if (root.isSystemNotif(allArr[i])) sys.push(allArr[i])
            else app.push(allArr[i])
        }
        root.systemGroupsList = root.groupByApp(sys)
        root.appGroupsList    = root.groupByApp(app)
        root.syncGroups(sysGroups,root.systemGroupsList);root.syncGroups(appGroups,root.appGroupsList)
    }

    function removeFromCenter(notifObj) {
        root.forgetUnread(notifObj)
        for (var i = 0; i < _centerModel.count; i++) {
            if (_centerModel.get(i).notifObj === notifObj) {
                _centerModel.remove(i)
                root.rebuild()
                return
            }
        }
    }

    function dismissAll() {
        var allArr = []
        for (var k = 0; k < _centerModel.count; k++) {
            allArr.push(_centerModel.get(k).notifObj)
        }
        for (var i = allArr.length - 1; i >= 0; i--) {
            root.dismissNotification(allArr[i])
        }
    }

    function dismissGroup(items) {
        if (!items) return
        for (var i = items.length - 1; i >= 0; i--) {
            root.dismissNotification(items[i])
        }
    }

    readonly property alias popupModel: _popupModel
    property int  dismissGen:   0
    property bool centerOpened: false
    property bool readingInGame: false
    property var gameMessages: []
    signal gamingAlert(string sender)
    function readGamePage(items) {
        if (!readingInGame || !unread.length) return
        const remaining=unread.filter(n=>!items.includes(n))
        if (remaining.length!==unread.length) unread=remaining
    }
    Connections {
        target: GameMode
        function onQuickGamingChanged() {
            if (GameMode.quickGaming) {
                _popupModel.clear()
                root.stopGroupTimer()
                NotificationAudio.stop()
            }
        }
    }

    onDndEnabledChanged: {
        if(root.dndEnabled){NotificationAudio.stop();root.dismissGen++}
        NotchState.focusActive = root.dndEnabled
        if (ShellConfig.ready) ShellConfig.options.session.focus = root.dndEnabled
    }

    function _restoreFocus() {
        if (ShellConfig.ready) root.dndEnabled = ShellConfig.options.session.focus
    }

    Component.onCompleted: root._restoreFocus()

    Connections {
        target: ShellConfig
        function onReadyChanged() { root._restoreFocus() }
    }

    onCenterOpenedChanged: {
        if (root.centerOpened) {
            root.markRead()
            _groupTimer.stop()
            root.dismissGen = root.dismissGen + 1
        }
    }
    property bool dndEnabled:   false
    Connections{target:ShellConfig.options.session;function onFocusChanged(){root.dndEnabled=ShellConfig.options.session.focus}}

    property int nextPopupToken:0
    readonly property int mostBanners: 5
    property var finishedPopupTokens:[]
    function finishPopup(token){root.finishedPopupTokens=root.finishedPopupTokens.concat([token]);Qt.callLater(root.flushFinishedPopups)}
    function flushFinishedPopups(){
        const tokens=root.finishedPopupTokens;root.finishedPopupTokens=[]
        for(let i=_popupModel.count-1;i>=0;i--)if(tokens.includes(_popupModel.get(i).popupToken))_popupModel.remove(i)
    }
    function dismissNotification(notification) {
        if (!notification) return
        root.removeFromCenter(notification)
        root.removePopup(notification, true)
        notification.dismiss()
    }

    property var applicationWindows: ToplevelManager.toplevels.values
    property var applicationLookup: function(id) {
        const direct = DesktopEntries.heuristicLookup(id)
        if (direct) return direct
        const name = String(id || '').toLowerCase().replace(/\.desktop$/, '')
        return DesktopEntries.applications.values.find(entry => String(entry.name || '').toLowerCase() === name) || null
    }
    signal notificationActivated()

    function senderIdentities(notification) {
        if (!notification) return []
        const hints = notification.hints || {}
        const raw = [notification.desktopEntry, hints['desktop-entry'], notification.appName, notification.appIcon]
            .filter(value => value && !String(value).includes('/'))
            .map(value => String(value))
        const lowName = String(notification.appName || '').toLowerCase()
        if (lowName === 'finder' || lowName === 'files') raw.push('org.gnome.nautilus')
        if (lowName === 'terminal' || lowName === 'ghostty') raw.push('com.mitchellh.ghostty')
        if (lowName === 'spotify') raw.push('com.spotify.Client', 'spotify')
        if (lowName === 'discord' || lowName === 'vesktop') raw.push('vesktop', 'discord')
        return raw
    }

    function notificationTarget(notification) {
        const identities = root.senderIdentities(notification)
        let entry = null
        for (const identity of identities) {
            entry = root.applicationLookup(identity)
            if (entry) break
        }
        if (entry && entry.id) identities.unshift(entry.id)
        if (entry && entry.startupClass) identities.unshift(entry.startupClass)

        let selectedWindow = null
        let bestScore = 0
        for (const window of root.applicationWindows) {
            const score = NotificationRouter.scoreWindowMatch(window, identities, notification.summary || '', notification.body || '')
            if (score > bestScore) {
                bestScore = score
                selectedWindow = window
            }
        }
        return { window: selectedWindow, entry: entry }
    }

    Component {
        id: workspaceNavigation
        Process {
            property string windowAddress: ''
            property var senderWindow: null
            property var pendingAction: null
            command: ['/nix/store/b5bpi6zfajzzrwwpgba2q6li3nnya4bs-python3-3.14.7/bin/python3', Quickshell.shellPath('tahoedock/window_navigation.py'), windowAddress]
            onExited: function(code, status) {
                if (code !== 0 && senderWindow) {
                    console.warn('Notification workspace navigation failed', windowAddress)
                    senderWindow.minimized = false
                    senderWindow.activate()
                }
                if (pendingAction) pendingAction.invoke()
                destroy()
            }
        }
    }

    function showNotificationTarget(target, launch, action) {
        if (target.window) {
            const nativeWindow = Hyprland.toplevels.values.find(item => item.wayland === target.window)
            if (nativeWindow) {
                if (StageManagerState.selectAddress("0x" + String(nativeWindow.address).replace(/^0x/i, ""))) {
                    if (action) action.invoke()
                    return
                }
                const navigation = workspaceNavigation.createObject(root, {
                    windowAddress: nativeWindow.address,
                    senderWindow: target.window,
                    pendingAction: action || null
                })
                navigation.running = true
                return
            }
            target.window.minimized = false
            target.window.activate()
            if (action) action.invoke()
        } else if (action) action.invoke()
        else if (launch && target.entry) RunningApps.open(target.entry)
    }

    function openNotificationApp(notification) {
        const target = root.notificationTarget(notification)
        if (!target.window && !target.entry) return false
        root.notificationActivated()
        root.showNotificationTarget(target, true)
        return true
    }

    function activateNotification(notification, requestedAction) {
        if (!notification) return false
        // Resolve every route BEFORE invoking any D-Bus action (an action may destroy the notification).
        const target = root.notificationTarget(notification)
        const action = requestedAction || root.findDefaultAction(notification)
        const fileTarget = root.fileTargetFor(notification)
        const urlTarget = NotificationRouter.extractUrl(notification)

        if (requestedAction) {
            root.notificationActivated()
            root.removeFromCenter(notification)
            root.showNotificationTarget(target, false, requestedAction)
            return true
        }
        if (action) {
            root.notificationActivated()
            root.removeFromCenter(notification)
            root.showNotificationTarget(target, false, action)
            return true
        }
        if (fileTarget) {
            root.notificationActivated()
            root.dismissNotification(notification)
            return root.openFileTarget(fileTarget)
        }
        if (target.window) {
            root.notificationActivated()
            root.dismissNotification(notification) // tells the app that it is gone
            root.showNotificationTarget(target, false, null)
            return true
        }
        if (urlTarget !== "") {
            root.notificationActivated()
            root.dismissNotification(notification)
            Quickshell.execDetached(["xdg-open", urlTarget])
            return true
        }
        if (target.entry) {
            root.notificationActivated()
            root.dismissNotification(notification)
            root.showNotificationTarget(target, true, null)
            return true
        }
        return false
    }

    Component {
        id: historyEntry
        QtObject {
            id: entry
            property int id: 0
            property string desktopEntry: ''
            property string appName: ''
            property string appIcon: ''
            property string summary: ''
            property string body: ''
            property string image: ''
            property string actionPath: ''
            property string actionUrl: ''
            property int urgency: 1
            property var actions: []
            property bool hasInlineReply: false
            property bool tracked: true
            function dismiss() {
                if (!tracked) return
                tracked = false
                root.removeFromCenter(entry)
                entry.destroy()
            }
        }
    }

    // Without the program it came from.
    function copyOf(notification) {
        const ft = root.fileTargetFor(notification)
        return historyEntry.createObject(root, {
            id: Number(notification.id || 0),
            desktopEntry: String(notification.desktopEntry || (notification.hints || {})['desktop-entry'] || ''),
            appName: String(notification.appName || ''),
            appIcon: String(notification.appIcon || ''),
            summary: String(notification.summary || ''),
            body: String(notification.body || ''),
            image: String(notification.image || ''),
            actionPath: ft ? ft.path : '',
            actionUrl: NotificationRouter.extractUrl(notification),
            urgency: notification.urgency
        })
    }

    function archiveClosed(notification) {
        for (let i = 0; i < _centerModel.count; i++) {
            if (_centerModel.get(i).notifObj !== notification) continue
            const archived = root.copyOf(notification)
            _centerModel.setProperty(i, 'notifObj', archived)
            root.unread = root.unread.map(item => item === notification ? archived : item)
            root.rebuild()
            return
        }
    }

    function receivedTime(notification){
        if(!notification)return Date.now()
        for(let i=0;i<_centerModel.count;i++){
            const record=_centerModel.get(i)
            if(record.notifObj===notification)return Number(record.receivedAt) || Date.now()
        }
        return Date.now()
    }
    // Bodies may carry simple markup, so senders escape the text around it.
    function plainBody(value) {
        return String(value || '').replace(/<br\s*\/?\s*>/gi, '\n').replace(/<[^>]*>/g, '')
            .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;|&#0*34;|&#x22;/gi, '"')
            .replace(/&apos;|&#0*39;|&#x27;/gi, "'").replace(/&nbsp;|&#160;/g, ' ').replace(/&amp;/g, '&')
    }
    property var hooked: ({})
    // A banner that is still there takes the new text and stays its full time.
    signal popupRenewed(var notification)
    property bool renewalTaken: false
    // The app put a new text into a notification it has already sent, as chats do: that is news.
    // Not so a progress bar, which does it all the time.
    function renewed(notification) {
        if (!root.hooked[notification.id] || (notification.hints || {})['value'] !== undefined) return
        root.renewalTaken = false
        root.popupRenewed(notification)
        if (root.renewalTaken) return
        root.removePopup(notification, true) // it was already leaving
        root.pushPopup(notification, true)
    }
    function pushPopup(notification, news) {
        if (!notification) return
        root.removeFromCenter(notification) // it comes back as the newest
        if (notification.closed && !root.hooked[notification.id]) {
            const id = notification.id
            root.hooked[id] = true
            const renew = function() { root.renewed(notification) }
            notification.summaryChanged.connect(function() { Qt.callLater(renew) })
            notification.bodyChanged.connect(function() { Qt.callLater(renew) })
            notification.closed.connect(function(reason){
                delete root.hooked[id]
                if (reason === NotificationCloseReason.Dismissed) root.removeFromCenter(notification)
                else root.archiveClosed(notification)
                root.removePopup(notification,true)
            })
        }
        const prefs=SettingsPreferences,rule=prefs.appRule(notification.appName || '')
        if(!prefs.notifications.appNames.includes(notification.appName) && notification.appName)
            prefs.notifications.appNames=prefs.notifications.appNames.concat([notification.appName]).slice(-100)
        if(!ShellConfig.options.notifications.enable || rule.allowed===false){notification.dismiss();return}
        const critical=notification.urgency===NotificationUrgency.Critical && (FocusState.profile.allowCritical ?? prefs.focus.allowCritical)
        // A shell reload hands back every open notification; those are not news.
        const replayed=notification.lastGeneration===true && !news
        const allowed=!root.dndEnabled || critical || FocusState.permits(notification)
        const heard=!replayed && allowed && Number(rule.mutedUntil || 0)<=Date.now()
        if(!GameMode.quickGaming && heard)NotificationAudio.play(false,notification,rule,true)
        const present=heard && prefs.notifications.banners && rule.banners!==false

        if(!GameMode.quickGaming && !replayed && allowed)Rosa.VoiceCalls.receiveNotification(notification)
        if(!root.centerOpened && !replayed)root.unread=root.unread.concat([notification])
        _centerModel.append({ notifObj: notification, receivedAt: Date.now() })
        while (_centerModel.count > 60) {
            const oldest = _centerModel.get(0).notifObj
            _centerModel.remove(0)
            root.forgetUnread(oldest)
            if (oldest && oldest.expire) oldest.expire()
            else if (oldest) oldest.dismiss()
        }
        root.rebuild()
        if(GameMode.quickGaming) {
            if (present && (!root.dndEnabled || critical) && !prefs.locked && !root.readingInGame && prefs.accessibility.gamingAlerts)
                root.gamingAlert(prefs.canPreview() ? String(notification.appName || "").slice(0,120) : "")
            return
        }
        const destination=rule.placement || prefs.notifications.placement
        const island=destination!=='corner' && ShellConfig.options.topbar.islandProvider==='rosa' && ShellConfig.options.topbar.notchVisible && Rosa.IslandConfig.s('enabled') && Rosa.IslandConfig.on('notif')
        if(island){if(present && !prefs.locked && !root.centerOpened)Rosa.LickNotifications.receive(notification);return}



        if (!root.centerOpened && present && !prefs.locked) {
            _popupModel.insert(0,{ notifObj: notification,popupToken:++root.nextPopupToken })
            // More do not fit on a screen; Notification Center has them all.
            while (_popupModel.count > root.mostBanners) _popupModel.remove(_popupModel.count - 1)
        }
    }

    function stopGroupTimer() {
        _groupTimer.stop()
    }

    function restartGroupTimer() {
        _groupTimer.stop()
        _groupTimer.start()
    }

    // Not at once: the banner that asks for it is going away in this moment.
    function dismissSoon(notification) {
        Qt.callLater(() => { if (notification) root.dismissNotification(notification) })
    }

    signal popupRemovalRequested(var notification)
    function removePopup(notifObj,immediate) {
        if(!immediate){root.popupRemovalRequested(notifObj);return}
        for (var i = 0; i < _popupModel.count; i++) {
            if (_popupModel.get(i).notifObj === notifObj) {
                _popupModel.remove(i)
                return
            }
        }
    }

    function remindLater(notification, minutes) {
        if (!notification) return
        root.removeFromCenter(notification)
        root.removePopup(notification)

        var t = _remindTimerComponent.createObject(root, {
            "notifObj": notification,
            "copy": root.copyOf(notification),
            "interval": Math.max(1, minutes) * 60000
        })
        t.start()
    }

    Component {
        id: _remindTimerComponent
        Timer {
            property QtObject notifObj: null // typed: a `var` does not turn null with its object
            property var copy: null // its program may have taken it back or ended by then
            repeat: false
            onTriggered: {
                if (notifObj) copy.destroy()
                root.pushPopup(notifObj || copy, true)
                destroy()
            }
        }
    }

    function openAppOptions(notification) { return root.openNotificationApp(notification) }

    // Called by the notification server in shell.qml.
    function receive(notification) {
        notification.tracked = true
        root.pushPopup(notification)
    }

    ListModel {
        id: _centerModel
        dynamicRoles: true
    }

    ListModel {
        id: _popupModel
    }

    Timer {
        id: _groupTimer
        interval: SettingsPreferences.notifications.duration
        running: false
        repeat: false
        triggeredOnStart: false
        onTriggered: {
            root.dismissGen = root.dismissGen + 1
        }
    }
}
