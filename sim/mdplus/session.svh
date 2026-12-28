// The session: every command, every kind of .cue line and .wav, and what goes wrong.
// The marks' names are what mdplus.py looks for.
// In parts that can run at once: games, commands, files, worst, long (and longest, the
// same with the ring at its real size).
localparam string PATCHED = "Folder/My Game (v1.2) [MD+].md";
task automatic session(input string part);
    console_reset = 1;
    if (part == "games") begin
    // ---- games with nothing beside them ----
    new_game("plain.md", 0);
    ms(2);
    ok(!asked_for.exists(16'h190), "a plain game: the Pocket is asked for nothing");
    rd68(24'h03F7FC, there, d); ok(!there, "a plain game: its ROM is there");
    wr68(24'h03F7FA, 16'hCD54);
    rd68(24'h03F7FA, there, d); ok(there && d == 16'hCD54, "the window opens while the .cue is looked for");
    ms(3);
    ok(asked_for.exists(16'h190) && asked_for[16'h192] == 1, "a game with no mark opens the window: its .cue is looked for");
    ok(absent, "and isn't there");
    rd68(24'h03F7FA, there, d); ok(!there, "so the window is shut");
    wr68(24'h03F7FA, 16'hCD54);
    rd68(24'h03F7FA, there, d); ok(!there, "and stays shut");
    ms(3);
    ok(asked_for[16'h192] == 1, "it is looked for once");

    new_game("patched, no cue.md", 1);
    ok(absent, "a patched game with no .cue: known before it runs");
    wr68(24'h03F7FA, 16'hCD54);
    rd68(24'h03F7FA, there, d); ok(!there, "a patched game with no .cue: a plain cartridge");

    // ---- one with ----
    new_game(PATCHED, 1);
    ok(!absent, "the .cue is found");
    rd68(24'h03F7FA, there, d); ok(!there, "the window is shut until it is opened");
    wr68(24'h03F7FA, 16'hCD54);
    rd68(24'h03F7F6, there, d); ok(there && d == 16'h4241, "BA");
    rd68(24'h03F7F8, there, d); ok(there && d == 16'h5445, "TE");
    rd68(24'h03F7FA, there, d); ok(there && d == 16'hCD54, "CD54");
    rd68(24'h03F7F4, there, d); ok(!there, "the word before the window is the ROM's");
    rd68(24'h040000, there, d); ok(!there, "the word after it is the ROM's");
    rd68(24'h13F7FA, there, d); ok(!there, "and the same place a megabyte on");
    rd68(24'h03FFFE, there, d); ok(there && d == 0, "the data's place reads 0");
    wr68(24'h03F7FA, 16'h1234);
    rd68(24'h03F7FA, there, d); ok(!there, "anything but CD54 shuts it");
    n0 = asked_for[16'h192];
    wr68(24'h03F7FE, 16'h1102); ms(3);
    ok(!playing && asked_for[16'h192] == n0, "a command with the window shut is nothing");
    status(0, "with nothing played");

    end
    else if (part != "slow") new_game(PATCHED, 1);

    if (part == "commands") begin
    command(16'h1102);
    status(1, "as soon as it is told to play");
    ms(100); status(1, "while it plays");
    playing_ends(400);
    status(0, "at the end of a track played once");
    ms(5);

    // loops from REM LOOP's place; a fade, on from there, a stop, on from there, louder and softer
    command(16'h1203); ms(700);
    status(1, "going round");
    command(16'h1308); ms(50); status(1, "as it fades");
    ms(80); status(0, "once it has faded");
    ms(20);
    command(16'h1400); status(1, "gone on");
    ms(60);
    command(16'h1300); status(0, "stopped at once");
    ms(20);
    command(16'h1400); ms(30);
    command(16'h1540); ms(30);
    command(16'h1500); ms(10);
    command(16'h15FF); ms(30);
    command(16'h1600); status(1, "after a command that only asks");
    command(16'h1903); ms(10); status(1, "after one that isn't done here");
    ms(5);
    end

    if (part == "files") begin
    // the game's loop, but the .cue says once; 48,000 a second already
    command(16'h1204);
    playing_ends(400);
    ms(5);
    // names and headers of other kinds
    command(16'h1111); playing_ends(200); ms(5);
    command(16'h1108); playing_ends(200); ms(5);
    // a whole file round, its end to its beginning with nothing between
    command(16'h1209); ms(200);
    // a file shorter than its header says goes round from where it stops
    command(16'h120A); ms(300);
    // what can't be played: a mono file, none, no such track
    command(16'h1205); ms(8); status(0, "of a mono file"); mark("nothing");  ms(5);
    command(16'h1106); ms(8); status(0, "of a file that isn't there"); mark("nothing"); ms(5);
    command(16'h1263); ms(8); status(0, "of a track that isn't there"); mark("nothing"); ms(5);
    end

    if (part == "one on another") begin
    // one on top of another, before the first is found: the last one plays
    command(16'h1102); command(16'h1203); command(16'h1108);
    playing_ends(200); ms(5);
    // told to stop before it has begun: it is ready, and waits
    command(16'h1102); command(16'h1300); status(0, "stopped before it began");
    ms(30); command(16'h1400);
    playing_ends(400); ms(5);

    // with the console's own sound, past full scale
    console_l = 16'h7800; console_r = 16'h8800;
    mark("console 30720 -30720"); ms(2);
    command(16'h1102); ms(60);
    console_l = 0; console_r = 0;
    mark("console 0 0"); ms(20);
    // Reset Core
    console_reset = 1; mark("reset"); ms(10);
    console_reset = 0;
    status(0, "after a reset"); ms(5);

    end

    // ---- the Pocket at its worst ----
    if (part == "lost") begin
    pocket_tells_size = 0;
    new_game(PATCHED, 1);
    command(16'h1108); playing_ends(200); ms(5);
    pocket_tells_size = 1;
    pocket_lose = 2;                    // a command it never sees, twice over
    fork
        begin command(16'h1102); playing_ends(400); end
        begin
            repeat (2) begin
                n0 = pocket_lose;
                wait (pocket_lose != n0 && icb.target_0[31:16] == 16'h636D);
                ms(1);
                icb.target_time = 28'h3FFF000;
                wait (icb.target_0 == 0); wait (icb.target_0 != 0);
            end
        end
    join
    ms(5);
    pocket_stall = 1;                   // a command it does and never says so
    fork
        begin command(16'h1108); playing_ends(200); end
        begin wait (pocket_stall == 0); ms(1); icb.target_time = 28'hBFFF000; end
    join
    ms(5);
    // readings that fail and are asked for again; a .cue that can't be read, with the last track's look still there
    pocket_fail_in = 3; pocket_fail = 3;
    command(16'h1102); playing_ends(400); ok(pocket_fail == 0, "three readings failed"); ms(5);
    pocket_fail_in = 1; pocket_fail = 1;
    command(16'h1103); ms(8); status(0, "with its .cue unreadable"); mark("nothing"); ms(5);
    // the path asked for, and another command's late answer taken for it
    pocket_nopath = 1;
    new_game(PATCHED, 1);
    ok(pocket_nopath == 0 && !absent, "no path in the answer: it is asked for again");

    end

    // a long one: the ring goes round more than once, the Pocket away for a third of what it
    // holds. (0.74 s in this bench's, 5.9 in the core's)
    if (part == "long" || part == "longest") begin
    automatic int k = part == "long" ? 1 : 8;
    command(16'h1107); ms(150 * k);
    pocket(0); mark("away"); ms(250 * k); mark("back"); pocket(1);
    ms(500 * k);
    command(16'h1300); ms(8);
    end

    if (part == "slow") begin
    new_game(PATCHED, 1);
    // slower than the music: it stops and goes on, and loses nothing
    n1 = pocket_gap; pocket_gap = 2400;
    command(16'h1102);
    playing_ends(1500);
    mark("slow");
    pocket_gap = n1;

    end

    // ---- save states: made as a track goes round, fades, waits, is being looked for, and with none ----
    if (part == "memory") begin
    automatic logic [15:0] s1 [1:5], s2 [1:5], s3 [1:5], s4 [1:5];
    command(16'h15C0);
    command(16'h1203); ms(400);
    state_out(s1); status(1, "after a state is made"); ms(40);
    command(16'h1308); ms(50);
    state_out(s2, 3); status(1, "still fading"); ms(90);
    status(0, "faded"); state_out(s3); ms(5);
    command(16'h1108); state_out(s4);
    playing_ends(300); ms(3);

    // the track gone round, over another's sound
    command(16'h1107); ms(60);
    state_in(s1); status(1, "of a state's track"); ms(400);
    // in the fade, to its end, and on from there
    state_in(s2); status(1, "of a state in a fade"); ms(130); status(0, "of its end");
    command(16'h1400); ms(40);
    // waiting: silent until it is told
    state_in(s3); status(0, "of a state that waits"); ms(30); command(16'h1400); ms(40);
    // asked for and not yet begun: from its beginning, once
    state_in(s4); playing_ends(300); ms(3);
    end

    if (part == "memory again") begin
    automatic logic [15:0] s1 [1:5], s2 [1:5], s4 [1:5], s5 [1:5], old [1:5];
    command(16'h15C0);
    wr68(24'h03F7FA, 16'hCD54);
    state_out(s5, 3); ms(3);
    wr68(24'h03F7FA, 16'h0000);
    command(16'h1203); ms(40);
    state_out(s1, 3); ms(5);
    command(16'h1308); ms(50);
    state_out(s2, 3); ms(5);
    ok(!s1[1][14] && s5[1][14], "whether the window is open");
    // none: what plays is over, and the window is open
    command(16'h1107); ms(60);
    state_in(s5);
    rd68(24'h03F7FA, there, d); ok(there && d == 16'hCD54, "the window open again");
    status(0, "of a state with no track"); ms(20);
    // a state from before these words: what plays goes on
    old = '{default: 0};
    command(16'h1107); ms(60); state_in(old); ms(40);
    // one state on another, and a command before the first is found
    state_in(s2, 1); state_in(s1, 1); ms(60);
    state_in(s1, 1); command(16'h1102); ms(60);
    // on a track's last sample when it was made: over
    s4[1] = {8'b10100100, 8'd0} | 16'h0100; s4[2] = 16'h02FF; s4[4] = 0; s4[5] = 16'd13230;
    state_in(s4); ms(10); status(0, "of a state at its track's end"); ms(5);
    // the longest a state takes: a command the Pocket had isn't given up
    command(16'h1107); pocket(0);
    wait (icb.tstate == 8); state_moving = 1; tick(10);
    icb.target_time = 28'h3FFFF00; n0 = asks; tick(2000);
    ok(icb.tstate == 8, "the Pocket is not asked again while it is busy with a state");
    state_moving = 0; icb.target_time = 0; pocket(1); ms(40);
    // Reset Core, and a game waking: the state comes in while its .cue is looked for
    pocket(0); console_reset = 1; tick(50); console_reset = 0;
    @(negedge clk_74a); loading = 1; ready = 0; console_reset = 1; tick(2000); loading = 0; tick(500); ready = 1; tick(500);
    console_reset = 0; mark("game wakes");
    ok(hold, "waking: held for the .cue");
    state_in(s1, 5); ms(200);
    ok(!hold && !absent, "and it is found"); status(1, "after waking");
    end

    if (part == "another") begin
    // another game while this one plays
    command(16'h1207); ms(30);
    new_game("plain.md", 0);
    ms(5); ok(!playing && !ic.act, "another game: the music is over");
    new_game(PATCHED, 1);
    command(16'h1108); playing_ends(200); ms(5);
    // a command put and not yet seen when the next game comes: its answer is the last game's
    command(16'h1207); ms(20); mark("away");
    pocket(0); wait (icb.tstate == 8);
    new_game(PATCHED, 1);
    ok(!absent, "a game that came over a command: its .cue is found");
    new_game("noext", 1);
    ok(!absent, "a ROM with no extension");
    command(16'h1101); playing_ends(200); ms(2);
    end
    mark("over");
endtask
