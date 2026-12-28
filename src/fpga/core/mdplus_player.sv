// MD+, the player: a patched game's CD music from a .cue and its .wav files beside the
// ROM, read from the card as it plays. The commands come from md_plus.sv in the console,
// the sound goes to sound_i2s.sv.
//
// The Pocket keeps the files; the core asks it for them with Analogue's target commands
// (core_bridge_cmd.v), one at a time, and the Pocket writes what was asked for on the
// bridge:
//
//   1. The path of the ROM in slot 0 (0190). The .cue has the same name.
//   2. The .cue opened into a slot of its own (0192). If it isn't there the game is a
//      plain cartridge, and nothing more is asked for.
//   3. For each track the game plays: the .cue read (0180) for the track's file, where it
//      starts (INDEX 01) and where it loops (REM LOOP); the .wav opened into another slot,
//      its header walked for the sound, and then the sound 4 KB at a time into a ring of
//      1 MB, 5.9 seconds, in the PSRAM, for as long as the track goes on.
//
// The .cue is looked for as a game starts if its ROM has the window's address in it
// (`marked`), with the console held in reset for that moment, so that a patch which looks
// for MD+ first thing is told right. For any other game nothing is ever asked, unless it
// opens the window all the same (`asked`).
//
// Every word the Pocket writes says by its address what it is, so a command asked twice
// (core_bridge_cmd.v asks again if no answer comes) does no harm.
//
// A save state has five words of this: what was asked for, the sample of the file the music
// is at, and how loud it is. It is held on that sample while the state is made. One that is
// loaded starts the track from there as any track is started, once the state is in: the Pocket
// answers no command while it is busy with a state, so none is begun then (`state_moving`).
//
//   1  13 a track is on, 12 paused or on the way there, 11 round and round, 10 word 4 and 5
//      are good (it had begun), 8-0 how loud. (15 and 14 are system.sv's: these words are
//      there, and the window is open)
//   2  the track, the volume     3  the fade     4, 5  the sample, high and low
//
//   0x20000000  the path: 256 bytes and two words, read back for 0192
//   0x21000000  the .cue's text
//   0x22000000  the .wav's header, 28 bytes at a time
//   0x23000000  the .wav's sound
module mdplus_player #(
    parameter RING = 18,                     // samples in the ring, as a power of two: 1 MB
    parameter [15:0] SLOT_GAME = 16'd0,
    parameter [15:0] SLOT_CUE = 16'd20,      // data.json's, the fourth and the fifth in it
    parameter [15:0] SLOT_TRACK = 16'd21,
    parameter [31:0] CUE_SIZE_AT = 32'hF800_201C   // the .cue's size in the slots' table
) (
    input  wire        clk_74a,
    input  wire        loading,         // a game coming in: everything starts over
    input  wire        ready,           // every slot is in and the Pocket has let the core go

    // the bridge
    input  wire        bridge_wr,
    input  wire        bridge_rd,
    input  wire [31:0] bridge_addr,
    input  wire [31:0] bridge_wr_data,
    output reg  [31:0] bridge_rd_data = 0,

    // core_bridge_cmd.v's target commands: the fields hold until `target_done`
    output reg         target_req = 0,
    output reg  [15:0] target_cmd = 0,
    output reg  [15:0] target_id = 0,
    output reg  [31:0] target_p1 = 0,
    output reg  [31:0] target_p2 = 0,
    output reg  [31:0] target_p3 = 0,
    input  wire        target_done,
    input  wire  [2:0] target_err,
    input  wire        slot_update,
    input  wire [15:0] slot_update_id,
    input  wire [31:0] slot_update_size,

    // the console, on its own clock
    input  wire        clk_sys,
    input  wire        marked,
    input  wire        asked,
    input  wire        console_reset,
    input  wire [15:0] cmd,
    input  wire        cmd_new,
    output wire        absent,
    output wire        playing,
    output reg         hold = 0,        // clk_74a: the console to wait in reset

    // save states, on the console's clock but for the first
    input  wire        state_moving,    // clk_74a: one on its way, out or in
    input  wire        still,
    output wire        stilled,
    input  wire  [2:0] ss_at,
    output reg  [15:0] ss_q,
    input  wire [15:0] ss_d,
    input  wire        ss_new,          // turns over with each word written; the word stays a while

    // the sound
    input  wire        tick,
    output wire signed [15:0] music_l,
    output wire signed [15:0] music_r,

    // the PSRAM, cram0
    output wire [21:16] cram_a,
    inout  wire [15:0] cram_dq,
    input  wire        cram_wait,
    output wire        cram_clk, cram_adv_n, cram_cre, cram_ce0_n, cram_ce1_n, cram_oe_n, cram_we_n, cram_ub_n, cram_lb_n
);

