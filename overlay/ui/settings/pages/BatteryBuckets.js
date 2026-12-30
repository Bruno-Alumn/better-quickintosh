// Use local calendar days for the ten-day view, including DST transitions.
function series(entries, now, daily) {
    const current = new Date(now)
    const day = offset => new Date(current.getFullYear(), current.getMonth(), current.getDate()+offset)
    const first = daily ? day(-9) : new Date(now - 86400000)
    const index = ms => {
        const date = new Date(ms)
        return 9 + (Date.UTC(date.getFullYear(),date.getMonth(),date.getDate())
            - Date.UTC(current.getFullYear(),current.getMonth(),current.getDate())) / 86400000
    }
    function bins(count) {
        return Array.from({length:count}, (_,i) => ({
            value:0, samples:0, charging:false,
            time:daily ? day(i-9).getTime() : first.getTime()+i*86400000/count
        }))
    }
    const charge = bins(daily ? 10:96)
    const screen = bins(daily ? 10:24)
    let previous = null
    for (const e of entries) {
        const ms = e.timestamp*1000
        if (ms<first.getTime() || ms>now || !Number.isFinite(ms)) continue
        const elapsed = ms-first.getTime()
        const i = daily ? index(ms):Math.min(95,Math.floor(elapsed/900000))
        const j = daily ? i:Math.min(23,Math.floor(elapsed/3600000))
        const bucket = charge[i]
        if (daily) {
            if (previous && ms-previous.timestamp*1000<=1200000 && ms>previous.timestamp*1000)
                bucket.value += Math.max(0,previous.percent-e.percent)
        } else {
            bucket.value += e.percent
            bucket.charging = bucket.charging || e.state==="charging"
        }
        bucket.samples++
        // The collector runs every ten minutes, and once more at login. Never count gaps as active time.
        if (e.screenOn) screen[j].value += previous ? Math.max(0,Math.min(10,(ms-previous.timestamp*1000)/60000)):10
        screen[j].samples++
        previous=e
    }
    if (!daily) for (const b of charge) if (b.samples) b.value/=b.samples
    for (const b of screen) b.value=Math.min(daily ? 1440:60,b.value)
    return {charge,screen,available:!!previous}
}
