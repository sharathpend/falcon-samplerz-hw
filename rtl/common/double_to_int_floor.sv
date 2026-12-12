//=====================================================
// floor(a) of a double as a signed 64-bit integer (RTL)
// Author: Sharath Pendyala
//
// Same ports and latency as double_to_int (the Xilinx float-to-fixed core), but it rounds
// toward minus infinity instead of to nearest. For a >= 0 this is FALCON's fpr_trunc.
// Assumes |a| < 2^63. Subnormal inputs count as zero, as in the Xilinx cores.
// Latency = 1
//=====================================================

module double_to_int_floor (
  input  wire        clk,
  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,
  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  reg         result_tvalid_reg = 1'b0;
  reg  [63:0] result_tdata_reg = 64'd0;

  wire        sign;
  wire [10:0] expo;
  wire [52:0] mant;     // with the hidden 1
  wire        lt_one;   // |a| < 1 (including zero and subnormals)
  wire        no_frac;  // |a| >= 2^52: an integer
  wire [10:0] lsh;      // left shift when no_frac (0..10)
  wire [10:0] rsh;      // right shift otherwise (1..52)
  wire [52:0] frac_mask;
  wire [62:0] mag;      // floor(|a|)
  wire        has_frac; // |a| has nonzero fraction bits

  assign sign = a_tdata[63];
  assign expo = a_tdata[62:52];
  assign mant = {1'b1, a_tdata[51:0]};

  assign lt_one  = (expo < 11'd1023);
  assign no_frac = (expo >= 11'd1075);
  assign lsh     = expo - 11'd1075;
  assign rsh     = 11'd1075 - expo;

  assign frac_mask = ~({53{1'b1}} << rsh[5:0]);

  assign mag      = lt_one  ? 63'd0 :
                    no_frac ? ({10'd0, mant} << lsh[3:0]) :
                              ({10'd0, mant} >> rsh[5:0]);
  assign has_frac = lt_one  ? (expo != 11'd0) :
                    no_frac ? 1'b0 :
                              ((mant & frac_mask) != 53'd0);

  always @(posedge clk) begin
    result_tvalid_reg <= a_tvalid;
    if (sign)
      result_tdata_reg <= ~{1'b0, mag} + {63'd0, ~has_frac}; // -mag - has_frac
    else
      result_tdata_reg <= {1'b0, mag};
  end

  assign result_tvalid = result_tvalid_reg;
  assign result_tdata = result_tdata_reg;

endmodule
