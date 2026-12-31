// Mackerel-30 DRAM controller (synchronous)
//
// This is a synchronous version of the DRAM controller. Its state machine is clocked by the CPU oscillator
// rather than its own 50 MHz oscillator like the asynchronous version uses.
//
// The main benefit is memory access speed - a DRAM access takes 5 or 6 CPU clocks instead of 9+ at 33 MHz
// and Linux runs about 1.3 - 1.8x faster. The improvement comes from removing the clock domain crossing
// and timing each step to the CPU clock, using both the rising and falling edges.
//
// Basically, RAS is asserted on the first falling edge after AS. The next rising edge switches the address
// mux from row to column, and then the falling edge after that asserts CAS and DSACK. DSACK is technically
// asserted before the data bus is ready but we know it will be by the time the CPU latches the data and
// completes the cycle.
//
// This controller is pin compatible with the standard Mackerel-30 DRAM controller, the main difference is
// that the 50 MHz oscillator becomes unused (leave it installed so the pin is not floating). No board
// changes or wiring bodges are needed. This is a drop-in replacement.

module dram_controller(
	input RST_n,
	input CLK,	// 50 MHz DRAM oscillator - unused in this synchronous design
	input CLK_CPU,

	input CS_n,
	input RW,
	input SIZ0, SIZ1,
	input AS_n, DS_n,
	input [27:0] ADDR,

	output [11:0] ADDR_DRAM,
	output reg DRAM_WR_n = 1'b1,
	output RAS0_n, RAS1_n, RAS2_n, RAS3_n,
	output CAS0_n, CAS1_n, CAS2_n, CAS3_n,
	output DSACK0_DRAM_n,
	output DSACK1_DRAM_n
);

// CPU oscillator speed - must match the system controller - 20, 25, and 33 MHz are supported
parameter integer CPU_CLK_HZ = 33_000_000;

// A CAS-before-RAS refresh every 15 us (4096 rows in 64 ms needs 15.6 us)
localparam integer REFRESH_CLOCKS = CPU_CLK_HZ / 1_000_000 * 15;

localparam IDLE = 3'd0;
localparam ACCESS = 3'd1;
localparam HOLD = 3'd2;
localparam REF1 = 3'd3;
localparam REF2 = 3'd4;
localparam REF3 = 3'd5;
localparam PRE1 = 3'd6;

reg [2:0] state = IDLE;
reg [9:0] refresh_count = 10'd0;
reg refresh_request = 1'b0;

reg RAS0_q = 1'b1, RAS1_q = 1'b1, RAS2_q = 1'b1, RAS3_q = 1'b1;
reg CAS0_q = 1'b1, CAS1_q = 1'b1, CAS2_q = 1'b1, CAS3_q = 1'b1;
reg DSACK_q = 1'b1;
reg cycle = 1'b0;	// a CPU cycle is in progress
reg [3:0] lanes = 4'b1111;

// End a CPU cycle the moment /AS negates
// The SIMM keeps driving the bus until RAS and CAS are both high
wire rd_off = cycle & AS_n;
assign RAS0_n = RAS0_q | rd_off;
assign RAS1_n = RAS1_q | rd_off;
assign RAS2_n = RAS2_q | rd_off;
assign RAS3_n = RAS3_q | rd_off;
assign CAS0_n = CAS0_q | rd_off;
assign CAS1_n = CAS1_q | rd_off;
assign CAS2_n = CAS2_q | rd_off;
assign CAS3_n = CAS3_q | rd_off;
assign DSACK0_DRAM_n = DSACK_q | AS_n;
assign DSACK1_DRAM_n = DSACK_q | AS_n;

// Select between the row address and column address based on state
reg col = 1'b0;
always @(posedge CLK_CPU or posedge AS_n) begin
	if (AS_n) col <= 1'b0;
	else if (state == ACCESS) col <= 1'b1;
end
assign ADDR_DRAM = col ? ADDR[25:14] : ADDR[13:2];

