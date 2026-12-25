pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.services
import qs.rosa.services as IslandServices

// One event stream for the shell. Only the main instance owns an Island.
// Wait for the second transport before presenting a connection, then use
// the player and the latest battery measurement from the merged registry.
Scope {
    id: events
    required property var hub
    property var previous: []
    property var seen: ({})
    property var recent: ({})
    // Delayed SDL discovery can follow a BlueZ announcement. When the same
    // event just appeared, enrich its content instead of playing a second cue.
    function recentChange(key,on,now) {
        const prior=key && recent[key]
        return prior && prior.on===on && now-prior.at<4200
    }
    function remember(key,on,now) {
        if(!key) return
        for(const old of Object.keys(recent)) if(now-recent[old].at>=4200)delete recent[old]
        recent[key]={on:on,at:now}
    }
    // The island draws this device. Without a type it took the one of another device that is
    // connected: a mouse came with headphones.
    function deviceType(icon) {
        const name=String(icon || "").replace(/^.*\//,"").replace(/\.svg$/,"")
        return ({"airpods-pro":"headphones","computer-laptop":"laptop"})[name] || name || "bluetooth"
    }
    property var changes: []
    property var priorBluetooth: []
    property string prefix: ""
    property bool primed: false
    property double lastInput: 0
    readonly property var bluetooth: ControllerPower.bluetooth(BluetoothState.devices,Controllers.prefix)
    readonly property bool blocked: Controllers.locked || IslandServices.IslandBus.locked ||
        !Controllers.enabled || Controllers.settingsClient || ShellConfig.options.session.focus ||
        IslandServices.Dnd.active || IslandServices.VoiceCalls.active || IslandServices.VoiceCalls.incoming ||
        !!hub.callState || ["call","alarm","remind","voice","notif","jarvis"].includes(hub.kind)
    readonly property bool quiet: Controllers.protectedGame && !SettingsPreferences.accessibility.gameActivities

    function present(d,title,kind,urgent,replace) {
        if (blocked || (quiet && !urgent) || !IslandServices.IslandConfig.on("peri")) return
        const left=kind==="removed"
        // A disconnected or replaced gamepad never inherits an old reading.
        const live=d && !left ? Controllers.devices.find(p=>p.id===d.id) : null
        const battery=live?.battery ?? -1
        const event={controller:true, layout:d?.family || d?.detectedLayout || d?.layout ? Controllers.layoutFor(d) : "",
            title:d?.name || I18n.tr("QuickGaming"),
            label:(d?.player ? "P"+d.player+"  " : "")+title, subtitle:title,
            device:live?.id || 0, value:battery<0 ? "" : battery+"%",
            color:left ? "#b5b6bb" : urgent ? "#ff615b" : "#40e476",
            status:left ? "disconnected" : "active", event:kind}
        if(replace) {
            hub.controllerEvent=event
            hub.flashText=event.title
            hub.flashFraction=battery<0 ? -1 : battery/100
            hub.flashKind="peri"
        } else hub.flash("peri","",event.title,battery<0 ? -1 : battery/100,false,event)
    }
    function queue(change) {
        if(blocked) return
        const key=change.link || ("device-"+change.pad?.id)
        const next=changes.filter(item=>item.key!==key)
        const prior=changes.find(item=>item.key===key)
        if(prior && prior.pad && !change.pad && prior.on===change.on) change.pad=prior.pad
        change.paired=!!change.paired || !!prior?.paired
        change.key=key
        change.due=Date.now()+(change.pad ? 410 : 940)
        next.push(change)
        changes=next.slice(-32)
        if(!flush.running) flush.start()
    }
    Timer {
        id: flush
        interval: 100
        repeat: true
        onTriggered: {
            const now=Date.now()
            const change=events.changes.find(item=>item.due<=now)
            if(change) {
                events.changes=events.changes.filter(item=>item!==change)
                events.deliver(change,now)
            }
            if(!events.changes.length) stop()
        }
    }
    function deliver(change,now) {
        if(blocked) return
        const key=change.link
        const live=key ? Controllers.devices.find(d=>d.link===key) : null
        const pad=change.pad || live
        const replace=recentChange(key,change.on,now)
        if(replace && !(change.pad && change.on && live && hub.bluetoothEvent?.key===key && hub.kind==="bt")) return
        if(!pad) {
            if(quiet) return
            if(change.gamepad && change.paired) {
                present({name:change.name},I18n.tr("Pairing complete"),"paired",false,replace)
            } else {
                hub.btOn=change.on
                hub.flash("bt",change.on?"󰂱":"󰂲",change.name,-1,false,
                    {bluetoothEvent:true,key:key,title:change.name,connected:change.on,battery:change.battery,deviceType:events.deviceType(change.icon)})
            }
            remember(key,change.on,now)
            return
        }
        const current=Controllers.devices.find(d=>d.id===pad.id)
        if(change.on!==!!current) return
        const token=key || pad.sessionDevice
        const returning=token && seen[token]
        if(token) {
            if(Object.keys(seen).length>=128) delete seen[Object.keys(seen)[0]]
            seen[token]=true
        }
        remember(key,change.on,now)
        if(!current) present(pad,I18n.tr("Disconnected"),"removed",true)
        else if(change.paired) present(current,I18n.tr("Pairing complete"),"paired",false,replace)
        else if(returning) present(current,I18n.tr("Reconnected"),"reconnected",false,replace)
        else if(!current.mapped) present(current,I18n.tr("New controller"),"identified",false,replace)
        else present(current,I18n.tr("Connected"),"added",false,replace)
    }

    function observeBluetooth(list,token) {
        const before=priorBluetooth
        priorBluetooth=list
        if(!primed || prefix!==token) {
            prefix=token
            seen=({})
            recent=({})
            return
        }
        for(const d of list) {
            if(!d.link) continue
            const prior=before.find(p=>d.link===p.link)
            const paired=!!prior && !prior.paired && d.paired
            if(d.connected && (!prior?.connected || paired))
                queue({link:d.link,on:true,name:d.name,battery:d.battery,gamepad:d.gamepad,paired:paired,icon:d.icon})
        }
        for(const d of before)
            if(d.link && d.connected && !list.some(p=>p.link===d.link && p.connected))
                queue({link:d.link,on:false,name:d.name,battery:-1,gamepad:d.gamepad,icon:d.icon})
    }
    onBluetoothChanged:observeBluetooth(bluetooth,Controllers.prefix)
    onBlockedChanged: if(blocked) {
        changes=[]
        if(hub?.controllerEvent && hub.flashKind==="peri") hub.dismiss()
    }
    Timer { interval:1200;running:true;onTriggered:events.primed=true }
    Component.onCompleted: {
        previous=Controllers.devices
        priorBluetooth=bluetooth
        prefix=Controllers.prefix
    }
    function observePads(list) {
        const old=previous
        previous=list
        if(blocked) return
        for(const d of list) {
            const was=old.find(p=>p.id===d.id)
            if(!was || changes.some(c=>c.pad?.id===d.id)) continue
            if(hub.controllerEvent?.device===d.id && d.battery!==was.battery) {
                hub.controllerEvent=Object.assign({},hub.controllerEvent,{value:d.battery<0 ? "" : d.battery+"%"})
                hub.flashFraction=d.battery<0 ? -1 : d.battery/100
            }
            if(d.battery>=0 && d.battery<=15 && !d.charging &&
                    (was.battery>15 || was.battery<0 || was.charging))
                present(d,I18n.tr("Low battery"),"low",true)
            else if(d.charging && !was.charging) present(d,I18n.tr("Charging"),"charging",false)
            else if((d.full || d.battery===100) && was.charging && !d.charging)
                present(d,I18n.tr("Fully charged"),"charged",false)
            else if(was.player!==d.player) present(d,I18n.tr("Player number"),"player",false)
            else if(was.profile!==d.profile) present(d,Controllers.named(d.profile),"profile",false)
        }
    }
    Connections {
        target: Controllers
        function onDevicesChanged() { events.observePads(Controllers.devices) }
        function onAccessory(pad,added) {
            if(!pad || pad.steam || pad.conflict) return
            events.queue({pad:pad,link:pad.link,on:added})
        }
        function onPageChanged() {
            if(Controllers.page==="library") events.present(null,I18n.tr("QuickGaming"),"gaming",false)
        }
        function onMethodChanged() {
            const now=Date.now()
            if(!Controllers.page || !Controllers.deviceId || now-events.lastInput<4000) return
            events.lastInput=now
            const label=Controllers.method==="controller" ? I18n.tr("Controller") :
                Controllers.method==="keyboard" ? I18n.tr("Keyboard") : I18n.tr("Mouse")
            events.present(Controllers.pad,label,"input",false)
        }
        function onNotification(title,message,progress) {
            events.present({name:title},message,"message",true)
        }
    }
}
