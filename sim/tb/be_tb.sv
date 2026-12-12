`timescale 1ns/1ps
// BerExp (berexp_int with `APPROXEXP "HORNER" or "ESTRIN", or berexp_fpexp with `FPEXP): one call at a time with the vectors of
// gen_be_vectors.py. Checks z (`ZSIG, captured when `ZVAL) and w bit-exact against the model,
// the latency (`LAT), and counts the calls whose decision differs from FALCON's (some vectors are made
// to compare beyond the first byte of the hardware's z, where FALCON's z can differ).
// With `NO_Z_CHECK (the real Xilinx exponential core, whose exp() can differ in the last bit), z is only
// reported and the decisions w are checked against the model.
`ifdef TB_CONFIG
  `include "tb_config.vh" // settings of the run (sim/vivado/run_xsim.tcl)
`endif
module be_tb;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         v = 0;
  reg  [63:0] x = 0, ccs = 0, rnd = 0;
  wire        dv, w;
  reg  [63:0] zcap = 0;
  reg  [63:0] tx, tc, tr, tz;
  integer tw, tf, fd, rr, n = 0, t, ez = 0, ew = 0, ef = 0, bad_lat = 0;

`ifdef FPEXP
  berexp_fpexp dut (
`else
  berexp_int #(
    .APPROXEXP (`APPROXEXP)
  ) dut (
`endif
    .clk        (clk),
    .rst        (1'b0),
    .din_val_i  (v),
    .ccs_i      (ccs),
    .x_i        (x),
    .rand_64_i  (rnd),
    .dout_val_o (dv),
    .w_o        (w)
  );

  always @(posedge clk) if (`ZVAL) zcap <= `ZSIG;

  initial begin
    fd = $fopen(`VEC, "r");
    repeat (3) @(negedge clk);
    while (!$feof(fd)) begin
      rr = $fscanf(fd, "%h %h %h %h %d %d\n", tx, tc, tr, tz, tw, tf);
      if (rr == 6) begin
        @(negedge clk);
        v = 1;
        x = tx;
        ccs = tc;
        rnd = tr;
        @(negedge clk);
        v = 0;
        x = 64'bx;
        ccs = 64'bx;
        rnd = 64'bx;
        t = 1;
        while (!dv && t < 100) begin
          @(negedge clk);
          t = t + 1;
        end
        if (t != `LAT) bad_lat = bad_lat + 1;
        if (zcap !== tz) begin
          ez = ez + 1;
          if (ez <= 5) $display("  z MISMATCH call %0d: hw %h model %h", n, zcap, tz);
        end
        if (w !== tw[0]) begin
          ew = ew + 1;
          if (ew <= 5) $display("  w MISMATCH call %0d: hw %b model %0d", n, w, tw);
        end
        if (w !== tf[0]) ef = ef + 1;
        n = n + 1;
        @(negedge clk);
      end
    end
    $display("  %0d calls, latency %0d expected (%0d calls differ); z wrong %0d, w wrong %0d; w differs from FALCON's %0d -> %s",
             n, `LAT, bad_lat, ez, ew, ef,
`ifdef NO_Z_CHECK
             (ew == 0 && bad_lat == 0) ? "PASS" : "FAIL");
`else
             (ez == 0 && ew == 0 && bad_lat == 0) ? "PASS" : "FAIL");
`endif
    $finish;
  end
endmodule
