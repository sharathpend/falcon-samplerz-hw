`timescale 1ns/1ps
// SamplerZ KAT testbench.
//   `VERSION "A", "B" or "C"   `NL NUM_SAMPLING_LOOPS   `VEC vector file (gen_samplerz_vectors.py)
//   `LAT expected latency when the first round accepts (0: not checked)
//   `MULTLAT, `SUBLAT, `EXPLAT: MULT_OUTPUT_LATENCY, DOUBLE_SUB_LATENCY, EXP_OUTPUT_LATENCY (default 2, 1, 8)
// Reference candidate i runs in sampling loop (i % NL) in round (i / NL); SamplerZ returns the
// lowest loop that accepts, which is the reference's first accepted candidate. Loops without a
// reference candidate get all-zero randomness.
// Checks every KAT's output, the latency of the KATs accepted in the first round, and reports the
// cycles each further round adds.
`ifdef TB_CONFIG
  `include "tb_config.vh" // settings of the run (sim/vivado/run_xsim.tcl)
`endif
`ifndef NL
  `define NL 1
`endif
`ifndef MULTLAT
  `define MULTLAT 2
`endif
`ifndef SUBLAT
  `define SUBLAT 1
`endif
`ifndef EXPLAT
  `define EXPLAT 8
`endif
module samplerz_tb;
  localparam integer NL = `NL;
  localparam integer MAXC = 64; // candidates per KAT (the KATs need at most 10)

  reg clk = 0;
  always #5 clk = ~clk;

  reg              din_val = 0, ftype = 0;
  reg  [63:0]      mu = 0, isig = 0, dss = 0;
  reg              rv = 0;
  reg  [72*NL-1:0] r72 = 0;
  reg  [64*NL-1:0] r64 = 0;
  reg  [NL-1:0]    r1 = 0;
  wire             req, dv;
  wire [63:0]      w;

  samplerz #(
    .VERSION             (`VERSION),
    .NUM_SAMPLING_LOOPS  (NL),
    .MULT_OUTPUT_LATENCY (`MULTLAT),
    .DOUBLE_SUB_LATENCY  (`SUBLAT),
    .EXP_OUTPUT_LATENCY  (`EXPLAT)
  ) dut (
    .clk                       (clk),
    .rst                       (1'b0),
    .falcon_type               (ftype),
    .din_val_i                 (din_val),
    .mu                        (mu),
    .inv_sigma_prime_sqr_div_2 (dss),
    .inv_sigma_prime           (isig),
    .rand_72_val_i             (rv),
    .rand_72_i                 (r72),
    .rand_64_val_i             (rv),
    .rand_64_i                 (r64),
    .rand_1_val_i              (rv),
    .rand_1_i                  (r1),
    .request_rand              (req),
    .dout_val_o                (dv),
    .w_o                       (w)
  );

  // candidates of the current KAT
  reg  [71:0] cu [0:MAXC-1];
  reg         cb [0:MAXC-1];
  reg  [63:0] cr [0:MAXC-1];
  integer nc;

  task drive_round(input integer rd);
    integer l, i;
    begin
      for (l = 0; l < NL; l = l + 1) begin
        i = rd * NL + l;
        r72[l*72 +: 72] = (i < nc) ? cu[i] : 72'd0;
        r1[l]           = (i < nc) ? cb[i] : 1'b0;
        r64[l*64 +: 64] = (i < nc) ? cr[i] : 64'd0;
      end
    end
  endtask

  reg  [63:0] vmu, vis, vds, vz, trr;
  reg  [71:0] tu;
  integer vft, tb_, ta, k, fd, rr, nv = 0, pass = 0, t, rounds;
  integer n1 = 0, bad_lat = 0, lat_min = 1 << 30, lat_max = 0, extra_min = 1 << 30, extra_max = 0, l1 = 0;

  initial begin
    fd = $fopen(`VEC, "r");
    repeat (5) @(negedge clk);
    while (!$feof(fd)) begin
      rr = $fscanf(fd, "V %h %h %h %d %h %d\n", vmu, vis, vds, vft, vz, nc);
      if (rr == 6) begin
        for (k = 0; k < nc; k = k + 1) begin
          rr = $fscanf(fd, "I %h %d %h %d\n", tu, tb_, trr, ta);
          cu[k] = tu;
          cb[k] = tb_;
          cr[k] = trr;
        end
        nv = nv + 1;
        @(negedge clk);
        din_val = 1;
        mu = vmu;
        isig = vis;
        dss = vds;
        ftype = vft[0];
        drive_round(0);
        rv = 1;
        @(negedge clk);
        din_val = 0;
        rv = 0;
        mu = 64'bx;
        isig = 64'bx;
        dss = 64'bx;
        t = 1;
        rounds = 0;
        while (!dv && t < 3000) begin
          if (req) begin
            // the next round's randomness, one cycle after the request
            rounds = rounds + 1;
            @(negedge clk);
            t = t + 1;
            drive_round(rounds);
            rv = 1;
            @(negedge clk);
            t = t + 1;
            rv = 0;
          end else begin
            @(negedge clk);
            t = t + 1;
          end
        end
        if (dv && w === vz) pass = pass + 1;
        else $display("  vector %0d: hw %0d (valid %b), expected %0d (%0d candidate(s))", nv, $signed(w), dv, $signed(vz), nc);
        if (rounds == 1) begin
          n1 = n1 + 1;
          l1 = t;
          if (t < lat_min) lat_min = t;
          if (t > lat_max) lat_max = t;
          if (`LAT != 0 && t != `LAT) bad_lat = bad_lat + 1;
        end else if (rounds > 1 && l1 > 0) begin
          if ((t - l1) / (rounds - 1) < extra_min) extra_min = (t - l1) / (rounds - 1);
          if ((t - l1) / (rounds - 1) > extra_max) extra_max = (t - l1) / (rounds - 1);
        end
        repeat (5) @(negedge clk);
      end
    end
    $display("  samplerz version %s, NUM_SAMPLING_LOOPS=%0d: %0d of %0d vectors correct; latency %0d..%0d (expected %0d, %0d of %0d first-round vectors differ); each further round adds %0d..%0d cycles -> %s",
             `VERSION, NL, pass, nv, lat_min, lat_max, `LAT, bad_lat, n1, extra_min, extra_max, (pass == nv && bad_lat == 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
