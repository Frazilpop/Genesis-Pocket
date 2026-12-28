// The Pocket's PSRAM as rtl/psram.sv uses it, asynchronous: the address on the data pins
// while ADV# is low, a word written as WE# rises, or read 70 ns after ADV# falls. Before
// that, and wherever nothing was written, what comes out is no use.
`timescale 1ps/1ps
module psram_chip #(parameter WORDS = 1 << 20) (
    input wire [21:16] a,
    inout wire [15:0] dq,
    input wire adv_n, ce0_n, oe_n, we_n, ub_n, lb_n
);
    reg [15:0] mem [0:WORDS - 1];
    initial for (int i = 0; i < WORDS; i++) mem[i] = 16'h7BAD;
    reg [21:0] at = 0;
    time       since = 0;
    reg        ready = 0;
    int        writes = 0, reads = 0;
    always @(negedge adv_n) begin since = $time; ready = 0; ready <= #70000 1; end
    always @(posedge adv_n) if (!ce0_n) at <= {a, dq};
    // (what was there as WE# rises: the controller lets go of the pins at that moment, and the
    // chip needs no hold)
    reg [15:0] dq_was = 0;
    always @(dq) dq_was <= #1000 dq;
    always @(posedge we_n) if ($time - since >= 70000) begin mem[at[19:0]] <= dq_was; writes++; end
    always @(negedge oe_n) reads++;
    assign dq = !ce0_n && !oe_n && we_n ? (ready ? mem[at[19:0]] : 16'hDEAD) : 16'hzzzz;
endmodule
