---
name: golem-add-llm-blood
description: Adds a language model to a Blood Golem actor (agent) by calling the provider's HTTP API with `golem.HttpRequest`, the API key in a `golem.Secret`, JSON with `std.Json`, and a streamed answer that the actor passes on as a `golem.Stream<Result<str, str>>`. Use when the user wants an LLM, ChatGPT, OpenAI, Anthropic, Ollama or another model in an actor, a chat actor with memory, AI completions, or tokens streamed as they arrive.
---

# A language model in a Blood actor

Blood has no port of Golem's `golem-ai` libraries. An actor calls the provider's HTTP API directly. This works with every provider that has one; the example speaks OpenAI's `POST /chat/completions`, which many providers and local servers such as Ollama also offer.

Keep the conversation in the state: Golem then keeps it across restarts, and each question sends the history with it.

<!-- snippet: docs/snippets/web/src/assistant.blood#assistant -->
```blood
/// A conversation with a model. The state is the conversation so far, so it survives restarts.
@derive(golem.Actor)
pub service Assistant {
    /// Golem fills in `settings`; callers pass only the name.
    fn new(name: str, settings: golem.Settings<ModelConfig>) -> Vec<Message>

    /// Asks the model, and returns its whole answer.
    fn ask(mut cx: golem.Cx<Vec<Message>>, question: str) -> Message fails { golem.Cancelled, ModelFailed }

    /// Asks the model, and returns its answer as it is written, piece by piece. The
    /// last item is a failure when the answer broke off.
    fn ask_streaming(
        mut cx: golem.Cx<Vec<Message>>,
        question: str,
        mut answer: golem.Answer<golem.Stream<Result<str, str>>>,
    ) fails { golem.Cancelled, ModelFailed }

    fn history(chat: Vec<Message>) -> Vec<Message>
}
```

## Settings and the key

<!-- snippet: docs/snippets/web/src/assistant.blood#config -->
```blood
/// Where the model is. `golem.yaml` sets `base_url` and `model`; the key is a secret.
@derive(golem.Config)
pub struct ModelConfig {
    /// Such as `https://api.openai.com/v1`.
    pub base_url: str,
    pub model: str,
    pub api_key: golem.Secret<str>,
}
```

<!-- snippet: docs/snippets/web/golem.yaml#settings -->
```yaml
agents:
  Assistant:
    config:
      base_url: "http://127.0.0.1:18091/v1"
      model: "small-model"
```

Settings keep the field names (`base_url`), and a secret's path is in lower camel case (`apiKey`). For development, `secretDefaults` in golem.yaml gives the secret a value:

<!-- snippet: docs/snippets/web/golem.yaml#secret -->
```yaml
secretDefaults:
  local:
    apiKey: "test-key"
```

For a real key, create the secret from a file or another program instead, so that it is neither in the manifest nor in the shell history. Without `--value-stdin` the command asks for the value with hidden input. The actor sees a new value at its next `reveal`:

```shell
golem secret create apiKey --type string --value-stdin < key.txt
golem secret update apiKey --value-stdin < key.txt
```

The file holds the key on one line, plain (`sk-proj-…`) or as a JSON string (`"sk-proj-…"`); both work.

## The request

`std.Json` writes and reads the provider's JSON. Decoding skips fields that the struct does not name, so a struct holds only what the actor reads. An `Option` field may be missing.

<!-- snippet: docs/snippets/web/src/assistant.blood#wire -->
```blood
/// A message of the chat, as the provider's JSON has it.
@derive(std.Json, golem.Schema, Eq, Show)
pub struct Message {
    pub role: str,
    pub content: str,
}

/// The body of `POST /chat/completions`. Fields that a provider adds are left out.
@derive(std.Json)
pub struct ChatRequest {
    pub model: str,
    pub messages: Vec<Message>,
    pub stream: bool,
}

/// The parts of the answer that the actor reads. Unknown fields are skipped.
@derive(std.Json)
pub struct ChatAnswer { pub choices: Vec<Choice> }

@derive(std.Json)
pub struct Choice { pub message: Message }

/// One event of a streamed answer: `data: {"choices":[{"delta":{"content":"Hel"}}]}`.
@derive(std.Json)
pub struct ChatChunk { pub choices: Vec<ChunkChoice> }

@derive(std.Json)
pub struct ChunkChoice { pub delta: Delta }

