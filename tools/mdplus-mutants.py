#!/usr/bin/env python3
"""Is sim/mdplus's bench listening? Each of these small mistakes in MD+'s files has to fail it.

    python3 -I tools/mdplus-mutants.py [word]     after tools/mdplus-test.sh, whose card it plays from;
                                                  a word in their names runs only those,
                                                  a number those from there on

Each is built and run in build/mdplus/mut/N, on the one part of the session that should see it,
two at a time (MUT_JOBS=N for another number).
"""
import concurrent.futures, os, re, shutil, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE = ROOT + '/src/fpga/core/'
P, A, R, B, S = 'mdplus_player.sv', 'mdplus_audio.sv', 'rtl/md_plus.sv', 'core_bridge_cmd.v', 'sound_i2s.sv'
MUTANTS = [
    (R, 'games', 'the window there with no .cue', 'if (reset | absent) open <= 0;', 'if (reset) open <= 0;'),
    (R, 'games', 'a command taken with the window shut', 'a == A_COMMAND && open', 'a == A_COMMAND'),
    (R, 'games', 'the window over the word before it', '>= A_ID0[11:1]', '>= A_ID0[11:1] - 1'),
    (P, 'games', 'a plain game looked for', '(marked_s || asked_s))', '1)'),
    (P, 'games', 'nothing held for the look', 'else hold <= marked_s && (loading || ready || hold);', 'else hold <= 0;'),
    (P, 'commands', 'the loop from the file\'s beginning', 'where_75 <= cue_start + cue_loop_at;', 'where_75 <= cue_start;'),
    (P, 'commands', 'INDEX 00 for INDEX 01', "num == 19'd1) ps <= P_TIME", "num == 19'd0) ps <= P_TIME"),
    (P, 'commands', 'a header that ends halfway through a word', 'skew <= file_at[1];\n            looping', "skew <= 0;\n            looping"),
    (P, 'commands', 'a pause that forgets where it was', "8'h14: if (paused) down <= 0;", "8'h14: if (paused) begin down <= 0; want <= 1; end"),
    (A, 'commands', 'a fade twice as quick', "fade_acc <= fade_acc + 11'd2;", "fade_acc <= fade_acc + 11'd4;"),
    (A, 'commands', 'the volume a step short', "{8'd0, volume[7]}", "9'd0"),
    (A, 'commands', 'one look-up for the straight line', "place + {6'd0, n[1:0]}", 'place'),
    (A, 'commands', 'the last samples left in the filter', 'over && tail[4]', 'over'),
    (P, 'files', 'REM NOLOOP passed over', '(want_loop_q && !cue_once)', 'want_loop_q'),
    (P, 'files', 'a backslash kept', "ch == 8'h5C ? 8'h2F : ch", 'ch'),
    (P, 'files', '48,000 taken for 44,100', "fmt_48 <= half_v == 16'd48000;", 'fmt_48 <= 0;'),
    (P, 'files', 'mono played as stereo', "5:  if (is_fmt && half_v != 16'd2)", "5:  if (is_fmt && half_v == 16'd9)"),
    (P, 'files', 'the .cue\'s last line lost', "text_n <= 3'd1;\n        text_cue <= 1;", "text_n <= 3'd0;\n        text_cue <= 1;"),
    (P, 'files', 'an odd chunk\'s last byte', "chunk_size + {31'd0, chunk_size[0]}", 'chunk_size'),
    (P, 'files', 'a track going round that won\'t give way', 'if (!act || want || eof) st <= S_READY;', 'if (!act || eof) st <= S_READY;'),
    (S, 'one on another', 'past full scale and round', 'sum[16] == sum[15] ? sum[15:0]', "1'b1 ? sum[15:0]"),
    (S, 'one on another', 'left and right swapped', 'music_l)\n', 'music_r)\n'),
    (P, 'one on another', 'Reset Core goes on playing', 'if (loading | reset_s | no_cue)', 'if (loading | no_cue)'),
    (B, 'lost', 'a lost command never asked again', "target_time[26] && (target_0", "0 && (target_0"),
    (P, 'files', 'a reading past the end of the file', "take_n, skew, 1'b0}", "take_n + {10'd0, skew}, 2'b00}"),
    (P, 'files', 'a file cut short stops', 'if (looping && at > loop_at) begin at', 'if (0) begin at'),
    (P, 'lost', 'a failed reading the end', "if (fails == 2'd3) begin\n                    if", "if (1) begin\n                    if"),
    (P, 'lost', 'the last track again', 'if (want_taken || (bridge_wr', 'if ((bridge_wr'),
    (P, 'lost', 'no path, no music', "folder_n == 0 && fails != 2'd3", "folder_n == 0 && 0"),
    (P, 'lost', 'no size, nothing read', "32'hFFFF_FFFF, S_CUE", "32'd4, S_CUE"),
    (P, 'long', 'the ring filled past what is played', '(1 << RING) - 2048', '(1 << RING) + 2048'),
    (A, 'slow', 'a sample lost when the ring runs dry', "if (held == 0 && !eof) filling <= 1;", "if (held == 0 && !eof) begin filling <= 1; if (!filling) taken <= taken - 1000; end"),
    (P, 'another', 'a command left over from the last game', '|| st == S_SETTLE) dropped <= 1;', '|| st == S_SETTLE) dropped <= 0;'),
    (A, 'memory', 'the music goes on while a state is made', 'if (tick && !still)', 'if (tick)'),
    (P, 'memory', 'where it is, a sample out', 'play_at <= at;', "play_at <= at + 1'd1;"),
    (P, 'memory', 'where it is, once round and past the end', "looping && play_at + 1'd1 == samples ? loop_at", "0 ? loop_at"),
    (P, 'memory', 'a state\'s track from its beginning', 'if (resume && play_at < samples) at <= play_at;', 'if (0) at <= play_at;'),
    (P, 'memory', 'a fade gone on with at its loudest', '(resume ? resume_level : 9\'d0)', '(resume ? 9\'d256 : 9\'d0)'),
    (P, 'memory', 'a state\'s track at once at its loudest', "resume ? 9'd0 : 9'd256;", "9'd256;"),
    (P, 'memory', 'a fade over before it is gone on with', '(resume ? resume_level == 0 : silent)', 'silent'),
    (A, 'memory', 'a fade that runs before the music does', 'else if (waiting) ;', ''),
    (P, 'memory', 'a track not begun taken for one that had', "placed <= 0;\n                resume <= 0;", "placed <= 1;\n                resume <= 0;"),
    (P, 'memory again', 'a file asked for while a state is on its way', 'S_ASK: if (!state_moving)', 'S_ASK: if (1)'),
    (P, 'memory again', 'a track on its last sample begun again', 'else if (resume && !looping)', 'else if (0)'),
    (P, 'memory again', 'a state from before these words stops the music', "ss_at == 3'd1 && ss_d[15])", "ss_at == 3'd1)"),
    (P, 'memory again', 'a command on a state still starts where it was', "placed <= 0;\n                resume <= 0;", "placed <= 0;"),
    (R, 'memory again', 'the window left as it was', 'open <= ss_d[14];', ''),
    (B, 'memory again', 'given up while the Pocket is busy with a state', 'if(!target_wait) target_time', 'target_time'),
]
SRC = [P, A, R, B, S, 'psram.sv', 'sync_fifo.sv']
if len(sys.argv) > 1 and sys.argv[1].isdigit():
    MUTANTS = MUTANTS[int(sys.argv[1]) - 1:]
