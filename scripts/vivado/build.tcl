# Synthesis and implementation of one SamplerZ configuration (Vivado, non-project mode).
#
# usage: vivado -mode batch -source scripts/vivado/build.tcl -tclargs VERSION LOOPS PERIOD_NS [OUTDIR [STRATEGY]]
#   VERSION    A, B or C
#   LOOPS      NUM_SAMPLING_LOOPS (1, 2, 3 in the paper)
#   PERIOD_NS  clock period constraint in ns
#   OUTDIR     default build/<VERSION><LOOPS>_<PERIOD_NS>ns (with _<STRATEGY> if STRATEGY is not Default)
#   STRATEGY   implementation strategy, one of the names in impl_strategies below (default Default)
# Writes utilization (flat, hierarchical, and of the SamplerZ module alone) and timing reports to OUTDIR,
# and one summary line to OUTDIR/summary.txt.
#
# Resources: samplerz_impl_top (rtl/impl/) only registers the I/O of SamplerZ for the device pins. The
# paper's resources (Table 4) are those of the SamplerZ module, samplerz_inst, without these registers;
# summary.txt gives both. Timing is that of the whole top level.
# The IP cores in ip/ were made with Vivado 2024.2 for xczu7ev-ffvc1156-2-e; other versions upgrade them.

# Implementation strategies: directives of opt_design, place_design, phys_opt_design (after placement),
# route_design and phys_opt_design after routing ("" = step skipped). The names follow Vivado's
# implementation strategies of the same name; Default is the flow of the reported results.
set impl_strategies {
  Default                             {Default Default             Default           Default            ""}
  Performance_Explore                 {Explore Explore             Explore           Explore            ""}
  Performance_ExplorePostRoutePhysOpt {Explore Explore             Explore           Explore            Explore}
  Performance_ExtraTimingOpt          {Default ExtraTimingOpt      Explore           NoTimingRelaxation ""}
  Performance_NetDelay_high           {Default ExtraNetDelay_high  AggressiveExplore AggressiveExplore  AggressiveExplore}
  Performance_EarlyBlockPlacement     {Default EarlyBlockPlacement Explore           Explore            ""}
  Performance_Retiming                {Default ExtraTimingOpt      AlternateFlowWithRetiming Explore    ""}
  Performance_RefinePlacement         {Default ExtraPostPlacementOpt Explore         Explore            ""}
  Congestion_SpreadLogic_high         {Default AltSpreadLogic_high AggressiveExplore AlternateCLBRouting ""}
  Aggressive                          {Explore ExtraTimingOpt      AggressiveExplore AggressiveExplore  AggressiveExplore}
}

if {$argc < 3} {
  puts "usage: vivado -mode batch -source build.tcl -tclargs VERSION LOOPS PERIOD_NS \[OUTDIR \[STRATEGY\]\]"
  puts "strategies: [dict keys $impl_strategies]"
  exit 1
}
set version [lindex $argv 0]
set loops [lindex $argv 1]
set period [lindex $argv 2]
set strategy [expr {$argc > 4 ? [lindex $argv 4] : "Default"}]
if {![dict exists $impl_strategies $strategy]} {
  puts "unknown strategy $strategy; one of: [dict keys $impl_strategies]"
  exit 1
}
lassign [dict get $impl_strategies $strategy] opt_dir place_dir physopt_dir route_dir postroute_dir
set root [file normalize [file join [file dirname [info script]] .. ..]]
if {$argc > 3 && [lindex $argv 3] ne ""} {
  set out [file normalize [lindex $argv 3]]
} elseif {$strategy eq "Default"} {
  set out [file join $root build "${version}${loops}_${period}ns"]
} else {
  set out [file join $root build "${version}${loops}_${period}ns_${strategy}"]
}
set part xczu7ev-ffvc1156-2-e

file delete -force $out
file mkdir $out
create_project -in_memory -part $part

# IP cores: generated in a copy, so ip/ stays clean
foreach xci [glob [file join $root ip * *.xci]] {
  set name [file rootname [file tail $xci]]
  file mkdir [file join $out ip $name]
  file copy $xci [file join $out ip $name]
  read_ip [file join $out ip $name "$name.xci"]
}
catch {upgrade_ip [get_ips]}
generate_target all [get_ips]
synth_ip [get_ips]

read_verilog -sv [list \
  [file join $root rtl impl samplerz_impl_top.sv] \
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

set xdc [file join $out clock.xdc]
set fh [open $xdc w]
puts $fh "create_clock -name clk -period $period \[get_ports clk\]"
close $fh
read_xdc $xdc

synth_design -top samplerz_impl_top -part $part \
  -generic "VERSION=\"$version\"" -generic NUM_SAMPLING_LOOPS=$loops
report_utilization -file [file join $out utilization_synth.rpt]

opt_design -directive $opt_dir
place_design -directive $place_dir
phys_opt_design -directive $physopt_dir
route_design -directive $route_dir
if {$postroute_dir ne ""} {
  phys_opt_design -directive $postroute_dir
}

report_utilization -file [file join $out utilization.rpt]
report_utilization -hierarchical -file [file join $out utilization_hier.rpt]
report_utilization -cells [get_cells samplerz_inst] -file [file join $out utilization_samplerz.rpt]
report_timing_summary -file [file join $out timing_summary.rpt]
report_timing -max_paths 10 -file [file join $out timing_paths.rpt]

# LUT/FF/DSP/BRAM of one row of the hierarchical utilization report (BRAM in RAMB36, RAMB18 = 0.5)
proc hier_resources {rpt instance} {
  set fh [open $rpt r]
  set text [read $fh]
  close $fh
  foreach line [split $text "\n"] {
    set cols [lmap c [split $line |] {string trim $c}]
    if {[lindex $cols 1] eq $instance} {
      lassign [lrange $cols 3 11] luts - - - ffs ramb36 ramb18 - dsps
      set bram [expr {$ramb36 + 0.5 * $ramb18}]
      if {$bram == int($bram)} {
        set bram [expr {int($bram)}]
      }
      return "$luts/$ffs/$dsps/$bram"
    }
  }
  return "?"
}
set hier [file join $out utilization_hier.rpt]
set res_samplerz [hier_resources $hier samplerz_inst]
set res_top [hier_resources $hier samplerz_impl_top]

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set line "version $version loops $loops strategy $strategy period ${period}ns WNS ${wns}ns\
 fmax [format %.1f [expr {1000.0 / ($period - $wns)}]]MHz LUT/FF/DSP/BRAM $res_samplerz (with I/O registers $res_top)"
set fh [open [file join $out summary.txt] w]
puts $fh $line
close $fh
puts $line
