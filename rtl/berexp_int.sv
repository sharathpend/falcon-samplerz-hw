//=====================================================
// Integer-domain BerExp (Algorithm 4 of the paper; SamplerZ versions A and B)
// Author: Sharath Pendyala
//
// Returns 1 with probability ~ ccs * exp(-x):
//   s = floor(x / ln(2)), r = x - s*ln(2)
//   z = (2*ApproxExp(r, ccs) - 1) >> min(s, 63)
//   compare the 8 bytes of z, most significant first, with the 8 random bytes:
//   w = 1 if the first byte that differs is smaller in the random bytes
// The byte comparisons are unrolled (all 8 at once).
// APPROXEXP = "HORNER" (version A) or "ESTRIN" (version B).
// x_i >= 0, ccs_i in [0, 1] (doubles). rand_64_i is sampled when din_val_i is high;
// byte k is rand_64_i[63-8k -: 8] (k = 0 is compared with z[63:56]).
// Latency = MULT + FLOOR + INT_TO_DOUBLE + MULT + DOUBLE_SUB + ApproxExp + 2
//         = 25 (Horner) or 18 (Estrin) with the default latencies.
// One input at a time: the next input may come once dout_val_o is high.
//=====================================================

module berexp_int #(
  parameter APPROXEXP = "HORNER",    // "HORNER" (version A) or "ESTRIN" (version B)
  parameter MULT_OUTPUT_LATENCY = 2, // double_mult latency: 1, 2
  parameter FLOOR_OUTPUT_LATENCY = 1, // only 1
  parameter INT_TO_DOUBLE_LATENCY = 1, // only 1
  parameter DOUBLE_SUB_LATENCY = 1   // 1, 2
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

  /*
  -1: ccs, x input. x to mult_floor.
  0 : x_d=x
  1 : x_d_l=x
  2 : s=floor(x*(1/ln2)) output from floor() ready, sent to itd
  3 : s_d=s, itd(s) output ready, sent to mult
  4 : s_min = min(s_d, 63)
  5 : itd(s)*ln2 output from mult ready, sent to subtractor
  6 : r=x_d_l-(s*ln2) output ready from subtractor, sent to ApproxExp(r,ccs)
  N  : ApproxExp output ready.
  N+1: (2*ApproxExp - 1) >> s ready
  N+2: w ready
  */

  localparam OPERATION_1 = MULT_OUTPUT_LATENCY + FLOOR_OUTPUT_LATENCY;
  localparam OPERATION_2 = INT_TO_DOUBLE_LATENCY;
  localparam OPERATION_3 = MULT_OUTPUT_LATENCY;
  localparam OPERATION_4 = DOUBLE_SUB_LATENCY;

  localparam NUM_DELAY_REGS_DIN_VAL = OPERATION_1 + OPERATION_2 + OPERATION_3 + OPERATION_4;

  localparam [63:0] INV_LN_2 = 64'h3FF71547652B82FE; // 1/ln(2) in double float
  localparam [63:0] LN_2 = 64'h3FE62E42FEFA3BDC;     // 0.69314718056 in double float

  reg  [63:0] ccs_i_d = 'd0;
  reg  [63:0] ccs_i_l = 'd0;
  reg  [63:0] x_d = 'd0;
  reg  [63:0] x_d_l = 'd0;
  reg  [63:0] rand_64_i_d = 'd0;
  reg  [63:0] rand_64_i_l = 'd0;
  reg  [NUM_DELAY_REGS_DIN_VAL:1] din_val_i_d = 'd0;

  reg  [63:0] s_d = 'd0;
  reg  [63:0] s_min = 'd0;

  wire        fpu_mf1_result_tvalid;
  wire [63:0] fpu_mf1_result_tdata;

  wire        i2d_result_tvalid;
  wire [63:0] i2d_result_tdata;

  wire        mult_result_tvalid;
  wire [63:0] mult_result_tdata;

  wire        sub_result_tvalid;
  wire [63:0] sub_result_tdata;

  wire        approxexp_tvalid;
  wire [63:0] approxexp_tdata;

  reg  approxexp_tvalid_d0 = 'b0;
  reg  approxexp_tvalid_d1 = 'b0;

  (* max_fanout = 10 *) reg  [64:0] z_reg [0:7];
  (* max_fanout = 10 *) wire [63:0] z_net [0:7];

  wire [7:0] u_equal;
  wire [7:0] u_less;
  reg  w_reg = 'b0;

  genvar ii;

  // Input registers
  always @(posedge clk) begin
    ccs_i_d <= ccs_i;
    x_d <= x_i;
    rand_64_i_d <= rand_64_i;

    din_val_i_d <= {din_val_i_d[(NUM_DELAY_REGS_DIN_VAL-1):1], din_val_i};

    if (din_val_i_d[1]) begin
      ccs_i_l <= ccs_i_d;
      x_d_l <= x_d;
      rand_64_i_l <= rand_64_i_d;
    end
  end

  // OPERATION_1: s = floor(x * (1/ln2))
  fpu_mult_floor #(
    .MULT_OUTPUT_LATENCY       (MULT_OUTPUT_LATENCY),
    .FLOOR_OUTPUT_LATENCY      (FLOOR_OUTPUT_LATENCY),
    .USE_XILINX_FLOAT_TO_FIXED (0)
  ) fpu_mult_floor_inst1 (
    .clk           (clk),
    .a_tvalid      (din_val_i),
    .a_tdata       (x_i),
    .b_tvalid      (din_val_i),
    .b_tdata       (INV_LN_2),
    .result_tvalid (fpu_mf1_result_tvalid),
    .result_tdata  (fpu_mf1_result_tdata)
  );

  always @(posedge clk) begin
    if (din_val_i_d[OPERATION_1]) begin
      s_d <= fpu_mf1_result_tdata;
    end

    if (s_d < 63) begin
      s_min <= s_d;
    end else begin
      s_min <= 'd63;
    end
  end

  // OPERATION_2: double(s)
  int_to_double #(
    .OUTPUT_LATENCY (INT_TO_DOUBLE_LATENCY)
  ) int_to_double_inst1 (
    .clk           (clk),
    .a_tvalid      (din_val_i_d[OPERATION_1]),
    .a_tdata       (fpu_mf1_result_tdata),
    .result_tvalid (i2d_result_tvalid),
    .result_tdata  (i2d_result_tdata)
  );

  // OPERATION_3: s * ln2
  double_mult #(
    .OUTPUT_LATENCY (MULT_OUTPUT_LATENCY)
  ) double_mult_inst1 (
    .clk           (clk),
    .a_tvalid      (din_val_i_d[(OPERATION_1+OPERATION_2)]),
    .a_tdata       (i2d_result_tdata),
    .b_tvalid      (din_val_i_d[(OPERATION_1+OPERATION_2)]),
    .b_tdata       (LN_2),
    .result_tvalid (mult_result_tvalid),
    .result_tdata  (mult_result_tdata)
  );

  // OPERATION_4: r = x - s*ln2
  double_sub #(
    .OUTPUT_LATENCY (DOUBLE_SUB_LATENCY)
  ) double_sub_inst1 (
    .clk           (clk),
    .a_tvalid      (din_val_i_d[(OPERATION_1+OPERATION_2+OPERATION_3)]),
    .a_tdata       (x_d_l),
    .b_tvalid      (din_val_i_d[(OPERATION_1+OPERATION_2+OPERATION_3)]),
    .b_tdata       (mult_result_tdata),
    .result_tvalid (sub_result_tvalid),
    .result_tdata  (sub_result_tdata)
  );

  // OPERATION_5: ApproxExp(r, ccs)
  generate
    if (APPROXEXP == "ESTRIN") begin : gen_estrin
      approxexp_estrin #(
        .FLOOR_OUTPUT_LATENCY (FLOOR_OUTPUT_LATENCY),
        .MULT_OUTPUT_LATENCY  (MULT_OUTPUT_LATENCY)
      ) approxexp_inst1 (
        .clk      (clk),
        .rst      (rst),
        .din_val  (din_val_i_d[NUM_DELAY_REGS_DIN_VAL]),
        .ccs_i    (ccs_i_l),
        .x_i      (sub_result_tdata),
        .dout_val (approxexp_tvalid),
        .exp_o    (approxexp_tdata)
      );
    end else begin : gen_horner
      approxexp_horner #(
        .FLOOR_OUTPUT_LATENCY (FLOOR_OUTPUT_LATENCY),
        .MULT_OUTPUT_LATENCY  (MULT_OUTPUT_LATENCY)
      ) approxexp_inst1 (
        .clk      (clk),
        .rst      (rst),
        .din_val  (din_val_i_d[NUM_DELAY_REGS_DIN_VAL]),
        .ccs_i    (ccs_i_l),
        .x_i      (sub_result_tdata),
        .dout_val (approxexp_tvalid),
        .exp_o    (approxexp_tdata)
      );
    end
  endgenerate

  // OPERATION_6: z = (2*ApproxExp - 1) >> s (8 copies for fanout)
  generate
    for (ii = 0; ii < 8; ii = ii + 1) begin : gen_z_reg
      initial begin
        z_reg[ii] = 'b0;
      end
      always @(posedge clk) begin
        if (approxexp_tvalid) begin
          z_reg[ii] <= ({approxexp_tdata, 1'b0} - 1) >> s_min;
        end
      end

      assign z_net[ii] = z_reg[ii][63:0];
    end
  endgenerate

  always @(posedge clk) begin
    approxexp_tvalid_d0 <= approxexp_tvalid;
  end

  // OPERATION_7: byte k of z against random byte k; the first byte that differs decides
  generate
    for (ii = 0; ii < 8; ii = ii + 1) begin : gen_u_equal_u_less
      assign u_equal[ii] = (rand_64_i_l[(63-(ii*8)) -: 8] == z_net[ii][(63-(ii*8)) -: 8]) ? 1'b1 : 1'b0;
      assign u_less[ii]  = (rand_64_i_l[(63-(ii*8)) -: 8] <  z_net[ii][(63-(ii*8)) -: 8]) ? 1'b1 : 1'b0;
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
    approxexp_tvalid_d1 <= approxexp_tvalid_d0;
  end

  assign w_o = w_reg;
  assign dout_val_o = approxexp_tvalid_d1;

endmodule
