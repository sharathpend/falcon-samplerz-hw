`timescale 1ns/1ps
// ApproxExp (`DUT approxexp_horner or approxexp_estrin): one call at a time, every output written to
// `OUT for ae_check.py. Checks that every call has latency `LAT.
module ae_tb;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         v = 0;
  reg  [63:0] x = 0, c = 0;
  wire        dv;
  wire [63:0] e;
  reg  [63:0] tx, tc;
  integer fd, fo, rr, n = 0, t, bad_lat = 0;

  `DUT dut (
    .clk      (clk),
    .rst      (1'b0),
    .din_val  (v),
    .ccs_i    (c),
    .x_i      (x),
    .dout_val (dv),
    .exp_o    (e)
  );

  initial begin
    fd = $fopen(`VEC, "r");
    fo = $fopen(`OUT, "w");
    repeat (3) @(negedge clk);
    while (!$feof(fd)) begin
      rr = $fscanf(fd, "%h %h\n", tx, tc);
      if (rr == 2) begin
        @(negedge clk);
        v = 1;
        x = tx;
        c = tc;
        @(negedge clk);
        v = 0;
        x = 64'bx;
        c = 64'bx;
        t = 1;
        while (!dv && t < 100) begin
          @(negedge clk);
          t = t + 1;
        end
        if (t != `LAT) bad_lat = bad_lat + 1;
        $fdisplay(fo, "%016h", e);
        n = n + 1;
        @(negedge clk);
      end
    end
    $fclose(fo);
    $display("  %0d calls, latency %0d cycles expected, %0d calls with another latency -> %s",
             n, `LAT, bad_lat, bad_lat ? "FAIL" : "PASS");
    $finish;
  end
endmodule
