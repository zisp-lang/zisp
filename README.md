# zisp

[![CI](https://github.com/zisp-lang/zisp/actions/workflows/ci.yml/badge.svg)](https://github.com/zisp-lang/zisp/actions/workflows/ci.yml)
[![codecov](https://codecov.io/gh/zisp-lang/zisp/branch/main/graph/badge.svg)](https://codecov.io/gh/zisp-lang/zisp)
[![Release](https://img.shields.io/github/v/release/zisp-lang/zisp)](https://github.com/zisp-lang/zisp/releases/latest)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/zisp-lang/zisp/badge)](https://scorecard.dev/viewer/?uri=github.com/zisp-lang/zisp)
[![License](https://img.shields.io/github/license/zisp-lang/zisp)](LICENSE)
[![Zig 0.17.1](https://img.shields.io/badge/Zig-0.17.1-f7a41d)](https://ziglang.org/download/)
[![Docs](https://img.shields.io/badge/docs-zisp.org-blue)](https://zisp.org/docs)

A Common Lisp implementation written in Zig, targeting the ANSI INCITS
226-1994 standard.

## Install

Homebrew installs the release binary on macOS and Linux:

```sh
brew tap zisp-lang/zisp
brew trust zisp-lang/zisp
brew install zisp-lang/zisp/zisp
```

Homebrew loads formulae from a third-party tap only after `brew trust`.
`brew install --HEAD zisp-lang/zisp/zisp` builds `main` instead, with
Homebrew's Zig.

## Requirements

- Zig 0.17.1 (pinned in `build.zig.zon`)
- Linux or macOS. Windows is not supported (use WSL).
- kcov, for `zig build coverage`
- Python 3, for the coverage summary `./test.sh` prints
- Bash, for the scripts under `tests/`
- Node, for `zig build wasi-test` and `zig build wasm-test`
- SBCL and CLISP, to compare results with them (`tests/run-corpus-sbcl.sh`,
  `tests/run-ansi-reference.sh`, `tests/run-bench.sh`)

## Cloning

The ANSI test suite is a git submodule under `vendor/ansi-test/`. It is GPL
and kept outside the zisp source tree.

```sh
git clone --recurse-submodules https://github.com/zisp-lang/zisp.git
```

In a clone made without `--recurse-submodules`:

```sh
git submodule update --init --recursive
```

To pull upstream changes to the suite:

```sh
git submodule update --remote vendor/ansi-test
```

## Build

```sh
zig build              # build the zisp binary into zig-out/bin/
zig build run          # build and run the REPL
```

## Tests

`./test.sh` runs `zig fmt --check`, `zig build`, `zig build tests`, and
`zig build coverage`, then prints the line coverage. The project requires 100%
coverage.

```sh
zig build tests        # unit tests
zig build coverage     # unit tests under kcov, report in coverage/
zig build ansi-test    # the ANSI Common Lisp test suite
zig build rt-tests -- <slice>...   # rt-based ansi-test slices
zig build gclload      # load ansi-test through its own gclload1.lsp
zig build subtypep-sbcl            # compare subtypep with SBCL on ansi-test's calls
zig build wasi-test    # the corpora in the wasm32-wasi build, under Node
zig build wasm-test    # the browser REPL's demo in the wasm32-freestanding build, under Node
zig build fuzz-reader  # the reader fuzzer
zig build gc-stress    # the collector's long-running stress corpus
zig build tco-soak     # tail-recursive loops for a minute each
```

`MODE=compile zig build ansi-test` runs the suite compiled instead of
interpreted.

## Benchmarks

```sh
zig build bytecode-bench     # the bytecode VM against the interpreter
zig build unboxing-bench     # typed loops compiled against the interpreter
zig build optimize-bench     # (speed 3) against (speed 0)
zig build gc-pause           # the share of a run the collector takes
zig build boyer              # the collector on cl-bench's Boyer benchmark
zig build image-cold-start   # starting from a saved image
```

`tests/run-bench.sh` runs the cl-bench benchmarks listed in
`tests/lisp/bench.lisp` under one implementation and writes each one's median
CPU time to `zig-out/bench-results/<lisp>.txt`. For zisp it first builds a
ReleaseFast binary into `zig-out/bench/`.

```sh
tests/run-bench.sh zisp             # zisp, interpreting the sources
tests/run-bench.sh zisp-compile     # zisp, loading compile-file output
tests/run-bench.sh sbcl
tests/run-bench.sh clisp
REPEATS=1 ONLY="tak boyer" tests/run-bench.sh sbcl
```

After an untimed warm-up run, each benchmark's check compares what the run
computed with a known value, and a wrong value signals `BENCHMARK-MISMATCH`.
A benchmark that signals an error gets a `NAME error CONDITION` line, and the
script fails unless that error is listed in it for that implementation.

`tests/compare-bench.sh` reads those files and prints each benchmark's time
under zisp, SBCL, and CLISP, the zisp/SBCL and zisp/CLISP ratios, and the
geometric mean of each ratio. It compares the `zisp-compile` results unless
given `zisp`.

## Build options

```sh
zig build -Doptimize=ReleaseFast    # Zig optimization mode
zig build -Dfreestanding=true       # leave out the file system and the FFI
zig build -Ddispatch=threaded       # bytecode dispatch: loop (default), threaded, or tail
zig build -Dgc-torture=100          # collect every 100 allocations (0 = off)
zig build -Dnative-code=true        # start with ext:*native-code* true
zig build -Dansi-tests=true         # run ansi-test as part of zig build
zig build -Dprofile=true            # profiling hooks (no effect yet)
```

## WebAssembly

```sh
zig build wasm         # build the REPL page into zig-out/web/
```

The page, its loader `zisp.js`, and the demo program are in
`examples/wasm-repl/`. `zig build wasm` copies the page and loader into
`zig-out/web/` with `zisp.wasm` and `zisp-wasm.js`, which holds the module and
the demo, so `zig-out/web/index.html` works opened from disk.

## CI

`.github/workflows/ci.yml` runs the tests on Ubuntu and macOS, the WebAssembly
and freestanding builds, the saved-image cold start, and ansi-test interpreted
and compiled, and checks that no ansi-test case that passes in both SBCL and
CLISP fails in zisp.

Its `coverage` job runs `zig build coverage` in a Debian container and
uploads `coverage/test/cobertura.xml` to [Codecov](https://codecov.io/gh/zisp-lang/zisp). The upload uses the
repository's `CODECOV_TOKEN` secret, the upload token Codecov shows for the
repository. kcov writes paths relative to `src/`, and `codecov.yml` adds the
`src/` prefix back.

`.github/workflows/scorecard.yml` runs the
[OpenSSF Scorecard](https://scorecard.dev/viewer/?uri=github.com/zisp-lang/zisp)
checks on each push to `main`, weekly, and when a branch protection rule
changes, publishes the score to api.scorecard.dev, and uploads the findings
to GitHub code scanning. The API accepts the results only when the analysis
job uses actions from Scorecard's approved list and has no `run` steps, no
container, and no env vars, so keep other steps out of that job.

## Releases

A release is a GitHub release tagged `v` plus the `version` in
`build.zig.zon`. The CLI banner and `lisp-implementation-version` read the
same `version`. To release, bump `version`, push, then push the tag:

```sh
git tag v0.0.2 && git push origin v0.0.2
```

`.github/workflows/release.yml` runs on the tag. It fails when the tag does
not match `build.zig.zon`, builds `-Doptimize=ReleaseFast` binaries for
aarch64-macos, x86_64-macos, x86_64-linux and aarch64-linux (static, with
musl), packs each with `LICENSE` as `zisp-<tag>-<target>.tar.gz` next to a
`.sha256` file, and publishes them on the GitHub release for the tag. It
then writes the Homebrew formula with `scripts/formula.sh` and pushes it to
`zisp-lang/homebrew-zisp`, using the `TAP_TOKEN` secret, a token that can
write only to that repository.

## Scripts

- `scripts/coverage_gaps.py` lists the lines with no coverage, from kcov's
  `coverage/test/cobertura.xml`.
- `scripts/unicode_letters.py` writes `src/runtime/unicode_letters.zig` from
  the Unicode database Python ships with.
- `scripts/unicode_names.py` writes `src/runtime/unicode_names.zig`, the
  character names `char-name` and `name-char` use, from the same database.
- `scripts/misplaced_tests.sh` finds tests in `src/` that belong under
  `tests/`.
- `scripts/line_counts.sh` lists Zig source files by line count.
- `scripts/formula.sh <owner/repo> <tag> [checksum-dir]` prints the Homebrew
  formula for a release, taking each archive's sha256 from its `.sha256`
  file in the directory, or from the release when no directory is given.

## Documentation

The manual is at [zisp.org/docs](https://zisp.org/docs).

## License

zisp is MIT-licensed. See [LICENSE](LICENSE). The ansi-test suite under
`vendor/ansi-test/` is GPL. The repository refers to it as a submodule and
does not include its files. The copies of ASDF in `vendor/asdf/`, of the Quicklisp installer and
client in `vendor/quicklisp-bootstrap/` and `vendor/quicklisp-client/`,
of alexandria in `vendor/alexandria/`, and of rt in `vendor/rt/` keep
their own licenses: ASDF's is at the top of `vendor/asdf/header.lisp`,
Quicklisp's are the `LICENSE.txt` files, alexandria's is
`vendor/alexandria/LICENCE`, and rt's is at the top of
`vendor/rt/rt.lisp`.
