//=====================================================
// SamplerZ (Algorithm 1 of the paper), versions A, B and C
// Author: Sharath Pendyala
//
// Returns z ~ D_{Z, mu, sigma'} (64-bit two's complement) for FALCON-512 or FALCON-1024.
//
// VERSION
//   "A": integer-domain BerExp, ApproxExp with Horner's Method    (latency 35)
//   "B": integer-domain BerExp, ApproxExp with Estrin's Scheme    (latency 28)
//   "C": floating-point BerExp with the Xilinx exponential core   (latency 22)
// NUM_SAMPLING_LOOPS (1..6; 1, 2, 3 in the paper) sampling loops run in parallel on different
// candidates and share the pre-sampler. The latency is from din_val_i to dout_val_o when the first
// round accepts; each further round adds 1 + the sampling-loop latency.
//
// Inputs (doubles): mu; inv_sigma_prime = 1/sigma'; inv_sigma_prime_sqr_div_2 = 1/(2 sigma'^2).
// falcon_type selects sigma_min: 0 = FALCON-512, 1 = FALCON-1024.
//
// Randomness, per sampling loop ii (one candidate per loop and round):
//   rand_72_i[ii*72 +: 72]  BaseSampler input
//   rand_1_i[ii]            the sign bit b
//   rand_64_i[ii*64 +: 64]  the 8 BerExp bytes, the first compared in [63:56]
// The first round's randomness comes with its valids in the same cycle as din_val_i. When
// request_rand is high (the round's BerExp starts), drive the next round's randomness with its
// valids, in one cycle, at least one cycle later and before dout_val_o or the next round starts
// (about 10 cycles for version C). rand_72_i must be stable in the cycle its valid is high.
// One sample at a time: assert din_val_i again only after dout_val_o.
//
// Schedule of the first round (default latencies):
//   0 : mu to FPR_Floor. sigma_min, inv_sigma_prime to mult. BaseSampler starts.
//   1 : z0 = BaseSampler() ready, z0^2 to mult.
//   2 : z = b ? (1 + z0) : (-z0) ready, sent to int_to_double.
//   3 : r = mu - floor(mu) ready. double(z) ready. Both sent to subtractor.
//   4 : z - r ready, sent to mult.
//   6 : (z - r)^2 ready. (z - r)^2 * inv_sigma_prime_sqr_div_2 and z0^2 * 1/(2 sigma_max^2) to mult.
//   8 : both parts of x ready, sent to subtractor.
//   9 : x ready, sent to BerExp.
//=====================================================

