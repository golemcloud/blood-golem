# Permission cards

A permission card is the right to do some things, such as connecting to a server, reading a secret, or managing other agents. Golem keeps the cards and checks every action against them; an agent holds handles to the cards in its wallet, and can make narrower cards to lend or give to others.

## A fetcher that may not use the network

`golem.yaml` gives each agent type its first card. A fetcher may only find out who it is, while a gatekeeper may connect anywhere, pass that on (`@ *`), manage cards, and call the agents of the component:

```yaml
agents:
  # A fetcher may find out who it is, and do nothing else.
  Fetcher:
    initialCard:
      lowerBound:
        positive: ["env(?agent) @ ?agent : read : GOLEM_AGENT_ID"]
        negative: []
      upperBound: {positive: [], negative: []}
  # `@ *` lets a gatekeeper pass its network access on to others.
  Gatekeeper:
    initialCard:
      lowerBound:
        positive:
          - "env(?agent) @ ?agent : read : GOLEM_AGENT_ID"
          - "network() @ * : connect : *"
          - "card(?account) @ ?agent : * : *"
          - "agent(?env/docs:host/*) @ ?agent : * : *"
        negative: []
      upperBound: {positive: [], negative: []}
```

`golem agent invoke 'Fetcher("bob")' fetch '"http://localhost:18080/hello"'` answers `"denied"`.

## Lending access for one call

A scope card lives only as long as the invocation that made it, and only the call that it is lent to can use it:

<!-- snippet: docs/snippets/host/src/gatekeeper.blood#grants -->
```blood
/// A grant to open connections to one server, for any holder.
fn connect_to(server: str) -> golem.Grant { golem.Grant.new("network", "connect", server) }

/// A card that allows exactly these grants.
fn allowing(move grants: Vec<golem.Grant>) -> golem.CardBounds {
    golem.CardBounds { lower: golem.Grants { allow: grants } }
}

/// A new card is a template when a grant has a `?` place. These have none.
fn concrete(move card: golem.NewCard) -> golem.Card<golem.Concrete> needs { golem.Api } fails { CardProblem } {
    match move card {
        .Concrete(card) => card,
        .Template(card) => { golem.Card.close(move card); fail CardProblem { why: "a template" } },
    }
}
```

<!-- snippet: docs/snippets/host/src/gatekeeper.blood#lend -->
```blood
/// A scope card lasts as long as this invocation, and only the call that it
/// is lent to can use it.
fn lend_for_one_call(mut io: golem.Io, fetcher: str, server: str, path: str) -> str
    needs { golem.Api }
    fails { golem.Cancelled, CardProblem }
{
    let parents = golem.wallet()
    defer Vec.drain_with(move parents) { move c => golem.WalletCard.close(move c) }
    let card = golem.scope_card(parents, allowing([connect_to(server)])) catch { e => fail card_problem(e) }
    defer golem.Card.close(move card)

    let other = Fetcher.Client.new(fetcher) catch { e => fail CardProblem { why: std.text.show(e) } }
    defer Fetcher.Client.close(move other)

    let call = other.fetch_call("http://${server}${path}").start_with(card)
    defer golem.Pending.close(move call)
    call.wait(mut io) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail CardProblem { why: std.text.show(e) },
    }
}
```

```shell
golem agent invoke 'Gatekeeper("gate")' lend '"bob"' '"localhost:18080"' '"/hello"'
golem agent invoke 'Fetcher("bob")' fetch '"http://localhost:18080/hello"'
```

The lent call reaches the server, `{ ok: "status 404" }`, and the next call of the fetcher on its own is `"denied"` again.

## Giving a card, and taking it back

A card that is installed in another agent's wallet lasts until it expires or somebody revokes it, or one of the cards it was made from. The gatekeeper makes a card, derives a child from it, installs the child in the fetcher's wallet, and revokes the parent later:

<!-- snippet: docs/snippets/host/src/gatekeeper.blood#give -->
```blood
/// Installs a card in the fetcher's wallet. Revoking its parent ends it, too.
fn give_and_take_back(mut io: golem.Io, fetcher: str, server: str, path: str) -> (str, str)
    needs { golem.Api }
    fails { golem.Cancelled, CardProblem }
{
    let id = match golem.agent_id("docs:host", "Fetcher(${std.json.encode(fetcher)})") {
        .Some(id) => id,
        .None => fail CardProblem { why: "no such component" },
    }
    let other = Fetcher.Client.new(fetcher) catch { e => fail CardProblem { why: std.text.show(e) } }
    defer Fetcher.Client.close(move other)
    let url = "http://${server}${path}"

    let parent = concrete(golem.new_card(allowing([connect_to(server)]), .None) catch { e => fail card_problem(e) })?
    let before = {
        errdefer golem.Card.close(move parent)
        let child = concrete(parent.derive(allowing([connect_to(server)]), .None) catch { e => fail card_problem(e) })?
        // The handle is gone afterwards, also when Golem refuses.
        golem.Card.install(move child, id) catch { e => fail card_problem(e) }
        other.fetch(mut io, url) catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            e => fail CardProblem { why: std.text.show(e) },
        }
    }

    let _ = golem.Card.revoke(move parent) catch { e => fail card_problem(e) }
    let after = other.fetch(mut io, url) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail CardProblem { why: std.text.show(e) },
    }
    (before, after)
}
```

