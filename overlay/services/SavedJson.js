.pragma library

// Is this the text of a damaged JSON file, or of one that holds something else than an object (a list, if
// `list`)? An empty one holds nothing to lose.
function damaged(raw, list) {
    if (!raw || raw.trim() === "") return false
    try {
        const value = JSON.parse(raw)
        return !value || typeof value !== "object" || Array.isArray(value) !== !!list
    } catch (e) { return true }
}

// Bytes that are not UTF-8, which JSON has to be? The text of such a file reads well, with U+FFFD in it.
function notText(bytes) {
    for (let i = 0; i < bytes.length; i++) {
        const b = bytes[i]
        const more = b < 0x80 ? 0 : b >= 0xc2 && b < 0xe0 ? 1 : b >= 0xe0 && b < 0xf0 ? 2 : b >= 0xf0 && b < 0xf5 ? 3 : -1
        if (more < 0) return true
        for (let n = 0; n < more; n++) if ((bytes[++i] & 0xc0) !== 0x80) return true
    }
    return false
}

function sorted(value) {
    if (Array.isArray(value)) return value.map(sorted)
    if (!value || typeof value !== "object") return value
    const out = {}
    for (const key of Object.keys(value).sort()) out[key] = sorted(value[key])
    return out
}
function text(value) {
    const plain = value === undefined ? undefined : JSON.stringify(value)
    return plain === undefined ? "" : JSON.stringify(sorted(JSON.parse(plain)))
}

// What a JsonAdapter holds now, as { key: text }, for the keys of `shape`, the parsed file; with `loaded`
// what the file holds: the adapter may have a newer change already. isNode(value) tells a JsonObject
// from a plain value. What the file does not have yet counts with the value here, its default.
function snapshot(node, shape, isNode, loaded) {
    const out = {}
    if (!shape || typeof shape !== "object") shape = {}
    for (const key of Object.keys(node)) {
        if (key === "objectName" || node[key] === undefined || typeof node[key] === "function") continue
        out[key] = isNode(node[key]) ? snapshot(node[key], shape[key], isNode, loaded) : text((loaded && shape[key] !== undefined ? shape : node)[key])
    }
    return out
}

// The shell and the Settings app keep the same file, and each writes all of it. Before that, take over
// from `disk` what the other one changed: where this side still has the value of `base`, its snapshot
// of the last time both agreed.
function adopt(node, base, disk, isNode) {
    for (const key of Object.keys(disk || {})) {
        if (node[key] === undefined || !base || base[key] === undefined) continue
        if (isNode(node[key])) {
            if (disk[key] && typeof disk[key] === "object") adopt(node[key], base[key], disk[key], isNode)
        } else if (text(node[key]) === base[key] && text(disk[key]) !== base[key]) {
            node[key] = disk[key]
        }
    }
}

// What this side changed since `base`, as { key: [old text, new text] }.
function changes(node, base, isNode) {
    const out = {}
    for (const key of Object.keys(base || {})) {
        if (isNode(node[key])) out[key] = changes(node[key], base[key], isNode)
        else if (text(node[key]) !== base[key]) out[key] = [base[key], text(node[key])]
    }
    return out
}

// The two can also write within the same few milliseconds, the second one without the change of the
// first. Where `node` has the old value of `mine` again, put the new one back.
function redo(node, mine, isNode) {
    let did = false
    for (const key of Object.keys(mine || {})) {
        if (isNode(node[key])) did = redo(node[key], mine[key], isNode) || did
        else if (Array.isArray(mine[key]) && mine[key][1] !== "" && text(node[key]) === mine[key][0]) {
            node[key] = JSON.parse(mine[key][1])
            did = true
        }
    }
    return did
}

function join(old, now) {
    if (!old) return now
    const out = Object.assign({}, old)
    for (const key of Object.keys(now)) out[key] = Array.isArray(now[key]) ? now[key] : join(old[key], now[key])
    return out
}

// One side of a file that two programs keep. `disk` is the parsed file, or null for a damaged one.
// Before writing: merge(); after writing: agree(); when it was loaded: loaded(), before any change.
const AGAIN = 250 // ms in which the old value on the disk is no wish of the other side
function side(node, isNode) {
    return {
        base: {}, mine: {}, at: 0, redone: false,
        recent() { return Date.now() - this.at < AGAIN ? this.mine : {} },
        merge(disk) {
            this.mine = join(this.recent(), changes(node, this.base, isNode))
            adopt(node, this.base, disk, isNode)
            if (redo(node, this.mine, isNode)) this.redone = true
        },
        agree(disk) {
            this.base = snapshot(node, disk, isNode, false)
            // Once: a side that sets it back again means it, and the two would go on for ever.
            this.at = this.redone ? 0 : Date.now()
            this.redone = false
        },
        loaded(disk) {
            this.base = snapshot(node, disk, isNode, !!disk)
            if (redo(node, this.recent(), isNode)) this.redone = true
        }
    }
}
