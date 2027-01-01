.pragma library

var CONSTANTS = {
    pi: Math.PI,
    tau: Math.PI * 2,
    e: Math.E,
    phi: 1.6180339887498948
}

var FUNCTIONS = {
    sqrt: Math.sqrt,
    cbrt: Math.cbrt,
    abs: Math.abs,
    sin: Math.sin,
    cos: Math.cos,
    tan: Math.tan,
    asin: Math.asin,
    acos: Math.acos,
    atan: Math.atan,
    sinh: Math.sinh,
    cosh: Math.cosh,
    tanh: Math.tanh,
    ln: Math.log,
    log: Math.log10,
    log2: Math.log2,
    exp: Math.exp,
    floor: Math.floor,
    ceil: Math.ceil,
    round: Math.round,
    sign: Math.sign
}

var MULTI_FUNCTIONS = {
    min: Math.min,
    max: Math.max,
    pow: Math.pow,
    atan2: Math.atan2,
    hypot: Math.hypot
}

// `decimal` is the mark of the language. Where that is a comma, "1.500" and "1.234,5" group thousands with points.
function tokenize(input, decimal) {
    var groups = decimal === "," ? /^[1-9]\d{0,2}(?:\.\d{3})+(?![\d.])/ : /^[1-9]\d{0,2}(?:,\d{3})+(?![\d,])/
    // Normalize space-separated thousands groups like "1 000" or "1 000 000" (including NBSP).
    var cleaned = String(input).replace(/(\d)[\u00A0\u202F ]+(?=\d{3}(?!\d))/g, "$1")
    // Convert decimal commas outside multi-argument function calls to dots.
    var tokens = []
    var i = 0
    var n = cleaned.length
    var callDepth = 0
    var parenStack = []
    while (i < n) {
        var c = cleaned[i]
        if (c === " " || c === "\t" || c === "\u00A0" || c === "\u202F") { i++; continue }
        if (c >= "0" && c <= "9" || c === "." || (c === "," && callDepth === 0 && i + 1 < n && cleaned[i + 1] >= "0" && cleaned[i + 1] <= "9")) {
            var start = i
            var dotCount = 0
            var raw = ""
            // "1,000" and "1,234,567.89" group thousands; "3,14" and "0,125" are decimal commas.
            // In "max(1,500)" the comma stands between two numbers, in "max(1.500, 2)" the point never does.
            var grouped = callDepth === 0 || decimal === "," ? groups.exec(cleaned.slice(i)) : null
            if (grouped) { raw = grouped[0].replace(/[.,]/g, ""); i += grouped[0].length }
            while (i < n) {
                var ch = cleaned[i]
                if (ch >= "0" && ch <= "9") { raw += ch; i++ }
                else if (ch === "." || (ch === "," && callDepth === 0 && i + 1 < n && cleaned[i + 1] >= "0" && cleaned[i + 1] <= "9")) {
                    dotCount++; raw += "."; i++
                } else break
            }
            if (i < n && (cleaned[i] === "e" || cleaned[i] === "E") && i + 1 < n && (cleaned[i + 1] >= "0" && cleaned[i + 1] <= "9" || cleaned[i + 1] === "+" || cleaned[i + 1] === "-")) {
                raw += cleaned[i]; i++
                if (cleaned[i] === "+" || cleaned[i] === "-") { raw += cleaned[i]; i++ }
                while (i < n && cleaned[i] >= "0" && cleaned[i] <= "9") { raw += cleaned[i]; i++ }
            }
            if (dotCount > 1 || raw === ".") throw new Error("Invalid number: " + cleaned.slice(start, i))
            tokens.push({ type: "num", value: parseFloat(raw) })
            continue
        }
        if (/[a-zA-Z_]/.test(c)) {
            var start2 = i
            while (i < n && /[a-zA-Z_0-9]/.test(cleaned[i])) i++
            tokens.push({ type: "ident", value: cleaned.slice(start2, i).toLowerCase() })
            continue
        }
        if (c === "×") { tokens.push({ type: "op", value: "*" }); i++; continue }
        if (c === "−") { tokens.push({ type: "op", value: "-" }); i++; continue }
        if (c === "÷") { tokens.push({ type: "op", value: "/" }); i++; continue }
        if (c === "(") {
            var prev = tokens.length ? tokens[tokens.length - 1] : null
            var isMulti = !!prev && prev.type === "ident" && MULTI_FUNCTIONS.hasOwnProperty(prev.value)
            parenStack.push(isMulti)
            if (isMulti) callDepth++
            tokens.push({ type: "op", value: "(" })
            i++
            continue
        }
        if (c === ")") {
            if (parenStack.length && parenStack.pop()) callDepth = Math.max(0, callDepth - 1)
            tokens.push({ type: "op", value: ")" })
            i++
            continue
        }
        if ("+-*/^%!,".indexOf(c) !== -1) {
            tokens.push({ type: "op", value: c })
            i++
            continue
        }
        throw new Error("Unrecognized character: '" + c + "'")
    }
    return tokens
}

function factorial(x) {
    if (Math.floor(x) !== x || x < 0) throw new Error("Factorial is only defined for non-negative integers")
    if (x > 170) throw new Error("Number too large for factorial")
    var r = 1
    for (var i = 2; i <= x; i++) r *= i
    return r
}

