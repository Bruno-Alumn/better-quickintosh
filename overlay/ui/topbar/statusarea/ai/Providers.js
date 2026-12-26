.pragma library

// How each kind of provider differs. For every format:
//   url, headers, body      the request; `messages` are the conversation's own, `tools` those of AiToolSchema or null
//   prefix, read, toolStop  the streamed reply: what starts a line with an event, how an event adds to the reply
//                           (`stop`, once it is over, says why), and the reason that asks for the calls to be run;
//                           "" where calls come without one
//   full                    the reason that says the reply is cut at its longest
//   results                 the messages that hand the output of tools back
//   question, answer        a short request without a stream

// Text that is only blank is refused, for example the line ends before a call.
function textOf(message) {
    return String(message.content || "").trim() === "" ? "" : message.content
}

function openaiMessage(message) {
    if (message.nativeToolCalls) {
        return {
            role: "assistant",
            content: textOf(message) || null,
            tool_calls: message.nativeToolCalls.map(call => ({ id: call.id, type: "function", function: { name: call.name, arguments: JSON.stringify(call.args) } }))
        }
    }
    if (message.nativeToolCallId !== undefined) return { role: "tool", tool_call_id: message.nativeToolCallId, content: message.content }
    return { role: message.role, content: message.content }
}

function anthropicMessage(message) {
    if (message.nativeToolCalls) {
        const calls = message.nativeToolCalls.map(call => ({ type: "tool_use", id: call.id, name: call.name, input: call.args }))
        return { role: "assistant", content: textOf(message) ? [{ type: "text", text: message.content }].concat(calls) : calls }
    }
    return { role: message.role, content: message.nativeToolResults || message.content }
}

function geminiMessage(message) {
    if (message.nativeToolCalls) {
        const calls = message.nativeToolCalls.map(call => {
            const part = { functionCall: { name: call.name, args: call.args } }
            if (call.signature) part.thoughtSignature = call.signature // Gemini 3 refuses its own call without it
            return part
        })
        return { role: "model", parts: textOf(message) ? [{ text: message.content }].concat(calls) : calls }
    }
    return { role: message.role === "assistant" ? "model" : "user", parts: message.nativeFunctionResponses || [{ text: message.content }] }
}

var formats = {
    anthropic: {
        url: endpoint => endpoint,
        headers: key => ({ "x-api-key": key, "anthropic-version": "2023-06-01" }),
        body: (model, system, messages, tools) => ({
            model, max_tokens: 8192, stream: true, system,
            messages: messages.map(anthropicMessage),
            tools: tools.map(tool => ({ name: tool.name, description: tool.description, input_schema: tool.parameters }))
        }),
        prefix: "data: ",
        read(event, reply) {
            const delta = event.delta
            if (event.type === "content_block_start" && event.content_block && event.content_block.type === "tool_use")
                reply.calls[event.index] = { id: event.content_block.id, name: event.content_block.name, json: "" }
            if (event.type === "content_block_delta" && delta) {
                if (delta.type === "text_delta" && delta.text) reply.text(delta.text)
                if (delta.type === "input_json_delta" && reply.calls[event.index]) reply.calls[event.index].json += delta.partial_json || ""
            }
            if (event.type === "message_delta" && delta && delta.stop_reason) reply.stop = delta.stop_reason
            if (event.type === "error" && event.error) reply.error(event.error.message)
        },
        toolStop: "tool_use",
        full: "max_tokens",
        results: results => [{ role: "user", nativeToolResults: results.map(result => ({ type: "tool_result", tool_use_id: result.id, content: result.output })) }],
        question: (model, content) => ({ model, max_tokens: 20, messages: [{ role: "user", content }] }),
        answer: reply => reply.content[0].text
    },
    openai: {
        url: endpoint => endpoint,
        headers: key => ({ Authorization: "Bearer " + key }),
        body(model, system, messages, tools) {
            const body = { model, messages: [{ role: "system", content: system }].concat(tools ? messages.map(openaiMessage) : messages), stream: true }
            if (tools) body.tools = tools.map(tool => ({ type: "function", function: { name: tool.name, description: tool.description, parameters: tool.parameters } }))
            return body
        },
        prefix: "data: ",
        read(event, reply) {
            if (event.error) return reply.error(event.error.message || event.error)
            const choice = (event.choices || [])[0]
            if (!choice) return // the count of tokens
            const delta = choice.delta
            if (delta && delta.content) reply.text(delta.content)
            for (const part of delta && delta.tool_calls || []) {
                const at = part.index || 0
                const call = reply.calls[at] = reply.calls[at] || { id: "", name: "", json: "" }
                if (part.id) call.id = part.id
                if (part.function && part.function.name) call.name += part.function.name
                if (part.function && part.function.arguments) call.json += part.function.arguments
            }
            if (choice.finish_reason) reply.stop = choice.finish_reason
        },
        toolStop: "tool_calls",
        full: "length",
        results: results => results.map(result => ({ role: "tool", nativeToolCallId: result.id, content: result.output })),
        question: (model, content) => ({ model, messages: [{ role: "user", content }] }), // newer models refuse max_tokens,
        answer: reply => reply.choices[0].message.content
    },
    gemini: {
        url: (endpoint, model, key, stream) => endpoint + "/models/" + model + (stream ? ":streamGenerateContent?alt=sse" : ":generateContent"),
        headers: key => ({ "x-goog-api-key": key }), // not in the address, which ends up in logs
        body: (model, system, messages, tools) => ({
            contents: messages.map(geminiMessage),
            systemInstruction: { parts: [{ text: system }] },
            tools: [{ functionDeclarations: tools }]
        }),
        prefix: "data: ",
        read(event, reply) {
            if (event.error) return reply.error(event.error.message)
            const refused = event.promptFeedback && event.promptFeedback.blockReason
            if (refused) return reply.error(refused)
            const candidate = (event.candidates || [])[0]
            if (!candidate) return
            if (candidate.finishReason) reply.stop = candidate.finishReason
            for (const part of candidate.content && candidate.content.parts || []) {
                if (part.text && !part.thought) reply.text(part.text)
                if (part.functionCall) reply.calls[Object.keys(reply.calls).length] = { name: part.functionCall.name, args: part.functionCall.args, signature: part.thoughtSignature }
            }
        },
        toolStop: "",
        full: "MAX_TOKENS",
        results: results => [{ role: "user", nativeFunctionResponses: results.map(result => ({ functionResponse: { name: result.name, response: { result: result.output } } })) }],
        question: (model, text) => ({ contents: [{ role: "user", parts: [{ text }] }] }),
        answer: reply => reply.candidates[0].content.parts[0].text
    },
    ollama: {
        url: endpoint => endpoint + "/api/chat",
        headers: () => ({}),
        body: (model, system, messages) => ({ model, messages: [{ role: "system", content: system }].concat(messages), stream: true }),
        prefix: "",
        read(event, reply) {
            if (event.error) return reply.error(event.error)
            if (event.done) reply.stop = event.done_reason || "stop"
            if (event.message && event.message.content) reply.text(event.message.content)
        },
        toolStop: "",
        full: "length",
        question: (model, content) => ({ model, messages: [{ role: "user", content }], stream: false }),
        answer: reply => reply.message.content
    }
}
