---
name: golem-permission-card-blood
description: "Manages permission cards from a Blood Golem actor (agent): initialCard in golem.yaml, golem.Grant and golem.CardBounds, golem.new_card, Card.derive, scope cards lent to one call with start_with, Card.install, Card.revoke, Card.inspect and golem.wallet. Use when the user asks about permissions, delegated authority, letting one actor use the network or a secret for a while, wallets, scope cards, or revoking access, in a Blood Golem project."
---

# Permission cards in Blood

A card is the right to do some things. Golem keeps the cards and checks every action; the actor holds `golem.Card<K>` handles. `K` is `golem.Concrete`, `golem.Template` (has `?` places such as `?agent`; the card from `golem.yaml` is one) or `golem.Scope` (lent to one call).

## What models get wrong

- Cards are linear handles. Close every card you do not use up: `golem.Card.close`, `golem.WalletCard.close` for each card of `golem.wallet()`, `golem.NewCard.close`. Closing changes nothing about the card itself.
- `golem.new_card` and `card.derive` answer a `golem.NewCard`: match `.Concrete(card)` or `.Template(card)` before you install or send it.
- `golem.Card.install(move card, actor_id)` and `golem.Card.revoke(move card)` use up the handle, also when Golem refuses. Keep the parent and install a derived child when you want to revoke later: revoking a parent ends its children.
- A scope card cannot be installed, revoked or sent. It ends with the invocation that made it, and only reaches a call started with `client.m_call(..).start_with(card)`.
- An actor can only pass on what its own cards allow to others: the grant needs recipient `*`, written `@ *` in `golem.yaml`.
- A card operation that spans a `fail` must still close every open handle. Use `errdefer golem.Card.close(move card)` or catch to a value.

## Cards from `golem.yaml`

```yaml
agents:
  Fetcher:
    initialCard:
      lowerBound:
        positive: ["env(?agent) @ ?agent : read : GOLEM_AGENT_ID"]
        negative: []
      upperBound: {positive: [], negative: []}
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

The fetcher's HTTP requests fail with `golem.HttpError.Denied`. Replace `docs:host` with your component.

## Lending for one call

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

## Giving and revoking

<!-- snippet: docs/snippets/host/src/gatekeeper.blood#give -->
```blood
/// Installs a card in the fetcher's wallet. Revoking its parent ends it, too.
fn give_and_take_back(mut io: golem.Io, fetcher: str, server: str, path: str) -> (str, str)
    needs { golem.Api }
    fails { golem.Cancelled, CardProblem }
{
    let id = match golem.actor_id("docs:host", "Fetcher(${std.json.encode(fetcher)})") {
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

This answers `["status 404", "denied"]`: the installed child worked until its parent was revoked.

## More

- `card.inspect()` answers the `golem.CardBounds`; `card.id()`, `card.parents()`, `card.expires_at()`; `golem.wallet_version()`.
- A lifespan is an `Option<std.time.Duration>` in whole seconds; a child never outlives its parent.
- `golem.grant_classes()` lists classes and verbs; `grant.check()` validates a grant.
- Errors are `golem.permissions.types.PermissionError`, with cases such as `.CardRevoked`, `.NotPermitted(why)` and `.LowerBoundTooBroad(why)`.
- A `golem.Card<golem.Concrete>` can be a method parameter or result, also in a struct; it moves to the receiver.
- `golem card` manages cards from the command line.