function parse(tokens) {
    var pos = 0
    function peek() { return tokens[pos] }
    function next() { return tokens[pos++] }
    function isOp(t, v) { return !!t && t.type === "op" && t.value === v }

    function parseExpression() { return parseAdditive() }

    function parseAdditive() {
        var left = parseMultiplicative()
        while (isOp(peek(), "+") || isOp(peek(), "-")) {
            var op = next().value
            var start = pos
            var right = parseMultiplicative()
            if (isPercentage(start, pos)) right *= left // 100 + 10% is 110
            left = op === "+" ? left + right : left - right
        }
        return left
    }

    // Whether these tokens are "10%" or "(2+3)%" and nothing more.
    function isPercentage(from, to) {
        if (!isOp(tokens[to - 1], "%")) return false
        if (to - from === 2) return tokens[from].type === "num"
        var depth = 0
        for (var i = from; i < to - 1; i++) {
            depth += isOp(tokens[i], "(") ? 1 : isOp(tokens[i], ")") ? -1 : 0
            if (depth === 0) return i === to - 2 && i > from
        }
        return false
    }

    function startsOperand(t) {
        return !!t && (t.type === "num" || t.type === "ident" || isOp(t, "("))
    }

    function parseMultiplicative() {
        var left = parseImplicit()
        while (isOp(peek(), "*") || isOp(peek(), "/") || (isOp(peek(), "%") && startsOperand(tokens[pos + 1]))) {
            var op = next().value
            var right = parseImplicit()
            if (op === "*") {
                left = left * right
            } else if (op === "/") {
                if (right === 0) throw new Error("Division by zero")
                left = left / right
            } else {
                if (right === 0) throw new Error("Division by zero")
                left = left % right
            }
        }
        return left
    }

    function parseImplicit() {
        var left = parseUnary()
        while (peek() && (peek().type === "ident" || isOp(peek(), "("))) {
            var right = parseUnary()
            left = left * right
        }
        return left
    }

    function parseUnary() {
        if (isOp(peek(), "-")) { next(); return -parseUnary() }
        if (isOp(peek(), "+")) { next(); return parseUnary() }
        return parsePower()
    }

    function parsePower() {
        var left = parsePostfix()
        if (isOp(peek(), "^")) {
            next()
            var right = parseUnary()
            left = Math.pow(left, right)
        }
        return left
    }

    function parsePostfix() {
        var left = parsePrimary()
        while (isOp(peek(), "!") || (isOp(peek(), "%") && !startsOperand(tokens[pos + 1]))) {
            var op = next().value
            left = op === "!" ? factorial(left) : left / 100
        }
        return left
    }

    function parsePrimary() {
        var t = peek()
        if (!t) throw new Error("Incomplete expression")
        if (t.type === "num") { next(); return t.value }
        if (isOp(t, "(")) {
            next()
            var v = parseExpression()
            if (!isOp(peek(), ")")) throw new Error("Missing closing parenthesis")
            next()
            return v
        }
        if (t.type === "ident") {
            next()
            if (isOp(peek(), "(")) {
                next()
                var args = [parseExpression()]
                while (isOp(peek(), ",")) { next(); args.push(parseExpression()) }
                if (!isOp(peek(), ")")) throw new Error("Missing closing parenthesis")
                next()
                if (FUNCTIONS.hasOwnProperty(t.value)) return FUNCTIONS[t.value](args[0])
                if (MULTI_FUNCTIONS.hasOwnProperty(t.value)) return MULTI_FUNCTIONS[t.value].apply(null, args)
                throw new Error("Unknown function: " + t.value)
            }
            if (CONSTANTS.hasOwnProperty(t.value)) return CONSTANTS[t.value]
            if (FUNCTIONS.hasOwnProperty(t.value) || MULTI_FUNCTIONS.hasOwnProperty(t.value)) {
                throw new Error("'" + t.value + "' is a function, use " + t.value + "(...)")
            }
            throw new Error("Unknown symbol: '" + t.value + "'")
        }
        throw new Error("Invalid expression near '" + t.value + "'")
    }

    if (tokens.length === 0) throw new Error("Empty expression")
    var result = parseExpression()
    if (pos < tokens.length) throw new Error("Unexpected characters after expression: '" + tokens[pos].value + "'")
    return result
}

function formatResult(n) {
    if (typeof n !== "number" || isNaN(n)) throw new Error("Undefined result")
    if (!isFinite(n)) return n > 0 ? "∞" : "-∞"
    if (Number.isInteger(n) && Math.abs(n) < 1e15) return n.toString()
    var s = n.toPrecision(12)
    var expIdx = s.indexOf("e")
    if (expIdx !== -1) {
        var mant = s.slice(0, expIdx)
        if (mant.indexOf(".") !== -1) mant = mant.replace(/0+$/, "").replace(/\.$/, "")
        s = mant + s.slice(expIdx)
    } else if (s.indexOf(".") !== -1) {
        s = s.replace(/0+$/, "").replace(/\.$/, "")
    }
    return s
}

function evaluate(expr, decimal) {
    try {
        var tokens = tokenize(expr, decimal)
        var result = parse(tokens)
        return { ok: true, value: result, display: formatResult(result) }
    } catch (e) {
        return { ok: false, error: e.message || "Invalid expression" }
    }
}
