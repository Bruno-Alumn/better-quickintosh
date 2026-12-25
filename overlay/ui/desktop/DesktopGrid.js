.pragma library

// Cells of the desktop icons, {col, row}. Columns count from the right edge.
// A grid is {cols, rows, width, pad, iconW, iconH, stepX, stepY}, in the coordinates of the desktop,
// and may have `blocked`: the cells under widgets, which no icon takes.

// The laptop's own panel when it is on, else the first display. The first one alone is not stable:
// the order changes when a display is turned off and on, and the icons would jump.
function homeScreen(screens) {
    return screens.find(screen => /^(eDP|LVDS|DSI)-/i.test(screen.name)) || screens[0] || null
}

// The cells that touch one of the rectangles {x, y, w, h}.
function covered(grid, rects) {
    const cells = {}
    for (let col = 0; rects.length && col < grid.cols; col++) {
        const x = cellX(grid, col)
        for (let row = 0; row < grid.rows; row++) {
            const y = cellY(grid, row)
            if (rects.some(r => x < r.x + r.w && x + grid.iconW > r.x && y < r.y + r.h && y + grid.iconH > r.y))
                cells[col + "," + row] = true
        }
    }
    return cells
}

function cellX(grid, col) {
    return grid.width - grid.pad - grid.iconW - col * grid.stepX
}

function cellY(grid, row) {
    return grid.pad + row * grid.stepY
}

function within(value, count) {
    return Math.min(count - 1, Math.max(0, value))
}

function cellAt(grid, centerX, centerY) {
    return {
        col: within(Math.round((grid.width - grid.pad - grid.iconW / 2 - centerX) / grid.stepX), grid.cols),
        row: within(Math.round((centerY - grid.pad - grid.iconH / 2) / grid.stepY), grid.rows)
    }
}

function keyOf(cell) {
    return cell.col + "," + cell.row
}

function nearest(grid, taken, col, row) {
    let best = null
    for (let c = 0; c < grid.cols; c++) {
        for (let r = 0; r < grid.rows; r++) {
            if (taken[c + "," + r]) continue
            const dist = (c - col) * (c - col) + (r - row) * (r - row)
            if (best === null || dist < best.dist) best = {col: c, row: r, dist: dist}
        }
    }
    return best || {col: col, row: row}
}

// Saved positions first; whatever has none, or lost its cell to another name, fills the free cells.
function layout(grid, names, positions, snap) {
    const saved = new Map()
    for (const position of positions) {
        if (!saved.has(position.name)) saved.set(position.name, position)
    }
    const blocked = grid.blocked || {}
    const taken = new Set(Object.keys(blocked))
    const cells = Object.create(null)
    for (const name of names) {
        const p = saved.get(name)
        if (!p || p.col < 0 || p.row < 0) continue
        const cell = {
            col: Math.min(grid.cols - 1, snap ? Math.round(p.col) : p.col),
            row: Math.min(grid.rows - 1, snap ? Math.round(p.row) : p.row)
        }
        const key = Math.round(cell.col) + "," + Math.round(cell.row)
        if (blocked[key] || snap && taken.has(key)) continue
        taken.add(key)
        cells[name] = cell
    }
    const count = grid.cols * grid.rows
    let next = 0, extra = 0
    const slot = index => ({col: Math.floor(index / grid.rows), row: index % grid.rows})
    for (const name of names) {
        if (cells[name]) continue
        while (next < count && taken.has(keyOf(slot(next)))) ++next
        if (next < count) {
            cells[name] = slot(next++)
            continue
        }
        // More files than cells: over the others, each a little aside, so that none is completely covered.
        const shift = 0.2 * (1 + Math.floor(extra / count) % 4), spot = slot(extra++ % count)
        cells[name] = {col: Math.min(grid.cols - 1, spot.col + shift), row: Math.min(grid.rows - 1, spot.row + shift)}
    }
    return cells
}

// The icon an arrow key goes to: the nearest one on that side (`across`: 1 is left, `down`: 1 is down),
// rather in the same row or column. Without a start the first icon, in the top right corner.
function neighbour(cells, from, across, down) {
    const start = cells[from]
    let best = null, least = Infinity
    for (const name in cells) {
        if (name === from) continue
        const cell = cells[name]
        let cost = cell.col * 1000 + cell.row
        if (start) {
            const dc = cell.col - start.col, dr = cell.row - start.row
            const along = across ? dc * across : dr * down
            if (along < 0.5) continue
            cost = along + 3 * Math.abs(across ? dr : dc)
        }
        if (cost < least) { best = name; least = cost }
    }
    return best
}

