#!/bin/sh
# Functional tests of the SamplerZ designs (versions A, B, C) with Icarus Verilog, against the FALCON
# reference: the SamplerZ KATs of the FALCON specification (via falcon.py) and bit-exact models of
# BaseSampler, ApproxExp and BerExp. The Xilinx floating-point cores are replaced by the behavioral
# stand-ins in models/xilinx_fp_standins.sv.
#
# usage: sh run_all.sh [--kats N] [--edge S] [--loops "1 2 3"] [--versions "A B C"] [--samplerz-only]
#   --kats N          SamplerZ KATs per parameter set (FALCON-512 and FALCON-1024); default 0 = all 3072
#   --edge S          edge-case centers (mu = 0, -0, integers, halves, large) with S random streams each,
#                     checked against the same reference; default 3 (96 vectors), 0 = none
#   --loops           NUM_SAMPLING_LOOPS values for the SamplerZ KATs; default "1 2 3"
#   --versions        default "A B C"
#   --samplerz-only   skip the BaseSampler, ApproxExp and BerExp tests
#
# Needs iverilog and vvp (Icarus Verilog 12 or newer) and python3 on PATH.
# Results: work/results.txt; the script exits with status 1 if any test failed.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
KATS=0
EDGE=3
LOOPS="1 2 3"
VERSIONS="A B C"
LEAF=1
while [ $# -gt 0 ]; do
  case "$1" in
    --kats) KATS=$2; shift ;;
    --edge) EDGE=$2; shift ;;
    --loops) LOOPS=$2; shift ;;
    --versions) VERSIONS=$2; shift ;;
    --samplerz-only) LEAF=0 ;;
    *) sed -n '2,18p' "$0"; exit 1 ;;
  esac
  shift
done

W="$HERE/work"
rm -rf "$W"
mkdir -p "$W"
PY="python3 -B"
P="$HERE/python"
RTL="$ROOT/rtl/samplerz.sv $ROOT/rtl/berexp_int.sv $ROOT/rtl/berexp_fpexp.sv $ROOT/rtl/approxexp_horner.sv \
$ROOT/rtl/approxexp_estrin.sv $ROOT/rtl/common/base_sampler.sv $ROOT/rtl/common/fpr_floor.sv \
$ROOT/rtl/common/fpu_mult_floor.sv $ROOT/rtl/common/double_to_int_floor.sv $ROOT/rtl/common/fp_ip_wrappers.sv \
$HERE/models/xilinx_fp_standins.sv"
IV="iverilog -g2012"

: > "$W/results.txt"
note() { echo "$1" | tee -a "$W/results.txt"; }
note "== $(iverilog -V 2>&1 | head -n 1)"

sz_lat() { case $1 in A) echo 35 ;; B) echo 28 ;; *) echo 22 ;; esac; }
be_lat() { case $1 in A) echo 25 ;; B) echo 18 ;; *) echo 12 ;; esac; }
ae_lat() { case $1 in A) echo 16 ;; *) echo 9 ;; esac; }

if [ $LEAF = 1 ]; then
  echo "== BaseSampler"
  $PY "$P/gen_bs_vectors.py" "$W" > /dev/null
  $IV -DVEC="\"$W/bs_vec.txt\"" -o "$W/bs.vvp" "$HERE/tb/bs_tb.sv" "$ROOT/rtl/common/base_sampler.sv"
  note "$(vvp -n "$W/bs.vvp" | grep -v finish)"

  echo "== ApproxExp"
  $PY "$P/gen_ae_vectors.py" "$W" > /dev/null
  for v in $VERSIONS; do
    case $v in A) dut=approxexp_horner ;; B) dut=approxexp_estrin ;; *) continue ;; esac
    $IV -DDUT=$dut -DVEC="\"$W/ae_vec.txt\"" -DOUT="\"$W/ae_out_$v.txt\"" -DLAT=$(ae_lat $v) -o "$W/ae_$v.vvp" \
      "$HERE/tb/ae_tb.sv" $RTL
    note "  $dut:$(vvp -n "$W/ae_$v.vvp" | grep -v finish)"
    note "$($PY "$P/ae_check.py" $v "$W" || true)"
  done

  echo "== BerExp"
  for v in $VERSIONS; do
    $PY "$P/gen_be_vectors.py" $v "$W" > /dev/null
    case $v in
      A) dut=berexp_int; def="-DAPPROXEXP=\"HORNER\""; zs=dut.z_net[0]; zv=dut.approxexp_tvalid_d0 ;;
      B) dut=berexp_int; def="-DAPPROXEXP=\"ESTRIN\""; zs=dut.z_net[0]; zv=dut.approxexp_tvalid_d0 ;;
      *) dut=berexp_fpexp; def="-DFPEXP"; zs=dut.z_net_mult_2; zv=dut.z_net_val ;;
    esac
    $IV $def -DVEC="\"$W/be_vec_$v.txt\"" -DZSIG=$zs -DZVAL=$zv -DLAT=$(be_lat $v) -o "$W/be_$v.vvp" \
      "$HERE/tb/be_tb.sv" $RTL
    note "  $dut ($v):$(vvp -n "$W/be_$v.vvp" | grep -v finish)"
  done
fi

echo "== SamplerZ KATs (and edge cases)"
$PY "$P/gen_samplerz_vectors.py" -n "$KATS" --edge "$EDGE" -o "$W/samplerz_vec.txt"
for v in $VERSIONS; do
  for nl in $LOOPS; do
    $IV -DVERSION="\"$v\"" -DNL=$nl -DLAT=$(sz_lat $v) -DVEC="\"$W/samplerz_vec.txt\"" -o "$W/sz_${v}_$nl.vvp" \
      "$HERE/tb/samplerz_tb.sv" $RTL
    vvp -n "$W/sz_${v}_$nl.vvp" > "$W/sz_${v}_$nl.log"
    grep "KAT " "$W/sz_${v}_$nl.log" | head -n 10 || true
    note "$(grep "NUM_SAMPLING_LOOPS" "$W/sz_${v}_$nl.log")"
  done
done

NPASS=$(grep -c "PASS" "$W/results.txt" || true)
NFAIL=$(grep -c -v -E "PASS|^==" "$W/results.txt" || true)
echo "== Summary: $NPASS passed, $NFAIL failed or missing (details in $W/results.txt)"
[ "$NFAIL" = 0 ]
