//=====================================================
// ApproxExp with Estrin's Scheme (Algorithm 6 of the paper; SamplerZ version B)
// Author: Sharath Pendyala
//
// exp_o ~ 2^63 * ccs_i * exp(-x_i), x_i in [0, ln(2)], ccs_i in [0, 1] (doubles).
// X = floor(x * 2^63), Z = floor(ccs * 2^63), all products (a*b) >> 63:
//   stage 1: T_k = C_2k - C_(2k+1) X             (6 MACs)
//   stage 2: P_k = T_2k + T_(2k+1) X^2           (3 MACs, P_3 = C_12)
//   stage 3: Q_0 = P_0 + P_1 X^4, Q_1 = P_2 + P_3 X^4
//   stage 4: R = Q_0 + Q_1 X^8
//   exp_o = ((R + 1) * Z) >> 63
// The powers X^2, X^4, X^8 come from one squarer whose output is registered once more
// before the MACs (the extra pipeline stage after power generation).
// Latency = MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY + 6 (9)
// One input at a time: the next input may come once dout_val is high.
//=====================================================

module approxexp_estrin #(
  parameter FLOOR_OUTPUT_LATENCY = 1, // only 1
  parameter MULT_OUTPUT_LATENCY = 2   // double_mult latency: 1, 2, 3
) (
  input  wire        clk,
  input  wire        rst,

  input  wire        din_val,
  input  wire [63:0] ccs_i,
  input  wire [63:0] x_i,

  output wire        dout_val,
  output wire [63:0] exp_o
);

  localparam [63:0] POW_2_63 = 64'h43E0000000000000; // 2^63 in double float

  // magnitudes of the polynomial coefficients; C_reg[k] belongs to X^k
  wire [63:0] C_reg [0:12];

  assign C_reg[12] = 64'h00000004741183A3;
  assign C_reg[11] = 64'h00000036548CFC06;
  assign C_reg[10] = 64'h0000024FDCBF140A;
  assign C_reg[9]  = 64'h0000171D939DE045;
  assign C_reg[8]  = 64'h0000D00CF58F6F84;
  assign C_reg[7]  = 64'h000680681CF796E3;
  assign C_reg[6]  = 64'h002D82D8305B0FEA;
  assign C_reg[5]  = 64'h011111110E066FD0;
  assign C_reg[4]  = 64'h0555555555070F00;
  assign C_reg[3]  = 64'h155555555581FF00;
  assign C_reg[2]  = 64'h400000000002B400;
  assign C_reg[1]  = 64'h7FFFFFFFFFFF4800;
  assign C_reg[0]  = 64'h8000000000000000;

  localparam OP1_DELAY = MULT_OUTPUT_LATENCY;              // output of the multiplier (x)
  localparam OP2_DELAY = OP1_DELAY + FLOOR_OUTPUT_LATENCY; // output of the floor (x)
  localparam OP3_DELAY = OP2_DELAY + MULT_OUTPUT_LATENCY;  // output of the multiplier (ccs)
  localparam OP4_DELAY = OP3_DELAY + FLOOR_OUTPUT_LATENCY; // output of the floor (ccs)

  localparam STAGE1_DELAY = OP2_DELAY + 1;    // data input to stage 1 of the MACs
  localparam STAGE2_DELAY = STAGE1_DELAY + 1; // data input to stage 2 of the MACs
  localparam STAGE3_DELAY = STAGE2_DELAY + 1; // data input to stage 3 of the MACs
  localparam STAGE4_DELAY = STAGE3_DELAY + 1; // data input to stage 4 of the MACs
  localparam STAGE5_DELAY = STAGE4_DELAY + 1; // data input to the final multiplier
  localparam STAGE6_DELAY = STAGE5_DELAY + 1; // final output

  reg  [63:0] ccs_l = 0;
  reg  [STAGE6_DELAY:1] din_val_d = 0;

  wire [63:0] x_pos;
  wire [63:0] mux_x_ccs;

  wire [63:0] mux_x_ccs_mult_2_pow_63_floor;
  reg  [63:0] ccs_mult_2_pow_63_floor_l = 0;
  wire        mux_x_ccs_mult_2_pow_63_floor_val;

  wire [63:0]  x_powers_net; // X, X^2, X^4, X^8 in turn
  wire [127:0] x_powers;     // square of x_powers_net
  reg  [63:0]  x_powers_reg = 0;
  reg  [63:0]  x_powers_d = 0;
  wire [63:0]  x_powers_current;

  wire [63:0]  mult_0_a;
  wire [63:0]  mult_0_b;
  wire [127:0] mult_0_p;
  wire [63:0]  mult_0_p_trimmed;
  wire [63:0]  mac_0_a;
  wire [63:0]  mac_0_b;
  reg  [63:0]  mac_0 = 0;

  wire [63:0]  mult_1_a;
  wire [63:0]  mult_1_b;
  wire [127:0] mult_1_p;
  wire [63:0]  mult_1_p_trimmed;
  wire [63:0]  mac_1_a;
  wire [63:0]  mac_1_b;
  reg  [63:0]  mac_1 = 0;

  wire [63:0]  mult_2_a;
  wire [63:0]  mult_2_b;
  wire [127:0] mult_2_p;
  wire [63:0]  mult_2_p_trimmed;
  wire [63:0]  mac_2_a;
  wire [63:0]  mac_2_b;
  reg  [63:0]  mac_2 = 0;

  wire [63:0]  mult_3_a;
  wire [63:0]  mult_3_b;
  wire [127:0] mult_3_p;
  wire [63:0]  mult_3_p_trimmed;
  wire [63:0]  mac_3_a;
  wire [63:0]  mac_3_b;
  reg  [63:0]  mac_3 = 0;

  wire [63:0]  mult_4_a;
  wire [63:0]  mult_4_b;
  wire [127:0] mult_4_p;
  wire [63:0]  mult_4_p_trimmed;
  wire [63:0]  mac_4_a;
  wire [63:0]  mac_4_b;
  reg  [63:0]  mac_4 = 0;

  wire [63:0]  mult_5_a;
  wire [63:0]  mult_5_b;
  wire [127:0] mult_5_p;
  wire [63:0]  mult_5_p_trimmed;
  wire [63:0]  mac_5_a;
  wire [63:0]  mac_5_b;
  reg  [63:0]  mac_5 = 0;

  reg  [63:0]  mac_6 = 0; // C_12, not a MAC

  wire [127:0] final_mult;
  reg  [63:0]  final_mult_reg = 0;

  always @(posedge clk) begin
    if (rst)
      din_val_d <= 0;
    else
      din_val_d <= {din_val_d[STAGE6_DELAY-1:1], din_val};
  end

  always @(posedge clk) begin
    if (din_val)
      ccs_l <= {1'b0, ccs_i[62:0]};
  end

  assign x_pos = {1'b0, x_i[62:0]};

  // first x_i, then ccs_i when x_i's conversion is done
  assign mux_x_ccs = din_val_d[OP2_DELAY] ? ccs_l : x_pos;

  fpu_mult_floor #(
    .MULT_OUTPUT_LATENCY       (MULT_OUTPUT_LATENCY),
    .FLOOR_OUTPUT_LATENCY      (FLOOR_OUTPUT_LATENCY),
    .USE_XILINX_FLOAT_TO_FIXED (0)
  ) fpu_mult_floor_inst1 (
    .clk           (clk),
    .a_tvalid      ((din_val | din_val_d[OP2_DELAY])),
    .a_tdata       (mux_x_ccs),
    .b_tvalid      ((din_val | din_val_d[OP2_DELAY])),
    .b_tdata       (POW_2_63),
    .result_tvalid (mux_x_ccs_mult_2_pow_63_floor_val),
    .result_tdata  (mux_x_ccs_mult_2_pow_63_floor)
  );

  always @(posedge clk) begin
    if (din_val_d[OP4_DELAY]) begin
      ccs_mult_2_pow_63_floor_l <= mux_x_ccs_mult_2_pow_63_floor;
    end
  end

  // powers of X: X when the floor output is valid, then X^2, X^4, X^8
  assign x_powers_net = din_val_d[OP2_DELAY] ? mux_x_ccs_mult_2_pow_63_floor : x_powers_reg;

  assign x_powers = (x_powers_net * x_powers_net);

  always @(posedge clk) begin
    x_powers_reg <= x_powers[63+:64];
  end

  // extra pipeline stage after the power generation
  always @(posedge clk) begin
    x_powers_d <= x_powers_net;
  end
  assign x_powers_current = x_powers_d;

  // MAC-0
  assign mult_0_a = x_powers_current;
  assign mult_0_b = din_val_d[STAGE1_DELAY] ? C_reg[1] : mac_1;

  assign mult_0_p = (mult_0_a * mult_0_b);
  assign mult_0_p_trimmed = mult_0_p[63+:64];

  assign mac_0_a = din_val_d[STAGE1_DELAY] ? C_reg[0] : mac_0;
  assign mac_0_b = mult_0_p_trimmed;

  always @(posedge clk) begin
    if (din_val_d[STAGE1_DELAY])
      mac_0 <= mac_0_a - mac_0_b;
    else
      mac_0 <= mac_0_a + mac_0_b;
  end

  // MAC-1
  assign mult_1_a = x_powers_current;
  assign mult_1_b = din_val_d[STAGE1_DELAY] ? C_reg[3] : mac_3;

  assign mult_1_p = (mult_1_a * mult_1_b);
  assign mult_1_p_trimmed = mult_1_p[63+:64];

  assign mac_1_a = din_val_d[STAGE1_DELAY] ? C_reg[2] : mac_2;
  assign mac_1_b = mult_1_p_trimmed;

  always @(posedge clk) begin
    if (din_val_d[STAGE1_DELAY])
      mac_1 <= mac_1_a - mac_1_b;
    else
      mac_1 <= mac_1_a + mac_1_b;
  end

  // MAC-2
  assign mult_2_a = x_powers_current;
  assign mult_2_b = din_val_d[STAGE1_DELAY] ? C_reg[5] : mac_5;

  assign mult_2_p = (mult_2_a * mult_2_b);
  assign mult_2_p_trimmed = mult_2_p[63+:64];

  assign mac_2_a = din_val_d[STAGE1_DELAY] ? C_reg[4] : mac_4;
  assign mac_2_b = mult_2_p_trimmed;

  always @(posedge clk) begin
    if (din_val_d[STAGE1_DELAY])
      mac_2 <= mac_2_a - mac_2_b;
    else
      mac_2 <= mac_2_a + mac_2_b;
  end

  // MAC-3
  assign mult_3_a = x_powers_current;
  assign mult_3_b = din_val_d[STAGE1_DELAY] ? C_reg[7] : 64'd0;

  assign mult_3_p = (mult_3_a * mult_3_b);
  assign mult_3_p_trimmed = mult_3_p[63+:64];

  assign mac_3_a = din_val_d[STAGE1_DELAY] ? C_reg[6] : mac_6;
  assign mac_3_b = mult_3_p_trimmed;

  always @(posedge clk) begin
    if (din_val_d[STAGE1_DELAY])
      mac_3 <= mac_3_a - mac_3_b;
    else
      mac_3 <= mac_3_a + mac_3_b;
  end

  // MAC-4
  assign mult_4_a = x_powers_current;
  assign mult_4_b = din_val_d[STAGE1_DELAY] ? C_reg[9] : 64'd0;

  assign mult_4_p = (mult_4_a * mult_4_b);
  assign mult_4_p_trimmed = mult_4_p[63+:64];

  assign mac_4_a = din_val_d[STAGE1_DELAY] ? C_reg[8] : 64'd0;
  assign mac_4_b = mult_4_p_trimmed;

  always @(posedge clk) begin
    if (din_val_d[STAGE1_DELAY])
      mac_4 <= mac_4_a - mac_4_b;
    else
      mac_4 <= mac_4_a + mac_4_b;
  end

  // MAC-5
  assign mult_5_a = x_powers_current;
  assign mult_5_b = din_val_d[STAGE1_DELAY] ? C_reg[11] : 64'd0;

  assign mult_5_p = (mult_5_a * mult_5_b);
  assign mult_5_p_trimmed = mult_5_p[63+:64];

  assign mac_5_a = din_val_d[STAGE1_DELAY] ? C_reg[10] : 64'd0;
  assign mac_5_b = mult_5_p_trimmed;

  always @(posedge clk) begin
    if (din_val_d[STAGE1_DELAY])
      mac_5 <= mac_5_a - mac_5_b;
    else
      mac_5 <= mac_5_a + mac_5_b;
  end

  // the single degree-12 term, called MAC-6 for ease of naming
  always @(posedge clk) begin
    mac_6 <= C_reg[12];
  end

  assign final_mult = ((mac_0 + 1'b1) * ccs_mult_2_pow_63_floor_l);

  always @(posedge clk) begin
    final_mult_reg <= final_mult[63+:64];
  end

  assign exp_o = final_mult_reg;
  assign dout_val = din_val_d[STAGE6_DELAY];

endmodule