module samplerz #(
  parameter VERSION = "C",               // "A", "B" or "C"
  parameter NUM_SAMPLING_LOOPS = 1,      // number of parallel sampling loops (1-6)
  parameter MULT_OUTPUT_LATENCY = 2,     // critical-path double_mult latency: 1, 2 (others use one more)
  parameter FLOOR_OUTPUT_LATENCY = 1,    // only 1
  parameter INT_TO_DOUBLE_LATENCY = 1,   // only 1
  parameter DOUBLE_TO_INT_LATENCY = 1,   // only 1
  parameter DOUBLE_SUB_LATENCY = 1,      // 1, 2
  parameter EXP_OUTPUT_LATENCY = 8       // version C: latency of the exponential core, 5-9
) (
  input  wire                            clk,
  input  wire                            rst,

  input  wire                            falcon_type, // 0 = FALCON-512, 1 = FALCON-1024

  input  wire                            din_val_i,
  input  wire [63:0]                     mu,
  input  wire [63:0]                     inv_sigma_prime_sqr_div_2,
  input  wire [63:0]                     inv_sigma_prime,

  input  wire                            rand_72_val_i,
  input  wire [72*NUM_SAMPLING_LOOPS-1:0] rand_72_i,

  input  wire                            rand_64_val_i,
  input  wire [64*NUM_SAMPLING_LOOPS-1:0] rand_64_i,

  input  wire                            rand_1_val_i,
  input  wire [NUM_SAMPLING_LOOPS-1:0]   rand_1_i,

  output wire                            request_rand, // the next round's randomness may be driven

  output wire                            dout_val_o,
  output wire [63:0]                     w_o
);

  localparam BASE_SAMPLER_LATENCY = 1;
  localparam MULT2_OUTPUT_LATENCY = MULT_OUTPUT_LATENCY + 1; // multipliers off the critical path

  // 1/(2 sigma_max^2) with sigma_max = 1.8205 (fpr_inv_2sqrsigma0 in the FALCON reference)
  localparam [63:0] PAR_INV_SIGMA_MAX_SQR_DIV_2 = 64'h3FC34F8BC183BBC2;
  // sigma_min, fpr_sigma_min[9] and fpr_sigma_min[10] in the FALCON reference
  localparam [63:0] PAR_SIGMA_MIN_FALCON_512 = 64'h3FF47201BF1F7A75;  // 1.2778336969128337
  localparam [63:0] PAR_SIGMA_MIN_FALCON_1024 = 64'h3FF4C5C19990C764; // 1.298280334344292

  localparam NUM_DELAY_REGS_DIN_VAL = BASE_SAMPLER_LATENCY + 1;

  // 1 cycle after the BaseSampler, z = b + (2b - 1) z0 is ready. This cycle is in parallel with the
  // FPR_Floor of mu, so it does not lengthen the critical path.
  localparam Z_NEXT_DELAY = BASE_SAMPLER_LATENCY + 1;

  (* max_fanout = 10 *) reg [(NUM_DELAY_REGS_DIN_VAL):1] din_val_i_d = 'd0;
  (* max_fanout = 2 *) reg [63:0] floor_mu_reg_l = 'd0;

  wire [63:0] sigma_min;

  wire        floor_mu_val_net;
  wire [63:0] floor_mu_net;

  reg  [63:0] inv_sigma_prime_sqr_div_2_reg_l = 'd0;
  reg  [63:0] inv_sigma_prime_sqr_div_2_reg_l_d [0:(NUM_SAMPLING_LOOPS-1)];

  wire [63:0] ccs_net;
  wire        ccs_val_net;
  reg  [63:0] ccs_reg = 'b0;
  reg  [63:0] ccs_reg_d [0:(NUM_SAMPLING_LOOPS-1)];

  wire [63:0] r_net;
  wire        r_val_net;
  reg  [63:0] r_reg_l = 'd0;
  wire [63:0] r_current;

  reg  [(NUM_SAMPLING_LOOPS-1):0] rand_72_val_i_d = 'd0;
  reg  [63:0] rand_64_i_l [0:(NUM_SAMPLING_LOOPS-1)];
  wire [63:0] z0_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [63:0] z0_double [0:(NUM_SAMPLING_LOOPS-1)];
  reg  [(NUM_SAMPLING_LOOPS-1):0] b_reg_l = 'd0;

  wire [63:0] z0_sqr_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [(NUM_SAMPLING_LOOPS-1):0] z0_sqr_val_net;
  reg  [63:0] z0_sqr_reg_l [0:(NUM_SAMPLING_LOOPS-1)];

  reg  [63:0] z_next_reg [0:(NUM_SAMPLING_LOOPS-1)];
  reg  [63:0] z_cand_reg_l [0:(NUM_SAMPLING_LOOPS-1)]; // z of the candidate in the sampling loop

  wire [63:0] z_current_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [63:0] z_current [0:(NUM_SAMPLING_LOOPS-1)];
  wire [(NUM_SAMPLING_LOOPS-1):0] z_current_net_val;
  reg  [63:0] z_current_net_d [0:(NUM_SAMPLING_LOOPS-1)];
  reg  [(NUM_SAMPLING_LOOPS-1):0] z_current_net_val_d = 'd0;

  (* max_fanout = 2 *) reg process_next_z_reg = 'b0;
  wire [(NUM_SAMPLING_LOOPS-1):0] start_sampling_loop;
  wire load_candidate;

  wire [63:0] z_sub_r_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [(NUM_SAMPLING_LOOPS-1):0] z_sub_r_val_net;

  wire [63:0] z_sub_r_sqr_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [(NUM_SAMPLING_LOOPS-1):0] z_sub_r_sqr_val_net;

  wire [63:0] x_part_1_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [(NUM_SAMPLING_LOOPS-1):0] x_part_1_val_net;

  wire [63:0] x_part_2_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [(NUM_SAMPLING_LOOPS-1):0] x_part_2_val_net;

  wire [63:0] x_net [0:(NUM_SAMPLING_LOOPS-1)];
  wire [(NUM_SAMPLING_LOOPS-1):0] x_val_net;

  wire [(NUM_SAMPLING_LOOPS-1):0] w_net;
  wire [(NUM_SAMPLING_LOOPS-1):0] w_val_net;

  reg  [63:0] return_value_p [0:(NUM_SAMPLING_LOOPS-1)];
  reg  [63:0] return_value [0:(NUM_SAMPLING_LOOPS-1)];

  reg  [63:0] w_reg = 'b0;
  reg  w_reg_val = 'b0;

  genvar ii;
  integer jj;

  // z0 (0..18) as a double
  function [63:0] z0_to_double(input [4:0] z0);
    case (z0)
      5'd0 : z0_to_double = 64'h0000000000000000;
      5'd1 : z0_to_double = 64'h3FF0000000000000;
      5'd2 : z0_to_double = 64'h4000000000000000;
      5'd3 : z0_to_double = 64'h4008000000000000;
      5'd4 : z0_to_double = 64'h4010000000000000;
      5'd5 : z0_to_double = 64'h4014000000000000;
      5'd6 : z0_to_double = 64'h4018000000000000;
      5'd7 : z0_to_double = 64'h401C000000000000;
      5'd8 : z0_to_double = 64'h4020000000000000;
      5'd9 : z0_to_double = 64'h4022000000000000;
      5'd10: z0_to_double = 64'h4024000000000000;
      5'd11: z0_to_double = 64'h4026000000000000;
      5'd12: z0_to_double = 64'h4028000000000000;
      5'd13: z0_to_double = 64'h402A000000000000;
      5'd14: z0_to_double = 64'h402C000000000000;
      5'd15: z0_to_double = 64'h402E000000000000;
      5'd16: z0_to_double = 64'h4030000000000000;
      5'd17: z0_to_double = 64'h4031000000000000;
      default: z0_to_double = 64'h4032000000000000; // 18
    endcase
  endfunction

  generate
    for (ii = 0; ii < NUM_SAMPLING_LOOPS; ii = ii + 1) begin : gen_init
      initial begin
        return_value_p[ii] = 'b0;
        return_value[ii] = 'b0;
        z_next_reg[ii] = 'b0;
        z_cand_reg_l[ii] = 'b0;
        z_current_net_d[ii] = 'b0;
        z0_sqr_reg_l[ii] = 'b0;
        ccs_reg_d[ii] = 'b0;
        inv_sigma_prime_sqr_div_2_reg_l_d[ii] = 'b0;
        rand_64_i_l[ii] = 'b0;
      end
    end
  endgenerate

  // Input registers
  always @(posedge clk) begin
    din_val_i_d <= {din_val_i_d[(NUM_DELAY_REGS_DIN_VAL-1):1], din_val_i};
  end

  generate
    for (ii = 0; ii < NUM_SAMPLING_LOOPS; ii = ii + 1) begin : gen_rand_64_i_l
      always @(posedge clk) begin
        if (rand_64_val_i) begin
          rand_64_i_l[ii] <= rand_64_i[ii*64 +: 64];
        end
      end
    end
  endgenerate

  assign sigma_min = falcon_type ? PAR_SIGMA_MIN_FALCON_1024 : PAR_SIGMA_MIN_FALCON_512;

  // Pre-Sampler, clock 0: floor(mu), r = mu - floor(mu)
  fpr_floor #(
    .DOUBLE_TO_INT_LATENCY (DOUBLE_TO_INT_LATENCY),
    .INT_TO_DOUBLE_LATENCY (INT_TO_DOUBLE_LATENCY),
    .DOUBLE_SUB_LATENCY    (DOUBLE_SUB_LATENCY)
  ) fpr_floor_mu_inst (
    .clk                 (clk),
    .a_tvalid            (din_val_i),
    .a_tdata             (mu),
    .floor_result_tvalid (floor_mu_val_net),
    .floor_result_tdata  (floor_mu_net),
    .fract_result_tvalid (r_val_net),
    .fract_result_tdata  (r_net)
  );

  // Pre-Sampler, clock 0: ccs = sigma_min / sigma' (not in the critical path)
  double_mult #(
    .OUTPUT_LATENCY (MULT2_OUTPUT_LATENCY)
  ) double_mult_ccs_inst (
    .clk           (clk),
    .a_tvalid      (din_val_i),
    .a_tdata       (sigma_min),
    .b_tvalid      (din_val_i),
    .b_tdata       (inv_sigma_prime),
    .result_tvalid (ccs_val_net),
    .result_tdata  (ccs_net)
  );

  always @(posedge clk) begin
    if (din_val_i) begin
      inv_sigma_prime_sqr_div_2_reg_l <= inv_sigma_prime_sqr_div_2;
    end
  end

  always @(posedge clk) begin
    if (ccs_val_net)
      ccs_reg <= ccs_net;
  end

  always @(posedge clk) begin
    if (floor_mu_val_net)
      floor_mu_reg_l <= floor_mu_net;
  end

  // r is used by every round: latched, with a bypass for the first round
  always @(posedge clk) begin
    if (r_val_net)
      r_reg_l <= r_net;
  end

  assign r_current = r_val_net ? r_net : r_reg_l;

  generate
    for (ii = 0; ii < NUM_SAMPLING_LOOPS; ii = ii + 1) begin : gen_ccs_reg_d
      always @(posedge clk) begin
        ccs_reg_d[ii] <= ccs_reg;
      end
    end
  endgenerate

  generate
    for (ii = 0; ii < NUM_SAMPLING_LOOPS; ii = ii + 1) begin : gen_inv_sigma_prime_sqr_div_2_reg_l_d
      always @(posedge clk) begin
        inv_sigma_prime_sqr_div_2_reg_l_d[ii] <= inv_sigma_prime_sqr_div_2_reg_l;
      end
    end
  endgenerate

  // a candidate enters the sampling loops: the first round, or a new round after all loops rejected
  assign load_candidate = din_val_i_d[Z_NEXT_DELAY] | process_next_z_reg;

  // Sampling Loops
  generate
    for (ii = 0; ii < NUM_SAMPLING_LOOPS; ii = ii + 1) begin : gen_multi_sampling_loop
      // Clock-0
      base_sampler base_sampler_inst (
        .clk       (clk),
        .rand_72_i (rand_72_i[ii*72 +: 72]),
        .z0_o      (z0_net[ii])
      );

      always @(posedge clk) begin
        rand_72_val_i_d[ii] <= rand_72_val_i; // BaseSampler output ready
      end

      always @(posedge clk) begin
        if (rand_1_val_i)
          b_reg_l[ii] <= rand_1_i[ii];
      end

      // Clock-1: z0^2 (not in the critical path)
      assign z0_double[ii] = z0_to_double(z0_net[ii][4:0]);

      double_mult #(
        .OUTPUT_LATENCY (MULT2_OUTPUT_LATENCY)
      ) double_mult_z0_sqr_inst (
        .clk           (clk),
        .a_tvalid      (rand_72_val_i_d[ii]),
        .a_tdata       (z0_double[ii]),
        .b_tvalid      (rand_72_val_i_d[ii]),
        .b_tdata       (z0_double[ii]),
        .result_tvalid (z0_sqr_val_net[ii]),
        .result_tdata  (z0_sqr_net[ii])
      );

      // z = b + (2b - 1) z0
      always @(posedge clk) begin
        if (rand_72_val_i_d[ii]) begin
          if (b_reg_l[ii] == 'b1)
            z_next_reg[ii] <= {63'b0, b_reg_l[ii]} + z0_net[ii];
          else
            z_next_reg[ii] <= {63'b0, b_reg_l[ii]} - z0_net[ii];
        end
      end

      // Clock-2: double(z)
      int_to_double #(
        .OUTPUT_LATENCY (INT_TO_DOUBLE_LATENCY)
      ) int_to_double_z_current_inst (
        .clk           (clk),
        .a_tvalid      (load_candidate),
        .a_tdata       (z_next_reg[ii]),
        .result_tvalid (z_current_net_val[ii]),
        .result_tdata  (z_current_net[ii])
      );

      // keep the z of the candidate in the loop for the return value (z_next_reg is overwritten by
      // the next round's candidate while BerExp runs)
      always @(posedge clk) begin
        if (load_candidate) begin
          z_cand_reg_l[ii] <= z_next_reg[ii];
        end
      end

      if (DOUBLE_SUB_LATENCY == 2) begin : gen_sub_lat_2
        // r comes one cycle later
        always @(posedge clk) begin
          z_current_net_d[ii] <= z_current_net[ii];
          z_current_net_val_d[ii] <= z_current_net_val[ii];
        end
        assign z_current[ii] = z_current_net_d[ii];
        assign start_sampling_loop[ii] = z_current_net_val_d[ii];
      end else begin : gen_sub_lat_1
        assign z_current[ii] = z_current_net[ii];
        assign start_sampling_loop[ii] = z_current_net_val[ii];
      end

      // Clock-3: z - r
      double_sub #(
        .OUTPUT_LATENCY (DOUBLE_SUB_LATENCY)
      ) double_sub_z_sub_r_inst (
        .clk           (clk),
        .a_tvalid      (start_sampling_loop[ii]),
        .a_tdata       (z_current[ii]),
        .b_tvalid      (start_sampling_loop[ii]),
        .b_tdata       (r_current),
        .result_tvalid (z_sub_r_val_net[ii]),
        .result_tdata  (z_sub_r_net[ii])
      );

      always @(posedge clk) begin
        if (z0_sqr_val_net[ii]) begin
          z0_sqr_reg_l[ii] <= z0_sqr_net[ii];
        end
      end

      // Clock-4: (z - r)^2
      double_mult #(
        .OUTPUT_LATENCY (MULT_OUTPUT_LATENCY)
      ) double_mult_z_sub_r_sqr_inst (
        .clk           (clk),
        .a_tvalid      (z_sub_r_val_net[ii]),
        .a_tdata       (z_sub_r_net[ii]),
        .b_tvalid      (z_sub_r_val_net[ii]),
        .b_tdata       (z_sub_r_net[ii]),
        .result_tvalid (z_sub_r_sqr_val_net[ii]),
        .result_tdata  (z_sub_r_sqr_net[ii])
      );

      // return value z + floor(mu), computed ahead of BerExp
      always @(posedge clk) begin
        return_value_p[ii] <= z_cand_reg_l[ii] + floor_mu_reg_l;
        return_value[ii] <= return_value_p[ii];
      end

      // Clock-6: (z - r)^2 / (2 sigma'^2) and z0^2 / (2 sigma_max^2)
      double_mult #(
        .OUTPUT_LATENCY (MULT_OUTPUT_LATENCY)
      ) double_mult_x_part_1_inst (
        .clk           (clk),
        .a_tvalid      (z_sub_r_sqr_val_net[ii]),
        .a_tdata       (z_sub_r_sqr_net[ii]),
        .b_tvalid      (z_sub_r_sqr_val_net[ii]),
        .b_tdata       (inv_sigma_prime_sqr_div_2_reg_l_d[ii]),
        .result_tvalid (x_part_1_val_net[ii]),
        .result_tdata  (x_part_1_net[ii])
      );

      double_mult #(
        .OUTPUT_LATENCY (MULT_OUTPUT_LATENCY)
      ) double_mult_x_part_2_inst (
        .clk           (clk),
        .a_tvalid      (z_sub_r_sqr_val_net[ii]),
        .a_tdata       (z0_sqr_reg_l[ii]),
        .b_tvalid      (z_sub_r_sqr_val_net[ii]),
        .b_tdata       (PAR_INV_SIGMA_MAX_SQR_DIV_2),
        .result_tvalid (x_part_2_val_net[ii]),
        .result_tdata  (x_part_2_net[ii])
      );

      // Clock-8: x
      double_sub #(
        .OUTPUT_LATENCY (DOUBLE_SUB_LATENCY)
      ) double_sub_x_inst (
        .clk           (clk),
        .a_tvalid      (x_part_1_val_net[ii]),
        .a_tdata       (x_part_1_net[ii]),
        .b_tvalid      (x_part_2_val_net[ii]),
        .b_tdata       (x_part_2_net[ii]),
        .result_tvalid (x_val_net[ii]),
        .result_tdata  (x_net[ii])
      );

      // Clock-9: BerExp(x, ccs)
      if (VERSION == "C") begin : gen_berexp_fpexp
        berexp_fpexp #(
          .MULT_OUTPUT_LATENCY  (MULT_OUTPUT_LATENCY),
          .FLOOR_OUTPUT_LATENCY (FLOOR_OUTPUT_LATENCY),
          .EXP_OUTPUT_LATENCY   (EXP_OUTPUT_LATENCY)
        ) berexp_inst (
          .clk        (clk),
          .rst        (rst),
          .din_val_i  (x_val_net[ii]),
          .ccs_i      (ccs_reg_d[ii]),
          .x_i        (x_net[ii]),
          .rand_64_i  (rand_64_i_l[ii]),
          .dout_val_o (w_val_net[ii]),
          .w_o        (w_net[ii])
        );
      end else begin : gen_berexp_int
        berexp_int #(
          .APPROXEXP             ((VERSION == "B") ? "ESTRIN" : "HORNER"),
          .MULT_OUTPUT_LATENCY   (MULT_OUTPUT_LATENCY),
          .FLOOR_OUTPUT_LATENCY  (FLOOR_OUTPUT_LATENCY),
          .INT_TO_DOUBLE_LATENCY (INT_TO_DOUBLE_LATENCY),
          .DOUBLE_SUB_LATENCY    (DOUBLE_SUB_LATENCY)
        ) berexp_inst (
          .clk        (clk),
          .rst        (rst),
          .din_val_i  (x_val_net[ii]),
          .ccs_i      (ccs_reg_d[ii]),
          .x_i        (x_net[ii]),
          .rand_64_i  (rand_64_i_l[ii]),
          .dout_val_o (w_val_net[ii]),
          .w_o        (w_net[ii])
        );
      end

    end
  endgenerate

  // When BerExp starts, all randomness of the round is consumed or held in BerExp:
  // request the next round's.
  assign request_rand = x_val_net[0];

  // Output: the lowest sampling loop that accepts; if none accepts, start the next round.
  reg  [63:0] accepted_value;

  always @(*) begin
    accepted_value = return_value[0];
    for (jj = NUM_SAMPLING_LOOPS - 1; jj >= 0; jj = jj - 1) begin
      if (w_net[jj])
        accepted_value = return_value[jj];
    end
  end

  always @(posedge clk) begin
    process_next_z_reg <= 'b0;
    w_reg_val <= 'b0;
    if (w_val_net[0]) begin
      if (|w_net) begin
        w_reg <= accepted_value;
        w_reg_val <= 'b1;
      end else begin
        process_next_z_reg <= 'b1;
      end
    end
  end

  assign w_o = w_reg;
  assign dout_val_o = w_reg_val;

endmodule
