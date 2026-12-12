`timescale 1ns/1ps
// BaseSampler: every input of bs_vec.txt against FALCON's base sampler (z0 = 0..18), latency 1.
module bs_tb;
  reg clk = 0;
  always #5 clk = ~clk;

  reg  [71:0] u = 0;
  wire [63:0] z0;
  reg  [71:0] uu;
  reg  [63:0] ez;
  integer fd, r, n = 0, err = 0;

  base_sampler dut (
    .clk       (clk),
    .rand_72_i (u),
    .z0_o      (z0)
  );

  initial begin
    fd = $fopen(`VEC, "r");
    while (!$feof(fd)) begin
      r = $fscanf(fd, "%h %h\n", uu, ez);
      if (r == 2) begin
        @(negedge clk) u = uu;
        @(posedge clk) #1;
        n = n + 1;
        if (z0 !== ez) begin
          err = err + 1;
          $display("  MISMATCH u=%h hw z0=%0d ref z0=%0d", uu, z0, ez);
        end
      end
    end
    $display("  base_sampler: %0d inputs, %0d wrong (latency 1) -> %s", n, err, err ? "FAIL" : "PASS");
    $finish;
  end
endmodule
