# BerExp tests and SamplerZ KATs in Vivado's simulator (xsim) with the real Xilinx floating-point cores.
#
# usage (from the repository root):
#   vivado -mode batch -nojournal -log sim/work_xsim/vivado.log -source sim/vivado/run_xsim.tcl \
#     -tclargs [KATS] [EDGE] [VERSIONS] [LOOPS]
#   KATS      SamplerZ KATs per parameter set, 0 = all 3072 (default 0)
#   EDGE      seeds per edge-case center (default 3)
#   VERSIONS  default "A B C"
#   LOOPS     default "1 2 3"
# Needs python3 on PATH (test vectors). Results: sim/work_xsim/results.txt and one log per test.
#
# The cores of versions A and B (multiply, subtract, conversions) are checked bit-exact against the
# models. For version C the exponential core can differ from the C library's exp() in the last bit,
# so BerExp C is checked on its decisions against FALCON only (NO_Z_CHECK); the KATs are checked as usual.

set kats [expr {$argc > 0 ? [lindex $argv 0] : 0}]
set edge [expr {$argc > 1 ? [lindex $argv 1] : 3}]
set versions [expr {$argc > 2 ? [lindex $argv 2] : "A B C"}]
set loops [expr {$argc > 3 ? [lindex $argv 3] : "1 2 3"}]

set root [file normalize [file join [file dirname [info script]] .. ..]]
set out [file join $root sim work_xsim]
set py [file join $root sim python]
set part xczu7ev-ffvc1156-2-e

# clear earlier results, but keep this run's Vivado log (run_xsim.sh writes it to $out)
file mkdir $out
foreach f [glob -nocomplain -directory $out *] {
  if {[file tail $f] ne "vivado.log"} { file delete -force $f }
}
set results [open [file join $out results.txt] w]

proc note {msg} {
  global results
  puts $msg
  puts $results $msg
  flush $results
}

# test vectors
exec python3 -B [file join $py gen_samplerz_vectors.py] -n $kats --edge $edge -o [file join $out samplerz_vec.txt]
foreach v $versions {
  exec python3 -B [file join $py gen_be_vectors.py] $v $out
}

create_project xsim_proj [file join $out proj] -part $part -force
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]
# compile every file: with automatic management Vivado compiles only the files under the top as it last
# parsed it, which misses the BerExp module that the included tb_config.vh selects
set_property source_mgmt_mode None [current_project]

add_files [list \
  [file join $root rtl samplerz.sv] \
  [file join $root rtl berexp_int.sv] \
  [file join $root rtl berexp_fpexp.sv] \
  [file join $root rtl approxexp_horner.sv] \
  [file join $root rtl approxexp_estrin.sv] \
  [file join $root rtl common base_sampler.sv] \
  [file join $root rtl common fpr_floor.sv] \
  [file join $root rtl common fpu_mult_floor.sv] \
  [file join $root rtl common double_to_int_floor.sv] \
  [file join $root rtl common fp_ip_wrappers.sv] \
]
foreach xci [glob [file join $root ip * *.xci]] {
  set name [file rootname [file tail $xci]]
  file mkdir [file join $out ip $name]
  file copy $xci [file join $out ip $name]
  add_files [file join $out ip $name "$name.xci"]
}
catch {upgrade_ip [get_ips]}
generate_target {simulation} [get_ips]

# one simulation set per testbench (sim_1: SamplerZ, sim_be: BerExp), each with the design sources
add_files -fileset sim_1 [file join $root sim tb samplerz_tb.sv]
create_fileset -simset sim_be
add_files -fileset sim_be [file join $root sim tb be_tb.sv]
foreach fs {sim_1 sim_be} {
  set_property include_dirs [list $out] [get_filesets $fs]
  set_property verilog_define [list TB_CONFIG] [get_filesets $fs]
  set_property -name {xsim.simulate.runtime} -value {1000ms} -objects [get_filesets $fs]
  # each test changes only the included tb_config.vh, which an incremental compile does not see
  set_property -name {xsim.compile.incremental} -value {false} -objects [get_filesets $fs]
}

proc run_test {name fs top config} {
  global out
  set fh [open [file join $out tb_config.vh] w]
  puts $fh $config
  close $fh
  set_property top $top [get_filesets $fs]
  set_property top_lib xil_defaultlib [get_filesets $fs]
  if {[catch {launch_simulation -simset $fs -mode behavioral} err]} {
    note "  $name: simulation did not run ($err) -> FAIL"
    return
  }
  close_sim -force
  set log [file join $out proj xsim_proj.sim $fs behav xsim simulate.log]
  file copy -force $log [file join $out "$name.log"]
  set fh [open $log r]
  set text [read $fh]
  close $fh
  set line ""
  foreach l [split $text "\n"] {
    if {[string match "*PASS*" $l] || [string match "*FAIL*" $l]} { set line $l }
  }
  if {$line eq ""} { set line "  no result in $name.log -> FAIL" }
  note "  $name:$line"
}

note "== BerExp (real cores)"
foreach v $versions {
  set vec [file join $out "be_vec_$v.txt"]
  switch $v {
    A { set cfg "`define APPROXEXP \"HORNER\"\n`define ZSIG dut.z_net\[0\]\n`define ZVAL dut.approxexp_tvalid_d0\n`define LAT 25" }
    B { set cfg "`define APPROXEXP \"ESTRIN\"\n`define ZSIG dut.z_net\[0\]\n`define ZVAL dut.approxexp_tvalid_d0\n`define LAT 18" }
    default { set cfg "`define FPEXP\n`define NO_Z_CHECK\n`define ZSIG dut.z_net_mult_2\n`define ZVAL dut.z_net_val\n`define LAT 12" }
  }
  run_test "berexp_$v" sim_be be_tb "$cfg\n`define VEC \"$vec\""
}

note "== SamplerZ KATs and edge cases (real cores)"
set vec [file join $out samplerz_vec.txt]
foreach v $versions {
  set lat [dict get {A 35 B 28 C 22} $v]
  foreach nl $loops {
    run_test "samplerz_${v}_$nl" sim_1 samplerz_tb "`define VERSION \"$v\"\n`define NL $nl\n`define LAT $lat\n`define VEC \"$vec\""
  }
}

close $results
close_project
