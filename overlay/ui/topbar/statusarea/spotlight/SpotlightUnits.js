.pragma library

// "10 km in mi", "72 f a c", "1,5 h en min", or just "10 km". English, Spanish and
// Portuguese connecting words. No currencies: those would need the network.

// name: [kind, size in the kind's base unit, symbol]
var UNITS = {}
function add(kind, symbol, size, names) {
    [symbol].concat(names).forEach(function(name) { UNITS[key(name)] = { kind: kind, size: size, symbol: symbol } })
}
function key(name) {
    return String(name).normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/²/g, "2").replace(/³/g, "3")
        .replace(/µ|μ/g, "u").toLowerCase().replace(/\s+/g, " ").trim()
}

add("length", "mm", 0.001, ["millimeter", "millimeters", "millimetre", "milimetro", "milimetros"])
add("length", "cm", 0.01, ["centimeter", "centimeters", "centimetre", "centimetro", "centimetros"])
add("length", "m", 1, ["meter", "meters", "metre", "metres", "metro", "metros"])
add("length", "km", 1000, ["kms", "kilometer", "kilometers", "kilometre", "kilometro", "kilometros", "quilometro", "quilometros"])
add("length", "in", 0.0254, ["inch", "inches", "\"", "pulgada", "pulgadas", "polegada", "polegadas"])
add("length", "ft", 0.3048, ["foot", "feet", "'", "pie", "pies"])
add("length", "yd", 0.9144, ["yard", "yards", "yarda", "yardas"])
add("length", "mi", 1609.344, ["mile", "miles", "milla", "millas", "milha", "milhas"])
add("mass", "mg", 0.001, ["miligramo", "miligramos"])
add("mass", "g", 1, ["gram", "grams", "gramo", "gramos", "grama", "gramas"])
add("mass", "kg", 1000, ["kgs", "kilo", "kilos", "kilogram", "kilograms", "kilogramo", "kilogramos", "quilo", "quilos"])
add("mass", "t", 1000000, ["ton", "tonne", "tonnes", "tonelada", "toneladas"])
add("mass", "oz", 28.349523125, ["ounce", "ounces", "onza", "onzas", "onca", "oncas"])
add("mass", "lb", 453.59237, ["lbs", "pound", "pounds", "libra", "libras"])
add("volume", "ml", 0.001, ["mililitro", "mililitros", "milliliter", "milliliters"])
add("volume", "cl", 0.01, [])
add("volume", "L", 1, ["liter", "liters", "litre", "litres", "litro", "litros"])
add("volume", "gal", 3.785411784, ["gallon", "gallons", "galon", "galones"])
add("volume", "cup", 0.2365882365, ["cups", "taza", "tazas"])
add("volume", "fl oz", 0.0295735295625, ["floz"])
add("time", "s", 1, ["sec", "secs", "second", "seconds", "segundo", "segundos"])
add("time", "min", 60, ["mins", "minute", "minutes", "minuto", "minutos"])
add("time", "h", 3600, ["hr", "hrs", "hour", "hours", "hora", "horas"])
add("time", "d", 86400, ["day", "days", "dia", "dias"])
add("time", "wk", 604800, ["week", "weeks", "semana", "semanas"])
add("speed", "km/h", 1 / 3.6, ["kmh", "kph"])
add("speed", "mph", 0.44704, ["mi/h"])
add("speed", "m/s", 1, [])
add("speed", "kn", 0.5144444444444445, ["knot", "knots", "nudo", "nudos"])
add("area", "m²", 1, ["sqm"])
add("area", "km²", 1000000, [])
add("area", "ha", 10000, ["hectare", "hectares", "hectarea", "hectareas"])
add("area", "ft²", 0.09290304, ["sqft"])
add("area", "acre", 4046.8564224, ["acres"])
add("data", "B", 1, ["byte", "bytes"])
add("data", "KB", 1e3, [])
add("data", "MB", 1e6, [])
add("data", "GB", 1e9, [])
add("data", "TB", 1e12, [])
add("data", "KiB", 1024, [])
add("data", "MiB", 1048576, [])
add("data", "GiB", 1073741824, [])
add("data", "TiB", 1099511627776, [])
;["K", "M", "G", "T"].forEach(function(size, i) { add("data", size + "bit", Math.pow(1000, i + 1) / 8, [size + "bits"]) })
add("temperature", "°C", 1, ["c", "celsius", "centigrados", "grados"])
add("temperature", "°F", 1, ["f", "fahrenheit"])
add("temperature", "K", 1, ["kelvin"])

// What a bare "10 km" is shown in.
var PARTNER = { mm: "in", cm: "in", m: "ft", km: "mi", in: "cm", ft: "m", yd: "m", mi: "km",
    g: "oz", kg: "lb", t: "lb", oz: "g", lb: "kg", ml: "fl oz", L: "gal", gal: "L", cup: "ml", "fl oz": "ml",
    "km/h": "mph", mph: "km/h", "m/s": "km/h", kn: "km/h", "°C": "°F", "°F": "°C",
    "m²": "ft²", "ft²": "m²", ha: "acre", acre: "ha", GiB: "GB", TiB: "TB", MiB: "MB" }

function toCelsius(value, symbol) { return symbol === "°F" ? (value - 32) * 5 / 9 : symbol === "K" ? value - 273.15 : value }
function fromCelsius(value, symbol) { return symbol === "°F" ? value * 9 / 5 + 32 : symbol === "K" ? value + 273.15 : value }

function round(value) {
    if (value === 0) return 0
    // Seven digits, and with large numbers no fewer than two behind the point.
    var size = Math.floor(Math.log10(Math.abs(value))) + 1
    return Number(value.toPrecision(Math.min(15, Math.max(7, size + 2))))
}

// "100 Mb to MB" is bits to bytes. Only a "B" or "bit" on the other side says that the "b" was meant.
function bitsOrBytes(typed, other) {
    return /^[KMGT]b$/.test(typed.trim()) && /(B|bits?)$/.test(other.trim()) ? typed.trim().charAt(0) + "bit" : typed
}

// { value, text, explicit } or null. `number` reads the amount: Calc.evaluate, which knows
// decimal commas and thousands. `format` writes the answer. explicit: a target unit was asked for.
function convert(input, number, format) {
    var text = String(input || "").trim()
    if (text.length > 60) return null
    var amount = /^([-+]?\d[\d.,\s]*)\s*(.+)$/.exec(text)
    if (!amount) return null
    var rest = amount[2], asked = /^(.+?)\s*(?:\s(?:in|to|as|en|a|em|para)\s|=|->|→)\s*(.+)$/i.exec(rest)
    var from = UNITS[key(asked ? bitsOrBytes(asked[1], asked[2]) : rest)]
    if (!from) return null
    var to = asked ? UNITS[key(bitsOrBytes(asked[2], asked[1]))] : UNITS[key(PARTNER[from.symbol] || "")]
    if (!to || to.kind !== from.kind || to.symbol === from.symbol) return null
    var read = number(amount[1].trim())
    if (!read || !read.ok || !isFinite(read.value)) return null
    var value = from.kind === "temperature" ? fromCelsius(toCelsius(read.value, from.symbol), to.symbol)
                                            : read.value * from.size / to.size
    if (!isFinite(value)) return null
    var shown = (format || String)(round(value))
    return { value: shown, text: shown + " " + to.symbol, explicit: !!asked }
}
