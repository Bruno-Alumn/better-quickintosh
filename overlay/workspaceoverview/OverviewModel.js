.pragma library
.import "../island-shelf/WorkspacePolicy.js" as Policy

// -1 is a window that never had the keyboard: after the others, not before them.
function focusRank(client) {
    return client.focusHistoryID >= 0 ? client.focusHistoryID : Number.MAX_SAFE_INTEGER
}

// Which workspaces exist is decided by the island indicators' policy, so the
// dots, the Control Center number and the overview can never disagree.
function desktops(clients, current, reserved = []) {
    const rows = Policy.model(Policy.occupied(clients), current, reserved)
    for (const row of rows) {
        row.windows = (clients || []).filter(client => !client.hidden && client.mapped !== false
                && client.workspace && Policy.same(client.workspace, row))
            .sort((a, b) => focusRank(a) - focusRank(b))
    }
    return rows
}

function freeNumber(rows) {
    const used = {}
    for (const row of rows) used[row.id] = true
    let number = 1
    while (used[number]) number++
    return number
}

function label(workspace) {
    const name = Policy.nameOf(workspace)
    return /^\d+$/.test(name) ? name : name.charAt(0).toUpperCase()
}

function track(hints, name, data, output) {
    // A moved or renamed workspace leaves hints behind for the wrong output.
    if (/^(moveworkspace|renameworkspace)/.test(name)) return {}
    return Policy.workspaceEvent(hints, name, data, output)
}

// Rows of previews at one common scale, choosing the row count that shows them
// largest. `caption` is the room each row reserves below its previews.
function arrange(sizes, width, height, gap, caption) {
    const count = sizes.length
    if (!count) return []
    const items = sizes.map(size => size[0] > 0 && size[1] > 0 ? size : [800, 600])
    let best = null
    for (let rowCount = 1; rowCount <= count; rowCount++) {
        const perRow = Math.ceil(count / rowCount), rows = []
        for (let i = 0; i < count; i += perRow) rows.push(items.slice(i, i + perRow))
        let natural = 0, scale = 1
        for (const row of rows) {
            natural += Math.max(...row.map(size => size[1]))
            scale = Math.min(scale, (width - gap * (row.length - 1)) / row.reduce((sum, size) => sum + size[0], 0))
        }
        scale = Math.min(scale, (height - gap * (rows.length - 1) - caption * rows.length) / natural)
        if (scale > 0 && (!best || scale > best.scale)) best = {scale: scale, rows: rows, natural: natural}
    }
    if (!best) return items.map(() => ({x: 0, y: 0, width: 0, height: 0}))
    const out = [], scale = best.scale
    let y = (height - best.natural * scale - gap * (best.rows.length - 1) - caption * best.rows.length) / 2
    for (const row of best.rows) {
        const rowHeight = Math.max(...row.map(size => size[1])) * scale
        let x = (width - row.reduce((sum, size) => sum + size[0], 0) * scale - gap * (row.length - 1)) / 2
        for (const size of row) {
            out.push({x: x, y: y + (rowHeight - size[1] * scale) / 2, width: size[0] * scale, height: size[1] * scale})
            x += size[0] * scale + gap
        }
        y += rowHeight + caption + gap
    }
    return out
}

function logicalSize(monitor) {
    const turned = (monitor.transform || 0) % 2 === 1, scale = monitor.scale || 1
    return turned ? [monitor.height / scale, monitor.width / scale] : [monitor.width / scale, monitor.height / scale]
}

function miniature(client, monitor, width, height) {
    const size = logicalSize(monitor), sx = width / size[0], sy = height / size[1]
    return {x: (client.at[0] - monitor.x) * sx, y: (client.at[1] - monitor.y) * sy,
        width: client.size[0] * sx, height: client.size[1] * sy}
}

function move(rects, index, dx, dy) {
    if (!rects.length) return -1
    const from = rects[index]
    if (!from) return 0
    const x = from.x + from.width / 2, y = from.y + from.height / 2
    let best = index, distance = Infinity
    rects.forEach((rect, i) => {
        const ox = rect.x + rect.width / 2 - x, oy = rect.y + rect.height / 2 - y
        const along = ox * dx + oy * dy
        if (i === index || along <= 1) return
        // Staying on the same row or column matters more than raw distance.
        const cost = along + 2 * Math.abs(ox * dy + oy * dx)
        if (cost < distance) { distance = cost; best = i }
    })
    return best
}

function selector(address) {
    const match = /^(?:0x)?([0-9a-f]+)$/i.exec(String(address || ''))
    return match ? 'address:0x' + match[1] : ''
}

// Keep the miniature stacking order independent of the large spatial layout.
function spatial(windows) {
    return windows.slice().sort((a, b) =>
        (a.at?.[0] ?? 0) - (b.at?.[0] ?? 0) ||
        (a.at?.[1] ?? 0) - (b.at?.[1] ?? 0) ||
        String(a.address).localeCompare(String(b.address)))
}

// Hyprland uses bit 1 for maximize and bit 2 for actual fullscreen.
function spaces(clients, current, reserved, order) {
    const rows = []
    for (const row of desktops(clients, current, reserved)) {
        rows.push(row)
        if (!(row.id > 0)) continue
        const front = row.windows[0] // the window with the keyboard may be on another display
        const full = row.windows.filter(c => c.fullscreen === true || (c.fullscreen & 2))
        row.hasFull = full.length > 0
        row.windows = row.windows.filter(c => !full.includes(c))
        for (const c of full) {
            rows.push(Object.assign({}, row, {key: 'full:' + c.address, owner: row.key, full: c.address,
                name: c.class || c.title, windows: [c], active: row.active && c === front}))
        }
        if (full.includes(front)) row.active = false
    }
    return Policy.ordered(rows, order)
}

function reorder(rows, source, target) {
    const keys = rows.filter(r => !r.gaming).map(r => r.key)
    const from = keys.indexOf(source), to = keys.indexOf(target)
    if (from >= 0 && to >= 0) keys.splice(to, 0, keys.splice(from, 1)[0])
    return keys
}

function neighbor(rows, key) {
    const ordinary = rows.filter(r => r.id > 0 && !r.full)
    const index = ordinary.findIndex(r => r.key === key)
    if (index < 0) return null
    // On the same display, if there is one. Only a Space with windows says where it is: an empty one may be here.
    const display = row => row.windows?.[0]?.monitor, here = display(ordinary[index])
    const near = here === undefined ? [] : ordinary.slice(0, index).reverse().concat(ordinary.slice(index + 1)).filter(r => [here, undefined].includes(display(r)))
    return near[0] || ordinary[index - 1] || ordinary[index + 1] || null
}

function identity(name) {
    return String(name || '').trim().toLowerCase().replace(/\.desktop$/, '')
}
