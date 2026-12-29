`timescale 1ns/1ns
// IEEE-754 single precision add / multiply, round-to-nearest-even.
// Three stages: (1) unpack + align or multiply, (2) find the leading one and
// choose the shift, (3) shift, round and pack. Accepts one operation per cycle.
// An exact value is carried as  mag * 2^scale  between the stages.
module fpu (
    input             clk,
    input             rst,
    input             is_mul,
    input      [31:0] a, b,
    output reg [31:0] y
);
    // ---------------- stage 1 ----------------
    wire        sa = a[31], sb = b[31];
    wire [7:0]  xa = a[30:23], xb = b[30:23];
    wire [23:0] ma = {xa != 0, a[22:0]}, mb = {xb != 0, b[22:0]};
    wire signed [11:0] ea = (xa == 0) ? 12'sd1 : $signed({4'd0, xa});
    wire signed [11:0] eb = (xb == 0) ? 12'sd1 : $signed({4'd0, xb});

    wire a_nan = xa == 8'hff && a[22:0] != 0, b_nan = xb == 8'hff && b[22:0] != 0;
    wire a_inf = xa == 8'hff && a[22:0] == 0, b_inf = xb == 8'hff && b[22:0] == 0;
    wire a_zero = a[30:0] == 0, b_zero = b[30:0] == 0;

    // add: order by magnitude, shift the smaller one right, keep a sticky bit
    wire        swap  = b[30:0] > a[30:0];
    wire [23:0] m_big = swap ? mb : ma, m_sml = swap ? ma : mb;
    wire signed [11:0] e_big = swap ? eb : ea, e_sml = swap ? ea : eb;
    wire        s_big = swap ? sb : sa;
    wire [11:0] diff  = e_big - e_sml;
    wire [5:0]  d     = (diff > 50) ? 6'd50 : diff[5:0];
    wire [50:0] big   = {1'b0, m_big, 26'd0}, sml = {1'b0, m_sml, 26'd0};
    wire        lost  = |(sml & ((51'd1 << d) - 51'd1));
    wire [50:0] sml_al = (sml >> d) | {50'd0, lost};
    wire [50:0] sum   = (sa == sb) ? big + sml_al : big - sml_al;
    wire [47:0] prod  = ma * mb;

    reg        special;
    reg [31:0] sval;
    always @(*) begin
        special = 1'b1; sval = 32'h7fc00000;            // canonical NaN
        if (a_nan || b_nan) ;
        else if (is_mul) begin
            if ((a_inf && b_zero) || (b_inf && a_zero)) ;
            else if (a_inf || b_inf) sval = {sa ^ sb, 8'hff, 23'd0};
            else special = 1'b0;
        end else begin
            if (a_inf && b_inf && sa != sb) ;
            else if (a_inf) sval = a;
            else if (b_inf) sval = b;
            else special = 1'b0;
        end
    end

    reg        s1_sign, s1_special;
    reg [31:0] s1_sval;
    reg [50:0] s1_mag;
    reg signed [11:0] s1_scale;
    always @(posedge clk) begin
        if (rst) begin
            s1_special <= 1'b0; s1_sval <= 32'd0; s1_mag <= 51'd0;
            s1_scale <= 12'sd0; s1_sign <= 1'b0;
        end else begin
            s1_special <= special;
            s1_sval    <= sval;
            s1_mag     <= is_mul ? {3'd0, prod} : sum;
            s1_scale   <= is_mul ? ea + eb - 12'sd300 : e_big - 12'sd176;
            // exact zero from an add is +0 unless both inputs are negative
            s1_sign    <= is_mul ? sa ^ sb : (sum == 0 ? sa & sb : s_big);
        end
    end

    // ---------------- stage 2 ----------------
    reg [5:0] lead;
    integer i;
    always @(*) begin
        lead = 0;
        for (i = 0; i <= 50; i = i + 1) if (s1_mag[i]) lead = i;
    end
    wire signed [11:0] sh_norm = $signed({6'd0, lead}) - 12'sd23;
    wire signed [11:0] sh_sub  = -12'sd149 - s1_scale;   // subnormal limit
    wire signed [11:0] shift   = (sh_norm > sh_sub) ? sh_norm : sh_sub;

    reg        s2_sign, s2_special;
    reg [31:0] s2_sval;
    reg [50:0] s2_mag;
    reg signed [11:0] s2_shift, s2_bexp;
    always @(posedge clk) begin
        if (rst) begin
            s2_sign <= 1'b0; s2_special <= 1'b0; s2_sval <= 32'd0;
            s2_mag <= 51'd0; s2_shift <= 12'sd0; s2_bexp <= 12'sd0;
        end else begin
            s2_sign <= s1_sign; s2_special <= s1_special; s2_sval <= s1_sval;
            s2_mag  <= s1_mag;  s2_shift <= shift;
            s2_bexp <= shift + s1_scale + 12'sd150;          // biased exponent
        end
    end

    // ---------------- stage 3 ----------------
    reg [50:0] q;
    reg        guard, sticky;
    reg [11:0] n;
    reg [35:0] packed_v;
    always @(*) begin
        guard = 0; sticky = 0; n = 0;
        if (s2_shift > 0) begin
            n = (s2_shift > 52) ? 12'd52 : s2_shift;
            q = s2_mag >> n;
            guard  = |(s2_mag & (51'd1 << (n - 1)));
            sticky = |(s2_mag & ((51'd1 << (n - 1)) - 51'd1));
        end else begin
            n = -s2_shift;
            q = s2_mag << n;
        end
        // adding q (with its hidden bit) lets a rounding carry bump the exponent
        packed_v = ({24'd0, s2_bexp - 12'sd1} << 23) + q[24:0]
                 + (guard && (sticky || q[0]));
        if (s2_special)                    y = s2_sval;
        else if (s2_mag == 0)              y = {s2_sign, 31'd0};
        else if (packed_v >= 36'h7f800000) y = {s2_sign, 8'hff, 23'd0};
        else                               y = {s2_sign, packed_v[30:0]};
    end
endmodule
