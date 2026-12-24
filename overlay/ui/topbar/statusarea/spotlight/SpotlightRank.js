.pragma library

// How Spotlight orders results, and what it remembers of the user's picks. Plain
// functions without Qt or a clock, for the tests.

// Lower case without accents: "camara" finds "Cámara".
function normalize(value) {
    return String(value || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim()
}

function has(text, query) { return normalize(text).indexOf(normalize(query)) !== -1 }

function words(name) {
    // "LibreOffice" is also "Libre" "Office".
    return normalize(String(name || "").replace(/([a-z\u00e0-\u00ff])([A-Z])/g, "$1 $2")).split(/[^a-z0-9\u0370-\uffff]+/).filter(Boolean)
}

// Precomputed once per app, not once per key press.
function prepare(name, extra) {
    var parts = words(name)
    var more = []
    ;(extra || []).forEach(function(text) { more = more.concat(words(text)) })
    var initials = function(list) { return list.map(function(w) { return w[0] }).join("") }
    return { name: normalize(name), words: parts, extra: more,
             initials: [initials(parts), initials(normalize(name).split(/[^a-z0-9\u0370-\uffff]+/).filter(Boolean))] }
}

// Edits (insert, delete, replace, swap of neighbours) between a and the nearest prefix
// of b, or limit + 1 when there are more than `limit`.
function prefixDistance(a, b, limit) {
    b = b.slice(0, a.length + limit)
    var before = null, previous = [], i, j
    for (j = 0; j <= b.length; j++) previous.push(j)
    for (i = 1; i <= a.length; i++) {
        var row = [i], best = i
        for (j = 1; j <= b.length; j++) {
            var cost = Math.min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
            if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) cost = Math.min(cost, before[j - 2] + 1)
            row.push(cost)
            if (cost < best) best = cost
        }
        if (best > limit) return limit + 1
        before = previous
        previous = row
    }
    return Math.min.apply(null, previous)
}

var TYPO = 400

// 0: no match. Higher is better; a typo never reaches a real match.
function score(query, item) {
    var q = normalize(query)
    if (!q) return 0
    if (item.name === q) return 1000
    if (item.name.indexOf(q) === 0) return 900
    var parts = q.split(/\s+/)
    var starts = function(list) { return parts.every(function(p) { return list.some(function(w) { return w.indexOf(p) === 0 }) }) }
    if (starts(item.words)) return 800
    if (q.length > 1 && item.initials.some(function(s) { return s.indexOf(q) === 0 })) return 750
    if (item.name.indexOf(q) !== -1) return 650
    if (q.length > 2 && starts(item.words.concat(item.extra))) return 500
    if (q.length >= 4) {
        var limit = q.length >= 8 ? 2 : 1
        var distance = Math.min.apply(null, [prefixDistance(q, item.name, limit)].concat(
            // The first letter is rarely the wrong one, and requiring it keeps noise out.
            item.words.map(function(w) { return w[0] === q[0] ? prefixDistance(q, w, limit) : limit + 1 })))
        if (distance <= limit) return TYPO - 50 * distance
    }
    return 0
}

// ---- what was picked before --------------------------------------------------
// { "<query>": { "<key>": [weight, day] } }; the weight halves every 30 days.

var MAX_QUERIES = 200, MAX_KEYS = 4, HALF_LIFE = 30

function weight(entry, day) {
    if (!Array.isArray(entry) || !(entry[0] > 0)) return 0
    return entry[0] * Math.pow(0.5, Math.max(0, day - (Number(entry[1]) || 0)) / HALF_LIFE)
}

function remember(picks, query, key, day) {
    var q = normalize(query).slice(0, 40)
    var next = Object.assign({}, picks)
    if (!q || !key) return next
    var keys = Object.assign({}, next[q])
    keys[key] = [Math.min(20, Math.round((weight(keys[key], day) + 1) * 100) / 100), day]
    var kept = {}
    Object.keys(keys).sort(function(a, b) { return weight(keys[b], day) - weight(keys[a], day) })
        .slice(0, MAX_KEYS).forEach(function(k) { kept[k] = keys[k] })
    next[q] = kept
    var queries = Object.keys(next)
    if (queries.length > MAX_QUERIES) {
        var strength = function(name) {
            return Math.max.apply(null, Object.keys(next[name]).map(function(k) { return weight(next[name][k], day) }))
        }
        queries.filter(function(name) { return name !== q })
            .sort(function(a, b) { return strength(a) - strength(b) })
            .slice(0, queries.length - MAX_QUERIES).forEach(function(name) { delete next[name] })
    }
    return next
}

// Key -> 0..1 for what is being typed. The same query counts in full; a longer one that
// starts with it ("fir" picked before, "fi" typed now) counts less.
function learned(picks, query, day) {
    var q = normalize(query), out = {}
    if (!q) return out
    for (var past in picks) {
        if (past.indexOf(q) !== 0) continue
        var share = past === q ? 1 : 0.5
        for (var key in picks[past]) {
            var value = weight(picks[past][key], day)
            if (value > 0.05) out[key] = Math.max(out[key] || 0, share * value / (value + 0.5))
        }
    }
    return out
}

// The user's choice for this query outranks how well a name matches; how often an app
// is used only decides between matches of about the same kind.
function total(base, launches, learnedShare) {
    return base + Math.min(120, 20 * Math.log2(1 + (Number(launches) || 0))) + 600 * (learnedShare || 0)
}

// items: [{ prepared, key, launches, name, value }] -> the values, best first.
function rank(query, items, picks, day, limit) {
    var past = learned(picks, query, day), hits = [], solid = false
    items.forEach(function(item) {
        var base = score(query, item.prepared)
        if (!base) return
        if (base > TYPO) solid = true
        hits.push({ base: base, total: total(base, item.launches, past[item.key]), name: item.name, value: item.value })
    })
    // Guesses at a typo only help when nothing matches as typed.
    if (solid) hits = hits.filter(function(hit) { return hit.base > TYPO })
    hits.sort(function(a, b) { return b.total - a.total || a.name.length - b.name.length || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0) })
    return hits.slice(0, limit).map(function(hit) { return hit.value })
}
