---
name: golem-streaming-agent-blood
description: Declares, implements and calls Blood Golem actor (agent) methods that take or return `golem.Stream<T>`, including methods that answer first and then write (`golem.Answer`), transforms, nested and sibling streams, failures as items, passing a stream on, and streams on the command line. Use when the user wants streaming input or output, incremental results, progress updates, tokens as they arrive, large or endless sequences, or back-pressure between actors.
---

# Streams between actors

A `golem.Stream<T>` is a value that arrives item by item. It can be a parameter, a result, a field of a result, or an item of another stream. Golem records what a stream carried, so it survives a crash like any other value.

<!-- snippet: docs/snippets/web/src/words.blood#words -->
```blood
/// Works on texts that arrive word by word. The state counts the words it has seen.
@derive(golem.Actor)
pub service Words {
    fn new(name: str) -> u64

    /// Reads a stream to its end.
    fn count(mut cx: golem.Cx<u64>, move words: golem.Stream<str>) -> u64 fails { golem.Cancelled }

    /// Returns a stream: the method answers first, and then writes the items.
    fn countdown(mut cx: golem.Cx<u64>, from_: u32, mut answer: golem.Answer<golem.Stream<u32>>)
        fails { golem.Cancelled }

    /// Reads one stream and writes another at the same time.
    fn shout(mut cx: golem.Cx<u64>, move words: golem.Stream<str>, mut answer: golem.Answer<golem.Stream<str>>)
        fails { golem.Cancelled }

    /// Items that can be failures: the reader learns why the stream ended early.
    fn checked(mut cx: golem.Cx<u64>, move words: golem.Stream<str>, mut answer: golem.Answer<golem.Stream<Result<str, str>>>)
        fails { golem.Cancelled }

    /// Two streams at once: the long words, and the lengths of all words.
    fn measure(mut cx: golem.Cx<u64>, words: Vec<str>, mut answer: golem.Answer<(golem.Stream<str>, golem.Stream<u32>)>)
        fails { golem.Cancelled }

    /// Sends the words of `text` one by one, and stops when the caller says anything.
    fn spell(
        mut cx: golem.Cx<u64>,
        text: str,
        move interruptions: golem.Stream<str>,
        mut answer: golem.Answer<golem.Stream<str>>,
    ) fails { golem.Cancelled }

    /// Hands a stream on without reading it. Its items never pass through this actor.
    fn pass(seen: u64, move words: golem.Stream<str>) -> golem.Stream<str>
}
```

## Read: open, loop, close

A stream parameter is `move`. `golem.Stream.open` turns it into a `golem.Reader`, and `next` returns `.None` at the end.

<!-- snippet: docs/snippets/web/src/words.blood#read -->
```blood
fn count(mut cx: golem.Cx<u64>, move words: golem.Stream<str>) -> u64 fails { golem.Cancelled } {
    let input = golem.Stream.open(move words, mut cx.io)?
    defer golem.Reader.close(move input)

    let n = 0u64
    while next_word(mut cx.io, mut input)? is .Some(_) { n = n + 1 }
    cx.with_state { mut seen => seen = seen + n }
    n
}
```

`.None` does not tell why the stream ended: a writer that gave up or a caller that left ends it like one that is done. When a reader must notice an incomplete stream, let the items say so, as `Stream<Result<T, E>>` does below.

## Return: answer first, then write

A method that returns a stream it writes itself takes `mut answer: golem.Answer<golem.Stream<T>>` instead of a result. `answer.open` answers the caller and returns the writer; the method goes on writing.

<!-- snippet: docs/snippets/web/src/words.blood#write -->
```blood
fn countdown(mut cx: golem.Cx<u64>, from_: u32, mut answer: golem.Answer<golem.Stream<u32>>)
    fails { golem.Cancelled }
{
    let out = answer.open(mut cx.io)?
    // A failure from here on must not look like a complete stream.
    errdefer golem.StreamWriter.abort(move out)

    for i in 0u32..=from_ {
        // `false`: the reader has gone, so stop.
        if !out.write(mut cx.io, from_ - i)? { break }
    }
    golem.StreamWriter.finish(move out)
}
```

- `write` waits until the item is accepted and returns `false` when the reader is gone: stop then. About 32 writes succeed before the first one waits for a reader.
- End with `golem.StreamWriter.finish`. Put `golem.StreamWriter.abort` in an `errdefer`: a stream has no way to say "broken", so `abort` stops the actor rather than letting a part look complete.
- Until `answer.open` the method can still fail as its `fails` says; a failure after it reaches nobody and stops the actor.
- Golem gives the method 30 seconds after the answer, or after its last stream has ended, and then interrupts and restarts it. For longer work, `trigger` another method.
- Failures that the reader should see go into the items: `golem.Answer<golem.Stream<Result<str, str>>>`.

