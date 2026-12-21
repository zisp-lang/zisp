#!/usr/bin/env bash
#
# Print each benchmark's time under zisp, SBCL, and CLISP from the files
# tests/run-bench.sh writes, with the zisp/SBCL and zisp/CLISP ratios and
# the geometric mean of each ratio over the benchmarks both ran.
#
#   tests/compare-bench.sh                # zisp-compile.txt against sbcl and clisp
#   tests/compare-bench.sh zisp           # the interpreted zisp results
#   RESULTS_DIR=/path tests/compare-bench.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RESULTS_DIR="${RESULTS_DIR:-$ROOT/zig-out/bench-results}"
ZISP_RUN="${1:-zisp-compile}"

die() { echo "error: $*" >&2; exit 1; }

case "$ZISP_RUN" in
  zisp|zisp-compile) ;;
  *) die "usage: tests/compare-bench.sh [zisp|zisp-compile]" ;;
esac

for name in "$ZISP_RUN" sbcl clisp; do
  [[ -f "$RESULTS_DIR/$name.txt" ]] || die "$RESULTS_DIR/$name.txt is missing: run tests/run-bench.sh $name"
done

awk -v zisp_label="$ZISP_RUN" '
  FILENAME == ARGV[1] { if (!($1 in order)) { order[$1] = ++count; names[count] = $1 } zisp[$1] = $2; next }
  FILENAME == ARGV[2] { sbcl[$1] = $2; next }
  FILENAME == ARGV[3] { clisp[$1] = $2; next }
  function shown(seconds) { return (seconds == "") ? "-" : seconds }
  function ratio(numerator, denominator) {
    if (numerator == "" || denominator == "" || numerator == "error" || denominator == "error" || denominator + 0 == 0)
      return ""
    return numerator / denominator
  }
  END {
    printf "%-26s %12s %10s %10s %11s %11s\n", "benchmark", zisp_label, "sbcl", "clisp", "zisp/sbcl", "zisp/clisp"
    for (row = 1; row <= count; row++) {
      name = names[row]
      over_sbcl = ratio(zisp[name], sbcl[name])
      over_clisp = ratio(zisp[name], clisp[name])
      if (over_sbcl != "") { sbcl_logs += log(over_sbcl); sbcl_count++ }
      if (over_clisp != "") { clisp_logs += log(over_clisp); clisp_count++ }
      printf "%-26s %12s %10s %10s %11s %11s\n", name, shown(zisp[name]), shown(sbcl[name]), shown(clisp[name]),
        (over_sbcl == "") ? "-" : sprintf("%.2f", over_sbcl),
        (over_clisp == "") ? "-" : sprintf("%.2f", over_clisp)
    }
    printf "%-26s %12s %10s %10s %11s %11s\n", "geometric mean", "", "", "",
      sbcl_count ? sprintf("%.2f", exp(sbcl_logs / sbcl_count)) : "-",
      clisp_count ? sprintf("%.2f", exp(clisp_logs / clisp_count)) : "-"
  }
' "$RESULTS_DIR/$ZISP_RUN.txt" "$RESULTS_DIR/sbcl.txt" "$RESULTS_DIR/clisp.txt"