`golem agent invoke 'Gatekeeper("gate")' give '"bob"' '"localhost:18080"' '"/hello"'` answers `{ ok: ["status 404", "denied"] }`: the fetcher could connect until the parent was revoked.

## What a card says

<!-- snippet: docs/snippets/host/src/gatekeeper.blood#explain -->
```blood
fn card_facts() -> CardFacts needs { golem.Api } fails { CardProblem } {
    let both = allowing([connect_to("a.example.com:443"), connect_to("b.example.com:443")])
    let first = concrete(golem.new_card(both, .None) catch { e => fail card_problem(e) })?

    // A derived card allows at most what its parent does, and never outlives it.
    let second = {
        errdefer golem.Card.close(move first)
        let hour = std.time.seconds(3600)
        concrete(first.derive(allowing([connect_to("a.example.com:443")]), .Some(hour)) catch { e => fail card_problem(e) })?
    }
    defer golem.Card.close(move second)

    let allows: Vec<str> = try { [g.resource.clone() for g in second.inspect()?.lower.allow] } catch { _ => [] }
    let child_of_first = second.parents().contains(first.id())
    let expires = second.expires_at()

    // Revoking `first` ends `second` as well.
    let revoked = golem.Card.revoke(move first) catch { e => fail card_problem(e) }
    CardFacts { allows, child_of_first, expires, revoked }
}
```

`explain` answers `{ ok: { allows: ["a.example.com:443"], childOfFirst: true, expires: Datetime("2026-12-23T20:41:29.686709000Z"), revoked: 2 } }`, an hour after the call.

- A `golem.Grant` has a `class` such as `network`, `env`, `secret`, `agent` or `card`, a `verb` such as `connect` or `read`, a `resource`, an `owner`, and a `recipient`, who may use it. `*` stands for anything. `Grant.of(owner)` and `Grant.to(recipient)` change the last two.
- `golem.CardBounds` has `lower`, what the holder may do, and `upper`, a limit for the whole wallet. Each is a `golem.Grants` with `allow` and `deny`.
- `golem.new_card(bounds, lifespan)` makes a card that the wallet has to cover. `card.derive(bounds, lifespan)` makes one that allows at most what its parent does; what the parent denies stays denied. A lifespan counts whole seconds.
- `golem.NewCard` is `.Concrete` or `.Template`. A card is a template when a grant has a `?` place, such as `?agent`, that each holder fills in. The first card from `golem.yaml` is one.
- `card.inspect()` answers the bounds, `card.id()`, `card.parents()` and `card.expires_at()` the rest.
- `golem.Card.install(move card, agent_id)` and `golem.Card.revoke(move card)` use up the handle, also when Golem refuses. `revoke` answers how many cards ended with it.
- `golem.grant_classes()` lists the classes and their verbs, and `grant.check()` asks Golem whether it understands a grant.

## The wallet

`golem.wallet()` answers the agent's cards. Each is a `golem.WalletCard`, and every one has to be closed. Closing a handle changes nothing about the card itself:

<!-- snippet: docs/snippets/host/src/gatekeeper.blood#wallet -->
```blood
fn wallet(state: str) -> Vec<str> {
    let kinds: Vec<str> = []
    Vec.drain_with(golem.wallet()) { move card =>
        kinds.push(match move card {
            .Concrete(c) => { golem.Card.close(move c); "concrete" },
            .Template(c) => { golem.Card.close(move c); "template" },
            .Scope(c) => { golem.Card.close(move c); "scope" },
        })
    }
    kinds
}
```

For the fetcher it answers `["template"]`: its card from `golem.yaml`. `golem.wallet_version()` changes whenever the wallet does.

Cards are values: a `golem.Card<golem.Concrete>` can be a parameter or a result of a method, also inside a struct, and moves to the agent that receives it. A scope card cannot be sent. Golem's own errors are `golem.permissions.types.PermissionError`:

<!-- snippet: docs/snippets/host/src/gatekeeper.blood#problem -->
```blood
fn card_problem(e: golem.permissions.types.PermissionError) -> CardProblem {
    CardProblem {
        why: match e {
            .CardRevoked(_) => "the card was revoked",
            .CardExpired(_) => "the card expired",
            .NotPermitted(why) => "not permitted: ${why}",
            .LowerBoundTooBroad(why) | .UpperBoundTooBroad(why) => "allows too much: ${why}",
            .WalletMultiSourceRequired(why) | .InstallRecipientMismatch(why) | .UnknownResourceClass(why)
            | .InvalidPattern(why) | .InvalidVerb(why) | .InvalidOwner(why) | .InvalidRecipient(why) => why.clone(),
        }
    }
}
```

`golem card` on the command line manages cards as well.