<!-- snippet: docs/snippets/web/src/words.blood#transform -->
```blood
fn shout(mut cx: golem.Cx<u64>, move words: golem.Stream<str>, mut answer: golem.Answer<golem.Stream<str>>)
    fails { golem.Cancelled }
{
    let input = golem.Stream.open(move words, mut cx.io)?
    defer golem.Reader.close(move input)
    let out = answer.open(mut cx.io)?
    errdefer golem.StreamWriter.abort(move out)

    while next_word(mut cx.io, mut input)? is .Some(word) {
        cx.with_state { mut seen => seen = seen + 1 }
        if !out.write(mut cx.io, std.text.upper(word))? { break }
    }
    golem.StreamWriter.finish(move out)
}
```

For several streams at once (`golem.Answer<(golem.Stream<A>, golem.Stream<B>)>`), make each with `golem.stream<T>(mut cx.io)`, which returns a writer and its stream, and `answer.send` the tuple.

To wait for a write and for something else together, `out.start(item)` begins the write, `out.op()` is ready when the reader took it, and `out.sent(mut cx.io)` ends it (`false`: the reader has gone). Each `start` needs its `sent`. Use `golem.first_of(mut cx.io, [out.op(), input.op()])`, which records the winner for replay. `spell` stops when the caller interrupts:

<!-- snippet: docs/snippets/web/src/words.blood#spell -->
```blood
fn spell(
    mut cx: golem.Cx<u64>,
    text: str,
    move interruptions: golem.Stream<str>,
    mut answer: golem.Answer<golem.Stream<str>>,
) fails { golem.Cancelled } {
    let input = golem.Stream.open(move interruptions, mut cx.io)?
    defer golem.Reader.close(move input)
    let out = answer.open(mut cx.io)?
    errdefer golem.StreamWriter.abort(move out)

    for word in text.split(" ") {
        // Starts the write, and waits for the reader to take the word or for an
        // interruption, whichever comes first. The input also ends a word early
        // when the caller closes it.
        out.start(word.clone())
        let first = golem.first_of(mut cx.io, [out.op(), input.op()])?
        // Every started item needs its `sent`, also when it is no longer wanted.
        let wanted = out.sent(mut cx.io)?
        if first == 1 || !wanted { break }

        let pause = golem.Timer.after(std.time.Duration { ns: 300_000_000 })
        defer golem.Timer.close(move pause)
        if golem.first_of(mut cx.io, [pause.op(), input.op()])? == 1 { break }
    }
    golem.StreamWriter.finish(move out)
}
```

## Pass a stream on

Return or pass an unread stream as it is (`pass` above): its items never go through this actor. After you have started to read one, only `Reader.forward(mut cx.io, mut writer)` moves the rest. Golem 1.6.5 cannot pass on a stream that was read from; the instance restarts and the receiver sees an empty stream, so the SDK offers no way to do it.

## Call a streaming method

Clients take and return streams like other values. `golem.Stream.of(mut cx.io, items)` makes a stream of items that are there already:

<!-- snippet: docs/snippets/web/src/words.blood#caller -->
```blood
/// Calls `Words` with a stream, and reads the stream that comes back.
@derive(golem.Actor)
pub service Editor {
    fn new(name: str) -> str

    fn loud(mut cx: golem.Cx<str>, text: str) -> Vec<str> fails { golem.Cancelled, golem.RemoteError }
}

pub layer Editor.Live: Editor needs { golem.Api } {
    fn new(name: str) -> str { name.clone() }

    fn loud(mut cx: golem.Cx<str>, text: str) -> Vec<str> fails { golem.Cancelled, golem.RemoteError } {
        let name = cx.with_state { mut s => s.clone() }
        let words = Words.Client.new(name)?
        defer Words.Client.close(move words)

        // A stream of items that are all there already.
        let input = golem.Stream.of(mut cx.io, [w.clone() for w in text.split(" ")])?
        let back = words.shout(mut cx.io, move input)?

        let reader = golem.Stream.open(move back, mut cx.io)?
        defer golem.Reader.close(move reader)
        let out: Vec<str> = []
        while next_word(mut cx.io, mut reader)? is .Some(word) { out.push(word) }
        out
    }
}
```

On the command line, `-` binds stdin to a stream parameter, one value per line, and an output stream is printed item by item:

```shell
printf '"bread"\n"and"\n"butter"\n' | golem actor invoke 'Words("w")' shout -
golem actor invoke 'Words("w")' countdown 3
```

## Rules

- Streams cannot be parameters of `new`, of a `trigger`ed or scheduled call, or be read or written inside `golem.durable`.
- A `Reader` works only in the invocation that got it; never keep one in the state.
- Waiting for a `StreamWriter.op` together with other operations needs `golem.first_of(mut cx.io, ops)`, not `cx.io.any`: Golem does not record when a stream takes an item, and `first_of` does.
- A call goes on until its streams have ended, and the actor takes no other call meanwhile.

Streams of an endpoint have URLs of their own: see golem-durable-streams-blood.
