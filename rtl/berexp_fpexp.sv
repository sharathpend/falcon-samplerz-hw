//=====================================================
// Floating-point BerExp (Algorithm 7 of the paper; SamplerZ version C)
// Author: Sharath Pendyala
//
// Returns 1 with probability ~ ccs * exp(-x):
//   y = exp(-x) * (ccs * (2^63 - 1024))   (Xilinx exponential and multiplier cores)
//   z = 2 * int(y)                         (Xilinx float-to-fixed core, round to nearest)
//   compare the 8 bytes of z, most significant first, with the 8 random bytes:
//   w = 1 if the first byte that differs is smaller in the random bytes
// The scaling by 2^63 - 1024 (the largest double below 2^63) keeps int(y) below 2^63, the range
// of the signed float-to-fixed core; z is then doubled. ccs * (2^63 - 1024) is off the critical
// path and uses a multiplier with one more cycle of latency.
// x_i >= 0, ccs_i in [0, 1] (doubles). rand_64_i is sampled when din_val_i is high;
// byte k is rand_64_i[63-8k -: 8] (k = 0 is compared with z[63:56]).
// Latency = EXP_OUTPUT_LATENCY + MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY + 1 (12)
// One input at a time: the next input may come once dout_val_o is high.
//=====================================================

module berexp_fpexp #(
  parameter MULT_OUTPUT_LATENCY = 2,  // double_mult latency: 1, 2
  parameter FLOOR_OUTPUT_LATENCY = 1, // only 1
  parameter EXP_OUTPUT_LATENCY = 8    // fpr_exp latency: 5..9; at least MULT_OUTPUT_LATENCY + 3
) (
  input  wire        clk,
  input  wire        rst,

  input  wire        din_val_i,
  input  wire [63:0] ccs_i,
  input  wire [63:0] x_i,
  input  wire [63:0] rand_64_i,

  output wire        dout_val_o,
  output wire        w_o
);

  localparam NUM_DELAY_REGS_DIN_VAL = EXP_OUTPUT_LATENCY + MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY;

  localparam [63:0] POW_2_63_SUB_1 = 64'h43DF_FFFF_FFFF_FFFF; // 2^63 - 1024, the largest double below 2^63

  reg  [63:0] ccs_i_d = 'd0;
  reg  [63:0] rand_64_i_d = 'd0;
  reg  [63:0] rand_64_i_l = 'd0;
  reg  [NUM_DELAY_REGS_DIN_VAL:1] din_val_i_d = 'd0;

  wire [63:0] x_neg;
  wire [63:0] exp_x_neg;
  wire        exp_x_neg_val;

  wire        ccs_scaled_val;
  wire [63:0] ccs_scaled;
  reg  [63:0] ccs_scaled_l = 0;

  wire        z_net_val;
  wire [63:0] z_net;
  wire [63:0] z_net_mult_2;

  wire [7:0] u_equal;
  wire [7:0] u_less;
  reg  w_reg = 1'b0;
  reg  w_val_reg = 1'b0;

  genvar ii;

  assign x_neg = {1'b1, x_i[62:0]}; // -x (x >= 0)

  always @(posedge clk) begin
    ccs_i_d <= ccs_i;
    rand_64_i_d <= rand_64_i;

    din_val_i_d <= {din_val_i_d[(NUM_DELAY_REGS_DIN_VAL-1):1], din_val_i};

    if (din_val_i_d[1]) begin
      rand_64_i_l <= rand_64_i_d;
    end
  end

  // ccs * (2^63 - 1024): not in the critical path
  double_mult #(
    .OUTPUT_LATENCY (MULT_OUTPUT_LATENCY+1)
  ) double_mult_ccs_scaled_inst (
    .clk           (clk),
    .a_tvalid      (din_val_i_d[1]),
    .a_tdata       (ccs_i_d),
    .b_tvalid      (din_val_i_d[1]),
    .b_tdata       (POW_2_63_SUB_1),
    .result_tvalid (ccs_scaled_val),
    .result_tdata  (ccs_scaled)
  );

  always @(posedge clk) begin
    if (ccs_scaled_val == 1'b1) begin
      ccs_scaled_l <= ccs_scaled;
    end
  end

  // critical path: exp(-x)
  fpr_exp #(
    .OUTPUT_LATENCY (EXP_OUTPUT_LATENCY)
  ) fpr_exp_inst (
    .clk           (clk),
    .a_tvalid      (din_val_i),
    .a_tdata       (x_neg),
    .result_tvalid (exp_x_neg_val),
    .result_tdata  (exp_x_neg)
  );

  // critical path: int(exp(-x) * ccs * (2^63 - 1024))
  fpu_mult_floor #(
    .MULT_OUTPUT_LATENCY       (MULT_OUTPUT_LATENCY),
    .FLOOR_OUTPUT_LATENCY      (FLOOR_OUTPUT_LATENCY),
    .USE_XILINX_FLOAT_TO_FIXED (1)
  ) fpu_mult_floor_exp_x_neg_ccs_scaled_inst (
    .clk           (clk),
    .a_tvalid      (din_val_i_d[EXP_OUTPUT_LATENCY]),
    .a_tdata       (exp_x_neg),
    .b_tvalid      (din_val_i_d[EXP_OUTPUT_LATENCY]),
    .b_tdata       (ccs_scaled_l),
    .result_tvalid (z_net_val),
    .result_tdata  (z_net)
  );

  // z * 2 (the scaling above used 2^63 - 1024 instead of 2^64); z_net[63] is the sign bit (0)
  assign z_net_mult_2 = {z_net[62:0], 1'b0};

  // byte k of z against random byte k; the first byte that differs decides
  generate
    for (ii = 0; ii < 8; ii = ii + 1) begin : gen_u_equal_u_less
      assign u_equal[ii] = (rand_64_i_l[(63-(ii*8)) -: 8] == z_net_mult_2[(63-(ii*8)) -: 8]) ? 1'b1 : 1'b0;
      assign u_less[ii]  = (rand_64_i_l[(63-(ii*8)) -: 8] <  z_net_mult_2[(63-(ii*8)) -: 8]) ? 1'b1 : 1'b0;
    end
  endgenerate

  always @(posedge clk) begin
    if (~u_equal[0])
      w_reg <= u_less[0];
    else if (~u_equal[1])
      w_reg <= u_less[1];
    else if (~u_equal[2])
      w_reg <= u_less[2];
    else if (~u_equal[3])
      w_reg <= u_less[3];
    else if (~u_equal[4])
      w_reg <= u_less[4];
    else if (~u_equal[5])
      w_reg <= u_less[5];
    else if (~u_equal[6])
      w_reg <= u_less[6];
    else
      w_reg <= u_less[7];
  end

  always @(posedge clk) begin
    w_val_reg <= din_val_i_d[NUM_DELAY_REGS_DIN_VAL];
  end

  assign w_o = w_reg;
  assign dout_val_o = w_val_reg;

endmodule