elif len(sys.argv) > 1:
    MUTANTS = [m for m in MUTANTS if sys.argv[1] in m[2]]
text = {f: open(CORE + f, newline='').read().replace('\r\n', '\n') for f in SRC}
gone = [m[2] for m in MUTANTS if text[m[0]].count(m[3]) != 1]
if gone:
    sys.exit('mdplus-mutants.py: not there, or there twice: ' + '; '.join(gone))


def one(args):
    n, (file, part, what, a, b) = args
    d = f'{ROOT}/build/mdplus/mut/{n}'
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    files = []
    for f in SRC:
        if f == file:
            open(f'{d}/{os.path.basename(f)}', 'w').write(text[f].replace(a, b))
        files.append(f'{d}/{os.path.basename(f)}' if f == file else CORE + f)
    r = subprocess.run(['verilator', '--binary', '--timing', '-j', '2', '-O3', '--x-assign', 'unique', '--x-initial', 'unique', '--noassert',
                        '-Wno-fatal', '-Wno-lint', '-Wno-style', '-Wno-MULTIDRIVEN', '-Wno-COMBDLY', '-Wno-LATCH', '-Wno-INITIALDLY',
                        '-Wno-TIMESCALEMOD', '-CFLAGS', '-O3 -march=native', '-GRING=15', '--top-module', 'tb', '-Mdir', d + '/obj',
                        '-Isim/mdplus', 'sim/mdplus/tb.sv', 'sim/mdplus/psram_chip.sv', *files, 'sim/top/models.sv', 'sim/save/dcfifo.sv',
                        'sim/genesis/synch_3.v'], cwd=ROOT, capture_output=True, text=True)
    if r.returncode:
        return what, 'did not build', r.stderr[-300:]
    card = ROOT + '/build/mdplus/card'
    try:
        r = subprocess.run([d + '/obj/Vtb', '+card=' + card, f'+out={d}/heard.txt', '+part=' + part, '+verilator+rand+reset+0'],
                           cwd=ROOT, capture_output=True, text=True, timeout=1800)
        out = r.stdout
        if r.returncode == 0:
            h = subprocess.run(['python3', '-I', 'sim/mdplus/mdplus.py', 'check', card, d + '/heard.txt', part], cwd=ROOT, capture_output=True, text=True)
            out += h.stdout + (h.stderr and 'FAILED: ' + h.stderr.strip().split('\n')[-1])
    except subprocess.TimeoutExpired:
        out = 'FAILED: never ends'
    shutil.rmtree(d, ignore_errors=True)
    f = re.findall(r'^FAILED(?: at \d+ us)?: (.*)$', out, re.M)
    return what, 'SEEN' if f else 'NOT SEEN', f[0] if f else ''


with concurrent.futures.ThreadPoolExecutor(int(os.environ.get('MUT_JOBS', '2'))) as ex:
    missed = 0
    for i, (what, verdict, note) in enumerate(ex.map(one, enumerate(MUTANTS)), 1):
        print(f'{i} of {len(MUTANTS)}  {verdict:<9} {what}: {note[:110]}', flush=True)
        missed += verdict != 'SEEN'
print(f'{len(MUTANTS) - missed} of {len(MUTANTS)} seen')
sys.exit(1 if missed else 0)
