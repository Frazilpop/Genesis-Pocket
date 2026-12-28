// MD+, the sound: a CD's 44,100 samples a second out of the PSRAM and made the Pocket's
// 48,000, with the game's volume, fades and pauses.
//
// One output sample is worked out in the time of the one before, 1,547 clocks: at each
// `tick` (sound_i2s.sv has just taken `music`) the level takes its step, a CD sample is
// read if this one falls past it, and the two sides go through a 16-tap filter, a tap a
// clock. mdplus_player.sv fills the ring and says when it is worth playing.
module mdplus_audio #(
    parameter RING = 18             // samples in the ring, as a power of two
) (
    input  wire        clk,             // clk_74a
    input  wire        tick,            // one clock, 48,000 a second

    // from mdplus_player.sv
    input  wire        start,           // one clock: a new track, from the ring's beginning
    input  wire  [8:0] start_level,     // as loud as this, of 256
    input  wire        still,           // a save state being made: held where it is, what is heard with it
    output reg         stilled = 0,
    input  wire        on,              // it plays; when this drops, it is hushed in 5 ms
    input  wire        rate48,          // the file is at 48,000 already
    input  wire [RING:0] written,         // samples put in the ring since `start`, as a count that wraps
    input  wire        eof,             // and there are no more
    input  wire  [7:0] volume,
    input  wire        down,            // paused, or on the way there
    input  wire  [7:0] fade,            // over this many 75ths of a second, 0 at once
    input  wire        fade_new,        // one clock: a fade begins
    output wire        silent,          // hushed
    output wire        ended,           // the ring is played out, and it was the file's end
    output wire [RING:0] held,            // samples in the ring
    output reg         one = 0,         // one clock: a sample taken from it
    output reg  [8:0]  level = 0,       // how loud: 0 to 256, a step a sample when it is to be quick

    // the PSRAM's words, a side at a time
    output reg         rd = 0,
    output reg  [RING:0] rd_addr = 0,
    input  wire        rd_done,
    input  wire [15:0] rd_data,

    output reg signed [15:0] music_l = 0,
    output reg signed [15:0] music_r = 0
);

