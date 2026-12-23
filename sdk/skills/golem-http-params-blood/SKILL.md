---
name: golem-http-params-blood
description: Maps parts of an HTTP request to the parameters of a Blood Golem actor (agent) method, and its result to the response. Covers path variables, `{*rest}`, query parameters, optional and repeated query values, headers, the JSON body, raw text bodies (`golem.Text`) and raw binary bodies (`golem.Binary`), and what Golem answers when a value does not fit. Use when an endpoint needs a query string, a header, an upload, a plain-text or image body, or when a request gets 400 or 415.
---

# Where the parameters of an endpoint come from

A method parameter is filled from the place that names it, and from the JSON body otherwise. The names in `path:` and `headers:` are parameter names, and a name may come from one place only.

<!-- snippet: docs/snippets/web/src/library.blood#library -->
```blood
@derive(golem.Actor)
@golem.Actor(mount: "/libraries/{city}")
pub service Library {
    fn new(city: str) -> Vec<Book>

    /// GET .../books?q=moon&limit=5&tag=new&tag=old
    /// A missing `limit` is `.None`, and `tag` may come several times.
    @golem.get(path: "/books?q={query}&limit={limit}&tag={tags}")
    fn search(books: Vec<Book>, query: str, limit: Option<u32>, tags: Vec<str>) -> Vec<Book>

    /// POST .../shelves/Science/books with `X-Librarian: Ada` and the body
    /// {"title": "...", "year": 1905}: the path, a header, and two fields of the body.
    @golem.post(path: "/shelves/{shelf}/books", headers: "X-Librarian=librarian")
    fn shelve(mut books: Vec<Book>, shelf: Shelf, librarian: str, title: str, year: u32) -> str

    /// GET .../files/maps/old/harbour.txt: `{*path}` takes the rest of the path.
    @golem.get(path: "/files/{*path}")
    fn file(books: Vec<Book>, path: str) -> str

    /// Two paths for one method, with a comma between them.
    @golem.get(path: "/count, /books/count")
    fn count(books: Vec<Book>) -> u32
}
```

<!-- snippet: docs/snippets/web/src/library.blood#shelf -->
```blood
/// An enum without values can be a part of a path: `/shelves/Fiction/books`, with the name of the case.
@derive(golem.Schema, Copy, Eq, Show)
pub enum Shelf { Fiction, Science, History }
```

## Each place takes certain types

- Path segments `{name}` and the rest `{*path}` take a text, number, `bool`, character, or enum without values. `{*path}` must be a `str` and end the path: `/files/maps/old/harbour.txt` gives `"maps/old/harbour.txt"`.
- An enum is written with the name of its case, as in Blood: `/shelves/Science/books`. `science` is a 400.
- Query values (`?key={param}`, joined with `&`) and headers (`headers: "X-Name=param"`, joined with commas) take the same types, and also an `Option` or `Vec` of them. A missing `Option` is `.None`; `?tag=new&tag=old` fills a `Vec`.
- A missing value that is no `Option` is a 400 `REQUEST_MISSING_VALUE`. A value of the wrong form is a 400 `REQUEST_VALUE_PARSING_FAILED`.
- Everything else, such as structs and lists, can only be in the body. The body is a JSON object with one key for each body parameter: `{"title": "Relativity", "year": 1905}` above.

A wrong place or type does not compile, with a message such as "`{*path}` is the rest of a path, so `path` has to be a `str`".

## Raw bodies: text and bytes

A single body parameter of type `golem.Text` or `golem.Binary` is the whole body, not JSON. Then no other parameter can be in the body. Limit them with `@golem.param.<option>(param: ..)`:

