.pragma library

// The pictures that take turns. Those that come with the desktop count as favorites too, and
// stand in while there are none of one's own.
function candidates(personal, shipped, favorites, favoritesOnly) {
    const still = list => list.filter(item => !item.video)
    if (favoritesOnly) return still(personal.concat(shipped)).filter(item => favorites.includes(item.path))
    return still(personal).length ? still(personal) : still(shipped)
}

// The next one, or null. `random` is a number from 0 up to 1, or -1 to go in order. Never the one that is there:
// `same` tells whether two paths are one picture.
function pick(list, current, random, same) {
    const at = list.findIndex(item => same(current, item.path))
    if (!list.length || list.length === 1 && at === 0) return null
    if (random < 0) return list[(at + 1) % list.length]
    const others = list.filter((item, index) => index !== at)
    return others[Math.floor(random * others.length)]
}

// Whether the time is up since the last change, also over a restart or sleep. A timer may come a little early.
function due(last, now, seconds) {
    return now - last >= seconds * 1000 - 1000
}
