//=====================================================
// Multiply two doubles, then convert the product to a signed 64-bit integer
// Author: Sharath Pendyala
//
// result = convert(a*b)
//   USE_XILINX_FLOAT_TO_FIXED = 0: floor (double_to_int_floor, RTL)
//   USE_XILINX_FLOAT_TO_FIXED = 1: round to nearest (Xilinx float-to-fixed core)
// Latency = MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY
//=====================================================

module fpu_mult_floor #(
  parameter MULT_OUTPUT_LATENCY = 2,       // double_mult latency: 1, 2, 3
  parameter FLOOR_OUTPUT_LATENCY = 1,      // only 1
  parameter USE_XILINX_FLOAT_TO_FIXED = 0  // 0 = floor (RTL), 1 = round to nearest (Xilinx IP)
) (
  input  wire        clk,

  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,

  input  wire        b_tvalid,
  input  wire [63:0] b_tdata,

  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  wire        mult_result_tvalid;
  wire [63:0] mult_result_tdata;

  double_mult #(
    .OUTPUT_LATENCY (MULT_OUTPUT_LATENCY)
  ) double_mult_inst (
    .clk           (clk),
    .a_tvalid      (a_tvalid),
    .a_tdata       (a_tdata),
    .b_tvalid      (b_tvalid),
    .b_tdata       (b_tdata),
    .result_tvalid (mult_result_tvalid),
    .result_tdata  (mult_result_tdata)
  );

  generate
    if (USE_XILINX_FLOAT_TO_FIXED) begin : gen_round_xilinx
      double_to_int #(
        .OUTPUT_LATENCY (FLOOR_OUTPUT_LATENCY)
      ) double_to_int_inst (
        .clk           (clk),
        .a_tvalid      (mult_result_tvalid),
        .a_tdata       (mult_result_tdata),
        .result_tvalid (result_tvalid),
        .result_tdata  (result_tdata)
      );
    end else begin : gen_floor_rtl
      double_to_int_floor double_to_int_floor_inst (
        .clk           (clk),
        .a_tvalid      (mult_result_tvalid),
        .a_tdata       (mult_result_tdata),
        .result_tvalid (result_tvalid),
        .result_tdata  (result_tdata)
      );
    end
  endgenerate

endmodule
