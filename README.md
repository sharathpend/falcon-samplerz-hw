# FALCON SamplerZ hardware

SystemVerilog code of the SamplerZ designs in

> Sharath Pendyala, Rahul Magesh, Elif Bilge Kavun and Aydin Aysu. *Accelerating FALCON: Speed Records for
> FALCON's SamplerZ on Xilinx FPGAs.* Cryptology ePrint Archive, Paper 2025/1490.
> <https://eprint.iacr.org/2025/1490>

SamplerZ is FALCON's discrete Gaussian sampler. The design supports FALCON-512 and FALCON-1024 and is built
on Xilinx Floating-Point (v7.1) IP cores for the double-precision operations. It comes in the paper's
three versions, each with 1, 2 or 3 parallel sampling loops:

| Version | BerExp | ApproxExp | Latency (cycles) |
|---|---|---|---|
| A | integer domain (Algorithm 4) | Horner's Method (Algorithm 3), 12 cycles | 35 |
| B | integer domain (Algorithm 4) | Estrin's Scheme (Algorithm 6), 6 parallel MACs | 28 |
| C | floating point with the Xilinx exponential core (Algorithm 7) | none | 22 |

The latency is from the input to the sample when the first round of candidates is accepted; each further
round adds 33 (A), 26 (B) or 20 (C) cycles. The paper's implementation results (Table 4, Zynq UltraScale+
XCZU7EV-FFVC1156-2-E, Vivado 2024.2):

| Design | Loops | LUT / FF / DSP / BRAM | Fmax (MHz) |
|---|---|---|---|
| A1, A2, A3 | 1, 2, 3 | 10k/6k/108/0, 17k/10k/202/0, 22k/14k/293/0 | 115, 114, 113 |
| B1, B2, B3 | 1, 2, 3 | 9k/5k/188/0, 16k/8k/365/0, 23k/11k/542/0 | 131, 130, 128 |
| C1, C2, C3 | 1, 2, 3 | 7k/4k/94/2.5, 12k/7k/174/5, 15k/9k/254/7.5 | 135, 132, 131 |

The resources are those of the SamplerZ module alone. They exclude `rtl/impl/samplerz_impl_top.sv`, the
top level that registers the inputs and outputs of SamplerZ so that the design can be placed on the
device's pins. In the hierarchical utilization report this is the row `samplerz_inst`; `summary.txt`
gives both counts.

The architecture, the IP cores and their latencies, and the cycle counts are those of the paper; the
resource and timing numbers of this code can differ slightly from the table above. `scripts/vivado/`
reproduces them.

## Repository

| Path | Contents |
|---|---|
| `rtl/samplerz.sv` | SamplerZ (Algorithm 1): pre-sampler, sampling loops, output selection. Parameters `VERSION` (`"A"`, `"B"`, `"C"`) and `NUM_SAMPLING_LOOPS` |
| `rtl/berexp_int.sv` | integer-domain BerExp (versions A and B) |
| `rtl/berexp_fpexp.sv` | floating-point BerExp (version C) |
| `rtl/approxexp_horner.sv`, `rtl/approxexp_estrin.sv` | ApproxExp, Horner's Method and Estrin's Scheme |
| `rtl/common/` | BaseSampler, FPR_Floor (Algorithm 5), multiplier + floor, floor of a double, wrappers of the IP cores |
| `rtl/impl/samplerz_impl_top.sv` | top level for Vivado (registers all I/O for the device pins; not simulated; not in the resources above) |
| `ip/` | the Xilinx Floating-Point IP cores (`.xci`, Vivado 2024.2, XCZU7EV) |
| `sim/` | testbenches, Python reference and models, behavioral stand-ins of the IP cores, run scripts |
| `scripts/vivado/` | synthesis and implementation |

## Interface

```
samplerz #(.VERSION("C"), .NUM_SAMPLING_LOOPS(1)) u (
  .clk, .rst,
  .falcon_type,                 // 0 = FALCON-512, 1 = FALCON-1024 (selects sigma_min)
  .din_val_i, .mu,              // center (double)
  .inv_sigma_prime,             // 1/sigma' (double)
  .inv_sigma_prime_sqr_div_2,   // 1/(2 sigma'^2) (double)
  .rand_72_val_i, .rand_72_i,   // per loop ii: [ii*72 +: 72], BaseSampler input
  .rand_1_val_i,  .rand_1_i,    // per loop ii: [ii], sign bit b
  .rand_64_val_i, .rand_64_i,   // per loop ii: [ii*64 +: 64], the 8 BerExp bytes, first compared in [63:56]
  .request_rand,                // the next round's randomness may be driven
  .dout_val_o, .w_o);           // sample, 64-bit two's complement
```

