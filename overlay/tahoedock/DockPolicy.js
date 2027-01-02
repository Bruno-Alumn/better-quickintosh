// All lengths are logical pixels. Fit the entire resting plate before zoom.
function metrics(options, requested, available, count, separators) {
    const padding = Math.max(4, Math.min(24, options.innerPadding))
    const edge = Math.max(0, Math.min(32, options.edgeDistance))
    const icons = Math.max(1, count - separators)
    const room = Math.max(1, available - 2*padding - 12*separators)
    const gap = Math.floor(Math.min(Math.max(0, Math.min(20, options.iconSpacing)),
        Math.max(0, (room - 24*icons)/Math.max(1,count-1))))
    // Grid spacing is integral. Use the same pitch for slot layout and lens math.
    const fit = (room-gap*Math.max(0,count-1))/icons
    const size = Math.min(requested, fit >= 1 ? Math.floor(fit) : fit)
    return {padding, edge, gap, size, thickness:size+2*padding}
}

const actions = ['default','toggle','focus','restore','new','cycle']
function appKey(id) {
    const name = String(id || '').toLowerCase().replace(/\.desktop$/, '')
    if (name === 'quickintosh-finder') return 'org.gnome.nautilus'
    if (name === 'quickintosh-app-store') return 'io.github.kolunmi.bazaar'
    if (name === 'org.quickintosh.settings' || name === '__settings-app__') return 'settings-app'
    return name
}
function actionFor(options, app, alias) {
    const key = appKey(app), alt = appKey(alias)
    const item = options.clickOverrides.find(o=>o.id===key || (alt && o.id===alt))
    const action = item ? item.action : options.clickAction
    return actions.includes(action) ? action : 'default'
}
function effectiveSpace(w) {
    if (w.ws > 0) return w.ws
    const m = /^special:qistage_(\d+)$/.exec(w.wsName || '')
    return m ? Number(m[1]) : 0
}
// Last used first, those on a Space that is on a screen now (or beside it, in Stage Manager): only an
// application without any there leads to another Space.
function nearest(windows, spaces) {
    const here = windows.filter(w=>spaces.includes(effectiveSpace(w)))
    return (here.length ? here : windows.filter(w=>w.ws>=0 || effectiveSpace(w)>0)).slice().sort((a,b)=>a.focusOrder-b.focusOrder)
}
// Of the windows behind one icon, those of application `app`: "code" also has the windows of Code Insiders.
// `whose`: the application that a window names, or ''. `icon`: whether the icon is the application's own.
function belonging(windows, app, whose, icon) {
    const own = windows.filter(w=>whose(w)===app)
    return own.length || !icon ? own : windows.filter(w=>!whose(w))
}
// The same for a click on the icon of the application in front, which goes on to the next Space that has a window of it.
function onward(windows, spaces, active) {
    const near = nearest(windows, spaces), away = windows.filter(w=>{const s=effectiveSpace(w);return s>0 && !spaces.includes(s)})
    if (!near.length || near[0].address!==active || !away.length) return near
    const cur = effectiveSpace(near[0])
    const later = away.filter(w=>effectiveSpace(w)>cur)
    return nearest(away, [Math.min(...(later.length ? later : away).map(effectiveSpace))])
}
// What a click on the icon of an open application does: 'bring' it to the front, or what the setting says.
// `put`: whether a window is minimized. The last used of these comes back first.
function choose(action, windows, active, put) {
    const visible = windows.filter(w=>w.ws>=0)
    const minimized = windows.filter(put).sort((a,b)=>a.focusOrder-b.focusOrder)
    if (action==='new') return {op:'new'}
    if (action==='restore' && minimized.length) return {op:'window',target:minimized[0]}
    const focused = visible.find(w=>w.address===active)
    if (action==='toggle' && focused) return {op:'minimize',target:focused}
    if (action==='cycle' && focused && visible.length>1) {
        const ordered=visible.slice().sort((a,b)=>a.address.localeCompare(b.address))
        return {op:'window',target:ordered[(ordered.indexOf(focused)+1)%ordered.length]}
    }
    return {op:'bring'}
}
