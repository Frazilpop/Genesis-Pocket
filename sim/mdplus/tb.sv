// MD+'s player on its own (tools/mdplus-test.sh): mdplus_player.sv with the real mailbox,
// the real registers and the real sound output, a Pocket with files on one side and the
// 68000's bus on the other. What it plays is written down, a line for each of the Pocket's
// 48,000 samples a second, with a line for each thing done, and mdplus.py holds it against
// the .wav files.
`timescale 1ps/1ps
module tb;
    reg clk_74a = 0, clk_sys = 0;
    initial begin #1; forever #6734 clk_74a = ~clk_74a; end
    initial forever #9312 clk_sys = ~clk_sys;

    int checks = 0, failed = 0;
    task automatic ok(input bit cond, input string what);
        checks++;
        if (!cond) begin failed++; if (failed < 40) $display("FAILED at %0d us: %s", $time / 1000000, what); end
    endtask

    // ---- the bridge ----
    reg  [31:0] bridge_addr = 0, bridge_wr_data = 0;
    reg         bridge_rd = 0, bridge_wr = 0;
    wire [31:0] cmd_q, mdp_q;
    wire [31:0] bridge_rd_data = bridge_addr[31:28] == 4'h2 ? mdp_q : cmd_q;
    task automatic tick(input int n); repeat (n) @(negedge clk_74a); endtask
    task automatic bwr(input [31:0] a, input [31:0] d, input int gap = 8);
        @(negedge clk_74a); bridge_addr = a; bridge_wr_data = d; bridge_wr = 1;
        @(negedge clk_74a); bridge_wr = 0;
        tick(gap);
    endtask
    task automatic brd(input [31:0] a, output [31:0] d, input int gap = 8);
        @(negedge clk_74a); bridge_addr = a; bridge_rd = 1;
        @(negedge clk_74a); bridge_rd = 0;
        tick(gap);
        d = bridge_rd_data;
    endtask
    `include "pocket.svh"

    // ---- the core's parts ----
    reg         locked = 0, loading = 0, ready = 0, marked = 0, console_reset = 1;
    reg         state_moving = 0;
    wire        target_req, target_done, slot_update;
    wire [15:0] target_cmd, target_id, slot_update_id;
    wire [31:0] target_p1, target_p2, target_p3, slot_update_size;
    wire  [2:0] target_err;
    core_bridge_cmd icb (
        .clk(clk_74a), .bridge_endian_little(1'b0), .bridge_addr(bridge_addr), .bridge_rd(bridge_rd), .bridge_rd_data(cmd_q),
        .bridge_wr(bridge_wr), .bridge_wr_data(bridge_wr_data),
        .status_boot_done(locked), .status_setup_done(locked), .status_running(1'b1),
        .target_req(target_req), .target_cmd(target_cmd), .target_id(target_id), .target_p1(target_p1), .target_p2(target_p2),
        .target_p3(target_p3), .target_wait(state_moving), .target_done(target_done), .target_err(target_err),
        .slot_update(slot_update), .slot_update_id(slot_update_id), .slot_update_size(slot_update_size),
        .datatable_addr(10'd0), .datatable_wren(1'b0), .datatable_data(0)
    );

    wire        asked, cmd_new, absent, playing, hold, hit;
    wire [15:0] cmd, reg_q;
    reg         sel = 0, rnw = 1;
    reg  [23:1] a68 = 0;
    reg  [15:0] d68 = 0;
    // a save state's words, as system.sv has them
    reg         still = 0, ss_new = 0, ss_we = 0;
    reg   [2:0] ss_at = 0;
    reg  [15:0] ss_d = 0;
    wire        stilled, ss_open;
    wire [15:0] ss_q;
    md_plus regs (.clk(clk_sys), .reset(console_reset), .sel(sel), .rnw(rnw), .a(a68), .d(d68), .absent(absent), .playing(playing),
                  .hit(hit), .q(reg_q), .ss_open(ss_open), .ss_we(ss_we && ss_at == 1), .ss_d(ss_d), .asked(asked), .loading(loading), .cmd(cmd), .cmd_new(cmd_new));

    wire        music_tick;
    wire signed [15:0] music_l, music_r;
    wire [21:16] cram_a;
    wire [15:0] cram_dq;
    wire        adv_n, ce0_n, ce1_n, oe_n, we_n, ub_n, lb_n;
    parameter RING = 15;
    mdplus_player #(.RING(RING)) ic (
        .clk_74a(clk_74a), .loading(loading), .ready(ready),
        .bridge_wr(bridge_wr), .bridge_rd(bridge_rd), .bridge_addr(bridge_addr), .bridge_wr_data(bridge_wr_data), .bridge_rd_data(mdp_q),
        .target_req(target_req), .target_cmd(target_cmd), .target_id(target_id), .target_p1(target_p1), .target_p2(target_p2),
        .target_p3(target_p3), .target_done(target_done), .target_err(target_err),
        .slot_update(slot_update), .slot_update_id(slot_update_id), .slot_update_size(slot_update_size),
        .clk_sys(clk_sys), .marked(marked), .asked(asked), .console_reset(console_reset), .cmd(cmd), .cmd_new(cmd_new),
        .absent(absent), .playing(playing), .hold(hold),
        .state_moving(state_moving), .still(still), .stilled(stilled), .ss_at(ss_at), .ss_q(ss_q), .ss_d(ss_d), .ss_new(ss_new),
        .tick(music_tick), .music_l(music_l), .music_r(music_r),
        .cram_a(cram_a), .cram_dq(cram_dq), .cram_wait(1'b0), .cram_adv_n(adv_n), .cram_ce0_n(ce0_n), .cram_ce1_n(ce1_n),
        .cram_oe_n(oe_n), .cram_we_n(we_n), .cram_ub_n(ub_n), .cram_lb_n(lb_n)
    );
    psram_chip chip (.a(cram_a), .dq(cram_dq), .adv_n(adv_n), .ce0_n(ce0_n), .oe_n(oe_n), .we_n(we_n), .ub_n(ub_n), .lb_n(lb_n));

    reg [15:0] console_l = 0, console_r = 0;
    wire       mclk, lrck, dac;
    sound_i2s #(.CHANNEL_WIDTH(16), .SIGNED_INPUT(1)) i2s (
        .clk_74a(clk_74a), .clk_audio(clk_sys), .audio_l(console_l), .audio_r(console_r),
        .music_l(music_l), .music_r(music_r), .tick(music_tick),
        .audio_mclk(mclk), .audio_lrck(lrck), .audio_dac(dac)
    );

    // ---- what is heard, off the pins: the bits on MCLK / 4, a sample when the left's begin ----
    int     out_fd = 0;
    longint heard = 0;
    shortint heard_l, heard_r;
    reg [31:0] bits = 0;
    reg     sclk_was = 0, lr_was = 0;
    int     bit_n = 0;
    always @(negedge clk_74a) begin
        if (!sclk_was && i2s.audgen_sclk) begin
            // (I2S: a side's first bit is the second after LRCK turns; 32 to a side, 16 used)
            if (lr_was != lrck) bit_n = 0; else bit_n = bit_n + 1;
            lr_was = lrck;
            if (bit_n >= 1 && bit_n <= 16) bits = {bits[30:0], dac};
            if (bit_n == 16 && !lrck) begin
                if (out_fd != 0) begin
                    heard_l = bits[15:0]; heard_r = bits[31:16];
                    $fdisplay(out_fd, "%0d %0d", heard_l, heard_r);
                end
                heard = heard + 1;
            end
        end
        sclk_was = i2s.audgen_sclk;
    end
    task automatic mark(input string what);
        $fdisplay(out_fd, "# %s", what);
        $display("%0d us, sample %0d: %s", $time / 1000000, heard, what);
    endtask

    // ---- the 68000 ----
    task automatic wr68(input [23:0] a, input [15:0] d);
        @(negedge clk_sys); a68 = a[23:1]; d68 = d; rnw = 0; sel = 1;
        @(negedge clk_sys); sel = 0;
        repeat (60) @(negedge clk_sys);
    endtask
    task automatic rd68(input [23:0] a, output bit there, output [15:0] d);
        @(negedge clk_sys); a68 = a[23:1]; rnw = 1; sel = 1;
        #1000 there = hit; d = reg_q;
        @(negedge clk_sys); sel = 0;
        repeat (60) @(negedge clk_sys);
    endtask
    task automatic command(input [15:0] c);
        wr68(24'h03F7FA, 16'hCD54);
        wr68(24'h03F7FE, c);
        wr68(24'h03F7FA, 16'h0000);
        mark($sformatf("cmd %h", c));
    endtask
    task automatic status(input bit want, input string when_);
        bit there; logic [15:0] d;
        wr68(24'h03F7FA, 16'hCD54);
        rd68(24'h03F7FC, there, d);
        ok(there && d == {15'd0, want}, $sformatf("the status %s: %h, wanted %0d", when_, d, want));
        rd68(24'h03F7FE, there, d);
        ok(there && d == 0, "the command reads back taken");
        wr68(24'h03F7FA, 16'h0000);
    endtask

    // ---- save states: the Pocket answers nothing from its asking to the game going on ----
    logic [15:0] words [1:5];
    int  asks = 0;
    always @(posedge clk_74a) if (target_req) begin asks++; ok(!state_moving, "nothing is asked for while a state is on its way"); end
    task automatic state_words();
        for (int i = 1; i <= 5; i++) begin
            @(negedge clk_sys); ss_at = 3'(i);
            repeat (20) @(negedge clk_sys);
            words[i] = i == 1 ? {1'b1, ss_open, ss_q[13:0]} : ss_q;
        end
    endtask
    task automatic state_out(output logic [15:0] w [1:5], input int len = 30);
        pocket_on = 0;
        state_moving = 1;
        ms(1);
        @(negedge clk_sys); still = 1;
        for (int i = 0; i < 4000 && !stilled; i++) @(negedge clk_sys);
        ok(stilled, "the music is held");
        state_words(); w = words;
        mark($sformatf("state %h %h %h %h %h", w[1], w[2], w[3], w[4], w[5]));
        ms(len);
        state_words();
        ok(w == words, "and nothing of it moves");
        @(negedge clk_sys); still = 0;
        mark("go");
        tick(100);
        state_moving = 0;
        pocket_on = 1;
    endtask
    task automatic state_in(input logic [15:0] w [1:5], input int len = 20);
        pocket_on = 0;
        state_moving = 1;
        mark($sformatf("load %h %h %h %h %h", w[1], w[2], w[3], w[4], w[5]));
        for (int i = 1; i <= 5; i++) begin
            @(negedge clk_sys); ss_at = 3'(i); ss_d = w[i]; ss_we = 1; ss_new = ~ss_new;
            @(negedge clk_sys); ss_we = 0;
            repeat (22) @(negedge clk_sys);
        end
        ms(len);
        // read back before the game goes on: the same
        if (w[1][15]) begin
            still = 1;
            for (int i = 0; i < 4000 && !stilled; i++) @(negedge clk_sys);
            state_words();
            ok(words == w || !w[1][13], $sformatf("read back at once: %h %h %h %h %h", words[1], words[2], words[3], words[4], words[5]));
            still = 0;
        end
        state_moving = 0;
        pocket_on = 1;
    endtask

    // the Pocket answers all the time, but for when the bench has the bridge
    bit pocket_on = 0, pocket_idle = 1;
    initial forever begin
        bit did;
        if (pocket_on) begin pocket_idle = 0; pocket_look(did); pocket_idle = 1; tick(did ? 200 : 400); end
        else tick(20);
    end
    task automatic pocket(input bit x); pocket_on = x; if (!x) begin wait (pocket_idle); end endtask

    task automatic ms(input int n); longint to = heard + n * 48; while (heard < to) tick(500); endtask
    // to so many samples after the music's first
    longint began = 0;
    always @(posedge clk_74a) if (ic.start) began = heard;
    task automatic playing_ends(input int most_ms);
        longint to = heard + most_ms * 48;
        while (playing && heard < to) tick(500);
        ok(!playing, "the track comes to its end");
        mark("ended");
    endtask

    task automatic new_game(input string name, input bit is_marked, input int most = 2000000);
        longint t;
        pocket(0);
        @(negedge clk_74a); loading = 1; ready = 0; console_reset = 1;
        tick(2000);
        marked = is_marked; game_name = name;
        tick(2000);
        loading = 0;
        tick(500);
        ok(hold == is_marked, $sformatf("%s: the console held for a patched game and no other", name));
        ready = 1;
        pocket(1);
        t = 0;
        while (hold && t < most) begin tick(100); t += 100; end
        ok(!hold, $sformatf("%s: let go after %0d us", name, t / 74));
        console_reset = 0;
        mark({"game ", name});
        tick(300);
    endtask

    int n0, n1;
    bit there; logic [15:0] d;
    `include "session.svh"

    initial begin
        string s;
        void'($value$plusargs("card=%s", card));
        if ($value$plusargs("out=%s", s)) out_fd = $fopen(s, "w");
        // (registers start at 0 as Quartus has them, the small memories with anything in them)
        for (int i = 0; i < 16; i++) ic.audio.past[i] = $random;
        for (int i = 0; i < 64; i++) {ic.path0[i], ic.path1[i], ic.path2[i], ic.path3[i]} = $random;
        tick(1000);
        locked = 1;
        if (!$value$plusargs("part=%s", s)) s = "commands";
        session(s);
        $fclose(out_fd);
        $display("%s: %0d checks, %0d failed", s, checks, failed);
        if (failed != 0) $fatal(1, "failed");
        $finish;
    end
endmodule
