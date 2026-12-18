// IDE and DUART wait states, counted in CPU clocks while /AS is asserted
module wait_states #(
	parameter integer CPU_CLK_HZ = 33_000_000
) (
	input CLK,
	input AS_n,
	input RW,
	input IDE_SEL, // IDE CS0 or CS1, decoded from the address alone
	input DUART_SEL,
	input DUART_IACK,
	output CS_DUART_n,
	output IACK_DUART_n,
	output IDE_RD_n,
	output IDE_WR_n,
	output reg duart_ack = 0,
	output reg ide_ack = 0
);

// Clocks to cover a time in ns, rounded up
function integer clocks(input integer ns);
	clocks = (ns * (CPU_CLK_HZ / 1000) + 999_999) / 1_000_000;
endfunction

// Counter value each step waits for. The counter is 0 on the first clock that sees /AS.
// DUART CS high time tCSW (90 ns), also covers IDE t1 (70 ns from the address, valid 14 ns after S0)
localparam STROBE = clocks(90) - 1;
// DUART CS to data tDD (175 ns)
localparam DUART_ACK = STROBE + clocks(175);
// IDE PIO0 cycle t0 (600 ns + 10 ns skew), strobes are IDE_ACK + 3 clocks apart. Covers t2 from 16 MHz up.
localparam IDE_ACK = clocks(610) - 3;

reg [$clog2(IDE_ACK + 1)-1:0] wait_cnt = 0;
reg duart_cs = 0, ide_rd = 0, ide_wr = 0;

always @(posedge CLK or posedge AS_n) begin
	if (AS_n) begin
		wait_cnt <= 0;
		duart_cs <= 0;
		duart_ack <= 0;
		ide_rd <= 0;
		ide_wr <= 0;
		ide_ack <= 0;
	end else begin
		if (wait_cnt != IDE_ACK)
			wait_cnt <= wait_cnt + 1'b1;
		duart_cs <= wait_cnt >= STROBE;
		duart_ack <= wait_cnt >= DUART_ACK;
		// IDE_SEL and RW are registered here so /AS alone ends the strobes
		ide_rd <= IDE_SEL && RW && wait_cnt >= STROBE;
		ide_wr <= IDE_SEL && ~RW && wait_cnt >= STROBE && wait_cnt < IDE_ACK - 1;
		ide_ack <= wait_cnt >= IDE_ACK;
	end
end

// On writes the DUART CS ends with DSACK, so the address and data outlast it
assign CS_DUART_n = ~(DUART_SEL && duart_cs && (RW || ~duart_ack));
assign IACK_DUART_n = ~(DUART_IACK && duart_cs);

// /IORD lasts until /AS negates, /IOWR ends a clock before DSACK
assign IDE_RD_n = ~(~AS_n && ide_rd);
assign IDE_WR_n = ~(~AS_n && ide_wr);

endmodule
