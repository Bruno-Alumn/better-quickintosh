.pragma library

// Is this the text of a damaged JSON file? An empty one holds nothing to lose.
function damaged(raw) {
    if (!raw || raw.trim() === "") return false
    try { JSON.parse(raw) } catch (e) { return true }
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

// What a JsonAdapter holds now, as { key: text }, for the keys of `shape`, the parsed file.
// isNode(value) tells a JsonObject from a plain value.
function snapshot(node, shape, isNode) {
    const out = {}
    for (const key of Object.keys(shape || {})) {
        if (node[key] === undefined) continue
        out[key] = isNode(node[key]) ? snapshot(node[key], shape[key], isNode) : text(node[key])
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
