.pragma library
// Geometry of the display arrangement, in logical pixels. Every box is
// {id,x,y,w,h}; inputs are never modified.

// Touching edges do not count as a collision.
function intersects(a, b) {
    return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
}

// Hyprland only accepts scales that give whole logical pixels, and silently
// uses the nearest valid one. Same search order as its applyMonitorRule.
function wholePixels(width, height, scale) {
    const whole = value => Math.abs(value - Math.round(value)) < 1e-6
    return scale > 0 && whole(width / scale) && whole(height / scale)
}
function effectiveScale(width, height, scale) {
    const valid = value => wholePixels(width, height, value)
    if (valid(scale)) return scale
    const base = Math.round(scale * 120)
    for (let i = 0; i < 90; ++i) {
        if (valid((base + i) / 120)) return (base + i) / 120
        if (valid((base - i) / 120)) return (base - i) / 120
    }
    return scale
}

// The next scale up or down that looks different, or the same one at the end of the range.
function nextScale(width, height, scale, direction) {
    const now = effectiveScale(width, height, scale)
    for (let step = Math.round(now * 20) + direction; step >= 10 && step <= 80; step += direction) {
        const next = effectiveScale(width, height, step / 20)
        if ((next - now) * direction > 0.006 && next >= 0.5 && next <= 4 && wholePixels(width, height, next)) return next
    }
    return now
}

// Which of the offered scales is in use, or -1.
function chosenScale(width, height, scale, offered) {
    const now = effectiveScale(width, height, scale)
    const same = offered.filter(o => Math.abs(effectiveScale(width, height, o) - now) < 0.006)
    return same.length ? same.reduce((a, b) => Math.abs(b - now) < Math.abs(a - now) ? b : a) : -1
}

// Pull a dragged box to nearby edges or centers. Out of reach it stays free.
function magnet(box, others, reach) {
    function axis(pos, size, side, length) {
        let best = box[pos], distance = reach
        for (const o of others) {
            // Only displays next to each other on the other axis attract.
            if (box[side] > o[side] + o[length] + reach || o[side] > box[side] + box[length] + reach) continue
            for (const target of [o[pos] + o[size], o[pos] - box[size], o[pos],
                                  o[pos] + o[size] - box[size], o[pos] + (o[size] - box[size]) / 2]) {
                const d = Math.abs(target - box[pos])
                if (d < distance) { distance = d; best = target }
            }
        }
        return Math.round(best)
    }
    return {x: axis("x", "w", "y", "h"), y: axis("y", "h", "x", "w")}
}

// Closest position to the requested one that does not cover another display.
function separate(box, others) {
    const fits = (x, y) => !others.some(o => intersects({x: x, y: y, w: box.w, h: box.h}, o))
    if (fits(box.x, box.y)) return {x: box.x, y: box.y}
    const xs = [box.x], ys = [box.y]
    for (const o of others) {
        xs.push(o.x - box.w, o.x + o.w)
        ys.push(o.y - box.h, o.y + o.h)
    }
    let best = null, distance = Infinity
    for (const x of xs) for (const y of ys) {
        const d = Math.hypot(x - box.x, y - box.y)
        if (d < distance && fits(x, y)) { distance = d; best = {x: x, y: y} }
    }
    return best
}

// Resize one display in place. Those to its right and below keep their
// distance to its edges; anything still covered moves to the nearest space.
function resize(boxes, id, width, height) {
    const old = boxes.find(b => b.id === id)
    const changed = Object.assign({}, old, {w: width, h: height})
    const moved = boxes.map(b => b.id === id ? changed : Object.assign({}, b, {
        x: b.x >= old.x + old.w ? b.x + width - old.w : b.x,
        y: b.y >= old.y + old.h ? b.y + height - old.h : b.y
    }))
    const placed = [changed]
    const away = b => Math.hypot(b.x + b.w / 2 - changed.x - width / 2, b.y + b.h / 2 - changed.y - height / 2)
    for (const b of moved.filter(b => b !== changed).sort((a, b) => away(a) - away(b))) {
        Object.assign(b, separate(b, placed))
        placed.push(b)
    }
    return moved
}
