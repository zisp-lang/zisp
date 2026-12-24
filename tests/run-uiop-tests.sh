#!/usr/bin/env bash
#
# Run UIOP's tests from ASDF's repository under zisp, the way ASDF's own
# test/run-tests.sh runs them: build asdf.lisp, compile it to a fasl, then
# run each test script in a fresh zisp that loads that fasl.
#
#   tests/run-uiop-tests.sh
#   tests/run-uiop-tests.sh test-utilities.script
#   ZISP=/path/to/zisp tests/run-uiop-tests.sh
#
# The tests write fasls and scratch files into ASDF's build directory, so
# they run in a copy of vendor/asdf and the checkout is not written to.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ZISP="${ZISP:-$ROOT/zig-out/bin/zisp}"
ASDF="$ROOT/vendor/asdf"
SCRIPTS=("$@")
if [[ ${#SCRIPTS[@]} -eq 0 ]]; then
  SCRIPTS=(test-utilities.script test-run-program.script test-run-program-unix.script)
fi

die() { echo "error: $*" >&2; exit 1; }

[[ -d "$ASDF" ]] || die "ASDF not found at $ASDF."
[[ -x "$ZISP" ]] || die "zisp binary not found at $ZISP. Run 'zig build' first."
ZISP="$(cd "$(dirname "$ZISP")" && pwd)/$(basename "$ZISP")"

COPY="$(mktemp -d)"
trap 'rm -rf "$COPY"' EXIT
rsync -a --exclude build "$ASDF/" "$COPY/"
(cd "$COPY" && ./make-asdf.sh)

cd "$COPY/test"
"$ZISP" -q --batch --eval \
  '(or`,#.(load(string`|script-support.lisp|))#.(asdf-test::compile-asdf-script))' \
  || die "ASDF did not compile"

failed=()
for script in "${SCRIPTS[@]}"; do
  if "$ZISP" -q --batch --eval \
      "'(#.(load(string'|script-support.lisp|))#.(asdf-test::load-asdf)#.(asdf-test::frob-packages)#.(asdf-test:run-test-script'|$script|))"; then
    echo "passed: $script"
  else
    echo "failed: $script"
    failed+=("$script")
  fi
done

if [[ ${#failed[@]} -gt 0 ]]; then
  die "${#failed[@]} of ${#SCRIPTS[@]} scripts failed: ${failed[*]}"
fi
echo "all ${#SCRIPTS[@]} scripts passed"
