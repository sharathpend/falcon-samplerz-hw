#!/bin/sh
# Synthesis and implementation of the nine configurations of the paper (versions A, B, C with 1, 2, 3
# sampling loops), JOBS at a time, each at the clock period of the paper's Fmax (Table 4).
#
# usage: sh scripts/vivado/build_all.sh [JOBS [STRATEGY]]
#   JOBS      Vivado processes at a time (default 4)
#   STRATEGY  implementation strategy, one of those in build.tcl (default Default, the flow of the reported
#             results); other strategies write to build/<config>_<STRATEGY>/
# Needs vivado on PATH. Results: build/<config>/summary.txt and *.rpt, logs in build/<config>.log.
set -e
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
JOBS=${1:-4}
STRATEGY=${2:-Default}
if [ "$STRATEGY" = Default ]; then SUFFIX=""; else SUFFIX="_$STRATEGY"; fi
export STRATEGY SUFFIX
mkdir -p "$ROOT/build"
# configuration and period (ns) from the paper's Fmax: A 115/114/113, B 131/130/128, C 135/132/131 MHz
printf '%s\n' "A 1 8.696" "A 2 8.772" "A 3 8.850" "B 1 7.634" "B 2 7.692" "B 3 7.813" \
  "C 1 7.407" "C 2 7.576" "C 3 7.634" |
  xargs -P "$JOBS" -L 1 sh -c 'd="build/$1$2$SUFFIX"; cd "$0" && vivado -mode batch -nojournal -log "$d.log" \
    -source scripts/vivado/build.tcl -tclargs "$1" "$2" "$3" "$d" "$STRATEGY" > /dev/null; \
    cat "$d/summary.txt" 2> /dev/null || echo "$1$2: no summary, see $d.log"' "$ROOT"