// ---- a fade's steps ----
reg  [10:0] fade_acc = 0;
wire [10:0] fade_step = {1'b0, fade, 2'b00} + {3'd0, fade};      // 5 for each 75th: 640 samples over 256 steps, twice

assign silent = level == 0;

// ---- the ring ----
reg  [RING:0] taken = 0;
reg         filling = 0;                // not enough in it yet to start, or to go on
assign held  = written - taken;
wire        over = eof && held == 0 && !filling;
reg  [4:0]  tail = 0;                   // the filter still has the last ones: 16 more go through it
assign ended = over && tail[4];

// ---- the last 16 samples, right in the top half ----
(* ramstyle = "MLAB, no_rw_check" *) reg [31:0] past [0:15];
reg  [3:0]  past_at = 0;                // the oldest, where the next one goes
reg  [4:0]  past_n = 0;                 // how many are this track's
reg  [15:0] left = 0;
wire        waiting = filling && past_n == 0;   // not begun: nothing in the ring to start with yet

reg  [7:0]  place = 0;                  // of 160, between two samples of the CD's
wire [8:0]  place_next = {1'b0, place} + (rate48 ? 9'd160 : 9'd147);

// ---- the filter: 21 rows of 16, the other 20 these backwards ----
(* romstyle = "logic" *) wire [15:0] SINC [0:335] = '{
    // tools/mdplus-sinc.py writes from here
    // 0/40
    16'h001E, 16'hFFB3, 16'h0097, 16'hFF07, 16'h0164, 16'hFE39, 16'h020D, 16'h28D3,
    16'h020D, 16'hFE39, 16'h0164, 16'hFF07, 16'h0097, 16'hFFB3, 16'h001E, 16'hFFFA,
    // 1/40
    16'h001C, 16'hFFB9, 16'h0089, 16'hFF25, 16'h012A, 16'hFEA9, 16'h010D, 16'h28CA,
    16'h0318, 16'hFDC8, 16'h019D, 16'hFEEA, 16'h00A5, 16'hFFAD, 16'h0020, 16'hFFF9,
    // 2/40
    16'h001A, 16'hFFBF, 16'h007B, 16'hFF43, 16'h00F1, 16'hFF16, 16'h0019, 16'h28AC,
    16'h042D, 16'hFD57, 16'h01D6, 16'hFECE, 16'h00B3, 16'hFFA7, 16'h0022, 16'hFFF9,
    // 3/40
    16'h0018, 16'hFFC5, 16'h006C, 16'hFF61, 16'h00B7, 16'hFF82, 16'hFF31, 16'h287B,
    16'h054D, 16'hFCE6, 16'h020E, 16'hFEB2, 16'h00BF, 16'hFFA2, 16'h0024, 16'hFFF8,
    // 4/40
    16'h0015, 16'hFFCC, 16'h005D, 16'hFF80, 16'h007F, 16'hFFEA, 16'hFE56, 16'h2836,
    16'h0676, 16'hFC75, 16'h0244, 16'hFE98, 16'h00CC, 16'hFF9D, 16'h0025, 16'hFFF8,
    // 5/40
    16'h0013, 16'hFFD2, 16'h004E, 16'hFF9D, 16'h0047, 16'h0050, 16'hFD88, 16'h27DE,
    16'h07A7, 16'hFC06, 16'h0279, 16'hFE7E, 16'h00D7, 16'hFF99, 16'h0027, 16'hFFF7,
    // 6/40
    16'h0011, 16'hFFD8, 16'h0040, 16'hFFBB, 16'h0011, 16'h00B1, 16'hFCC7, 16'h2773,
    16'h08E0, 16'hFB99, 16'h02AB, 16'hFE67, 16'h00E1, 16'hFF95, 16'h0028, 16'hFFF7,
    // 7/40
    16'h000F, 16'hFFDF, 16'h0031, 16'hFFD8, 16'hFFDC, 16'h010F, 16'hFC15, 16'h26F5,
    16'h0A1F, 16'hFB2F, 16'h02DB, 16'hFE51, 16'h00EB, 16'hFF91, 16'h0029, 16'hFFF7,
    // 8/40
    16'h000D, 16'hFFE5, 16'h0023, 16'hFFF4, 16'hFFA9, 16'h0168, 16'hFB70, 16'h2664,
    16'h0B64, 16'hFAC7, 16'h0308, 16'hFE3C, 16'h00F3, 16'hFF8E, 16'h002A, 16'hFFF6,
    // 9/40
    16'h000A, 16'hFFEB, 16'h0015, 16'h0010, 16'hFF78, 16'h01BC, 16'hFAD9, 16'h25C2,
    16'h0CAF, 16'hFA64, 16'h0333, 16'hFE2A, 16'h00FA, 16'hFF8C, 16'h002B, 16'hFFF6,
    // 10/40
    16'h0008, 16'hFFF1, 16'h0007, 16'h002A, 16'hFF49, 16'h020B, 16'hFA50, 16'h250F,
    16'h0DFD, 16'hFA06, 16'h0359, 16'hFE1A, 16'h0100, 16'hFF8A, 16'h002B, 16'hFFF6,
    // 11/40
    16'h0006, 16'hFFF7, 16'hFFFA, 16'h0044, 16'hFF1D, 16'h0254, 16'hF9D6, 16'h244B,
    16'h0F4E, 16'hF9AD, 16'h037C, 16'hFE0D, 16'h0105, 16'hFF89, 16'h002C, 16'hFFF6,
    // 12/40
    16'h0005, 16'hFFFD, 16'hFFED, 16'h005C, 16'hFEF3, 16'h0298, 16'hF969, 16'h2378,
    16'h10A1, 16'hF95A, 16'h039B, 16'hFE01, 16'h0108, 16'hFF88, 16'h002B, 16'hFFF6,
    // 13/40
    16'h0003, 16'h0002, 16'hFFE1, 16'h0073, 16'hFECC, 16'h02D6, 16'hF90B, 16'h2295,
    16'h11F6, 16'hF90F, 16'h03B5, 16'hFDF9, 16'h010A, 16'hFF89, 16'h002B, 16'hFFF6,
    // 14/40
    16'h0001, 16'h0007, 16'hFFD6, 16'h0088, 16'hFEA8, 16'h030E, 16'hF8BB, 16'h21A4,
    16'h1349, 16'hF8CA, 16'h03CA, 16'hFDF4, 16'h010A, 16'hFF8A, 16'h002A, 16'hFFF6,
    // 15/40
    16'h0000, 16'h000C, 16'hFFCB, 16'h009C, 16'hFE87, 16'h033F, 16'hF879, 16'h20A5,
    16'h149C, 16'hF88E, 16'h03DB, 16'hFDF1, 16'h0108, 16'hFF8C, 16'h0029, 16'hFFF6,
    // 16/40
    16'hFFFE, 16'h0010, 16'hFFC1, 16'h00AF, 16'hFE69, 16'h036B, 16'hF844, 16'h1F99,
    16'h15EC, 16'hF85B, 16'h03E6, 16'hFDF1, 16'h0105, 16'hFF8E, 16'h0028, 16'hFFF7,
    // 17/40
    16'hFFFD, 16'h0014, 16'hFFB8, 16'h00BF, 16'hFE4F, 16'h0390, 16'hF81D, 16'h1E82,
    16'h1739, 16'hF831, 16'h03EB, 16'hFDF5, 16'h0100, 16'hFF92, 16'h0026, 16'hFFF7,
    // 18/40
    16'hFFFC, 16'h0018, 16'hFFB0, 16'h00CF, 16'hFE37, 16'h03AF, 16'hF802, 16'h1D61,
    16'h1882, 16'hF811, 16'h03EB, 16'hFDFB, 16'h00FA, 16'hFF96, 16'h0024, 16'hFFF8,
    // 19/40
    16'hFFFB, 16'h001C, 16'hFFA8, 16'h00DC, 16'hFE23, 16'h03C7, 16'hF7F4, 16'h1C35,
    16'h19C4, 16'hF7FC, 16'h03E5, 16'hFE05, 16'h00F2, 16'hFF9B, 16'h0022, 16'hFFF9,
    // 20/40
    16'hFFFA, 16'h001F, 16'hFFA1, 16'h00E8, 16'hFE13, 16'h03D9, 16'hF7F2, 16'h1B00,
    16'h1B00, 16'hF7F2, 16'h03D9, 16'hFE13, 16'h00E8, 16'hFFA1, 16'h001F, 16'hFFFA
    // to here
};

localparam [2:0] IDLE = 0, STEP = 1, LEFT = 2, RIGHT = 3, SUM = 4, OUT = 5;
reg  [2:0]  st = IDLE;
reg         side = 0;
reg  [6:0]  n = 0;                      // {tap, which of four rows}

wire [7:0]  row4  = place + {6'd0, n[1:0]};
wire [5:0]  row   = row4[7:2];
wire        back  = row > 6'd20;
wire [4:0]  row_k = back ? 5'(6'd40 - row) : row[4:0];
wire [3:0]  tap   = n[5:2];
wire [3:0]  tap_k = back ? ~tap : tap;

reg         v1 = 0, v2 = 0;
reg signed [15:0] c1 = 0, s1 = 0;
reg signed [31:0] m2 = 0;
reg signed [34:0] acc = 0;

wire [31:0] past_q = past[past_at + tap];
wire        past_mine = {1'b0, ~tap} < past_n;   // (tap 15 is the newest)

reg  [17:0] gain = 0;
reg signed [39:0] scaled = 0;
wire signed [21:0] acc_top = 22'(acc >>> 13);


always @(posedge clk) begin
    one <= 0;
    stilled <= still && st == IDLE;
    v1 <= 0;
    c1 <= SINC[{row_k, tap_k}];
    s1 <= !past_mine ? 16'd0 : side ? past_q[31:16] : past_q[15:0];
    v2 <= v1;
    m2 <= c1 * s1;
    if (v2) acc <= acc + 35'(m2);
    if (st == STEP) gain <= ({1'b0, volume} + {8'd0, volume[7]}) * level;    // (both sides' alike)
    scaled <= acc_top * $signed({1'b0, gain});

    if (filling && (held >= 2048 || eof)) filling <= 0;
    if (held == 0 && !eof) filling <= 1;

    case (st)
        IDLE: if (tick && !still) begin
            if (!on)                   begin if (level != 0) level <= level - 1'd1; end
            else if (!down)            begin if (!level[8] && !waiting) level <= level + 1'd1; end
            else if (level != 0) begin
                if (fade == 0) level <= level - 1'd1;
                else if (waiting) ;             // (a fade gone on with, not before it is heard)
                else if (fade_acc + 11'd2 >= fade_step) begin
                    level <= level - 1'd1;
                    fade_acc <= fade_acc + 11'd2 - fade_step;
                end
                else fade_acc <= fade_acc + 11'd2;
            end
            st <= STEP;
        end

        STEP: begin
            n <= 0;
            side <= 0;
            acc <= 0;
            if (level == 0 || waiting) begin   // held where it is, or not begun: zeros out
                music_l <= 0;
                music_r <= 0;
                st <= IDLE;
            end
            else begin
                place <= place_next >= 9'd160 ? 8'(place_next - 9'd160) : place_next[7:0];
                if (place_next < 9'd160) st <= SUM;
                else if (held != 0 && !filling) begin
                    rd <= 1;
                    rd_addr <= {taken[RING-1:0], 1'b0};
                    st <= LEFT;
                end
                else begin              // nothing there: silence goes in
                    if (over && !tail[4]) tail <= tail + 1'd1;
                    past[past_at] <= 0;
                    past_at <= past_at + 1'd1;
                    if (!past_n[4]) past_n <= past_n + 1'd1;
                    st <= SUM;
                end
            end
        end

        LEFT: if (rd_done) begin
            left <= rd_data;
            rd_addr[0] <= 1;
            st <= RIGHT;
        end

        RIGHT: if (rd_done) begin
            rd <= 0;
            past[past_at] <= {rd_data, left};
            past_at <= past_at + 1'd1;
            if (!past_n[4]) past_n <= past_n + 1'd1;
            taken <= taken + 1'd1;
            one <= 1;
            st <= SUM;
        end

        // 64 products, and four clocks for the last to be in `scaled`
        SUM: begin
            n <= n + 1'd1;
            v1 <= !n[6];
            if (n == 7'd69) st <= OUT;
        end

        OUT: begin
            if (side) music_r <= 16'((scaled + 40'sd524288) >>> 20);
            else      music_l <= 16'((scaled + 40'sd524288) >>> 20);
            n <= 0;
            acc <= 0;
            side <= 1;
            st <= side ? IDLE : SUM;
        end

        default: st <= IDLE;
    endcase

    if (fade_new) fade_acc <= 0;
    if (start) begin                    // (only while it is silent, so nothing is on its way)
        level <= start_level;
        taken <= 0;
        past_n <= 0;
        tail <= 0;
        place <= 0;
        filling <= 1;
    end
end

endmodule
