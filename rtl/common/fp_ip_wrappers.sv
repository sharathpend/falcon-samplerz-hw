//=====================================================
// Wrappers around the Xilinx Floating-Point (v7.1) IP cores used by SamplerZ
// Author: Sharath Pendyala
//
// Each wrapper selects the IP core of the requested latency. The cores are configured
// (ip/*.xci) for double precision, blocking flow control (the subtractors are non-blocking),
// no result_tready, no reset, speed-optimized, and full DSP usage for the multipliers.
//
//   double_mult    a*b              double_mult_optspeed_latency_0{1,2,3}   latency 1, 2, 3
//   double_sub     a-b              double_sub_latency_0{1,2}_nb            latency 1, 2
//   double_to_int  round(a) (int64) double_to_int_lat_01                    latency 1
//   int_to_double  a (int64)        int_to_double_lat_01                    latency 1
//   fpr_exp        exp(a)           fpr_exp_latency_0{5..9}                 latency 5..9
//
// The Xilinx float-to-fixed conversion rounds to nearest (ties to even). Where an algorithm needs
// floor or truncation, use double_to_int_floor.sv instead.
// For simulation without Vivado, sim/models/xilinx_fp_standins.sv provides behavioral models.
//=====================================================

// a*b. OUTPUT_LATENCY 1, 2 or 3 (default 2; other values select 2).
module double_mult #(
  parameter OUTPUT_LATENCY = 2
) (
  input  wire        clk,
  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,
  input  wire        b_tvalid,
  input  wire [63:0] b_tdata,
  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  generate
    if (OUTPUT_LATENCY == 1) begin : gen_lat_01
      double_mult_optspeed_latency_01 double_mult_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .s_axis_b_tvalid      (b_tvalid),
        .s_axis_b_tready      (),
        .s_axis_b_tdata       (b_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end else if (OUTPUT_LATENCY == 3) begin : gen_lat_03
      double_mult_optspeed_latency_03 double_mult_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .s_axis_b_tvalid      (b_tvalid),
        .s_axis_b_tready      (),
        .s_axis_b_tdata       (b_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end else begin : gen_lat_02
      double_mult_optspeed_latency_02 double_mult_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .s_axis_b_tvalid      (b_tvalid),
        .s_axis_b_tready      (),
        .s_axis_b_tdata       (b_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end
  endgenerate

endmodule


// a-b. OUTPUT_LATENCY 1 or 2 (default 1; other values select 1). Non-blocking: the result is valid when both inputs were.
module double_sub #(
  parameter OUTPUT_LATENCY = 1
) (
  input  wire        clk,
  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,
  input  wire        b_tvalid,
  input  wire [63:0] b_tdata,
  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  generate
    if (OUTPUT_LATENCY == 2) begin : gen_lat_02
      double_sub_latency_02_nb double_sub_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tdata       (a_tdata),
        .s_axis_b_tvalid      (b_tvalid),
        .s_axis_b_tdata       (b_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end else begin : gen_lat_01
      double_sub_latency_01_nb double_sub_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tdata       (a_tdata),
        .s_axis_b_tvalid      (b_tvalid),
        .s_axis_b_tdata       (b_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end
  endgenerate

endmodule


// round(a) to a signed 64-bit integer (round to nearest, ties to even). OUTPUT_LATENCY 1.
module double_to_int #(
  parameter OUTPUT_LATENCY = 1
) (
  input  wire        clk,
  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,
  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  double_to_int_lat_01 double_to_int_inst (
    .aclk                 (clk),
    .s_axis_a_tvalid      (a_tvalid),
    .s_axis_a_tready      (),
    .s_axis_a_tdata       (a_tdata),
    .m_axis_result_tvalid (result_tvalid),
    .m_axis_result_tdata  (result_tdata)
  );

endmodule


// signed 64-bit integer to double. OUTPUT_LATENCY 1.
module int_to_double #(
  parameter OUTPUT_LATENCY = 1
) (
  input  wire        clk,
  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,
  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  int_to_double_lat_01 int_to_double_inst (
    .aclk                 (clk),
    .s_axis_a_tvalid      (a_tvalid),
    .s_axis_a_tready      (),
    .s_axis_a_tdata       (a_tdata),
    .m_axis_result_tvalid (result_tvalid),
    .m_axis_result_tdata  (result_tdata)
  );

endmodule


// exp(a). OUTPUT_LATENCY 5..9 (default 8; other values select 9).
module fpr_exp #(
  parameter OUTPUT_LATENCY = 8
) (
  input  wire        clk,
  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,
  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  generate
    if (OUTPUT_LATENCY == 5) begin : gen_lat_05
      fpr_exp_latency_05 fpr_exp_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end else if (OUTPUT_LATENCY == 6) begin : gen_lat_06
      fpr_exp_latency_06 fpr_exp_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end else if (OUTPUT_LATENCY == 7) begin : gen_lat_07
      fpr_exp_latency_07 fpr_exp_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end else if (OUTPUT_LATENCY == 8) begin : gen_lat_08
      fpr_exp_latency_08 fpr_exp_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end else begin : gen_lat_09
      fpr_exp_latency_09 fpr_exp_inst (
        .aclk                 (clk),
        .s_axis_a_tvalid      (a_tvalid),
        .s_axis_a_tready      (),
        .s_axis_a_tdata       (a_tdata),
        .m_axis_result_tvalid (result_tvalid),
        .m_axis_result_tdata  (result_tdata)
      );
    end
  endgenerate

endmodule