///////////////////////////////////////////////////////////////////////////////
// The console's commands
///////////////////////////////////////////////////////////////////////////////

wire marked_s, asked_s, reset_s, cmd_new_s, still_s, ss_new_s;
synch_3 #(.WIDTH(6)) in_s ({marked, asked, console_reset, cmd_new, still, ss_new}, {marked_s, asked_s, reset_s, cmd_new_s, still_s, ss_new_s}, clk_74a);

reg        cmd_was = 0;
wire       cmd_go = cmd_new_s != cmd_was;    // (cmd holds still long before and after its toggle)

reg        act = 0;             // a track is wanted, being looked for, or playing
reg        want = 0;            // a play command the files' side has yet to take
reg  [7:0] want_track = 0;
reg        want_loop = 0;
reg        down = 0;            // paused, or fading to it
reg  [7:0] fade = 0;
reg        fade_new = 0;
reg  [7:0] volume = 8'hFF;

// where it is, for a save state
reg        ss_was = 0;
wire       ss_go = ss_new_s != ss_was;
reg        ss_ok = 0, ss_act = 0;   // (a state being loaded) it has these words; a track is on in it
reg        placed = 0;          // play_at is the track's
reg        resume = 0;          // it is to start from there, this loud
reg  [8:0] resume_level = 0;
reg [29:0] play_at = 0;         // the sample of the file next heard
reg  [8:0] start_level = 0;
wire [8:0] level;
wire       one, starting, still_now;

wire       silent, ended;
wire       paused = down && (fade == 0 || (resume ? resume_level == 0 : silent));

reg        no_cue = 0;
reg        track_over = 0;      // one clock: played to its end, or its files are no good
wire       want_taken;          // one clock, and a command on that same one is the next

