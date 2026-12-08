module dram_controller(
	input RST_n,
	input CLK,
	input CLK_CPU,	// unused
	
	input CS_n,
	
	input RW,
	
	input SIZ0, SIZ1,
	
	input AS_n, DS_n,
	
	output reg DRAM_WR_n = 1'b1,
	
	input [27:0] ADDR,
	
	output reg [11:0] ADDR_DRAM = 12'b0,
	
	output RAS0_n, RAS1_n, RAS2_n, RAS3_n,
	output CAS0_n, CAS1_n, CAS2_n, CAS3_n,

	output DSACK0_DRAM_n,
	output DSACK1_DRAM_n
);

// A CAS-before-RAS refresh every REFRESH_CYCLE_CNT + 1 clocks: 15.64 us at 50 MHz
localparam REFRESH_CYCLE_CNT = 781;

// DRAM controller states
localparam IDLE = 4'd0;
localparam RW1 = 4'd1;
localparam RW2 = 4'd2;
localparam RW3 = 4'd3;
localparam RW4 = 4'd4;
localparam RW5 = 4'd5;
localparam REFRESH1 = 4'd6;
localparam REFRESH2 = 4'd7;
localparam REFRESH3 = 4'd8;
localparam REFRESH4 = 4'd9;
localparam PRECHARGE = 4'd10;
localparam RW2A = 4'd11;
localparam RW4A = 4'd12;

reg [3:0] state = IDLE;

// Set in PRECHARGE, consumed in IDLE: one extra clock of RAS precharge
reg trp_wait = 1'b0;

// ==== Periodic refresh generator
reg refresh_request = 1'b0;
reg refresh_ack = 1'b0;
reg [11:0] cycle_count = 12'b0;

always @(posedge CLK) begin
	if (~RST_n) cycle_count <= 12'b0;
	else begin
		cycle_count <= cycle_count + 12'b1;

		if (cycle_count == REFRESH_CYCLE_CNT) begin
			refresh_request <= 1'b1;
			cycle_count <= 12'b0;
		end
		
		if (refresh_ack) refresh_request <= 1'b0;
	end
end

// ==== Double clock input signals from CPU clock domain
reg AS1_n = 1;
reg AS2_n = 1;
reg DS1_n = 1;
reg DS2_n = 1;
reg CS1_n = 1;
reg CS2_n = 1;
wire ACTIVE_n = AS2_n | CS2_n;

// DSACK may only answer the cycle that started it
reg dsack_block = 1'b1;
reg dsack_block1 = 1'b1;

always @(posedge CLK or posedge AS_n) begin
	if (AS_n) dsack_block <= 1'b1;
	else if (state == RW1) dsack_block <= 1'b0;
end

always @(posedge CLK) dsack_block1 <= dsack_block;

reg DSACK0_q = 1'b1;
reg DSACK1_q = 1'b1;
assign DSACK0_DRAM_n = DSACK0_q | dsack_block;
assign DSACK1_DRAM_n = DSACK1_q | dsack_block;

// Get the SIMM off the data bus the moment a read ends
reg RAS0_q = 1'b1, RAS1_q = 1'b1, RAS2_q = 1'b1, RAS3_q = 1'b1;
reg CAS0_q = 1'b1, CAS1_q = 1'b1, CAS2_q = 1'b1, CAS3_q = 1'b1;
reg rd_active = 1'b0;
wire rd_release = dsack_block & rd_active;
assign RAS0_n = RAS0_q | rd_release;
assign RAS1_n = RAS1_q | rd_release;
assign RAS2_n = RAS2_q | rd_release;
assign RAS3_n = RAS3_q | rd_release;
assign CAS0_n = CAS0_q | rd_release;
assign CAS1_n = CAS1_q | rd_release;
assign CAS2_n = CAS2_q | rd_release;
assign CAS3_n = CAS3_q | rd_release;

always @(posedge CLK) begin
	AS1_n <= AS_n;
	AS2_n <= AS1_n;
	DS1_n <= DS_n;
	DS2_n <= DS1_n;
	CS1_n <= CS_n;
	CS2_n <= CS1_n;
end

// ==== Byte lanes for writes, from Table 7-4 in the MC68030 user's manual
wire [3:0] CYCLE_TYPE = {SIZ1, SIZ0, ADDR[1], ADDR[0]};
reg [3:0] CAS;	// active high

always @(posedge CLK) begin
	case (CYCLE_TYPE)
		// byte
		4'b0100: CAS <= 4'b1000;
		4'b0101: CAS <= 4'b0100;
		4'b0110: CAS <= 4'b0010;
		4'b0111: CAS <= 4'b0001;

		// word
		4'b1000: CAS <= 4'b1100;
		4'b1001: CAS <= 4'b0110;
		4'b1010: CAS <= 4'b0011;
		4'b1011: CAS <= 4'b0001;

		// 3-byte
		4'b1100: CAS <= 4'b1110;
		4'b1101: CAS <= 4'b0111;
		4'b1110: CAS <= 4'b0011;
		4'b1111: CAS <= 4'b0001;

		// long word
		4'b0000: CAS <= 4'b1111;
		4'b0001: CAS <= 4'b0111;
		4'b0010: CAS <= 4'b0011;
		4'b0011: CAS <= 4'b0001;

	endcase
end