function plain(text) {
    return text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
}

// The file whose name was typed: the first that starts with it, else the next one in the alphabet.
function named(names, typed) {
    const wanted = plain(typed)
    const sorted = names.map(name => ({name: name, key: plain(name)})).sort((a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0)
    const hit = sorted.find(entry => entry.key.startsWith(wanted)) || sorted.find(entry => entry.key > wanted) || sorted[sorted.length - 1]
    return hit ? hit.name : null
}

// The cells that change when the icon is dropped there together with the rest of its group.
function planDrop(grid, cells, name, centerX, centerY, group, snap) {
    if (!cells[name]) return {}
    group = group.filter(member => cells[member])
    return snap ? planSnapped(grid, cells, name, cellAt(grid, centerX, centerY), group)
                : planFree(grid, cells, name, centerX, centerY, group)
}

// The group keeps its shape and stops at the edges.
function planFree(grid, cells, name, centerX, centerY, group) {
    const origin = cells[name]
    const cols = group.map(member => cells[member].col), rows = group.map(member => cells[member].row)
    const shift = (wanted, taken, count) => Math.max(-Math.min(...taken), Math.min(count - 1 - Math.max(...taken), wanted))
    const dx = shift((cellX(grid, origin.col) + grid.iconW / 2 - centerX) / grid.stepX, cols, grid.cols)
    const dy = shift((centerY - cellY(grid, origin.row) - grid.iconH / 2) / grid.stepY, rows, grid.rows)
    const overrides = {}
    for (const member of group) overrides[member] = {col: cells[member].col + dx, row: cells[member].row + dy}
    return overrides
}

// Icons in the way take the place that the arriving one leaves, or else the nearest free cell.
function planSnapped(grid, cells, name, target, group) {
    const origin = cells[name]
    const inGroup = {}
    for (const member of group) inGroup[member] = true
    const occupant = {}
    for (const other in cells) {
        if (!inGroup[other]) occupant[keyOf(cells[other])] = other
    }
    const taken = Object.assign({}, grid.blocked)
    const overrides = {}
    const displaced = []
    for (const member of [name].concat(group.filter(other => other !== name))) {
        const from = cells[member]
        const wanted = member === name ? target : {
            col: within(from.col + target.col - origin.col, grid.cols),
            row: within(from.row + target.row - origin.row, grid.rows)
        }
        const spot = taken[keyOf(wanted)] ? nearest(grid, taken, wanted.col, wanted.row) : wanted
        const key = keyOf(spot)
        taken[key] = true
        overrides[member] = {col: spot.col, row: spot.row}
        if (occupant[key] !== undefined) {
            displaced.push({name: occupant[key], prefer: from})
            delete occupant[key]
        }
    }
    for (const key in occupant) taken[key] = true
    for (const entry of displaced) {
        const home = cells[entry.name]
        const spot = taken[keyOf(entry.prefer)] ? nearest(grid, taken, home.col, home.row) : entry.prefer
        taken[keyOf(spot)] = true
        overrides[entry.name] = spot
    }
    return overrides
}

// Free cells for new files, as near as possible to the point where they were dropped.
function planArrivals(grid, cells, names, point) {
    const arriving = {}
    for (const name of names) arriving[name] = true
    const taken = Object.assign({}, grid.blocked)
    for (const other in cells) {
        if (!arriving[other]) taken[keyOf(cells[other])] = true
    }
    const {col, row} = cellAt(grid, point.x, point.y)
    const overrides = {}
    for (const name of names) {
        overrides[name] = nearest(grid, taken, col, row)
        taken[keyOf(overrides[name])] = true
    }
    return overrides
}

// The positions to save once the overrides apply.
function positions(cells, overrides) {
    const list = []
    for (const name in cells) {
        const cell = overrides[name] || cells[name]
        list.push({name: name, col: cell.col, row: cell.row})
    }
    for (const name in overrides) {
        if (cells[name] === undefined) list.push({name: name, col: overrides[name].col, row: overrides[name].row})
    }
    return list
}
