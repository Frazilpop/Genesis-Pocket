// The Pocket's side of the target commands, for a bench with tasks bwr and brd: it looks
// in the core's mailbox and does what is asked, on files in the folder `card`, which
// stands for /Assets/genesis/common/. The answers' codes are Analogue's.
string card = ".", game_name = "game.md";
string slot_path [int];             // what each slot has open
int    slot_bytes [int];
int    pocket_gap = 86;             // clocks between two words: the bridge's 88 at least
int    pocket_wait = 2000;          // from asked to busy
int    pocket_lose = 0;             // this many commands never seen, as after some loads
int    pocket_stall = 0;            // this many whose answer never comes
int    pocket_fail = 0;             // this many reads of window pocket_fail_in answered "error", with nothing sent
int    pocket_fail_in = 3;
int    pocket_nopath = 0;           // this many asks for the path answered with none
bit    pocket_tells_size = 1;       // the slot's size in the table, or nowhere
int    asked_for [int];             // how often each command came
int    pocket_reads = 0;            // of sound
longint pocket_words = 0;
localparam string COMMON = "/Assets/genesis/common/";

function automatic string on_card(input string p);
    on_card = p.len() > COMMON.len() && p.substr(0, COMMON.len() - 1) == COMMON ? {card, "/", p.substr(COMMON.len(), p.len() - 1)} : "";
endfunction

task automatic pocket_done(input int code);
    bwr(32'hF8001000, {16'h6F6B, 16'(code)});
endtask

task automatic pocket_look(output bit did);
    logic [31:0] r, id, p1, p2, p3;
    int fd, n;
    string path;
    reg [7:0] b [0:3];
    did = 0;
    brd(32'hF8001000, r);
    if (r[31:16] != 16'h636D) return;
    did = 1;
    asked_for[int'(r[15:0])]++;
    if (pocket_lose > 0) begin          // not seen: the core has to ask again
        pocket_lose--;
        do brd(32'hF8001000, r); while (r[31:16] == 16'h636D);
        return;
    end
    tick(pocket_wait);
    brd(32'hF8001020, id); brd(32'hF8001024, p1); brd(32'hF8001028, p2); brd(32'hF800102C, p3);
    bwr(32'hF8001000, {16'h6275, r[15:0]});
    case (r[15:0])
        16'h0140: pocket_done(0);

        16'h0190: begin                 // the path of a slot's file
            if (pocket_nopath > 0) begin pocket_nopath--; pocket_done(0); return; end
            path = id == 0 ? {COMMON, game_name} : "";
            for (int i = 0; i < 256; i += 4) begin
                for (int k = 0; k < 4; k++) b[k] = i + k < path.len() ? path[i + k] : 8'd0;
                bwr(p1 + i, {b[0], b[1], b[2], b[3]}, pocket_gap);
            end
            pocket_done(id == 0 ? 0 : 1);
        end

        16'h0192: begin                 // a file opened by its path
            path = "";
            n = 0;
            for (int i = 0; i < 264; i += 4) begin
                brd(p1 + i, r, pocket_gap);
                for (int k = 0; k < 4; k++) begin
                    automatic logic [7:0] c = r[31 - 8 * k -: 8];
                    if (n == 0 && i < 256 && c != 0) path = $sformatf("%s%c", path, c);
                    else begin
                        n++;
                        ok(c == 0, $sformatf("the open's path is followed by zeros, flags and size too: %h at %0d", c, i + k));
                    end
                end
            end
            fd = on_card(path) == "" ? 0 : $fopen(on_card(path), "rb");
            if (fd != 0) begin
                void'($fseek(fd, 0, 2));
                slot_path[int'(id)] = on_card(path);
                slot_bytes[int'(id)] = $ftell(fd);
                $fclose(fd);
                if (pocket_tells_size) begin
                    bwr(id == 20 ? 32'hF8002018 : 32'hF8002020, id);
                    bwr(id == 20 ? 32'hF800201C : 32'hF8002024, slot_bytes[int'(id)]);
                end
            end
            $display("%0d us: opened %s%s", $time / 1000000, path, fd == 0 ? ": not there" : "");
            pocket_done(fd == 0 ? 3 : 0);
        end

        16'h0180: begin                 // part of a slot's file
            ok(p1[1:0] == 0 && p2[1:0] == 0, "a read is of whole words");
            if (p2[27:24] == 3) pocket_reads++;
            if (pocket_fail > 0 && p2[27:24] == pocket_fail_in) begin pocket_fail--; pocket_done(2); return; end
            fd = slot_path.exists(int'(id)) ? $fopen(slot_path[int'(id)], "rb") : 0;
            n = fd == 0 ? 0 : p3 == 32'hFFFFFFFF ? slot_bytes[int'(id)] - p1 : p3;
            if (fd == 0) pocket_done(1);
            else if (int'(p1) + n > slot_bytes[int'(id)]) pocket_done(2);
            else begin
                void'($fseek(fd, p1, 0));
                for (int i = 0; i < n; i += 4) begin
                    b = '{8'hA5, 8'hA5, 8'hA5, 8'hA5};    // past the file's end, anything
                    void'($fread(b, fd));
                    bwr(p2 + i, {b[0], b[1], b[2], b[3]}, pocket_gap);
                    pocket_words++;
                end
                if (pocket_stall > 0) begin              // all there, and the word that it is lost
                    pocket_stall--;
                    do brd(32'hF8001000, r); while (r[31:16] == 16'h6275);
                end
                else pocket_done(0);
            end
            if (fd != 0) $fclose(fd);
        end

        default: begin ok(0, $sformatf("a command the Pocket hasn't: %h", r[15:0])); pocket_done(2); end
    endcase
endtask