// Byte lanes for writes, from Table 7-4 in the MC68030 user's manual (active high, bit 3 = CAS3 = D24-D31)
reg [3:0] wr_lanes;
always @(*) begin
	case ({SIZ1, SIZ0, ADDR[1], ADDR[0]})
		// byte
		4'b0100: wr_lanes = 4'b1000;
		4'b0101: wr_lanes = 4'b0100;
		4'b0110: wr_lanes = 4'b0010;
		4'b0111: wr_lanes = 4'b0001;
		// word
		4'b1000: wr_lanes = 4'b1100;
		4'b1001: wr_lanes = 4'b0110;
		4'b1010: wr_lanes = 4'b0011;
		4'b1011: wr_lanes = 4'b0001;
		// 3-byte
		4'b1100: wr_lanes = 4'b1110;
		4'b1101: wr_lanes = 4'b0111;
		4'b1110: wr_lanes = 4'b0011;
		4'b1111: wr_lanes = 4'b0001;
		// long word
		4'b0000: wr_lanes = 4'b1111;
		4'b0001: wr_lanes = 4'b0111;
		4'b0010: wr_lanes = 4'b0011;
		4'b0011: wr_lanes = 4'b0001;
	endcase
end

always @(negedge CLK_CPU) begin
	if (~RST_n) begin
		state <= IDLE;
		refresh_count <= 10'd0;
		refresh_request <= 1'b0;
		cycle <= 1'b0;
		DSACK_q <= 1'b1;
		DRAM_WR_n <= 1'b1;
		{RAS0_q, RAS1_q, RAS2_q, RAS3_q} <= 4'b1111;
		{CAS0_q, CAS1_q, CAS2_q, CAS3_q} <= 4'b1111;
	end
	else begin
		if (refresh_count == REFRESH_CLOCKS - 1) begin
			refresh_count <= 10'd0;
			refresh_request <= 1'b1;
		end
		else refresh_count <= refresh_count + 10'd1;

		case (state)
			IDLE: begin
				if (refresh_request) begin
					// CAS before RAS
					refresh_request <= 1'b0;
					{CAS0_q, CAS1_q, CAS2_q, CAS3_q} <= 4'b0000;
					state <= REF1;
				end
				else if (~AS_n & ~CS_n) begin
					// A26 picks the side of the SIMM
					RAS0_q <= ADDR[26];
					RAS1_q <= ~ADDR[26];
					RAS2_q <= ADDR[26];
					RAS3_q <= ~ADDR[26];
					DRAM_WR_n <= RW;
					// all four lanes on reads - the cache expects a whole long word
					lanes <= RW ? 4'b1111 : wr_lanes;
					cycle <= 1'b1;
					state <= ACCESS;
				end
			end

			ACCESS: begin
				// CAS and DSACK
				CAS0_q <= ~lanes[0];
				CAS1_q <= ~lanes[1];
				CAS2_q <= ~lanes[2];
				CAS3_q <= ~lanes[3];
				DSACK_q <= 1'b0;
				state <= HOLD;
			end

			HOLD: begin
				// rd_off has already raised RAS and CAS
				// reset the registers once /AS is seen high
				if (AS_n) begin
					cycle <= 1'b0;
					DSACK_q <= 1'b1;
					DRAM_WR_n <= 1'b1;
					{RAS0_q, RAS1_q, RAS2_q, RAS3_q} <= 4'b1111;
					{CAS0_q, CAS1_q, CAS2_q, CAS3_q} <= 4'b1111;
					state <= IDLE;
				end
			end

			REF1: begin
				{RAS0_q, RAS1_q, RAS2_q, RAS3_q} <= 4'b0000;
				state <= REF2;
			end

			REF2: state <= REF3;

			REF3: begin
				// RAS low for 2 clocks (tRAS 50 ns)
				{RAS0_q, RAS1_q, RAS2_q, RAS3_q} <= 4'b1111;
				{CAS0_q, CAS1_q, CAS2_q, CAS3_q} <= 4'b1111;
				state <= PRE1;
			end

			// RAS high for 2 clocks before the next cycle can lower it (tRP 30 ns)
			PRE1: state <= IDLE;
		endcase
	end
end

endmodule
