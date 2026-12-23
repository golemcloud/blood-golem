---
name: golem-websocket-blood
description: Connects a Blood Golem actor (agent) to a WebSocket server with `golem.Socket`, sends text, JSON or binary messages, receives them with or without a time limit, waits for a message together with other things, and closes with a code. Use when the user wants an actor to talk to a WebSocket or wss:// API, a chat or market feed, live updates from a server, or a socket client.
---

# WebSocket clients

`golem.Socket` is a connection from the actor to a server, which Golem holds for the actor.

<!-- snippet: docs/snippets/web/src/chat.blood#chat -->
```blood
/// Talks to a chat server over a WebSocket.
@derive(golem.Actor)
pub service Chat {
    fn new(room: str) -> Vec<str>

    /// Sends the lines, and returns what the server sends until it is quiet for a second.
    fn talk(mut cx: golem.Cx<Vec<str>>, url: str, lines: Vec<str>) -> Vec<str> fails { golem.Cancelled, FetchFailed }

    /// Everything said in this room so far.
    fn heard(log: Vec<str>) -> Vec<str>
}

pub layer Chat.Live: Chat needs { golem.Api } {
    fn new(room: str) -> Vec<str> { [] }

    fn talk(mut cx: golem.Cx<Vec<str>>, url: str, lines: Vec<str>) -> Vec<str> fails { golem.Cancelled, FetchFailed } {
        let out: Vec<str> = []
        try {
            // Headers go with the request that opens the connection.
            let socket = golem.Socket.connect(url, [("X-Name", "blood")])?
            defer golem.Socket.close(move socket)

            for line in lines { socket.send_text(line)? }
            loop {
                let next = socket.receive_within(mut cx.io, std.time.Duration { ns: 1_000_000_000 })?
                match next {
                    .Some(.Text(text)) => out.push(text.clone()),
                    .Some(.Binary(bytes)) => out.push("${bytes.len()} bytes"),
                    .None => break,
                }
            }
            socket.goodbye(1000, "done")?
        } catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            // The server ended the connection: keep what came before.
            golem.SocketError.Closed { code, reason } => out.push("closed: ${code} ${reason}"),
            golem.SocketError.SessionLost => fail FetchFailed { why: "the connection was lost in a restart" },
            golem.SocketError.Failed(why) => fail FetchFailed { why: why.clone() },
        }
        cx.with_state { mut log => for line in out { log.push(line.clone()) } }
        out
    }

    fn heard(log: Vec<str>) -> Vec<str> { log.clone() }
}
```

## The calls

- `golem.Socket.connect(url, headers, report_loss)` opens `ws://` or `wss://`. `headers` go with the opening request. `Socket` is linear: `defer golem.Socket.close(move socket)`.
- `send_text`, `send_json(value)` (with `std.Json`) and `send(.Binary(bytes))` send one message each.
- `receive(mut cx.io)` waits for the next `golem.SocketMessage`, `.Text(str)` or `.Binary(Vec<u8>)`. `receive_within(mut cx.io, time)` returns `.None` when nothing came in time; that is how to notice that a server has said all it will.
- `goodbye(code, reason)` tells the server why the connection ends, 1000 when all is well. `close` then lets go of it.
- `golem.SocketError` is `Closed { code, reason }` when the server ended the connection (the test server above sends 4001 "see you"), `SessionLost`, or `Failed(why)`, for example when nobody listens.

## Gotchas

- Open, use and close the socket in one method: a wait on it cannot outlive the invocation that started it.
- When the actor recovers from a crash, Golem connects again by itself, and the server sees a new connection. When that is wrong for the protocol, pass `report_loss: true`: the actor then gets `SocketError.SessionLost` and decides itself.
- To wait for a message and for something else, such as a promise or a timer, `socket.start_receive()` returns a `golem.SocketWait` with an `op` for `cx.io.any([..])`. Put its `op` first: when both are ready, a message that you `close` instead of taking with `wait` is lost.
- The actor runs one call at a time, so a method that listens for a long time holds every other call of the actor in the queue. Return what you have, and call again.
