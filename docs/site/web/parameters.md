# Parameters and bodies

An endpoint fills its parameters from the path, the query, the headers and the body of a request, by their names. Raw text and raw bytes can be the whole body, when JSON does not fit.

## A library with every kind of parameter

<!-- snippet: docs/snippets/web/src/library.blood#shelf -->
```blood
/// An enum without values can be a part of a path: `/shelves/Fiction/books`, with the name of the case.
@derive(golem.Schema, Copy, Eq, Show)
pub enum Shelf { Fiction, Science, History }
```

<!-- snippet: docs/snippets/web/src/library.blood#library -->
```blood
@derive(golem.Agent)
@golem.Agent(mount: "/libraries/{city}")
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

```shell
$ curl -H 'X-Librarian: Ada' -H 'Content-Type: application/json' \
    -d '{"title":"The moon","year":1905}' http://docs-web.localhost:9006/libraries/paris/shelves/Science/books
"Ada shelved The moon"
$ curl 'http://docs-web.localhost:9006/libraries/paris/books?q=moon&limit=1&tag=a&tag=b'
[{"shelf":"Science","title":"The moon","year":1905}]
$ curl http://docs-web.localhost:9006/libraries/paris/files/maps/old/harbour.txt
"you asked for maps/old/harbour.txt"
```

## A name comes from one place

The names in `path` and `headers` are names of parameters. A parameter that neither names comes from the JSON body. A name may come from one place only, and every name has to be a parameter of the method; the deriver refuses anything else.

- `{name}` is one segment of the path.
- `{*name}` is the rest of the path, with its slashes. It has to end the path and be a `str`.
- `?key={name}` is a query parameter. Join several with `&`.
- `headers: "X-Librarian=librarian"` binds a header. Join several with commas.

## The path takes plain values

A segment can be a text, a number, a `bool`, a character, or an enum without values. An enum is written with the name of its case as in Blood: `/shelves/Science/books`. `/shelves/science/books` gets a 400:

```text
{"code":"REQUEST_VALUE_PARSING_FAILED","errors":["Failed parsing value; Provided: science; Expected type: enum variant"]}
```

## Queries and headers can be optional or repeated

Queries and headers take the same types as the path, and also an `Option` or a `Vec` of them. A missing `limit` is `.None`; `?tag=a&tag=b` fills `tags` with two texts. A missing value that is no `Option` gets a 400 before the method runs:

```text
{"code":"REQUEST_MISSING_VALUE","errors":["Expected single value values to be provided, but found none"]}
```

## The body is an object of the remaining parameters

Every other parameter is a key of one JSON object, also when there is only one. Structs, lists and the other types that only a body can carry go there. Golem's JSON form of the values:

- a struct is an object with the field names as they are written,
- an enum without values is the name of its case, such as `"Science"`,
- an `Option` is the value or `null`,
- a `u64` or `i64` is a string, such as `"1905"`, and the smaller numbers are numbers.

## A text or bytes can be the whole body

A single body parameter of type `golem.Text` or `golem.Binary` takes the body as it is, not as JSON. Then no other parameter can come from the body. `@golem.param.<option>(<parameter>: ..)` sets limits:

<!-- snippet: docs/snippets/web/src/library.blood#press -->
```blood
/// Texts and pictures as they are, not in JSON. It also serves two files: one that
/// comes with the component, and one that `edition` writes.
@derive(golem.Agent)
@golem.Agent(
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

```shell
$ curl -H 'Content-Type: text/plain' -H 'Content-Language: de' --data-binary 'eins zwei drei' \
    http://docs-web.localhost:9006/press/daily/articles
3
$ curl -H 'Content-Type: image/png' --data-binary @logo.png -o flipped.png \
    http://docs-web.localhost:9006/press/daily/pictures
$ curl -i http://docs-web.localhost:9006/press/daily/motto
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
content-language: en

All the news
```

Golem checks the body before the method runs:

| Request | Answer |
|---|---|
| `golem.Text` with `Content-Type: application/json` | 415 `REQUEST_UNSUPPORTED_TEXT_CONTENT_TYPE` |
| `golem.Text` with a language that `languages` does not list | 415 `REQUEST_UNSUPPORTED_LANGUAGE` |
| `golem.Binary` with a type that `mime_types` does not list | 400 `REQUEST_UNSUPPORTED_MIME_TYPE` |

A `golem.Text` without `Content-Type` is taken as plain text. As a result, `golem.Text` goes out as `text/plain; charset=utf-8`, with `Content-Language` when its `language` is set, and `golem.Binary` with its `mime_type` as the `Content-Type`.

Other options for parameters are `min_length`, `max_length`, `regex`, `unit`, `min`, `max` and more; they mean the same as on fields of a `golem.Schema`.

## An agent can serve files

`files:` in `@golem.Agent(..)` maps paths under the mount to files of the agent, `"/about.txt=/web/about.txt"` above, separated by commas. A `GET` of such a path answers with the file as it is at that moment, with a `Content-Type` from its name. `file_headers:` adds headers, one on each line. A file can come with the component, from `files` of the agent in `golem.yaml`, or be one that the agent writes itself:

<!-- snippet: docs/snippets/web/golem.yaml#press -->
```yaml
agents:
  Press:
    files:
      - sourcePath: ./files/web/about.txt
        targetPath: /web/about.txt
        permissions: read-only
```

```shell
$ curl -i http://docs-web.localhost:9006/press/daily/about.txt
HTTP/1.1 200 OK
content-type: text/plain
x-publisher: Daily Press

The Daily Press, since 1901.
$ curl -i http://docs-web.localhost:9006/press/daily/today.txt
HTTP/1.1 404 Not Found
$ curl -H 'Content-Type: application/json' -d '{"headline":"Bread is up"}' \
    http://docs-web.localhost:9006/press/daily/editions
1
$ curl http://docs-web.localhost:9006/press/daily/today.txt
Edition 1: Bread is up
```

A file that does not exist yet is a 404. A router serves files too: see [routers](./routers.md).
