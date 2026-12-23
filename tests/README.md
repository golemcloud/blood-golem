# Live tests

One command tests the SDK against the installed versions of Blood and Golem: the compiler and
the unit tests, all examples on a Golem server, crashes of that server, databases, and the life
of a new application. In the root of the repository:

    blood pkg fetch      # once after cloning
    blood run live.main

It needs `blood`, `golem`, Clang and LLD on `PATH`, or `$BLOOD` and `$GOLEM`. It starts a Golem server
of its own, on free ports and with its own data, and touches no other one.

| | |
|---|---|
| `blood run live.main -- crash/ laboratory/webhook` | only tests with one of these texts in `GROUP/NAME` |
| `blood run live.main -- --list` | names all tests |
| `blood run live.main -- --strict` | skipped tests and fixed bugs are failures, too, as in CI |
| `blood run live.main -- --keep http/` | leaves the server and the examples running, for `BLOOD_NO_VERDICT_CACHE=1 blood test tests/live -k http/` |
| `blood run live.main -- --stop` | stops what `--keep` or an interrupted run has left |

A line begins with `PASS`, `FAIL`, `SKIPPED`, `KNOWN` for a failure that is a known bug of Golem, or
`FIXED` when such a bug is gone. The exit code is 0, or 1 after a failure. `tests/.work/logs` keeps
what each test did, and `tests/.work/server.log` what Golem says. Each line appears as soon as its test
ends, and `tail -f tests/.work/progress.log` follows a run from elsewhere. Ctrl-C ends a run and cleans up.

**Databases.** Docker runs Postgres, MySQL and Ignite. To use others, set `TEST_POSTGRES`,
`TEST_MYSQL` and `TEST_IGNITE` to addresses like `postgres://blood@127.0.0.1:5432/postgres`,
`mysql://root@127.0.0.1:3306/golem_test` and `ignite://127.0.0.1:10800`; the names of the databases
have to be these, Ignite needs `TZ=UTC`, and MySQL needs its client on `PATH` or in `$MYSQL`. Without
Docker and an address, the tests of a database are skipped.

**Adding a test.** Put a `test "GROUP/NAME"` into `tests/live/src/GROUP_tests.blood`, which provides
`std.sys.Host, Watched("GROUP/NAME")`, and a new group into `groups()` in `main.blood`. Groups run at the
same time, so say there if yours needs quiet, and leave some seconds to whatever has to be in time. Take what you expect from the documentation of the example, not from
its output. `actor("Laboratory")?` is a new actor of examples/features, and `expect`, `fails_with` and
`stops_with` call it. Wait with `until` or `settles` instead of sleeping. `known_bug` names the ticket
of a bug in Golem.

**Another version of Blood or Golem.** Name them, and run everything:

    blood toolchain install 0.0.20
    BLOOD_TOOLCHAIN=0.0.20 GOLEM=~/Downloads/golem blood run live.main

If that works, change `tests/versions.env`, which the workflow reads. `sdk/tools.sh` has the versions
of wasm-tools and Binaryen. The workflow also tries the latest releases each Monday.
