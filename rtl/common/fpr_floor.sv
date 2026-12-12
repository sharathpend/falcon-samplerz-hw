//=====================================================
// FPR_Floor (Algorithm 5 of the paper)
// Author: Sharath Pendyala
//
// floor(a) (signed 64-bit integer) and a - floor(a) (double) of a double a:
//   r  = FPR2Int(a)                (rounds to nearest)
//   a1 = Int2FPR(r), a2 = Int2FPR(r - 1)   (in parallel)
//   b1 = a - a1,     b2 = a - a2           (in parallel)
//   b1 >= 0 ? (r, b1) : (r - 1, b2)
// b1 = -0 (a = -0) counts as b1 >= 0, so floor(-0) = 0 and the fraction is 0, as in FALCON.
// b1 is -0 only when a is -0 or a negative subnormal (the cores flush it to -0): then a1 = +0. Every other
// a gives b1 = +0 or b1 != 0. So b1 < 0 is b1[63] with a's exponent field nonzero, a flag registered with a:
// the select after the subtractor stays one LUT, as for the sign bit alone.
// Latency = DOUBLE_TO_INT_LATENCY + INT_TO_DOUBLE_LATENCY + DOUBLE_SUB_LATENCY (3)
// One input at a time: the next input may come once the outputs are valid.
//=====================================================

module fpr_floor #(
  parameter DOUBLE_TO_INT_LATENCY = 1, // only 1
  parameter INT_TO_DOUBLE_LATENCY = 1, // only 1
  parameter DOUBLE_SUB_LATENCY = 1     // 1 or 2
) (
  input  wire        clk,

  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,

  output wire        floor_result_tvalid,
  output wire [63:0] floor_result_tdata,  // floor(a), signed 64-bit integer

  output wire        fract_result_tvalid,
  output wire [63:0] fract_result_tdata   // a - floor(a), double in [0, 1)
);

  wire [63:0] double_to_int_a;
  wire [63:0] double_to_int_a_sub_1;
  wire        double_to_int_a_val;

  reg  [63:0] a_reg = 'd0;
  reg         a_exp_zero_reg = 1'b0; // a is +-0 or subnormal
  reg  [63:0] r_reg = 'd0;
  reg  [63:0] r_sub_1_reg = 'd0;

  wire [63:0] a1;
  wire        a1_val;

  wire [63:0] a2;
  wire        a2_val;

  wire [63:0] b1;
  wire        b1_val;

  wire [63:0] b2;
  wire        b2_val;

  wire        b1_neg; // b1 < 0 (not -0)

  always @(posedge clk) begin
    if (a_tvalid) begin
      a_reg <= a_tdata;
      a_exp_zero_reg <= (a_tdata[62:52] == 11'd0);
    end
  end

  double_to_int #(
    .OUTPUT_LATENCY (DOUBLE_TO_INT_LATENCY)
  ) double_to_int_inst_1 (
    .clk           (clk),
    .a_tvalid      (a_tvalid),
    .a_tdata       (a_tdata),
    .result_tvalid (double_to_int_a_val),
    .result_tdata  (double_to_int_a)
  );

  assign double_to_int_a_sub_1 = double_to_int_a - 1'b1;

  always @(posedge clk) begin
    if (double_to_int_a_val) begin
      r_reg <= double_to_int_a;
      r_sub_1_reg <= double_to_int_a_sub_1;
    end
  end

  int_to_double #(
    .OUTPUT_LATENCY (INT_TO_DOUBLE_LATENCY)
  ) int_to_double_inst_1 (
    .clk           (clk),
    .a_tvalid      (double_to_int_a_val),
    .a_tdata       (double_to_int_a),
    .result_tvalid (a1_val),
    .result_tdata  (a1)
  );

  int_to_double #(
    .OUTPUT_LATENCY (INT_TO_DOUBLE_LATENCY)
  ) int_to_double_inst_2 (
    .clk           (clk),
    .a_tvalid      (double_to_int_a_val),
    .a_tdata       (double_to_int_a_sub_1),
    .result_tvalid (a2_val),
    .result_tdata  (a2)
  );

  double_sub #(
    .OUTPUT_LATENCY (DOUBLE_SUB_LATENCY)
  ) double_sub_inst_1 (
    .clk           (clk),
    .a_tvalid      (a1_val),
    .a_tdata       (a_reg),
    .b_tvalid      (a1_val),
    .b_tdata       (a1),
    .result_tvalid (b1_val),
    .result_tdata  (b1)
  );

  double_sub #(
    .OUTPUT_LATENCY (DOUBLE_SUB_LATENCY)
  ) double_sub_inst_2 (
    .clk           (clk),
    .a_tvalid      (a2_val),
    .a_tdata       (a_reg),
    .b_tvalid      (a2_val),
    .b_tdata       (a2),
    .result_tvalid (b2_val),
    .result_tdata  (b2)
  );

  assign b1_neg = b1[63] & ~a_exp_zero_reg;

  assign floor_result_tdata = b1_neg ? r_sub_1_reg : r_reg;
  assign fract_result_tdata = b1_neg ? b2 : b1;

  assign floor_result_tvalid = b1_val;
  assign fract_result_tvalid = b1_val;

endmodule