Drive the first round's randomness (one candidate per sampling loop) with its valids in the same cycle as
`din_val_i`. When `request_rand` is high, drive the next round's randomness with its valids in one cycle,
at least one cycle later; it is used if no loop accepts. Start the next sample after `dout_val_o`. The
sampling loops run in lockstep and the lowest loop that accepts gives the sample.

## Running the tests

The testbenches check the design against FALCON's reference (falcon.py, the specification's Python code):

- all 3072 SamplerZ KATs of the FALCON specification (FALCON-512 and FALCON-1024), for every version and
  number of sampling loops, plus 96 edge cases (centers 0, -0, integers, halves, large values) checked
  against the same reference;
- BaseSampler against FALCON's base sampler;
- ApproxExp: version A bit-exact with FALCON's `fpr_expm_p63`, version B bit-exact with a model of its
  arithmetic;
- BerExp: z and the decision bit-exact with a model of each version, with multi-byte comparisons;
- the latency of every unit and of SamplerZ.

### Without Vivado (Icarus Verilog)

Needs [Icarus Verilog](https://github.com/steveicarus/iverilog) 12 or newer and Python 3 (standard library
only). The Xilinx cores are replaced by the behavioral stand-ins in `sim/models/xilinx_fp_standins.sv`
(IEEE-754 double arithmetic, round-to-nearest-even conversions, and the C library's `exp()` for the
exponential core).

```sh
sh sim/run_all.sh                        # everything, about 1 minute
sh sim/run_all.sh --kats 10 --loops 1    # quick check
sh sim/run_all.sh --versions C --samplerz-only
```

Every test prints a line ending in `PASS` or `FAIL`; the script exits with status 1 if any test failed.
Results are in `sim/work/results.txt`.

### With the real IP cores (Vivado xsim)

```sh
sh sim/run_xsim.sh                       # all tests, all KATs
sh sim/run_xsim.sh 10 1 C 1              # 10 KATs per set, 1 edge seed, version C, 1 loop
```

For version C the exponential core can differ from `exp()` in the last bit, so its BerExp test checks
the decisions only; the KATs are checked as usual.

## Synthesis and implementation (Vivado)

```sh
vivado -mode batch -source scripts/vivado/build.tcl -tclargs C 1 7.407    # version, loops, clock period (ns)
sh scripts/vivado/build_all.sh 4                                          # all nine designs, 4 at a time
```

Reports (utilization, timing) are written to `build/<design>/`; `summary.txt` has one line per design:
WNS, Fmax, and LUT/FF/DSP/BRAM of the SamplerZ module, followed by the counts with the I/O registers of
the top level. `utilization_samplerz.rpt` is the full utilization report of the SamplerZ module. The IP
cores were generated with Vivado 2024.2 for XCZU7EV-FFVC1156-2-E; other Vivado versions upgrade them.

Both scripts take an optional implementation strategy (the last argument), whose names follow Vivado's
implementation strategies: `Default` (the default flow), `Performance_Explore`,
`Performance_ExplorePostRoutePhysOpt`, `Performance_ExtraTimingOpt`, `Performance_NetDelay_high`,
`Performance_EarlyBlockPlacement`, `Performance_Retiming`, `Performance_RefinePlacement`,
`Congestion_SpreadLogic_high` and `Aggressive`. `build.tcl` lists the directive each one gives to
`opt_design`, `place_design`, `phys_opt_design` and `route_design`. A strategy changes how Vivado
optimizes, places and routes the netlist, not the RTL or its cycle counts.

```sh
sh scripts/vivado/build_all.sh 4 Performance_ExplorePostRoutePhysOpt         # results in build/<design>_<strategy>/
```

## License

MIT, see [LICENSE](LICENSE). `sim/python/samplerz.py` and the KATs in `sim/python/falcon_kats/` are from
[falcon.py](https://github.com/tprest/falcon.py) by Thomas Prest (MIT, `sim/python/LICENSE_falcon_py`).
The Xilinx IP cores in `ip/` are configurations of Xilinx (AMD) IP and need a Vivado installation.

## Citation

```bibtex
@misc{pmka25,
  author       = {Sharath Pendyala and Rahul Magesh and Elif Bilge Kavun and Aydin Aysu},
  title        = {Accelerating {FALCON}: Speed Records for {FALCON}'s {SamplerZ} on {Xilinx} {FPGAs}},
  howpublished = {Cryptology {ePrint} Archive, Paper 2025/1490},
  year         = {2025},
  url          = {https://eprint.iacr.org/2025/1490}
}
```