always @(posedge clk_74a) begin
    cmd_was <= cmd_new_s;
    fade_new <= 0;
    if (want_taken) want <= 0;
    if (track_over && !want) act <= 0;

    if (one && on) play_at <= looping && play_at + 1'd1 == samples ? loop_at : play_at + 1'd1;
    if (starting) begin
        play_at <= at;
        placed <= 1;
        resume <= 0;
        // (what is gone on with comes up in 5 ms, but in the middle of a fade)
        start_level <= down ? (resume ? resume_level : 9'd0) : resume ? 9'd0 : 9'd256;
    end

    ss_was <= ss_new_s;
    if (ss_go && ss_at == 3'd1) ss_ok <= ss_d[15];
    if (ss_go && ss_at == 3'd1 && ss_d[15]) begin       // what plays is hushed at once
        act <= 0;
        want <= 0;
        resume <= 0;
        {ss_act, down, want_loop, placed} <= ss_d[13:10];
        resume_level <= ss_d[8:0];
    end
    if (ss_go && ss_ok)
        case (ss_at)
            3'd2: {want_track, volume} <= ss_d;
            3'd3: begin fade <= ss_d[15:8]; fade_new <= 1; end
            3'd4: play_at[29:16] <= ss_d[13:0];
            3'd5: begin
                play_at[15:0] <= ss_d;
                act <= ss_act;
                want <= ss_act;
                resume <= ss_act && placed;
            end
            default: ;
        endcase

    if (cmd_go)
        case (cmd[15:8])
            8'h11, 8'h12: begin                         // play once, or for ever
                act <= 1;
                want <= 1;
                want_track <= cmd[7:0];
                want_loop <= cmd[9];
                down <= 0;
                placed <= 0;
                resume <= 0;
            end
            8'h13: if (!paused) begin                   // stop, or fade and stop
                down <= 1;
                fade <= cmd[7:0];
                fade_new <= 1;
            end
            8'h14: if (paused) down <= 0;               // go on from there
            8'h15: volume <= cmd[7:0];
            default: ;                                  // 16 asks for the status, which is always there; data isn't done
        endcase

    if (loading | reset_s | no_cue) begin
        act <= 0;
        want <= 0;
        down <= 0;
        volume <= 8'hFF;
    end
end

synch_3 #(.WIDTH(3)) out_s ({no_cue, act && !paused, still_now}, {absent, playing, stilled}, clk_sys);

// (all of it holds still from `stilled` on, long before it is read)
always @*
    case (ss_at)
        3'd1:    ss_q = {2'b00, act, down, want_loop, placed, 1'b0, resume ? resume_level : level};
        3'd2:    ss_q = {want_track, volume};
        3'd3:    ss_q = {fade, 8'd0};
        3'd4:    ss_q = {2'b00, play_at[29:16]};
        default: ss_q = play_at[15:0];
    endcase

///////////////////////////////////////////////////////////////////////////////
// The text the Pocket writes, a character a clock: a word is 88 clocks apart at least
///////////////////////////////////////////////////////////////////////////////

wire       in_window = bridge_addr[31:28] == 4'h2;
reg [31:0] text = 0;
reg  [2:0] text_n = 0;
reg        text_cue = 0;        // the .cue's, not a path's
reg  [8:0] text_at = 0;         // where in the path it is
reg        cue_last = 0;        // one clock: all of it has come
wire       text_v = text_n != 0;
wire [7:0] ch = text[31:24];

always @(posedge clk_74a) begin
    if (cue_last) begin                 // a last line that isn't ended is ended here
        text <= 0;
        text_n <= 3'd1;
        text_cue <= 1;
    end
    if (text_v) begin
        text <= text << 8;
        text_n <= text_n - 1'd1;
        text_at <= text_at + 1'd1;
    end
    if (bridge_wr && in_window && !bridge_addr[25]) begin
        text <= bridge_wr_data;
        text_n <= 3'd4;
        text_cue <= bridge_addr[24];
        text_at <= {bridge_addr[8:2], 2'b00};
    end
end

///////////////////////////////////////////////////////////////////////////////
// The path: what the Pocket gave for the ROM, then the .cue's, then each track's. It is
// as long as path_n says; past that the Pocket reads zeros, whatever is there
///////////////////////////////////////////////////////////////////////////////

// (a memory for each byte of a word: a character is put in with nothing read back, as what
// an MLAB gives of a word being written is anyone's guess)
(* ramstyle = "MLAB, no_rw_check" *) reg [7:0] path0 [0:63], path1 [0:63], path2 [0:63], path3 [0:63];
reg  [7:0] path_n = 0;
reg        path_we;
reg  [7:0] path_at, path_ch;
wire [5:0] path_a = path_we ? path_at[7:2] : bridge_addr[7:2];
wire [31:0] path_q = {path0[path_a], path1[path_a], path2[path_a], path3[path_a]};

always @(posedge clk_74a) begin
    if (path_we && path_at[1:0] == 0) path0[path_a] <= path_ch;
    if (path_we && path_at[1:0] == 1) path1[path_a] <= path_ch;
    if (path_we && path_at[1:0] == 2) path2[path_a] <= path_ch;
    if (path_we && path_at[1:0] == 3) path3[path_a] <= path_ch;
    if (bridge_rd)
        for (int i = 0; i < 4; i++)
            bridge_rd_data[31 - 8 * i -: 8] <= in_window && !bridge_addr[8] && {bridge_addr[7:2], 2'(i)} < path_n ? path_q[31 - 8 * i -: 8] : 8'd0;
end

reg        name_over = 0;       // past the ROM's path's end
reg  [7:0] folder_n = 0;        // up to and with the last '/'
reg  [7:0] stem_n = 0;          // up to the last '.' after it, or the end
reg        dotted = 0;
reg        ext_go = 0;          // ".cue" being put on
reg  [1:0] ext_n = 0;

///////////////////////////////////////////////////////////////////////////////
// The .cue, read once for each track that is played, for that track alone
//
//   FILE "name" WAVE          (or the name with no quotes)
//     TRACK nn AUDIO
//       REM LOOP [n]          plays for ever, whatever the game asked; from n 75ths of a second in
//       REM NOLOOP            plays once, whatever the game asked
//       INDEX 01 mm:ss:ff     where the track starts in its file
//
// in capitals or not, any other line passed over
///////////////////////////////////////////////////////////////////////////////

localparam [3:0] P_WORD = 0, P_REM = 1, P_NAME = 2, P_QUOTED = 3, P_BARE = 4, P_TRACK = 5, P_INDEX = 6, P_TIME = 7, P_LOOP = 8, P_REST = 9;
reg  [3:0] ps = P_WORD;
reg [19:0] word = 0;            // a word's last four letters, five bits each
reg  [2:0] word_n = 0;          // how many it has, 7 for one with anything but letters
reg [18:0] num = 0;             // the number being read
reg        num_any = 0;         // it has a digit
reg  [1:0] colons = 0;
reg [18:0] time_75 = 0;

reg        cue_found = 0;       // the track is there
reg        cue_done = 0;        // and what follows is another's
reg        cue_loop = 0, cue_once = 0;
reg [18:0] cue_loop_at = 0;     // 75ths of a second from the track's start
reg [18:0] cue_start = 0;

wire       c_end = ch == 8'h0A || ch == 8'h0D || ch == 8'h00;
wire       c_gap = ch == 8'h20 || ch == 8'h09;
wire       c_digit = ch[7:4] == 4'h3 && ch[3:0] < 4'd10;
wire [18:0] num_next = num * 19'd10 + {15'd0, ch[3:0]};
wire [18:0] time_next = time_75 * (colons == 2'd2 ? 7'd75 : 7'd60) + num;

wire is_file   = word_n == 3'd4 && word == {5'd6, 5'd9, 5'd12, 5'd5};
wire is_track  = word_n == 3'd5 && word == {5'd18, 5'd1, 5'd3, 5'd11};
wire is_index  = word_n == 3'd5 && word == {5'd14, 5'd4, 5'd5, 5'd24};
wire is_rem    = word_n == 3'd3 && word[14:0] == {5'd18, 5'd5, 5'd13};
wire is_loop   = word_n == 3'd4 && word == {5'd12, 5'd15, 5'd15, 5'd16};
wire is_noloop = word_n == 3'd6 && word == {5'd12, 5'd15, 5'd15, 5'd16};

wire cue_ch = text_v && text_cue && !cue_done;
wire name_ch = cue_ch && !c_end && ((ps == P_NAME && !c_gap && ch != 8'h22) || (ps == P_QUOTED && ch != 8'h22) || (ps == P_BARE && !c_gap));

always @* begin
    path_we = 0;
    path_at = path_n;
    path_ch = ch == 8'h5C ? 8'h2F : ch;                 // a name from Windows
    if (ext_go) begin
        path_we = 1;
        path_ch = ext_n == 0 ? "." : ext_n == 1 ? "c" : ext_n == 2 ? "u" : "e";
    end
    else if (text_v && !text_cue) begin
        path_we = !text_at[8];
        path_at = text_at[7:0];
        path_ch = ch;
    end
    else if (name_ch) begin
        path_we = path_n != 8'd255 || ps == P_NAME;
        if (ps == P_NAME) path_at = folder_n;           // (a name with no quotes begins)
    end
end

reg ext_start = 0;              // one clock, from the files' side

always @(posedge clk_74a) begin
    // the ROM's path, as it comes
    if (text_v && !text_cue && !text_at[8]) begin
        if (text_at == 0) begin folder_n <= 0; dotted <= 0; name_over <= ch == 0; stem_n <= 0; end
        else if (!name_over && ch == 0) name_over <= 1;
        if ((text_at == 0 || !name_over) && ch != 0) begin
            if (ch == "/") begin folder_n <= text_at[7:0] + 1'd1; dotted <= 0; end
            if (ch == ".") begin stem_n <= text_at[7:0]; dotted <= 1; end
            else if (!dotted || ch == "/") stem_n <= text_at[7:0] + 1'd1;
        end
    end

    if (loading) folder_n <= 0;

    if (ext_start) begin ext_go <= 1; ext_n <= 0; path_n <= stem_n > 8'd250 ? 8'd250 : stem_n; end
    if (ext_go) begin
        ext_n <= ext_n + 1'd1;
        path_n <= path_n + 1'd1;
        if (&ext_n) ext_go <= 0;
    end

    // the .cue
    if (cue_ch) begin
        case (ps)
            P_WORD, P_REM:
                if (c_gap || c_end) begin
                    word_n <= 0;
                    num <= 0;
                    num_any <= 0;
                    if (word_n != 0) begin
                        ps <= P_REST;
                        if (ps == P_REM) begin
                            if (cue_found && is_loop) begin cue_loop <= 1; cue_once <= 0; ps <= P_LOOP; end
                            if (cue_found && is_noloop) begin cue_once <= 1; cue_loop <= 0; end
                        end
                        else begin
                            if (is_file) begin
                                if (cue_found) cue_done <= 1;
                                ps <= P_NAME;
                            end
                            if (is_track) ps <= P_TRACK;
                            if (is_index) ps <= P_INDEX;
                            if (is_rem) ps <= P_REM;
                        end
                    end
                end
                else if (!ch[7]) begin                  // (a mark of UTF-8's is passed over)
                    word <= {word[14:0], ch[4:0]};
                    if (!ch[6]) word_n <= 3'd7;
                    else if (word_n != 3'd7) word_n <= word_n + 1'd1;
                end

            P_NAME: if (!c_gap) begin
                path_n <= folder_n + {7'd0, ch != 8'h22};
                ps <= ch == 8'h22 ? P_QUOTED : P_BARE;
            end
            P_QUOTED: if (ch == 8'h22) ps <= P_REST;
            P_BARE: if (c_gap) ps <= P_REST;

            P_TRACK, P_INDEX, P_LOOP:
                if (c_digit) begin num <= num_next; num_any <= 1; end
                else if (num_any || !c_gap) begin
                    ps <= P_REST;
                    num <= 0;
                    colons <= 0;
                    time_75 <= 0;
                    if (ps == P_TRACK) begin
                        if (cue_found) cue_done <= 1;
                        else cue_found <= num == {11'd0, want_track_q};
                    end
                    if (ps == P_INDEX && num == 19'd1) ps <= P_TIME;
                    if (ps == P_LOOP) cue_loop_at <= num;
                end

            P_TIME:
                if (c_digit) num <= num_next;
                else if (ch == 8'h3A || c_end || (c_gap && colons == 2'd2)) begin
                    num <= 0;
                    colons <= colons + 1'd1;
                    time_75 <= time_next;
                    if (colons == 2'd2 && cue_found) cue_start <= time_next;
                    if (colons == 2'd2) ps <= P_REST;
                end

            default: ;
        endcase
        if (name_ch && ps != P_NAME && path_n != 8'd255) path_n <= path_n + 1'd1;
        if (c_end) begin ps <= P_WORD; word_n <= 0; end
    end

    // a new track, and the .cue's first word: from the beginning, a second time too
    if (want_taken || (bridge_wr && in_window && bridge_addr[25:24] == 2'b01 && bridge_addr[23:2] == 0)) begin
        ps <= P_WORD;
        word_n <= 0;
        cue_found <= 0;
        cue_done <= 0;
        cue_loop <= 0;
        cue_once <= 0;
        cue_loop_at <= 0;
        cue_start <= 0;
    end
end

///////////////////////////////////////////////////////////////////////////////
// The .wav, half a word at a time, each known by its place from where the reading began.
// The Pocket is asked for whole words of the file, and what is wanted can begin halfway
// through one (`skew`)
///////////////////////////////////////////////////////////////////////////////

reg [31:0] half = 0;
reg  [1:0] half_n = 0;
reg [10:0] half_at = 0;
reg        half_pcm = 0;
reg        skew = 0;
wire [15:0] half_v = {half[23:16], half[31:24]};        // the file's low byte comes first
wire [10:0] half_i = half_at - {10'd0, skew};
wire        half_before = skew && half_at == 0;
wire        ram_wr = half_n != 0 && half_pcm && !half_before;
wire        ram_wr_done;

// the header, 28 bytes from the start of a chunk
reg [15:0] tag = 0;
reg        is_riff = 0, is_fmt = 0, is_data = 0;
reg [31:0] chunk_size = 0;
reg        fmt_ok = 0, fmt_48 = 0, fmt_bad = 0;

always @(posedge clk_74a) begin
    if (half_n != 0 && (!ram_wr || ram_wr_done)) begin
        half <= half << 16;
        half_n <= half_n - 1'd1;
        half_at <= half_at + 1'd1;
        if (!half_pcm && !half_before)
            case (half_i)
                0: begin tag <= half[31:16]; is_riff <= 0; is_fmt <= 0; is_data <= 0; end
                1: begin
                    is_riff <= {tag, half[31:16]} == "RIFF";
                    is_fmt  <= {tag, half[31:16]} == "fmt ";
                    is_data <= {tag, half[31:16]} == "data";
                end
                2: chunk_size[15:0] <= half_v;
                3: chunk_size[31:16] <= half_v;
                // 16-bit stereo, at the CD's rate or at the Pocket's own
                4:  if (is_fmt) fmt_bad <= half_v != 16'd1 && half_v != 16'hFFFE;
                5:  if (is_fmt && half_v != 16'd2) fmt_bad <= 1;
                6:  if (is_fmt) begin
                        fmt_48 <= half_v == 16'd48000;
                        if (half_v != 16'd48000 && half_v != 16'd44100) fmt_bad <= 1;
                    end
                7:  if (is_fmt && half_v != 0) fmt_bad <= 1;
                11: if (is_fmt) fmt_ok <= !fmt_bad && half_v == 16'd16;
                default: ;
            endcase
    end
    if (bridge_wr && in_window && bridge_addr[25]) begin
        half <= bridge_wr_data;
        half_n <= 2'd2;
        half_at <= {bridge_addr[11:2], 1'b0};
        half_pcm <= bridge_addr[24];
    end
    if (st == S_TRACK) fmt_ok <= 0;
end

///////////////////////////////////////////////////////////////////////////////
// The files, one command after another
///////////////////////////////////////////////////////////////////////////////

localparam [3:0] S_IDLE = 0, S_PATH = 1, S_CUE_NAME = 2, S_CUE_OPEN = 3, S_READY = 4, S_CUE = 5, S_TRACK = 6,
                 S_CHUNK = 7, S_WALK = 8, S_WHERE = 9, S_START = 10, S_FILL = 11, S_SOUND = 12, S_ASK = 13, S_WAIT = 14, S_SETTLE = 15;
reg  [3:0] st = S_IDLE;
reg  [3:0] st_then = S_IDLE;            // after the command, and the last of its words have gone where they go
reg  [2:0] err = 0;
reg        looked = 0;                  // for the .cue
reg        dropped = 0;                 // a game came in while a command was out: start over when it is back
reg  [7:0] want_track_q = 0;
reg        want_loop_q = 0;
reg [16:0] cue_size = 0;
reg  [4:0] settle = 0;
reg  [1:0] fails = 0;                   // readings gone wrong, one after another
reg  [5:0] chunks = 0;

reg [31:0] file_at = 0;                 // the chunk being looked at; the sound's first byte
reg [29:0] samples = 0;                 // in the file
reg [29:0] at = 0;                      // the next to be read
reg [29:0] loop_at = 0;
reg        looping = 0;
reg  [1:0] where = 0;
reg [18:0] where_75 = 0;
assign want_taken = st == S_READY && want;
assign starting = st == S_START && act && !want && silent;
wire [28:0] where_s = where_75 * (fmt_48 ? 10'd640 : 10'd588);
reg [28:0] where_q = 0;

reg        start = 0, on = 0, eof = 0;
reg [RING:0] written = 0;
wire [RING:0] held;
reg [16:0] gap = 0;                     // between two readings of sound, 1.8 ms, so the card is the Pocket's too
reg [27:0] hold_t = 0;

wire [29:0] left_n = samples - at;
wire [10:0] room_n = 11'd1024 - {10'd0, skew};
wire [10:0] take_n = left_n < {19'd0, room_n} ? left_n[10:0] : room_n;
reg  [10:0] took = 0;

task automatic ask(input [15:0] c, input [15:0] id, input [31:0] p1, input [31:0] p2, input [31:0] p3, input [3:0] then_st);
    target_cmd <= c;
    target_id <= id;
    target_p1 <= p1;
    target_p2 <= p2;
    target_p3 <= p3;
    st_then <= then_st;
    st <= S_ASK;
endtask

always @(posedge clk_74a) begin
    target_req <= 0;
    ext_start <= 0;
    start <= 0;
    track_over <= 0;
    if (gap != 0) gap <= gap - 1'd1;
    cue_last <= st == S_SETTLE && st_then == S_CUE && settle == 5'd16;

    if (!act) on <= 0;
    if (on && ended && !start) begin on <= 0; track_over <= 1; end

    // the .cue's size, from the table or from the Pocket's word of a slot opened
    if (bridge_wr && bridge_addr == CUE_SIZE_AT) cue_size <= bridge_wr_data[31:17] != 0 ? 17'd0 : bridge_wr_data[16:0];
    if (slot_update && slot_update_id == SLOT_CUE) cue_size <= slot_update_size[31:17] != 0 ? 17'd0 : slot_update_size[16:0];

    case (st)
        S_IDLE: if (dropped) dropped <= 0;
        else if (ready && !loading && !looked && (marked_s || asked_s))
            ask(16'h0190, SLOT_GAME, 32'h2000_0000, 0, 0, S_PATH);

        S_PATH:
            // (an answer with no path was another command's, come late: it is asked for again)
            if (err == 0 && folder_n == 0 && fails != 2'd3) begin fails <= fails + 1'd1; st <= S_IDLE; end
            else if (err != 0 || folder_n == 0) begin looked <= 1; no_cue <= 1; st <= S_IDLE; end
            else begin ext_start <= 1; st <= S_CUE_NAME; settle <= 5'd8; end
        S_CUE_NAME: begin
            settle <= settle - 1'd1;
            if (settle == 0) begin
                cue_size <= 0;
                ask(16'h0192, SLOT_CUE, 32'h2000_0000, 0, 0, S_CUE_OPEN);
            end
        end
        S_CUE_OPEN: begin
            looked <= 1;
            no_cue <= err > 3'd1;
            st <= err > 3'd1 ? S_IDLE : S_READY;
        end

        S_READY: if (want) begin
            want_track_q <= want_track;
            want_loop_q <= want_loop;
            on <= 0;
            fails <= 0;
            // (a size the Pocket hasn't given is all of it: 0180's own word for that)
            ask(16'h0180, SLOT_CUE, 0, 32'h2100_0000, cue_size != 0 ? {15'd0, cue_size} : 32'hFFFF_FFFF, S_CUE);
        end

        // (an error is no matter if the track was there before it)
        S_CUE:
            if (!cue_found) begin track_over <= 1; st <= S_READY; end
            else ask(16'h0192, SLOT_TRACK, 32'h2000_0000, 0, 0, S_TRACK);

        S_TRACK: begin
            file_at <= 0;
            chunks <= 0;
            if (err > 3'd1) begin track_over <= 1; st <= S_READY; end
            else st <= S_CHUNK;
        end

        // the file's chunks, up to its sound
        S_CHUNK: begin
            skew <= file_at[1];
            chunks <= chunks + 1'd1;
            ask(16'h0180, SLOT_TRACK, {file_at[31:2], 2'b00}, 32'h2200_0000, 32'd28, S_WALK);
        end
        S_WALK: begin
            samples <= chunk_size[31:2];
            where <= 0;
            where_75 <= cue_start;
            if (err != 0 || &chunks || (is_data && (!fmt_ok || chunk_size[31:2] == 0))) begin track_over <= 1; st <= S_READY; end
            else if (is_data) begin file_at <= file_at + 32'd8; st <= S_WHERE; end
            else begin
                file_at <= file_at + (is_riff ? 32'd12 : 32'd8 + chunk_size + {31'd0, chunk_size[0]});
                st <= S_CHUNK;
            end
        end

        // where it starts and where it loops, in samples
        S_WHERE: begin
            skew <= file_at[1];
            looping <= cue_loop || (want_loop_q && !cue_once);
            where <= where + 1'd1;
            where_q <= where_s;
            where_75 <= cue_start + cue_loop_at;
            if (where == 2'd1) at <= {1'b0, where_q} < samples ? {1'b0, where_q} : 30'd0;
            if (where == 2'd2) loop_at <= {1'b0, where_q} < samples ? {1'b0, where_q} : at;
            if (where == 2'd3) begin
                st <= S_START;
                if (resume && play_at < samples) at <= play_at;
                else if (resume && !looping) begin track_over <= 1; st <= S_READY; end     // it was on its last
            end
        end

        S_START: if (!act || want) st <= S_READY;
        else if (starting) begin
            start <= 1;
            on <= 1;
            eof <= 0;
            written <= 0;
            st <= S_FILL;
        end

        S_FILL:
            if (!act || want || eof) st <= S_READY;
            // to the sound's last byte and none past it, which can be the file's end: the Pocket
            // gives nothing of a reading that goes past that. (Room for one more than is asked
            // for, as the last word's second half can be a stray)
            else if (!start && held <= (1 << RING) - 2048 && (held < (1 << (RING - 3)) || gap == 0)) begin
                took <= take_n;
                ask(16'h0180, SLOT_TRACK, {file_at[31:2], 2'b00} + {at, 2'b00}, 32'h2300_0000, {19'd0, take_n, skew, 1'b0}, S_SOUND);
            end
        S_SOUND: begin
            gap <= 17'h1FFFF;
            st <= S_FILL;
            // asked for again, three times; then it is taken for the end, as when a file is
            // shorter than its header says
            if (err != 0) begin
                fails <= fails + 1'd1;
                if (fails == 2'd3) begin
                    if (looping && at > loop_at) begin at <= loop_at; samples <= at; end
                    else eof <= 1;
                end
            end
            else begin
                fails <= 0;
                written <= written + took;
                at <= at + {19'd0, took};
                if ({19'd0, took} == left_n) begin
                    if (looping) at <= loop_at;
                    else eof <= 1;
                end
            end
        end

        S_ASK: if (!state_moving) begin target_req <= 1; st <= S_WAIT; end
        S_WAIT: if (target_done) begin err <= target_err; settle <= 5'd31; st <= S_SETTLE; end
        S_SETTLE: begin
            settle <= settle - 1'd1;
            if (settle == 0 && half_n == 0) begin st <= dropped ? S_IDLE : st_then; dropped <= 0; end
        end
        default: st <= S_IDLE;
    endcase

    // the console waits for the first look, 1.8 s at the most
    if (looked || hold_t[27]) hold <= 0;
    else hold <= marked_s && (loading || ready || hold);
    if (ready && !looked && !hold_t[27]) hold_t <= hold_t + 1'd1;

    if (loading) begin
        looked <= 0;
        no_cue <= 0;
        hold_t <= 0;
        fails <= 0;
        on <= 0;
        if (st == S_ASK || st == S_WAIT || st == S_SETTLE) dropped <= 1;
        else st <= S_IDLE;
    end
end

///////////////////////////////////////////////////////////////////////////////
// The ring in the PSRAM: a word is one side of a sample
///////////////////////////////////////////////////////////////////////////////

wire        ram_rd, ram_rd_v, ram_busy;
wire [RING:0] ram_rd_at;
wire [15:0] ram_q;
reg         ram_go_wr = 0, ram_go_rd = 0, ram_reading = 0;
reg  [RING:0] ram_at = 0;
reg  [15:0] ram_d = 0;
wire        ram_free = !ram_busy && !ram_go_wr && !ram_go_rd && !ram_reading;
assign      ram_wr_done = ram_wr && ram_free;

always @(posedge clk_74a) begin
    ram_go_wr <= 0;
    ram_go_rd <= 0;
    if (ram_rd_v) ram_reading <= 0;
    if (ram_free) begin
        if (ram_wr) begin
            ram_go_wr <= 1;
            ram_at <= {written[RING-1:0], 1'b0} + half_i;
            ram_d <= half_v;
        end
        else if (ram_rd && !ram_rd_v) begin
            ram_go_rd <= 1;
            ram_reading <= 1;
            ram_at <= ram_rd_at;
        end
    end
end

psram #(.CLOCK_SPEED(74.25)) ring (
    .clk(clk_74a),
    .bank_sel(1'b0),
    .addr(22'(ram_at)),
    .write_en(ram_go_wr),
    .data_in(ram_d),
    .write_high_byte(1'b1),
    .write_low_byte(1'b1),
    .read_en(ram_go_rd),
    .read_avail(ram_rd_v),
    .data_out(ram_q),
    .busy(ram_busy),
    .cram_a(cram_a), .cram_dq(cram_dq), .cram_wait(cram_wait), .cram_clk(cram_clk), .cram_adv_n(cram_adv_n),
    .cram_cre(cram_cre), .cram_ce0_n(cram_ce0_n), .cram_ce1_n(cram_ce1_n), .cram_oe_n(cram_oe_n),
    .cram_we_n(cram_we_n), .cram_ub_n(cram_ub_n), .cram_lb_n(cram_lb_n)
);

mdplus_audio #(.RING(RING)) audio (
    .clk(clk_74a),
    .tick(tick),
    .start(start),
    .start_level(start_level),
    .still(still_s),
    .stilled(still_now),
    .on(on),
    .rate48(fmt_48),
    .written(written),
    .eof(eof),
    .volume(volume),
    .down(down),
    .fade(fade),
    .fade_new(fade_new),
    .silent(silent),
    .ended(ended),
    .held(held),
    .one(one),
    .level(level),
    .rd(ram_rd),
    .rd_addr(ram_rd_at),
    .rd_done(ram_rd_v),
    .rd_data(ram_q),
    .music_l(music_l),
    .music_r(music_r)
);

endmodule
