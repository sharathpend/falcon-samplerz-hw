#!/bin/sh
# BerExp tests and SamplerZ KATs in Vivado's simulator (xsim) with the real Xilinx floating-point cores.
#
# usage: sh sim/run_xsim.sh [KATS] [EDGE] [VERSIONS] [LOOPS]
#   defaults: all 3072 KATs, 3 seeds per edge-case center, versions "A B C", loops "1 2 3"
# Needs vivado and python3 on PATH. One Vivado process. Results: sim/work_xsim/results.txt
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$ROOT/sim/work_xsim"
cd "$ROOT"
vivado -mode batch -nojournal -log sim/work_xsim/vivado.log -source sim/vivado/run_xsim.tcl \
  -tclargs "${1:-0}" "${2:-3}" "${3:-A B C}" "${4:-1 2 3}" > /dev/null
cat sim/work_xsim/results.txt
! grep -q FAIL sim/work_xsim/results.txt
