// ROM, SRAM, DUART, IDE and SPI register wait states, counted in CPU clocks while /AS is asserted, and their DTACK
module wait_states #(
	parameter integer CPU_CLK_HZ = 10_000_000,
	parameter integer DS_WR_NS = 75 // a write's /DS is seen this long after the first clock that sees /AS
) (
	input CLK,
	input AS_n,
	input RW,
	input UDS_n,
	// Device selects, decoded from the address alone
	input ROM_SEL,
	input SRAM_SEL,
	input DUART_SEL, // CS or IACK
	input IDE_SEL, // IDE CS0 or CS1
	input REG_SEL, // the SPI wrapper's own registers
	input SPI_ACK, // the SPI core is done
	output reg dtack = 0, // for everything but DRAM
	output reg sram_ack = 0,
	output reg duart_cs = 0,
	output reg duart_ack = 0,
	output IDE_RD_n,
	output IDE_WR_n,
	output reg_wr
);

// Clocks to cover a time in ns, rounded up
function integer clocks(input integer ns);
	clocks = (ns * (CPU_CLK_HZ / 1000) + 999_999) / 1_000_000;
endfunction

function integer max(input integer a, input integer b);
	max = a > b ? a : b;
endfunction

// Counter value each step waits for, 0 on the first clock that sees /AS
// A read latches 1.5 clocks after its ack, so the ack is clocks(access + 7 ns CPLD and setup) - 1 after the strobe
localparam ROM_ACK = clocks(70 + 7) - 1; // SST39SF040-70, strobed from count 0
localparam SRAM_RD_ACK = clocks(55 + 7) - 1; // AS6C4008-55, strobed from count 0
// SRAM writes end at the ack: CE starts with /DS and needs tCW (50 ns)
localparam SRAM_WR_ACK = clocks(DS_WR_NS + 50);
// DUART and IDE strobes start after DUART CS high tCSW (90 ns + 25 ns /AS high), IDE t1 (70 ns) and a write's /DS
localparam STROBE = max(clocks(25 + 90) - 1, clocks(DS_WR_NS));
// DUART CS to data tDD (175 ns)
localparam DUART_ACK = STROBE + clocks(175 + 7) - 1;
// IDE PIO0 + 10 ns skew: cycle t0 (600 ns) with strobes IDE_ACK + 3 clocks apart, write strobe t2 (290 ns) to IDE_ACK - 1
localparam IDE_ACK = max(clocks(610) - 3, STROBE + clocks(300) + 1);
// SPI wrapper registers, written at this count and the next (reg_wr)
localparam REG_ACK = 2;

reg [$clog2(IDE_ACK + 1)-1:0] wait_cnt = 0;
reg ide_rd = 0, ide_wr = 0;

always @(posedge CLK or posedge AS_n) begin
	if (AS_n) begin
		wait_cnt <= 0;
		dtack <= 0;
		sram_ack <= 0;
		duart_cs <= 0;
		duart_ack <= 0;
		ide_rd <= 0;
		ide_wr <= 0;
	end else begin
		if (wait_cnt != IDE_ACK)
			wait_cnt <= wait_cnt + 1'b1;
		sram_ack <= wait_cnt >= (RW ? SRAM_RD_ACK : SRAM_WR_ACK);
		duart_cs <= wait_cnt >= STROBE;
		duart_ack <= wait_cnt >= DUART_ACK;
		// IDE_SEL and RW are registered here so /AS alone ends the strobes
		ide_rd <= IDE_SEL && ~UDS_n && RW && wait_cnt >= STROBE;
		ide_wr <= IDE_SEL && ~UDS_n && ~RW && wait_cnt >= STROBE && wait_cnt < IDE_ACK - 1;
		// Registered, and each condition stays true once met, so a late decode or count only costs a wait
		dtack <= (ROM_SEL && wait_cnt >= ROM_ACK) ||
			(SRAM_SEL && wait_cnt >= (RW ? SRAM_RD_ACK : SRAM_WR_ACK)) ||
			(DUART_SEL && wait_cnt >= DUART_ACK) ||
			(IDE_SEL && wait_cnt >= IDE_ACK) ||
			((REG_SEL || SPI_ACK) && wait_cnt >= REG_ACK); // so a stale SPI DONE can't ack early
	end
end

// Two clocks wide so the second write sees a settled decode; LDS can't rise until 1.5 clocks after DTACK
assign reg_wr = wait_cnt == REG_ACK || wait_cnt == REG_ACK + 1;

// /IORD lasts until /AS negates, /IOWR ends a clock before DTACK
assign IDE_RD_n = ~(~AS_n && ide_rd);
assign IDE_WR_n = ~(~AS_n && ide_wr);

endmodule
