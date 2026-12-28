// MD+ in core_top.sv: the Pocket with a .cue and .wav files beside the game (sim/mdplus/
// pocket.svh), and what comes of it.
`include "../mdplus/pocket.svh"

// Whatever a session does, the Pocket is asked for a file only by a game with MD+
int file_asks = 0;
always @(posedge clk_74a)
    if (bridge_rd && bridge_addr == 32'hF8001000 && ic.icb.target_0[31:16] == 16'h636D && ic.icb.target_0[15:0] != 16'h0140) file_asks++;
wire asking = ic.icb.target_0[31:16] == 16'h636D && ic.icb.target_0[15:0] != 16'h0140;
int  asked_alone = 0;
always @(posedge asking) asked_alone++;

`ifndef CONSOLE
// a ROM with the window's address in it, and what the console is held for
task automatic make_mdplus_rom(input bit window, input int size = 'h1000);
    make_rom("T-TEST00", "U", size);
    rom['h800] = 8'h33; rom['h801] = 8'hFC; rom['h802] = 8'hCD; rom['h803] = 8'h54;     // move.w #$CD54,$3F7FA
    rom['h804] = 8'h00; rom['h805] = 8'h03; rom['h806] = 8'hF7; rom['h807] = window ? 8'hFA : 8'hF0;
endtask
task automatic serve(input int n);
    bit did;
    repeat (n) begin pocket_look(did); tick(100); end
endtask
task automatic test_mdplus();
    ok(asked_alone == 0, "no game without MD+ has had the Pocket asked for a file");
    ok(!ic.mdp_rom, "nor been taken for one");
    make_mdplus_rom(0); start_game();
    ok(!ic.mdp_rom && s.reset_n && asked_alone == 0, "an address beside the window's is nothing");
    card = "."; game_name = "nothing beside it.md";
    make_mdplus_rom(1); start_game();
    ok(ic.mdp_rom, "a patched game is known by the window's address");
    ok(!s.reset_n, "and held while its .cue is looked for");
    serve(12);
    ok(asked_for[16'h190] == 1 && asked_for[16'h192] == 1, "its name asked for, and its .cue");
    ok(s.reset_n && ic.mdp_absent, "it isn't there: let go, a plain cartridge");
    // the same with a Pocket that never answers: held no longer than 1.8 s
    make_mdplus_rom(1, 'h1800); start_game();
    ok(!s.reset_n, "held again");
    ic.mdplus_player.hold_t = 28'h7FFFFF0;
    tick(100);
    ok(s.reset_n && !ic.mdp_absent, "let go with no answer, and its window there in case");
    // a wake from Sleep: the state's file comes straight after Reset Exit, while the .cue is looked for
    serve(12);
    make_mdplus_rom(1); start_game();
    ok(!s.reset_n, "a wake: held");
    test_state(32'h00034000);
    ok(s.reset_n, "a wake: the state goes in and the console runs, held or not");
    begin
        automatic int fell = 0;
        fork
            serve(12);
            repeat (200000) begin @(negedge clk_74a); if (!s.reset_n) fell++; end
        join
        ok(fell == 0, "and is not reset when the looking is over");
        ok(ic.mdp_absent, "which it is");
    end
    // and the next game, a plain one
    make_rom("T-TEST00", "U", 'h1000);
    asked_alone = 0;
    start_game();
    ok(s.reset_n && !ic.mdp_rom && asked_alone == 0, "the next game is a plain one");
endtask
`else
// tools/mdplusrom.py's ROM on the real console: the words it read, and its music written down
// as sim/mdplus/mdplus.py reads it
int     music_fd = 0;
longint music_n = 0;
always @(posedge clk_74a) if (ic.music_tick && music_fd != 0) begin $fdisplay(music_fd, "%0d %0d", ic.music_l, ic.music_r); music_n++; end
always @(ic.mdp_cmd_new) if (music_fd != 0) begin $fdisplay(music_fd, "# cmd %h", ic.mdp_cmd); $display("sample %0d: %h", music_n, ic.mdp_cmd); end
function automatic logic [15:0] ram68(input int i);
    ram68 = {ic.system.ram68k_u.ram.mem[i], ic.system.ram68k_l.ram.mem[i]};
endfunction
task automatic mdplus_run(input string out);
    bit did;
    int ms = 0;
    longint next = 0;
    automatic logic [15:0] want [0:21] = '{16'h005A, 16'h303C, 16'hBEEF, 16'h1111, 16'h3333, 16'hCD54, 16'h4241, 16'h5445, 16'h0, 16'h0AAA, 16'h0BBB, 16'h1111,
                                           16'h1, 16'h1, 16'h1, 16'h0, 16'h1, 16'h0, 16'h1, 16'h1, 16'h1, 16'h0};
    music_fd = $fopen(out, "w");
    while (ram68(15'h07FF) != 16'hA55A && music_n < 48000) begin
        pocket_look(did);
        tick(300);
        if (music_n >= next) begin $display("%0d of 700 ms", music_n / 48); next += 4800; end
    end
    $fdisplay(music_fd, "# over");
    $fclose(music_fd);
    music_fd = 0;
    ok(ram68(15'h07FF) == 16'hA55A, "the ROM comes to its end");
    for (int i = 0; i < 22; i++) ok(ram68(15'h0800 + i) == want[i], $sformatf("word %0d the ROM read: %h, wanted %h", i, ram68(15'h0800 + i), want[i]));
endtask
`endif
