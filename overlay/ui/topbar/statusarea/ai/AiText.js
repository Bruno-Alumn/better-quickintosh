.pragma library

// What the assistant does with text, without a window or a network: tested by tools/tests/test_services.py.

// How much of a conversation goes to a service, in characters (about four to a token), and of one output of a tool.
var CONVERSATION = 400000
var OUTPUT = 20000

function isNative(message) {
    return !!(message.nativeToolCalls || message.nativeToolResults || message.nativeFunctionResponses) || message.nativeToolCallId !== undefined
}

// The format whose service made or was given this message; "" for plain text, which all of them take.
function formatOf(message) {
    if (message.nativeToolCalls) return message.nativeProvider || "openai"
    if (message.nativeToolResults) return "anthropic"
    if (message.nativeFunctionResponses) return "gemini"
    return message.nativeToolCallId !== undefined ? "openai" : ""
}

function outputOf(message) {
    const results = message.nativeToolResults || (message.nativeFunctionResponses || []).map(part => part.functionResponse.response.result)
    if (message.nativeToolCallId !== undefined) return String(message.content)
    return results.map(result => typeof result === "object" ? result.content : result).join("\n")
}

function describe(call) {
    const args = call.args || {}
    return call.name + ": " + (args.command || args.path || JSON.stringify(args))
}

function hasText(message) {
    return String(message.content || "").trim() !== ""
}

// A message as text, for a service that did not make it and for a list of what was said.
function plain(message) {
    if (message.nativeToolCalls) {
        const calls = message.nativeToolCalls.map(call => "[" + describe(call) + "]").join("\n")
        return { role: "assistant", content: (hasText(message) ? message.content + "\n" : "") + calls }
    }
    if (isNative(message)) return { role: "user", content: "[Tool output]\n" + outputOf(message) }
    return { role: message.role, content: message.content }
}

// What a service of `format` is sent. Every one of them refuses a message without text, and calls that another
// one made. The start is left out when there is too much, up to a question, so that no call loses its result.
function prepare(messages, format, tools, limit) {
    const kept = messages
        .map(message => isNative(message) && !(tools && formatOf(message) === format) ? plain(message) : message)
        .filter(message => isNative(message) || hasText(message))
    const sizes = kept.map(message => JSON.stringify(message).length)
    const asks = kept.map(message => message.role === "user" && !isNative(message) && !/^\[Tool output\]\n/.test(message.content))
    let total = sizes.reduce((sum, size) => sum + size, 0), from = 0
    const last = asks.lastIndexOf(true)
    while (total > (limit || CONVERSATION) && from < last) {
        do total -= sizes[from++]; while (from < last && !asks[from])
    }
    return kept.slice(from)
}

// The rows of the window for a saved conversation.
function entries(messages) {
    return messages.map(message => {
        if (message.nativeToolCalls) return { role: "assistant", content: message.content || "" }
        if (isNative(message)) return { role: "tool", content: fenced(outputOf(message)) }
        const output = /^\[Tool output\]\n([\s\S]*?)(\n\nPlease continue based on this output\.)?$/.exec(message.content)
        return output ? { role: "tool", content: fenced(output[1]) } : { role: message.role, content: String(message.content || "") }
    }).filter(entry => entry.content !== "")
}

function clip(text, limit) {
    const most = limit || OUTPUT
    if (text.length <= most) return text
    const half = Math.floor(most / 2)
    return text.slice(0, half) + "\n[… " + (text.length - 2 * half) + " characters left out …]\n" + text.slice(-half)
}

// A block of code whose fence is longer than any in the text.
function fenced(text) {
    const longest = Math.max(2, ...(String(text).match(/`+/g) || []).map(run => run.length))
    const fence = "`".repeat(longest + 1)
    return fence + "\n" + text + "\n" + fence
}

// Markdown for a TextEdit. It would run HTML and fetch pictures: an answer that repeats a web page or a file
// could send what was said to any server that way. Text that is not surely code loses both; in code a mark
// that cannot be seen (U+2060) keeps what could load something from being read as a tag. Where a fence belongs to
// a list or a quotation it is not sure what is code: no tag at all there.
function safeMarkdown(text) {
    const doubtful = /^(?:[ \t]+|[ \t]*(?:[-*+>]|\d+[.)]).*)(?:`{3}|~{3})/m.test(text)
    const outside = part => part.replace(/!+(?=\[)/g, "").replace(/<(?=[a-zA-Z\/!?])/g, "&lt;")
    const inside = part => part.replace(/!(?=\[)/g, "!\u2060").replace(/<(?=[a-zA-Z\/!?][^>]*(src|href|background|style|url))/gi, "<\u2060")
        .replace(doubtful ? /<(?=[a-zA-Z\/!?])/g : /<(?=(img|style|link|table|body|source|object|iframe)\b)/gi, "<\u2060")
    let fence = ""
    return String(text).split("\n").map(line => {
        const mark = /^ {0,3}(`{3,}|~{3,})/.exec(line)
        if (fence) {
            if (mark && mark[1][0] === fence[0] && mark[1].length >= fence.length && line.trim() === mark[1]) fence = ""
            return inside(line)
        }
        if (mark && !(mark[1][0] === "`" && line.trim().slice(mark[1].length).includes("`"))) {
            fence = mark[1]
            return inside(line)
        }
        return line.split(/(`[^`\\]+`)/).map((part, i) => i % 2 ? inside(part) : outside(part)).join("")
    }).join("\n")
}

// Only what a browser or a mail program opens.
function isLink(url) {
    return /^(https?:\/\/|mailto:)/i.test(String(url))
}
