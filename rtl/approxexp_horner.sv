//=====================================================
// ApproxExp with Horner's Method (Algorithm 3 of the paper; SamplerZ version A)
// Author: Sharath Pendyala
//
// exp_o = floor(2^63 * ccs_i * exp(-x_i)) as FALCON's fpr_expm_p63 computes it (bit-exact):
//   z = floor(x * 2^63), y = C[0], y = C[u] - ((z*y) >> 63) for u = 1..12,
//   exp_o = (floor(ccs * 2^63) * y) >> 63
// x_i in [0, ln(2)], ccs_i in [0, 1] (doubles).
// One multiplier+floor unit converts x_i and then ccs_i; one 64x64 multiplier runs the Horner loop
// for 12 cycles.
// Latency = MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY + 12 + 1 (16)
// One input at a time: the next input may come once dout_val is high.
//=====================================================

module approxexp_horner #(
  parameter FLOOR_OUTPUT_LATENCY = 1, // only 1
  parameter MULT_OUTPUT_LATENCY = 2   // double_mult latency: 1, 2
) (
  input  wire        clk,
  input  wire        rst,

  input  wire        din_val,
  input  wire [63:0] ccs_i,
  input  wire [63:0] x_i,

  output wire        dout_val,
  output wire [63:0] exp_o
);

  localparam NUM_BITS_DIN_VAL_SREG = ((MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY) * 2);

  // bit of din_val_sreg that marks the conversion of x_i (then ccs_i) as complete
  localparam X_CALC_DONE_BIT = (1 * (MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY)) - 1;
  localparam CCS_CALC_DONE_BIT = (2 * (MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY)) - 1;

  localparam [63:0] POW_2_63 = 64'h43E0000000000000; // 2^63 in double float

  (* max_fanout = 20 *) reg [NUM_BITS_DIN_VAL_SREG-1:0] din_val_sreg = 'b0;
  (* max_fanout = 20 *) reg dout_val_p1 = 'b0;
  (* max_fanout = 20 *) reg dout_val_reg = 'b0;

  reg  [63:0] exp_reg = 'b0;

  wire [63:0] fpu_mf1_result_tdata;
  (* max_fanout = 20 *) wire fpu_mf1_result_tvalid;

  wire        fpu_mf1_a_tvalid;
  wire        fpu_mf1_b_tvalid;
  wire [63:0] fpu_mf1_a_tdata;
  reg  [63:0] fpu_mf1_b_tdata = 'd0;
  reg  [63:0] ccs_reg = 'd0;

  wire [63:0] z_net;
  reg  [63:0] z_reg = 'd0;

  wire [63:0] y_net;

  reg  [3:0]  C_index = 'd1;

  reg  [63:0] z2 = 'd0;

  wire [127:0] z2_y_prod;

  (* max_fanout = 20 *) reg [10:0] fpu_mf1_result_tvalid_sreg = 'd0;

  always @(posedge clk) begin
    if (din_val)
      ccs_reg <= ccs_i;
  end

  // C_index runs 1..12 during the 12 Horner cycles (din_val_sreg[X_CALC_DONE_BIT], then
  // fpu_mf1_result_tvalid_sreg[0..10]) and rests at 1.
  always @(posedge clk) begin
    if (rst) begin
      fpu_mf1_result_tvalid_sreg <= 'd0;
      C_index <= 'd1;
    end else begin
      fpu_mf1_result_tvalid_sreg <= {fpu_mf1_result_tvalid_sreg[9:0], din_val_sreg[X_CALC_DONE_BIT]};

      if ((|fpu_mf1_result_tvalid_sreg) | din_val_sreg[X_CALC_DONE_BIT])
        C_index <= C_index + 'b1;
      else
        C_index <= 'd1;
    end

    dout_val_p1 <= fpu_mf1_result_tvalid_sreg[10];
  end

  always @(posedge clk) begin
    din_val_sreg <= {din_val_sreg[(NUM_BITS_DIN_VAL_SREG-2):0], din_val};
  end

  // first x_i, then ccs_i when x_i's conversion is done
  assign fpu_mf1_a_tdata = din_val ? x_i : ccs_reg;
  assign fpu_mf1_a_tvalid = din_val | din_val_sreg[X_CALC_DONE_BIT];
  assign fpu_mf1_b_tvalid = fpu_mf1_a_tvalid;

  always @(posedge clk) begin
    fpu_mf1_b_tdata <= POW_2_63;
  end

  // Line 3 (and line 7): floor(x * 2^63), floor(ccs * 2^63)
  fpu_mult_floor #(
    .MULT_OUTPUT_LATENCY       (MULT_OUTPUT_LATENCY),
    .FLOOR_OUTPUT_LATENCY      (FLOOR_OUTPUT_LATENCY),
    .USE_XILINX_FLOAT_TO_FIXED (0)
  ) fpu_mult_floor_inst1 (
    .clk           (clk),
    .a_tvalid      (fpu_mf1_a_tvalid),
    .a_tdata       (fpu_mf1_a_tdata),
    .b_tvalid      (fpu_mf1_b_tvalid),
    .b_tdata       (fpu_mf1_b_tdata),
    .result_tvalid (fpu_mf1_result_tvalid),
    .result_tdata  (fpu_mf1_result_tdata)
  );

  assign z_net = din_val_sreg[X_CALC_DONE_BIT] ? fpu_mf1_result_tdata : z_reg;

  always @(posedge clk) begin
    if (din_val_sreg[X_CALC_DONE_BIT])
      z_reg <= z_net;
  end

  always @(posedge clk) begin
    if (din_val_sreg[CCS_CALC_DONE_BIT])
      z2 <= fpu_mf1_result_tdata;
  end

  // Lines 2, 4, 5: the Horner loop, 12 cycles
  approxexp_horner_loop approxexp_horner_loop_inst (
    .clk     (clk),
    .C_index (C_index),
    .y_init  (din_val_sreg[X_CALC_DONE_BIT-1]),
    .y_loop  (|{fpu_mf1_result_tvalid_sreg, din_val_sreg[X_CALC_DONE_BIT]}),
    .z_i     (z_net),
    .y_o     (y_net)
  );

  // Line 8: (z2 * y) >> 63, with the full 128-bit product
  assign z2_y_prod = z2 * y_net;

  always @(posedge clk) begin
    if (dout_val_p1) begin
      exp_reg <= z2_y_prod[126:63];
    end
    dout_val_reg <= dout_val_p1;
  end

  assign exp_o = exp_reg;
  assign dout_val = dout_val_reg;

