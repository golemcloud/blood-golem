# Streams between agents

A `golem.Stream<T>` is a value whose items arrive one after the other. A method can take one, return one, or both at once, so agents can pass on large or endless sequences, and results as soon as they exist. Golem records what a stream carried, so it survives a crash like any other value.

## An agent that works on words

<!-- snippet: docs/snippets/web/src/words.blood#words -->
```blood
/// Works on texts that arrive word by word. The state counts the words it has seen.
@derive(golem.Agent)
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

    /// Hands a stream on without reading it. Its items never pass through this agent.
    fn pass(seen: u64, move words: golem.Stream<str>) -> golem.Stream<str>
}
```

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

`next_word` is a small helper that turns a `golem.BadValue` into the end of the stream:

<!-- snippet: docs/snippets/web/src/words.blood#next-word -->
```blood
/// The next word. An item that is no `str` cannot arrive: Golem checks the items.
fn next_word(mut io: golem.Io, mut input: golem.Reader<str>) -> Option<str> needs { golem.Api } fails { golem.Cancelled } {
    input.next(mut io) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        golem.BadValue { .. } => .None,
    }
}
```

On the command line, `-` binds stdin to the stream parameter, one value per line, and a stream result is printed item by item:

```shell
$ printf '"bread"\n"and"\n"butter"\n' | golem agent invoke 'Words("w")' count -
3
$ golem agent invoke 'Words("w")' countdown 3
3
2
1
0
```

## Reading: open, take, close

A stream parameter is `move`: the method owns it. `golem.Stream.open(move s, mut cx.io)` starts to read and returns a `golem.Reader<T>`, which `defer golem.Reader.close(move r)` closes at the end. `r.next(mut cx.io)` returns the next item, or `.None` at the end. `r.collect(mut cx.io)` returns all items, for a stream that is known to be short.

`.None` says that the stream ended, not why. A writer that gave up and a caller that lost its connection end a stream just like one that is done. When an incomplete stream must be noticed, the items have to say so, as below.

A `Reader` works only during the invocation that got the stream. Do not keep it in the state.

## Returning a stream: answer first, then write

To return a stream that it writes itself, a method takes `mut answer: golem.Answer<golem.Stream<T>>` instead of a result. To its callers it is a method that returns a `golem.Stream<T>`.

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

- `answer.open(mut cx.io)` answers the caller with a new stream and returns its writer. Before that, the method can fail as its `fails` says; afterwards a failure reaches nobody, and stops the agent. A method that ends without an answer stops the agent too.
- `out.write(mut cx.io, item)` waits until the item is accepted, and returns `false` when the reader is gone. About 32 items are accepted before the first `write` waits for a reader.
- `golem.StreamWriter.finish(move out)` ends the stream. `golem.StreamWriter.abort` in an `errdefer` covers a failure after the answer: a stream cannot say that it broke, and simply ending it would make a part look complete, so `abort` stops the agent instead, unless the invocation was cancelled.
- `out.write_all(mut cx.io, items)` sends several items with a single entry in the log.

## Reading and writing at the same time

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

```shell
$ printf '"bread"\n"and"\n' | golem agent invoke 'Words("w")' shout -
"BREAD"
"AND"
```

## Waiting for a write and for something else

`write` waits until the reader has taken the item. To wait for that and for something else at once, `out.start(item)` begins the write, `out.op()` is ready when the reader has taken it, and `out.sent(mut cx.io)` ends the write, with `false` when the reader has gone. Each `start` needs its `sent`, also when the item is no longer wanted. `golem.first_of` waits for the first of several operations, and records which one it was, so that a restart takes the same path. `spell` stops as soon as its caller sends anything:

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

Without an interruption, `spell` sends all the words of its text; one line on its input stops it after the current word.

## Failures belong into the items

A reader that must know why a stream ended gets items that can be failures:

<!-- snippet: docs/snippets/web/src/words.blood#checked -->
```blood
fn checked(mut cx: golem.Cx<u64>, move words: golem.Stream<str>, mut answer: golem.Answer<golem.Stream<Result<str, str>>>)
    fails { golem.Cancelled }
{
    let input = golem.Stream.open(move words, mut cx.io)?
    defer golem.Reader.close(move input)
    let out = answer.open(mut cx.io)?
    errdefer golem.StreamWriter.abort(move out)

    while next_word(mut cx.io, mut input)? is .Some(word) {
        let item: Result<str, str> = if word.is_empty() { .Err("an empty word") } else { .Ok(word.clone()) }
        let stop = item.is_err()
        if !out.write(mut cx.io, item)? || stop { break }
    }
    golem.StreamWriter.finish(move out)
}
```

```shell
$ printf '"bread"\n""\n"x"\n' | golem agent invoke 'Words("w")' checked -
{ ok: "bread" }
{ error: "an empty word" }
```

## Golem gives 30 seconds after the answer

Golem gives the method 30 seconds after its answer, or after the last of its streams has ended. Then it interrupts the method and starts it again. For longer work, `trigger` another method that does it.

## Several streams, and streams in streams

A result can be a tuple or a struct of streams, and an item can hold a stream. `golem.stream<T>(mut cx.io)` makes a stream and its writer; a method makes one for each, and answers with all of them through `answer.send`:

<!-- snippet: docs/snippets/web/src/words.blood#measure -->
```blood
fn measure(mut cx: golem.Cx<u64>, words: Vec<str>, mut answer: golem.Answer<(golem.Stream<str>, golem.Stream<u32>)>)
    fails { golem.Cancelled }
{
    let (long, long_stream) = golem.stream<str>(mut cx.io)?
    errdefer golem.StreamWriter.abort(move long)
    let (sizes, size_stream) = {
        // If the second stream cannot be made, nobody gets the first one.
        errdefer golem.Stream.close(move long_stream)
        golem.stream<u32>(mut cx.io)?
    }
    errdefer golem.StreamWriter.abort(move sizes)
    answer.send((move long_stream, move size_stream))

    for w in words {
        if w.len() > 4 { let _ = long.write(mut cx.io, w.clone())? }
        let _ = sizes.write(mut cx.io, w.len().to_u32())?
    }
    golem.StreamWriter.finish(move long)
    golem.StreamWriter.finish(move sizes)
}
```

## Passing a stream on

A method that returns a stream it did not read passes it on as it is, and its items never go through this agent, as `pass` above does. Once a method has started to read a stream, only `reader.forward(mut cx.io, mut writer)` can move the rest, item by item, to a stream of its own.

::: warning
Golem 1.6.5 cannot pass on a stream that was read from: the instance restarts, and the receiver gets an empty stream. The SDK has no way to do it, so a stream that was opened can only be forwarded.
:::

## Calling a method with streams

The client of an agent takes and returns streams like other values. `golem.Stream.of(mut cx.io, items)` makes a stream of items that are there already:

<!-- snippet: docs/snippets/web/src/words.blood#caller -->
```blood
/// Calls `Words` with a stream, and reads the stream that comes back.
@derive(golem.Agent)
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

```shell
$ golem agent invoke 'Editor("w")' loud '"good morning to you"'
{ ok: ["GOOD", "MORNING", "TO", "YOU"] }
```

## Limits

- Streams cannot be parameters of `new`, nor of a call that nobody waits for, such as `trigger`.
- A durable step (`golem.durable`) cannot read or write a stream; the agent stops if one tries.
- Golem does not record when a stream takes an item. To wait for a `StreamWriter.op` together with other operations, use `golem.first_of(mut cx.io, ops)` instead of `cx.io.any`: it writes down which one was first, so that a recovering agent takes the same way.
- A call goes on until its streams have ended, and Golem starts no other call of the same agent until then.

Streams of an endpoint have URLs of their own: see [durable streams](./durable-streams.md).