/// The first delta has only a role, so `content` may be missing.
@derive(std.Json)
pub struct Delta { pub content: Option<str> }
```

<!-- snippet: docs/snippets/web/src/assistant.blood#request -->
```blood
/// Sends the conversation with the question to the model.
fn start_chat(
    mut io: golem.Io,
    history: Vec<Message>,
    stream: bool,
) -> golem.HttpResponse needs { golem.Api } fails { golem.Cancelled, ModelFailed } {
    let config = golem.settings<ModelConfig>() catch { _ => fail ModelFailed { why: "the model is not configured" } }
    // Golem keeps the key; the actor asks for it right before it needs it.
    let key = config.api_key.reveal() catch { _ => fail ModelFailed { why: "no API key" } }

    let body = ChatRequest { model: config.model.clone(), messages: history.clone(), stream }
    let answer = golem.HttpRequest.post("${config.base_url}/chat/completions")
        .header("Authorization", "Bearer ${key}")
        .json(body)
        .send(mut io) catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            e => fail ModelFailed { why: fetch_failed(e).why },
        }
    if !answer.is_ok() {
        let status = answer.status
        golem.HttpResponse.close(move answer)
        fail ModelFailed { why: "the provider answered ${status}" }
    }
    answer
}
```

Reveal the key right before the request, and never put it into the state, a result or a log line. The secret does not keep it out of the oplog: Golem records every HTTP request with all its headers, `Authorization` too, so `golem actor oplog` and every oplog processor of the environment see the key. Tell the user, and prefer revocable or short-lived keys.

Send the history with the question from a copy, and store both only when the whole answer has come. A declared failure such as `ModelFailed` keeps every state change made before it, so a question pushed first stays in the history after a 401, and a retry adds it again:

<!-- snippet: docs/snippets/web/src/assistant.blood#ask -->
```blood
fn ask(mut cx: golem.Cx<Vec<Message>>, question: str) -> Message fails { golem.Cancelled, ModelFailed } {
    // The state changes only at the end: a failed question leaves no trace in it,
    // because a declared failure keeps every change made before it.
    let asked = Message { role: "user", content: question.clone() }
    let history = cx.with_state { mut chat => chat.clone() }
    history.push(asked.clone())

    let answer = start_chat(mut cx.io, history, false)?
    defer golem.HttpResponse.close(move answer)

    let reply = answer.read_json<ChatAnswer>(mut cx.io) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail ModelFailed { why: "no answer of the expected form" },
    }
    if reply.choices.is_empty() { fail ModelFailed { why: "the model said nothing" } }
    let message = reply.choices[0].message.clone()
    cx.with_state { mut chat =>
        chat.push(asked.clone())
        chat.push(message.clone())
    }
    message
}
```

## A streamed answer

With `"stream": true` the provider sends server-sent events: lines `data: {..}`, and `data: [DONE]` at the end. The actor reads the body part by part with `HttpResponse.next`, cuts it into lines, and writes the text of each delta to its own stream as soon as it arrives. The items are `Result<str, str>`, so that an answer that broke off ends with `.Err(..)` instead of looking complete. Only an answer that reached `data: [DONE]` goes into the history. A part can end anywhere, also inside a line or a character, so keep the bytes and cut them at the byte 10:

<!-- snippet: docs/snippets/web/src/assistant.blood#events -->
```blood
/// Takes the complete lines out of `pending`, and returns the text of their deltas.
/// `done` turns true at `data: [DONE]`. Lines end at a byte 10, which is never a part
/// of another character in UTF-8, so a character that two parts share stays whole.
fn take_events(mut pending: Vec<u8>, mut done: bool) -> Vec<str> {
    let out: Vec<str> = []
    loop {
        let end = pending.index_of(10u8) ?? pending.len()
        if end == pending.len() { break }
        let line = std.text.from_utf8_lossy(pending[0..end]).trim()
        pending = pending[end + 1..].to_vec()

        if !line.starts_with("data:") { continue }
        let data = line[5..line.len()].trim()
        if data == "[DONE]" { done = true; break }
        let chunk = std.json.decode<ChatChunk>(data) catch { _ => continue }
        for c in chunk.choices { if c.delta.content is .Some(text) { out.push(text.clone()) } }
    }
    out
}
```

<!-- snippet: docs/snippets/web/src/assistant.blood#streaming -->
```blood
fn ask_streaming(
    mut cx: golem.Cx<Vec<Message>>,
    question: str,
    mut answer: golem.Answer<golem.Stream<Result<str, str>>>,
) fails { golem.Cancelled, ModelFailed } {
    let asked = Message { role: "user", content: question.clone() }
    let history = cx.with_state { mut chat => chat.clone() }
    history.push(asked.clone())

    // Until `answer.open` the method can still fail with `ModelFailed`.
    let response = start_chat(mut cx.io, history, true)?
    defer golem.HttpResponse.close(move response)

    let out = answer.open(mut cx.io)?
    errdefer golem.StreamWriter.abort(move out)

    let pending: Vec<u8> = []
    let done = false
    let listening = true
    let whole = ""
    while listening && !done {
        // A part of the body ends anywhere, also inside a line or a character.
        let part = response.next(mut cx.io) catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            _ => .None,
        }
        let .Some(bytes) = part else { break }
        pending.push_bytes(bytes.view_of())
        for text in take_events(mut pending, mut done) {
            whole.push(text)
            // `false`: the caller has gone, so stop reading.
            if !out.write(mut cx.io, .Ok(text.clone()))? { listening = false; break }
        }
    }

    if done {
        // Only a complete answer goes into the conversation, with its question.
        cx.with_state { mut chat =>
            chat.push(asked.clone())
            chat.push(Message { role: "assistant", content: whole.clone() })
        }
    } else if listening {
        // Without `data: [DONE]` the answer broke off. The last item says so.
        let _ = out.write(mut cx.io, .Err("the answer broke off"))?
    }
    golem.StreamWriter.finish(move out)
}
```

`golem actor invoke 'Assistant("kitchen")' ask_streaming '"When is bread baked?"'` prints the pieces as they come. Golem interrupts a method 30 seconds after its answer or after its last stream has ended, so a stream that stays open is fine, but long work after it is not (golem-streaming-agent-blood).

## Other providers

Change `ChatRequest`, the answer types and `take_events` to the provider's format: Anthropic's `POST /v1/messages`, for example, takes the key in an `x-api-key` header and streams `content_block_delta` events. Test against a small local server that speaks the same protocol before you spend tokens.