endmodule


// One Horner step per cycle: y = C[C_index] - ((z * y) >> 63)
module approxexp_horner_loop (
  input  wire        clk,

  input  wire [3:0]  C_index,
  input  wire        y_init,
  input  wire        y_loop,
  input  wire [63:0] z_i,

  output wire [63:0] y_o
);

  reg  [63:0]  y_reg = 'd0;
  wire [127:0] y_z_prod;

  // FALCON's fpr_expm_p63 coefficients (C[0] is the degree-12 coefficient)
  wire [63:0] C_reg [0:12];

  assign C_reg[0]  = 64'h00000004741183A3;
  assign C_reg[1]  = 64'h00000036548CFC06;
  assign C_reg[2]  = 64'h0000024FDCBF140A;
  assign C_reg[3]  = 64'h0000171D939DE045;
  assign C_reg[4]  = 64'h0000D00CF58F6F84;
  assign C_reg[5]  = 64'h000680681CF796E3;
  assign C_reg[6]  = 64'h002D82D8305B0FEA;
  assign C_reg[7]  = 64'h011111110E066FD0;
  assign C_reg[8]  = 64'h0555555555070F00;
  assign C_reg[9]  = 64'h155555555581FF00;
  assign C_reg[10] = 64'h400000000002B400;
  assign C_reg[11] = 64'h7FFFFFFFFFFF4800;
  assign C_reg[12] = 64'h8000000000000000;

  assign y_z_prod = y_reg * z_i;

  always @(posedge clk) begin
    if (y_init) begin
      y_reg <= C_reg[0];
    end else if (y_loop) begin
      y_reg <= C_reg[C_index] - y_z_prod[126:63];
    end
  end

  assign y_o = y_reg;

endmodule
