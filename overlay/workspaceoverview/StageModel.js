.pragma library

// A workspace name is also a recovery record if the shell is restarted.
function origin(client) {
    const match = /^special:qistage_([1-9][0-9]*)$/.exec(client.workspace?.name || "")
    return match ? Number(match[1]) : 0
}
// The dialog to open or save a file is a program of its own: it would send away the app that asked.
// It has no stage while it is open here; it goes to the rail with that app, by a link.
const DIALOGS = /^(org\.quickintosh\.Finder\.FileChooser|xdg-desktop-portal-(gtk|hyprland|kde))$/
function eligible(c) {
    return c.mapped !== false && !c.pinned && !c.hidden && /^0x[0-9a-f]+$/i.test(c.address)
        && (origin(c) || c.workspace?.id > 0)
}
function loose(c, links) {
    return DIALOGS.test(c.class || "") && !origin(c) && !links[c.address]
}
function groups(clients, space, links, together, recent) {
    const rows = new Map()
    for (const c of clients) {
        const parked = origin(c)
        if (!eligible(c) || (parked || c.workspace.id) !== space || loose(c, links)) continue
        const key = links[c.address] || (together && c.class ? "app:" + c.class : c.address)
        if (!rows.has(key)) rows.set(key, {key, windows:[], rank:Infinity, active:false})
        const row = rows.get(key)
        row.windows.push(c)
        row.active = row.active || !parked
        const index = recent.indexOf(c.address)
        row.rank = Math.min(row.rank, index < 0 ? 100000 + (c.focusHistoryID ?? 0) : index)
    }
    return Array.from(rows.values()).sort((a,b) => a.rank - b.rank)
}

// During a workspace move Hyprland may publish a placeholder buffer. Never
// use it as the geometry for either the texture or its projected card.
function frameRatio(width, height) {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width < 32 || height < 32) return 0
    const aspect = width / height
    return aspect >= .2 && aspect <= 5 ? aspect : 0
}
function cardRatio(aspect, size) {
    const value = aspect || frameRatio(size?.[0], size?.[1]) || 4/3
    return Math.max(.66, Math.min(2.15, value))
}

// Reserve one snapshot per recent card before filling grouped stacks.
// Sort only after selection so reordering does not recreate frozen textures.
function snapshotAddresses(groups) {
    const addresses = []
    for (let layer = 0; layer < 3; ++layer) {
        for (const group of groups) {
            if (group.windows[layer]) addresses.push(group.windows[layer].address)
            if (addresses.length === 24) return addresses.sort()
        }
    }
    return addresses.sort()
}

function railCapacity(available, pitch) {
    return Math.max(1, Math.min(6, Math.floor(available / pitch)))
}
