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
