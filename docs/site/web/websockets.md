# WebSockets

An agent connects to WebSocket servers with `golem.Socket`, sends messages and receives them. Golem holds the connection for the agent and connects again after a crash.

## A chat client

<!-- snippet: docs/snippets/web/src/chat.blood#chat -->
```blood
/// Talks to a chat server over a WebSocket.
@derive(golem.Agent)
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

With a test server that greets with `hello <X-Name>`, repeats each message, and closes with 4001 after `bye`:

```shell
$ golem agent invoke 'Chat("lobby")' talk '"ws://127.0.0.1:18080/socket"' '["hi", "how are you"]'
{ ok: ["hello blood", "hi", "how are you"] }
$ golem agent invoke 'Chat("lobby")' talk '"ws://127.0.0.1:18080/socket"' '["hi", "bye"]'
{ ok: ["hello blood", "hi", "closed: 4001 see you"] }
$ golem agent invoke 'Chat("lobby")' talk '"ws://127.0.0.1:1/socket"' '["hi"]'
{ error: { why: "no connection: IO error: Connection refused (os error 111)" } }
```

## A socket lives in one method

`golem.Socket.connect(url, headers, report_loss)` opens a connection to a `ws://` or `wss://` URL, with the headers on the request that opens it. A `Socket` is linear: `defer golem.Socket.close(move socket)` right after `connect` closes it at the end of the method. Keep the whole conversation inside one method, since a wait on the socket cannot outlive the invocation that started it.

## Messages are texts or bytes

- `send_text(text)`, `send_json(value)` for a value with `std.Json`, and `send(.Binary(bytes))` send one message each.
- `receive(mut cx.io)` waits for the next `golem.SocketMessage`, which is `.Text(str)` or `.Binary(Vec<u8>)`.
- `receive_within(mut cx.io, time)` waits at most `time` and returns `.None` when nothing came. Many servers never say that they are done, so this is how to stop listening. Times below a millisecond count as one millisecond.
- `goodbye(code, reason)` tells the server why the connection ends; 1000 means that all is well.

## The server can end the connection

`golem.SocketError` has three cases:

- `Closed { code, reason }`: the server closed the connection. The test server sends 4001 and "see you".
- `SessionLost`: the agent recovered from a crash and asked to hear about it, see below.
- `Failed(why)`: anything else, such as a server that does not listen.

## After a crash, Golem connects again

An agent that crashes in the middle of a conversation starts again from its log, and Golem opens a new connection for the socket. The server sees a new client. When that breaks the protocol, connect with `report_loss: true`: the next call on the socket then fails with `SocketError.SessionLost`, and the agent can start over.

## Wait for a message and for something else

`socket.start_receive()` returns a `golem.SocketWait`, whose `op()` goes into `cx.io.any([..])` together with a timer, a promise or an HTTP call. Put the socket first in the list: when several are ready at once, the first one counts, and a message that has arrived is lost if the wait is closed instead of taken with `wait`.

## A long conversation holds the agent

Golem 1.6 runs one call of an agent at a time. A method that listens to a socket for an hour keeps every other call to that agent waiting for an hour. Let such a method return what it has and be called again, or give the listening to an agent of its own.
