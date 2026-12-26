.pragma library

// The arrow keys of a menu. The row after `from` (-1: none yet) in direction `by` (1 or -1) that can
// be chosen, round the end; -1 if there is none.
function step(count, from, by, usable) {
    for (let i = 1; i <= count; i++) {
        const start = from < 0 ? (by > 0 ? -1 : count) : from
        const row = (((start + by * i) % count) + count) % count
        if (usable(row)) return row
    }
    return -1
}

// Where a list `view` high has to be scrolled to so that the row at y is all in sight.
function scroll(at, y, height, view) {
    return Math.max(0, y < at ? y : Math.max(at, y + height - view))
}
