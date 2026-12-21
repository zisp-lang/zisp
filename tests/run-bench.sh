#!/usr/bin/env bash
#
# Run the vendor/cl-bench benchmarks listed in tests/lisp/bench.lisp under
# one implementation and write one "NAME SECONDS" line per benchmark: the
# median CPU time of REPEATS runs after a warm-up run. After the warm-up,
# the benchmark's check in tests/lisp/bench.lisp compares what it computed
# with a known value and signals BENCHMARK-MISMATCH when they differ.
#
#   tests/run-bench.sh zisp            # zisp, interpreting the sources
#   tests/run-bench.sh zisp-compile    # zisp, loading compile-file fasls
#   tests/run-bench.sh sbcl
#   tests/run-bench.sh clisp
#   ZISP=/path/to/zisp tests/run-bench.sh zisp   # skip the ReleaseFast build
#   RESULTS=/path/to/file.txt tests/run-bench.sh sbcl
#   REPEATS=1 ONLY="tak boyer" tests/run-bench.sh sbcl
#
# The results go to zig-out/bench-results/<lisp>.txt by default. A benchmark
# that signals an error gets a "NAME error CONDITION-TYPE" line. The run
# fails when a benchmark signals an error that is not listed below for
# that implementation, or a listed one runs to completion.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BENCH="$ROOT/vendor/cl-bench"
DRIVER="$ROOT/tests/lisp/bench.lisp"
ZISP="${ZISP:-}"
REPEATS="${REPEATS:-5}"
ONLY="${ONLY:-}"

die() { echo "error: $*" >&2; exit 1; }

# The benchmarks each implementation does not run to completion, with the
# condition it signals.
expected_errors() {
  case "$1" in
    zisp|zisp-compile) ;;
    sbcl) ;;
    # CLISP's strings hold fewer than the 9,000,000 characters string-concat
    # writes, and clos.lisp leaves methodcalls/complex out under CLISP.
    clisp) printf '%s\n' \
      "string-concat SIMPLE-TYPE-ERROR" \
      "methodcalls/complex SYSTEM::SIMPLE-UNDEFINED-FUNCTION" ;;
  esac
}

LISP="${1:-}"
case "$LISP" in
  zisp|zisp-compile)
    if [[ -z "$ZISP" ]]; then
      (cd "$ROOT" && zig build -Doptimize=ReleaseFast --prefix zig-out/bench)
      ZISP="$ROOT/zig-out/bench/bin/zisp"
    fi
    [[ -x "$ZISP" ]] || die "zisp binary not found at $ZISP"
    ZISP="$(cd "$(dirname "$ZISP")" && pwd)/$(basename "$ZISP")" ;;
  sbcl|clisp) command -v "$LISP" >/dev/null || die "$LISP is not on the PATH" ;;
  *) die "usage: tests/run-bench.sh zisp|zisp-compile|sbcl|clisp" ;;
esac
[[ "$REPEATS" =~ ^[1-9][0-9]*$ ]] || die "REPEATS must be a positive integer"

RESULTS="${RESULTS:-$ROOT/zig-out/bench-results/$LISP.txt}"
mkdir -p "$(dirname "$RESULTS")"
RESULTS="$(cd "$(dirname "$RESULTS")" && pwd)/$(basename "$RESULTS")"
rm -f "$RESULTS"

FASLS="$(mktemp -d)"
trap 'rm -rf "$FASLS"' EXIT
LOG="$FASLS/run.log"

only="nil"
if [[ -n "$ONLY" ]]; then
  only="'("
  for name in $ONLY; do only+="\"$name\" "; done
  only+=")"
fi
fasl_dir="\"$FASLS/\""
[[ "$LISP" == "zisp" ]] && fasl_dir="nil"

settings="(progn
  (defvar cl-user::*bench-root* \"$BENCH/\")
  (defvar cl-user::*bench-fasl-dir* $fasl_dir)
  (defvar cl-user::*bench-results-file* \"$RESULTS\")
  (defvar cl-user::*bench-repeats* $REPEATS)
  (defvar cl-user::*bench-only* $only))"

status=0
case "$LISP" in
  zisp)
    "$ZISP" --batch --quiet --eval "(setf ext:*evaluator-mode* :interpret)" \
      --eval "$settings" --load "$DRIVER" >"$LOG" 2>&1 </dev/null || status=$?
    ;;
  zisp-compile)
    "$ZISP" --batch --quiet --eval "(setf ext:*evaluator-mode* :compile)" \
      --eval "$settings" --load "$DRIVER" >"$LOG" 2>&1 </dev/null || status=$?
    ;;
  sbcl)
    sbcl --dynamic-space-size 4096 --noinform --no-sysinit --no-userinit --non-interactive \
      --eval "$settings" --load "$DRIVER" >"$LOG" 2>&1 </dev/null || status=$?
    ;;
  clisp)
    clisp -ansi -q -norc -x "$settings" -x "(load \"$DRIVER\")" >"$LOG" 2>&1 </dev/null || status=$?
    ;;
esac

if (( status != 0 )) || [[ ! -f "$RESULTS" ]]; then
  tail -n 20 "$LOG"
  die "$LISP stopped before it finished (exit $status)"
fi

grep -a ' error: ' "$LOG" || true

expected="$(expected_errors "$LISP")"
actual="$(awk '$2 == "error" { print $1, $3 }' "$RESULTS")"
if [[ "$actual" != "$expected" ]]; then
  echo "benchmarks that signal an error under $LISP:"
  echo "${actual:-none}"
  echo "listed in tests/run-bench.sh:"
  echo "${expected:-none}"
  die "the errors differ from the list"
fi

echo "bench ($LISP): $(wc -l <"$RESULTS" | tr -d ' ') benchmarks, results in $RESULTS"
