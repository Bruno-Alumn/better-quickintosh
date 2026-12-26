.pragma library

// What a key does in the open Apple menu. `at` is where the menu is:
//   row, rows      the chosen row (-1: none) and how many there are
//   submenu        the row that has the submenu
//   item, items    the chosen line of the submenu (-1: not in it) and how many it has
// The answer: the new row and item, and what is to happen:
//   ""  "activate" (the row)  "open" (the item)  "close"  "previous" or "next" (menu of the bar)
function press(key, at) {
    const answer = (action, row, item) => ({ action, row: row === undefined ? at.row : row, item: item === undefined ? at.item : item })
    const around = (from, by, count) => from < 0 ? (by > 0 ? 0 : count - 1) : (from + by + count) % count
    const inside = at.item >= 0 && at.item < at.items
    if (key === "escape") return answer("close")
    if (key === "up" || key === "down") {
        const by = key === "down" ? 1 : -1
        if (inside) return answer("", at.submenu, around(at.item, by, at.items))
        return answer("", at.rows ? around(at.row, by, at.rows) : -1, -1)
    }
    if (inside) {
        if (key === "left") return answer("", at.submenu, -1)
        return answer(key === "right" ? "next" : "open")
    }
    if (at.row >= 0 && at.row === at.submenu && key !== "left")
        return at.items ? answer("", at.row, 0) : answer("", at.row, -1)
    if (key === "left") return answer("previous", at.row, -1)
    if (key === "right") return answer("next", at.row, -1)
    return answer(at.row >= 0 ? "activate" : "", at.row, -1)
}