// ==== DRAM controller state machine
always @(posedge CLK) begin
	if (~RST_n) begin
		state <= IDLE;
		trp_wait <= 1'b0;
		rd_active <= 1'b0;
		RAS0_q <= 1'b1;
		RAS1_q <= 1'b1;
		RAS2_q <= 1'b1;
		RAS3_q <= 1'b1;
		CAS0_q <= 1'b1;
		CAS1_q <= 1'b1;
		CAS2_q <= 1'b1;
		CAS3_q <= 1'b1;
		DRAM_WR_n <= 1'b1;
		DSACK0_q <= 1'b1;
		DSACK1_q <= 1'b1;
	end
	else begin
		case (state)
			IDLE: begin
				// Cleared a CLK after PRECHARGE raises RAS_q/CAS_q, so RAS/CAS can't glitch low
				rd_active <= 1'b0;
				if (trp_wait) begin
					// RAS stays high for at least 4 clocks (80 ns) between cycles
					trp_wait <= 1'b0;
				end else if (refresh_request) begin
					// Start CAS-before-RAS refresh cycle
					state <= REFRESH1;
				end else if (~ACTIVE_n) begin
					// DRAM selected (AS & CS_DRAM), start normal R/W cycle
					state <= RW1;
				end
			end

			RW1: begin
				// Mux in the address
				ADDR_DRAM <= ADDR[13:2];
				state <= RW2;
			end

			RW2: begin
				// Row address is valid, lower RAS

				// NOTE: This is set up for 64/128 MB SIMMs
				// If A26 is 0, the first side of the SIMM is selected, else the other side is selected

				RAS0_q <= ADDR[26];
				RAS1_q <= ~ADDR[26];
				RAS2_q <= ADDR[26];
				RAS3_q <= ~ADDR[26];

				state <= RW2A;
			end

			RW2A: begin
				// Wait state for RAS to settle
				state <= RW3;
			end

			RW3: begin
				// Mux in the column address
				ADDR_DRAM <= ADDR[25:14];

				// Set the WE line
				DRAM_WR_n <= RW;

				state <= RW4;
			end

			RW4: begin
				if (ACTIVE_n | dsack_block1) begin
					// The cycle has ended. ACTIVE_n alone misses an /AS negation during RW1-RW3, which
					// after a phantom start would let the next cycle's write in on the wrong row.
					state <= PRECHARGE;
				end
				else if (~DS2_n) begin
					// DS asserted (read, or write data now valid):
					// column address is valid, lower CAS.
					if (DRAM_WR_n) begin
						rd_active <= 1'b1;
						// On read, always strobe all CAS lines - cache expects all lanes driven on a read miss for cache fill
						CAS0_q <= 1'b0;
						CAS1_q <= 1'b0;
						CAS2_q <= 1'b0;
						CAS3_q <= 1'b0;
					end else begin
						// On write, gate the CAS signals based on cycle type
						CAS0_q <= ~CAS[0];
						CAS1_q <= ~CAS[1];
						CAS2_q <= ~CAS[2];
						CAS3_q <= ~CAS[3];
					end

					state <= RW4A;
				end
				// else: wait for DS, which a write asserts a clock after AS
			end

			RW4A: begin
				// Wait state for CAS to settle
				state <= RW5;
			end

			RW5: begin
				// Hold DSACK until the cycle ends
				if (DRAM_WR_n) begin
					// READ: rd_release has already forced RAS/CAS high at /AS negation
					if (ACTIVE_n | DS1_n | dsack_block1) begin
						CAS0_q <= 1'b1;
						CAS1_q <= 1'b1;
						CAS2_q <= 1'b1;
						CAS3_q <= 1'b1;
						DSACK0_q <= 1'b1;
						DSACK1_q <= 1'b1;
						state <= PRECHARGE;
					end else begin
						DSACK0_q <= 1'b0;
						DSACK1_q <= 1'b0;
					end
				end else begin
					// WRITE: CAS is not released until PRECHARGE
					if (ACTIVE_n | DS2_n | dsack_block1) begin
						DSACK0_q <= 1'b1;
						DSACK1_q <= 1'b1;
						state <= PRECHARGE;
					end else begin
						DSACK0_q <= 1'b0;
						DSACK1_q <= 1'b0;
					end
				end
			end

			REFRESH1: begin
				// Acknowledge the refresh request
				refresh_ack <= 1'b1;

				// Lower CAS
				CAS0_q <= 1'b0;
				CAS1_q <= 1'b0;
				CAS2_q <= 1'b0;
				CAS3_q <= 1'b0;
				DRAM_WR_n <= 1'b1;
				state <= REFRESH2;
			end
			
			REFRESH2: begin
				// Lower RAS
				RAS0_q <= 1'b0;
				RAS1_q <= 1'b0;
				RAS2_q <= 1'b0;
				RAS3_q <= 1'b0;
				state <= REFRESH3;
			end

			REFRESH3: begin
				// Hold RAS low (tRAS)
				state <= REFRESH4;
			end

			REFRESH4: begin
				// Raise CAS. PRECHARGE raises RAS 3 clocks (60 ns) after it fell.
				CAS0_q <= 1'b1;
				CAS1_q <= 1'b1;
				CAS2_q <= 1'b1;
				CAS3_q <= 1'b1;
				state <= PRECHARGE;
			end
			
			PRECHARGE: begin
				// Reset the refresh acknowledge to allow the next refresh cycle
				refresh_ack <= 1'b0;

				// DRAM cycle finished, bring RAS and CAS HIGH
				DSACK0_q <= 1'b1;
				DSACK1_q <= 1'b1;
				RAS0_q <= 1'b1;
				RAS1_q <= 1'b1;
				RAS2_q <= 1'b1;
				RAS3_q <= 1'b1;
				CAS0_q <= 1'b1;
				CAS1_q <= 1'b1;
				CAS2_q <= 1'b1;
				CAS3_q <= 1'b1;

				trp_wait <= 1'b1;
				state <= IDLE;
			end
		endcase
	end
end

endmodule
