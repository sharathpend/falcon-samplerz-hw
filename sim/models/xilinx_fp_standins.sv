//=====================================================
// SIMULATION ONLY: behavioral stand-ins for the Xilinx Floating-Point (v7.1) IP cores
//
// Same module names, ports and latencies as the cores in ip/, so the RTL simulates in any
// Verilog simulator without Vivado. Do not synthesize this file; Vivado uses the real cores.
//
//   multiply, subtract: IEEE-754 double arithmetic of the simulator (round to nearest even)
//   float-to-fixed:     round to nearest, ties to even, to a signed 64-bit integer (bit-level)
//   fixed-to-float:     signed 64-bit integer to double, round to nearest even (bit-level)
//   exponential:        exp() of the C library. The core's result can differ in the last bit.
// Subnormal inputs and results are flushed to zero, as in the cores.
// The result data is X in cycles where the result is not valid, so a design that relies on
// a core's output outside its valid cycle fails in simulation.
//=====================================================

module xfp_standin #(
  parameter OP = 0, // 0 multiply, 1 subtract, 2 float-to-fixed, 3 fixed-to-float, 4 exponential
  parameter LAT = 1
) (
  input  wire        aclk,
  input  wire        a_tvalid,
  input  wire [63:0] a_tdata,
  input  wire        b_tvalid,
  input  wire [63:0] b_tdata,
  output wire        result_tvalid,
  output wire [63:0] result_tdata
);

  reg [LAT:1] v = 0;
  reg [63:0]  d [1:LAT];
  integer k;

  initial for (k = 1; k <= LAT; k = k + 1) d[k] = 64'bx;

  // flush subnormals to zero (keep the sign)
  function [63:0] ftz(input [63:0] x);
    ftz = (x[62:52] == 11'd0) ? {x[63], 63'd0} : x;
  endfunction

  // double -> signed 64-bit integer, round to nearest, ties to even; |x| < 2^63 assumed
  function [63:0] f2i_rne(input [63:0] x);
    reg [10:0] e;
    reg [52:0] m;
    reg [116:0] t;  // mantissa with 64 fraction bits below it
    reg [63:0] q;
    reg [63:0] rem;
    integer sh;
    begin
      e = x[62:52];
      m = {1'b1, x[51:0]};
      if (e == 11'd0) begin
        q = 64'd0;
      end else if (e >= 11'd1075) begin
        q = {11'd0, m} << (e - 11'd1075);
      end else begin
        sh = 1075 - e;  // 1 .. 1074
        if (sh > 64) begin
          q = 64'd0;     // |x| < 2^-11: rounds to 0
        end else begin
          t = {m, 64'd0} >> sh;
          q = t[116:64];
          rem = t[63:0];
          if (rem > 64'h8000_0000_0000_0000 || (rem == 64'h8000_0000_0000_0000 && q[0]))
            q = q + 64'd1;
        end
      end
      f2i_rne = x[63] ? (~q + 64'd1) : q;
    end
  endfunction

  // signed 64-bit integer -> double, round to nearest, ties to even
  function [63:0] i2f_rne(input [63:0] a);
    reg [63:0] mag;
    reg [63:0] keep;
    reg [63:0] rem;
    reg [63:0] half;
    integer p, i, sh;
    reg [10:0] e;
    begin
      mag = a[63] ? (~a + 64'd1) : a;
      if (mag == 64'd0) begin
        i2f_rne = 64'd0;
      end else begin
        p = 0;
        for (i = 0; i < 64; i = i + 1) if (mag[i]) p = i;
        if (p <= 52) begin
          keep = mag << (52 - p);
        end else begin
          sh = p - 52;
          keep = mag >> sh;
          rem = mag & ((64'd1 << sh) - 64'd1);
          half = 64'd1 << (sh - 1);
          if (rem > half || (rem == half && keep[0])) keep = keep + 64'd1;
          if (keep[53]) begin
            keep = keep >> 1;
            p = p + 1;
          end
        end
        e = 1023 + p;
        i2f_rne = {a[63], e, keep[51:0]};
      end
    end
  endfunction

  function [63:0] compute(input [63:0] a, input [63:0] b);
    case (OP)
      0: compute = ftz($realtobits($bitstoreal(ftz(a)) * $bitstoreal(ftz(b))));
      1: compute = ftz($realtobits($bitstoreal(ftz(a)) - $bitstoreal(ftz(b))));
      2: compute = f2i_rne(ftz(a));
      3: compute = i2f_rne(a);
      default: compute = ftz($realtobits($exp($bitstoreal(ftz(a)))));
    endcase
  endfunction

  always @(posedge aclk) begin
    v[1] <= a_tvalid & b_tvalid;
    d[1] <= (a_tvalid & b_tvalid) ? compute(a_tdata, b_tdata) : 64'bx;
    for (k = 2; k <= LAT; k = k + 1) begin
      v[k] <= v[k-1];
      d[k] <= d[k-1];
    end
  end

  assign result_tvalid = v[LAT];
  assign result_tdata = d[LAT];

endmodule

// multiplier, latency 1 (blocking)
module double_mult_optspeed_latency_01 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  input  wire        s_axis_b_tvalid,
  output wire        s_axis_b_tready,
  input  wire [63:0] s_axis_b_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;
  assign s_axis_b_tready = 1'b1;

  xfp_standin #(
    .OP  (0),
    .LAT (1)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (s_axis_b_tvalid),
    .b_tdata       (s_axis_b_tdata),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// multiplier, latency 2 (blocking)
module double_mult_optspeed_latency_02 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  input  wire        s_axis_b_tvalid,
  output wire        s_axis_b_tready,
  input  wire [63:0] s_axis_b_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;
  assign s_axis_b_tready = 1'b1;

  xfp_standin #(
    .OP  (0),
    .LAT (2)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (s_axis_b_tvalid),
    .b_tdata       (s_axis_b_tdata),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// multiplier, latency 3 (blocking)
module double_mult_optspeed_latency_03 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  input  wire        s_axis_b_tvalid,
  output wire        s_axis_b_tready,
  input  wire [63:0] s_axis_b_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;
  assign s_axis_b_tready = 1'b1;

  xfp_standin #(
    .OP  (0),
    .LAT (3)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (s_axis_b_tvalid),
    .b_tdata       (s_axis_b_tdata),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// subtractor, latency 1 (non-blocking, no tready)
module double_sub_latency_01_nb (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  input  wire [63:0] s_axis_a_tdata,
  input  wire        s_axis_b_tvalid,
  input  wire [63:0] s_axis_b_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  xfp_standin #(
    .OP  (1),
    .LAT (1)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (s_axis_b_tvalid),
    .b_tdata       (s_axis_b_tdata),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// subtractor, latency 2 (non-blocking, no tready)
module double_sub_latency_02_nb (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  input  wire [63:0] s_axis_a_tdata,
  input  wire        s_axis_b_tvalid,
  input  wire [63:0] s_axis_b_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  xfp_standin #(
    .OP  (1),
    .LAT (2)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (s_axis_b_tvalid),
    .b_tdata       (s_axis_b_tdata),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// float-to-fixed (int64), latency 1 (blocking)
module double_to_int_lat_01 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;

  xfp_standin #(
    .OP  (2),
    .LAT (1)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (1'b1),
    .b_tdata       (64'd0),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// fixed-to-float (int64), latency 1 (blocking)
module int_to_double_lat_01 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;

  xfp_standin #(
    .OP  (3),
    .LAT (1)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (1'b1),
    .b_tdata       (64'd0),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// exponential, latency 5 (blocking)
module fpr_exp_latency_05 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;

  xfp_standin #(
    .OP  (4),
    .LAT (5)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (1'b1),
    .b_tdata       (64'd0),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// exponential, latency 6 (blocking)
module fpr_exp_latency_06 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;

  xfp_standin #(
    .OP  (4),
    .LAT (6)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (1'b1),
    .b_tdata       (64'd0),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// exponential, latency 7 (blocking)
module fpr_exp_latency_07 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;

  xfp_standin #(
    .OP  (4),
    .LAT (7)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (1'b1),
    .b_tdata       (64'd0),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// exponential, latency 8 (blocking)
module fpr_exp_latency_08 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;

  xfp_standin #(
    .OP  (4),
    .LAT (8)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (1'b1),
    .b_tdata       (64'd0),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule

// exponential, latency 9 (blocking)
module fpr_exp_latency_09 (
  input  wire        aclk,
  input  wire        s_axis_a_tvalid,
  output wire        s_axis_a_tready,
  input  wire [63:0] s_axis_a_tdata,
  output wire        m_axis_result_tvalid,
  output wire [63:0] m_axis_result_tdata
);

  assign s_axis_a_tready = 1'b1;

  xfp_standin #(
    .OP  (4),
    .LAT (9)
  ) u (
    .aclk          (aclk),
    .a_tvalid      (s_axis_a_tvalid),
    .a_tdata       (s_axis_a_tdata),
    .b_tvalid      (1'b1),
    .b_tdata       (64'd0),
    .result_tvalid (m_axis_result_tvalid),
    .result_tdata  (m_axis_result_tdata)
  );

endmodule
