// MD+, the registers: the window a patched game opens in its ROM at 3F7F6 and the
// commands it writes there. After MiSTer's md_plus.sv (MegaDrive_MiSTer, 31 Mar 2026,
// John Sheppard, GPL-3.0). What it does here that it doesn't there:
//
//   - One strobe from system.sv's bus in place of the cartridge's own lines, and the
//     command goes out whole, with a toggle, to the player on the Pocket's clock
//     (mdplus_player.sv).
//   - The window isn't there when the game has no .cue (absent), so a patch that looks
//     for MD+ finds a plain cartridge and plays its own music.
//   - The status is 1 or 0 and nothing else, as games test the whole word for zero.
//   - A save state has whether the window is open, beside the music's own words.
//
//   3F7FA  CD54 opens the window, anything else shuts it; reads back CD54 while it is open
//   3F7FE  the command: its number in the high byte, its parameter in the low. Reads 0,
//          which is a command taken, as every one is at once
//   3F7FC  the status: 1 while a track plays
//   3F7F6  4241, and 3F7F8 5445: "BATE", the window's name
//   3F800  to 3FFFF, where a console's MD+ puts data: 0, as MiSTer has it

module md_plus
(
	input             clk,
	input             reset,

	input             sel,        // one clock: a 68000 access to the ROM's space
	input             rnw,
	input      [23:1] a,
	input      [15:0] d,

	input             absent,     // looked for, and this game has no .cue
	input             playing,

	output            hit,        // the window answers this read, with q
	output reg [15:0] q,

	// a save state's first word of these five (system.sv): in it, and written back
	output            ss_open,
	input             ss_we,
	input      [15:0] ss_d,

	output reg        asked = 0,  // the window was opened once, by a game or a patch
	input             loading,
	output reg [15:0] cmd = 0,
	output reg        cmd_new = 0 // turns over with each command
);

localparam [23:1] A_ID0     = 23'h1FBFB,
                  A_ID1     = 23'h1FBFC,
                  A_CONTROL = 23'h1FBFD,
                  A_RESULT  = 23'h1FBFE,
                  A_COMMAND = 23'h1FBFF;

reg open = 0;
assign ss_open = open;

assign hit = open & rnw & a[23:12] == A_ID0[23:12] & a[11:1] >= A_ID0[11:1];

always @* begin
	case (a)
		A_ID0:     q = 16'h4241;
		A_ID1:     q = 16'h5445;
		A_CONTROL: q = 16'hCD54;
		A_RESULT:  q = {15'd0, playing};
		default:   q = 16'h0000;
	endcase
end

always @(posedge clk) begin
	if (sel & ~rnw) begin
		if (a == A_CONTROL) begin
			open <= d == 16'hCD54;
			if (d == 16'hCD54) asked <= 1;
		end
		if (a == A_COMMAND && open) begin
			cmd <= d;
			cmd_new <= ~cmd_new;
		end
	end
	if (ss_we & ss_d[15]) begin
		open <= ss_d[14];
		if (ss_d[14] | ss_d[13]) asked <= 1;    // (a game the ROM doesn't tell: its .cue is looked for)
	end
	if (reset | absent) open <= 0;
	if (loading) asked <= 0;
end

endmodule
