# Language models

An agent talks to a language model through the HTTP API of its provider: the key is a secret, the messages are JSON, and a streamed answer reaches the caller piece by piece. Because the conversation is the agent's state, it survives restarts.

Blood has no port of Golem's `golem-ai` libraries, so the agent calls the API itself. The example speaks OpenAI's chat completions, `POST /chat/completions`, which many providers and local model servers also offer.

## A chat agent

<!-- snippet: docs/snippets/web/src/assistant.blood#assistant -->
```blood
/// A conversation with a model. The state is the conversation so far, so it survives restarts.
@derive(golem.Agent)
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

The settings say where the model is:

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

```shell
$ golem agent invoke 'Assistant("kitchen")' ask '"When is bread baked?"'
{ ok: { role: "assistant", content: "Bread is baked at dawn." } }
$ golem agent invoke 'Assistant("kitchen")' ask_streaming '"And with cream?"'
$.ok: { ok: "Bread " }
$.ok: { ok: "is " }
$.ok: { ok: "baked " }
...
```

::: info
These answers come from a small local server that speaks the same protocol as OpenAI, not from a real model.
:::

## The key stays with Golem

`api_key` is a `golem.Secret<str>`. It holds no value: `reveal()` asks Golem for the current one, right before the request. Keep the key out of the state, the results and the logs. In `golem.yaml`, settings keep the names of the fields (`base_url`), and the path of a secret is in lower camel case (`apiKey`). `secretDefaults` gives a value for development:

<!-- snippet: docs/snippets/web/golem.yaml#secret -->
```yaml
secretDefaults:
  local:
    apiKey: "test-key"
```

A real key goes in with the command line, from a file or another program, so that it is neither in `golem.yaml` nor in the history of the shell. Without `--value-stdin`, the command asks for the value with hidden input:

```shell
golem secret create apiKey --type string --value-stdin < key.txt
golem secret update apiKey --value-stdin < key.txt
```

`key.txt` holds the key on one line, plain as `sk-proj-…` or quoted as JSON, `"sk-proj-…"`: both give the agent the same text. The agent sees a new value at its next `reveal`; it needs no restart.

::: warning
Golem records every HTTP request of an agent in its oplog, with all headers, `Authorization` too. `golem agent oplog` shows the key, and so does every oplog processor that the environment sends the oplog to. The secret keeps the key out of the code, the manifest and the state, not out of the oplog. Prefer keys that you can revoke, or tokens that expire soon.
:::

## std.Json writes and reads the provider's JSON

The structs name only what the agent sends and reads. Decoding skips the fields that a struct does not name, such as `id` and `usage`, and an `Option` field may be missing:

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

/// The parts of the answer that the agent reads. Unknown fields are skipped.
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

`start_chat` sends the conversation and checks the status:

<!-- snippet: docs/snippets/web/src/assistant.blood#request -->
```blood
/// Sends the conversation with the question to the model.
fn start_chat(
    mut io: golem.Io,
    history: Vec<Message>,
    stream: bool,
) -> golem.HttpResponse needs { golem.Api } fails { golem.Cancelled, ModelFailed } {
    let config = golem.settings<ModelConfig>() catch { _ => fail ModelFailed { why: "the model is not configured" } }
    // Golem keeps the key; the agent asks for it right before it needs it.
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

`ask` sends the history with the question, and stores both only when the answer has come. A declared failure such as `ModelFailed` keeps every change that the method made to the state before it, so a question pushed first would stay in the history after a 401, and a retry would add it a second time:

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

## A streamed answer is a stream of server-sent events

With `"stream": true` the provider answers with `text/event-stream`: lines that start with `data: `, each with a small piece of the answer, and `data: [DONE]` at the end. The agent reads the body part by part with `next`, and a part can end anywhere, also in the middle of a line or of a character. So it keeps the bytes, and cuts them into lines at the byte 10, which is never a part of another character in UTF-8:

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

A test without Golem proves that a character survives the cut:

<!-- snippet: docs/snippets/web/src/web_tests.blood#events-test -->
```blood
test "streamed deltas survive parts that end inside a line or a character" {
    let body = std.bytes.of_str("data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"crème\"}}]}\n\ndata: [DONE]\n\n")
    // Cuts the body in the middle of `è`, which takes two bytes.
    let cut = body.index_of(0xC3u8)? + 1

    let pending: Vec<u8> = body[0..cut].to_vec()
    let done = false
    assert take_events(mut pending, mut done) == []
    pending.push_bytes(body[cut..body.len()])
    assert take_events(mut pending, mut done) == ["crème"]
    assert done
}
```

The method answers with a stream of its own and writes each piece as soon as it arrives:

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

Until `answer.open` the method can still fail with `ModelFailed`, for example when the provider answers 401. After it, the caller learns of a problem from the items: a stream that ends without `data: [DONE]` gets `.Err("the answer broke off")` as its last item, so that a cut answer never looks complete. Only an answer that reached `data: [DONE]` goes into the history, with its question; a broken one leaves the history as it was. Golem gives a method 30 seconds after its answer, or after its last stream has ended, and then interrupts and restarts it, so keep the work after the stream short. See [streams between agents](../streams/agent-streams.md).

## Other providers

Each provider has its own format, and only `ChatRequest`, the answer types and `take_events` change. Anthropic's `POST /v1/messages`, for example, takes the key in an `x-api-key` header and streams `content_block_delta` events.