<!-- snippet: docs/snippets/web/src/library.blood#press -->
```blood
/// Texts and pictures as they are, not in JSON. It also serves two files: one that
/// comes with the component, and one that `edition` writes.
@derive(golem.Actor)
@golem.Actor(
    mount: "/press/{name}",
    cors: "*",
    files: "/about.txt=/web/about.txt, /today.txt=/press/today.txt",
    file_headers: "X-Publisher: Daily Press",
)
pub service Press {
    fn new(name: str) -> u32

    /// The whole body is the text: `Content-Type: text/plain`, and `Content-Language`
    /// may name one of the languages.
    @golem.post(path: "/articles")
    @golem.param.languages(article: "en, de")
    fn words(state: u32, article: golem.Text) -> u32

    /// The whole body is a PNG picture of at most 100 kB. The answer is raw bytes too.
    @golem.post(path: "/pictures")
    @golem.param.mime_types(picture: "image/png")
    @golem.param.max_length(picture: 100000)
    fn flip(state: u32, picture: golem.Binary) -> golem.Binary

    /// A text answer, with `Content-Language: en`.
    @golem.get(path: "/motto")
    fn motto(state: u32) -> golem.Text

    /// Writes the file that `/today.txt` serves. Returns the number of the edition.
    @golem.post(path: "/editions")
    fn edition(mut count: u32, headline: str) -> u32 fails { FetchFailed }
}

pub layer Press.Live: Press needs { std.sys.Fs } {
    fn new(name: str) -> u32 { 0 }

    fn words(state: u32, article: golem.Text) -> u32 {
        [w.clone() for w in article.text.split(" ") if !w.trim().is_empty()].len().to_u32()
    }

    fn flip(state: u32, picture: golem.Binary) -> golem.Binary {
        let out: Vec<u8> = []
        for i in 0..picture.bytes.len() { out.push(picture.bytes[picture.bytes.len() - 1 - i]) }
        golem.Binary { bytes: out, mime_type: picture.mime_type.clone() }
    }

    fn motto(state: u32) -> golem.Text { golem.Text { text: "All the news", language: .Some("en") } }

    fn edition(mut count: u32, headline: str) -> u32 fails { FetchFailed } {
        count = count + 1
        try {
            std.sys.Fs.make_dir_all("/press")?
            std.sys.Fs.write("/press/today.txt", std.bytes.of_str("Edition ${count}: ${headline}\n"))?
        } catch { _ => fail FetchFailed { why: "the edition could not be written" } }
        count
    }
}
```

- `golem.Text` takes `text/plain` (or no `Content-Type`), and `Content-Language` must be one of `languages`. `application/json` or another language is a 415.
- `golem.Binary` takes the media types of `mime_types`. Another one is a 400.
- As a result, `golem.Text` is sent as `text/plain; charset=utf-8` with `Content-Language` when `language` is set, and `golem.Binary` with its `mime_type` as `Content-Type`.

```shell
curl -H 'Content-Type: text/plain' -H 'Content-Language: de' --data-binary 'eins zwei drei' \
  http://docs-web.localhost:9006/press/daily/articles        # 3
curl -H 'Content-Type: image/png' --data-binary @logo.png -o flipped.png \
  http://docs-web.localhost:9006/press/daily/pictures
```

## Files

`files: "/about.txt=/web/about.txt, /today.txt=/press/today.txt"` in `@golem.Actor(..)` serves files of the actor at paths under the mount, on `GET`, with a `Content-Type` from the name; `file_headers:` adds headers, one per line. A file comes with the component through `files` of the actor in golem.yaml, or the actor writes it (`edition` above). A file that does not exist yet is a 404.

<!-- snippet: docs/snippets/web/golem.yaml#press -->
```yaml
agents:
  Press:
    files:
      - sourcePath: ./files/web/about.txt
        targetPath: /web/about.txt
        permissions: read-only
```

## Values in JSON

Bodies and answers use Golem's JSON form of each type: structs are objects with the field names as written, enums without values are strings with the case name (`"Science"`), `Option` is the value or `null`, and `u64` and `i64` are strings such as `"1250"`.

## Statuses

The result mapping (200, 204, 404 for `.None`, 500 with the failure for `fails`) is in golem-add-http-endpoint-blood. Golem answers 400 or 415 itself, before the method runs, with a JSON body that has a `code` and the reason.
