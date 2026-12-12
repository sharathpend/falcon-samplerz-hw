//=====================================================
// Implementation top for Vivado (resources and timing of SamplerZ), not simulated
// Author: Sharath Pendyala
//
// SamplerZ has more inputs than the device has pins, so they are loaded over one 72-bit bus
// (din_i, selected by din_mux_i) into registers, and every input and output passes through
// three register stages. The reported timing is then that of SamplerZ.
// The paper's resources (Table 4) are those of samplerz_inst, without these registers.
//   din_mux_i  0: mu   1: inv_sigma_prime_sqr_div_2   2: inv_sigma_prime   (din_i[63:0])
//              4+ii:  rand_72 of sampling loop ii                         (din_i[71:0])
//              10+ii: rand_64 (din_i[63:0]) and rand_1 (din_i[64]) of sampling loop ii
//   random_val_i[0], [1], [2]: rand_72_val, rand_64_val, rand_1_val
//=====================================================

module samplerz_impl_top #(
  parameter VERSION = "C",
  parameter NUM_SAMPLING_LOOPS = 1,
  parameter MULT_OUTPUT_LATENCY = 2,
  parameter DOUBLE_SUB_LATENCY = 1,
  parameter EXP_OUTPUT_LATENCY = 8
) (
  input  wire         clk,
  input  wire         rst,

  input  wire         falcon_type_i, // 0 = FALCON-512, 1 = FALCON-1024

  input  wire         din_val_i,
  input  wire [3:0]   din_mux_i,
  input  wire [71:0]  din_i,

  input  wire         start_samplerz_i,
  input  wire [2:0]   random_val_i,

  output wire         request_rand_o,
  output wire         samplerz_dout_val_o,
  output wire [63:0]  samplerz_dout_o
);

  reg  [63:0] mu_l = 'b0;
  reg  [63:0] inv_sigma_prime_sqr_div_2_l = 'b0;
  reg  [63:0] inv_sigma_prime_l = 'b0;

  reg  [63:0] mu_l_d [0:2];
  reg  [63:0] inv_sigma_prime_sqr_div_2_l_d [0:2];
  reg  [63:0] inv_sigma_prime_l_d [0:2];

  reg  [72*NUM_SAMPLING_LOOPS-1:0] rand_72_reg_l = 'b0;
  reg  [64*NUM_SAMPLING_LOOPS-1:0] rand_64_reg_l = 'b0;
  reg  [NUM_SAMPLING_LOOPS-1:0]    rand_1_reg_l = 'b0;

  reg  [72*NUM_SAMPLING_LOOPS-1:0] rand_72_reg_l_d0 = 'b0;
  reg  [64*NUM_SAMPLING_LOOPS-1:0] rand_64_reg_l_d0 = 'b0;
  reg  [NUM_SAMPLING_LOOPS-1:0]    rand_1_reg_l_d0 = 'b0;

  reg  [72*NUM_SAMPLING_LOOPS-1:0] rand_72_reg_l_d1 = 'b0;
  reg  [64*NUM_SAMPLING_LOOPS-1:0] rand_64_reg_l_d1 = 'b0;
  reg  [NUM_SAMPLING_LOOPS-1:0]    rand_1_reg_l_d1 = 'b0;

  reg  [2:0]  falcon_type_d = 'b0;
  reg  [2:0]  start_samplerz_d = 'b0;
  reg  [71:0] din_d [0:2];
  reg  [3:0]  din_mux_d [0:2];
  reg  [2:0]  random_val_d [0:2];

  wire        samplerz_dout_val_net;
  wire [63:0] samplerz_dout_net;

  reg  [2:0]  samplerz_dout_val_d = 'b0;
  reg  [63:0] samplerz_dout_d [0:2];

  wire        request_rand_net;
  reg  [2:0]  request_rand_d = 'b0;

  genvar ii;

  always @(posedge clk) begin
    falcon_type_d <= {falcon_type_d[1:0], falcon_type_i};
    start_samplerz_d <= {start_samplerz_d[1:0], start_samplerz_i};
  end

  generate
    for (ii = 0; ii < 3; ii = ii + 1) begin : gen_in_d
      initial begin
        din_d[ii] = 'b0;
        din_mux_d[ii] = 'b0;
        random_val_d[ii] = 'b0;
      end
      always @(posedge clk) begin
        if (ii > 0) begin
          din_d[ii] <= din_d[ii-1];
          din_mux_d[ii] <= din_mux_d[ii-1];
          random_val_d[ii] <= random_val_d[ii-1];
        end else begin
          din_d[ii] <= din_i;
          din_mux_d[ii] <= din_val_i ? din_mux_i : 4'd15;
          random_val_d[ii] <= random_val_i;
        end
      end
    end
  endgenerate

  always @(posedge clk) begin
    case (din_mux_d[2])
      4'd0: mu_l <= din_d[2][63:0];
      4'd1: inv_sigma_prime_sqr_div_2_l <= din_d[2][63:0];
      4'd2: inv_sigma_prime_l <= din_d[2][63:0];
      default: ;
    endcase
  end

  generate
    for (ii = 0; ii < 3; ii = ii + 1) begin : gen_par_d
      initial begin
        mu_l_d[ii] = 'b0;
        inv_sigma_prime_sqr_div_2_l_d[ii] = 'b0;
        inv_sigma_prime_l_d[ii] = 'b0;
      end
      always @(posedge clk) begin
        if (ii > 0) begin
          mu_l_d[ii] <= mu_l_d[ii-1];
          inv_sigma_prime_sqr_div_2_l_d[ii] <= inv_sigma_prime_sqr_div_2_l_d[ii-1];
          inv_sigma_prime_l_d[ii] <= inv_sigma_prime_l_d[ii-1];
        end else begin
          mu_l_d[ii] <= mu_l;
          inv_sigma_prime_sqr_div_2_l_d[ii] <= inv_sigma_prime_sqr_div_2_l;
          inv_sigma_prime_l_d[ii] <= inv_sigma_prime_l;
        end
      end
    end
  endgenerate

  generate
    for (ii = 0; ii < NUM_SAMPLING_LOOPS; ii = ii + 1) begin : gen_rand
      always @(posedge clk) begin
        if (din_mux_d[2] == (4 + ii)) begin
          rand_72_reg_l[ii*72 +: 72] <= din_d[2];
        end
        if (din_mux_d[2] == (10 + ii)) begin
          rand_64_reg_l[ii*64 +: 64] <= din_d[2][63:0];
          rand_1_reg_l[ii] <= din_d[2][64];
        end
      end
    end
  endgenerate

  always @(posedge clk) begin
    rand_72_reg_l_d0 <= rand_72_reg_l;
    rand_64_reg_l_d0 <= rand_64_reg_l;
    rand_1_reg_l_d0 <= rand_1_reg_l;

    rand_72_reg_l_d1 <= rand_72_reg_l_d0;
    rand_64_reg_l_d1 <= rand_64_reg_l_d0;
    rand_1_reg_l_d1 <= rand_1_reg_l_d0;
  end

  samplerz #(
    .VERSION             (VERSION),
    .NUM_SAMPLING_LOOPS  (NUM_SAMPLING_LOOPS),
    .MULT_OUTPUT_LATENCY (MULT_OUTPUT_LATENCY),
    .DOUBLE_SUB_LATENCY  (DOUBLE_SUB_LATENCY),
    .EXP_OUTPUT_LATENCY  (EXP_OUTPUT_LATENCY)
  ) samplerz_inst (
    .clk                       (clk),
    .rst                       (rst),
    .falcon_type               (falcon_type_d[2]),
    .din_val_i                 (start_samplerz_d[2]),
    .mu                        (mu_l_d[2]),
    .inv_sigma_prime_sqr_div_2 (inv_sigma_prime_sqr_div_2_l_d[2]),
    .inv_sigma_prime           (inv_sigma_prime_l_d[2]),
    .rand_72_val_i             (random_val_d[2][0]),
    .rand_72_i                 (rand_72_reg_l_d1),
    .rand_64_val_i             (random_val_d[2][1]),
    .rand_64_i                 (rand_64_reg_l_d1),
    .rand_1_val_i              (random_val_d[2][2]),
    .rand_1_i                  (rand_1_reg_l_d1),
    .request_rand              (request_rand_net),
    .dout_val_o                (samplerz_dout_val_net),
    .w_o                       (samplerz_dout_net)
  );

  always @(posedge clk) begin
    request_rand_d <= {request_rand_d[1:0], request_rand_net};
    samplerz_dout_val_d <= {samplerz_dout_val_d[1:0], samplerz_dout_val_net};
  end

  generate
    for (ii = 0; ii < 3; ii = ii + 1) begin : gen_out_d
      initial begin
        samplerz_dout_d[ii] = 'b0;
      end
      always @(posedge clk) begin
        if (ii > 0) begin
          samplerz_dout_d[ii] <= samplerz_dout_d[ii-1];
        end else begin
          samplerz_dout_d[ii] <= samplerz_dout_net;
        end
      end
    end
  endgenerate

  assign request_rand_o = request_rand_d[2];
  assign samplerz_dout_val_o = samplerz_dout_val_d[2];
  assign samplerz_dout_o = samplerz_dout_d[2];

endmodule
