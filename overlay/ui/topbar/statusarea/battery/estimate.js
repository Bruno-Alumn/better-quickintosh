.pragma library

// A battery time that does not jump. UPower divides the energy left by the power drawn
// at that moment, so one busy minute halves the time. This averages the power over some
// minutes and moves the shown time only when it is clearly wrong.
//
// Plain functions on a plain state object: no clock and no Qt in here, for the tests.

var AVERAGE_SECONDS = 360   // weight of the past: a change is mostly in after 6 minutes
var SETTLE_SECONDS = 60     // the first readings after (un)plugging mean nothing
var GAP_SECONDS = 900       // asleep or stopped in between: start again
var TOLERANCE = 0.08        // keep counting down while the new estimate is this close

function start() {
    return { direction: 0, watts: 0, at: 0, settledAt: 0, shown: 0, shownAt: 0 }
}

// One reading. direction: -1 discharging, 1 charging, 0 neither. now: seconds.
// energyToGo: Wh until empty or full. Returns the new state.
function sample(state, now, direction, watts, energyToGo) {
    if (!(watts > 0.3) || !(energyToGo > 0) || !direction)
        return Object.assign(start(), { direction: direction, at: state.at ? now : 0, settledAt: state.settledAt })
    var next = Object.assign({}, state)
    var gap = now - state.at
    if (state.direction !== direction || !state.watts || gap > GAP_SECONDS || gap < 0) {
        // Only a change seen happening has to settle, not the state found at startup.
        var changed = state.at > 0 && state.direction !== direction
        next = { direction: direction, watts: watts, at: now, shown: 0, shownAt: now,
                 settledAt: changed ? now + SETTLE_SECONDS : gap > GAP_SECONDS || gap < 0 ? 0 : state.settledAt }
    } else {
        // Readings while settling count fully: the average starts from the last of them.
        var weight = now < state.settledAt ? 1 : 1 - Math.exp(-gap / AVERAGE_SECONDS)
        next.watts = state.watts + (watts - state.watts) * weight
        next.at = now
    }
    var estimate = energyToGo / next.watts * 3600
    var running = next.shown - (now - next.shownAt)
    if (!(next.shown > 0) || running <= 0 || now < next.settledAt || Math.abs(estimate - running) > estimate * TOLERANCE)
        running = estimate
    next.shown = running
    next.shownAt = now
    return next
}

function settling(state, now) { return state.watts > 0 && now < state.settledAt }

// Seconds to show now, rounded like macOS: whole minutes when short, else steps of
// five. 0 when there is nothing sensible to say.
function seconds(state, now) {
    if (!(state.shown > 0) || settling(state, now)) return 0
    var minutes = Math.max(0, state.shown - (now - state.shownAt)) / 60
    if (minutes > 24 * 60) return 0
    var step = minutes < 30 ? 1 : 5
    return Math.max(60, Math.round(minutes / step) * step * 60)
}
