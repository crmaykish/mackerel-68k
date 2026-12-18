module dram_controller(
	input CLK,	// CPU clock oscillator, unused
	input CLK_ALT,
	input RST,
	input AS,
	input LDS,
	input UDS,
	input RW,
	input CS,	// DRAM chip-select
	input [23:1] ADDR_IN,

	output ADDR_OUT_11,

	output reg [10:0] ADDR_OUT = 11'b0,	// Note: this implies 4MB SIMMs
	output RASA,
	output RASB,
	output CASA0,
	output CASA1,
	output CASB0,
	output CASB1,
	output reg WRA = 1'b1,
	output reg WRB = 1'b1,
	output DTACK_DRAM
);

// A CAS-before-RAS refresh every REFRESH_CYCLE_CNT + 1 clocks: 15.62 us at 50 MHz, 2048 rows in 32 ms
localparam REFRESH_CYCLE_CNT = 780;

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
localparam REFRESH5 = 4'd11;

reg [3:0] state = IDLE;

assign ADDR_OUT_11 = 1'b0;	// A11 is not used on 4MB SIMMs

wire BANK_A = ~ADDR_IN[23];	// Bank A is the bottom 8 MB of DRAM, Bank B the top 8 MB

// ==== Periodic refresh generator
reg refresh_request = 1'b0;
reg [9:0] cycle_count = 10'b0;

always @(posedge CLK_ALT) begin
	if (~RST) cycle_count <= 10'b0;
	else begin
		cycle_count <= cycle_count + 10'b1;

		if (cycle_count == REFRESH_CYCLE_CNT) begin
			refresh_request <= 1'b1;
			cycle_count <= 10'b0;
		end

		if (state == REFRESH1) refresh_request <= 1'b0;
	end
end

// ==== Double-flop inputs from CPU clock domain into DRAM clock domain

// Note: it's also possible to run the CPU and the DRAM controller
// on the same oscillator with the DRAM running at 1x, 2x, or 4x the
// frequency of the CPU

reg AS1 = 1;
reg CS1 = 1;
reg AS2 = 1;
reg CS2 = 1;
reg DS1 = 0;
reg DS2 = 0;

always @(posedge CLK_ALT) begin
	AS1 <= AS;
	CS1 <= CS;
	AS2 <= AS1;
	CS2 <= CS1;
	DS1 <= ~(LDS & UDS);
	DS2 <= DS1;
end

// DTACK may only answer the cycle that started it
reg dtack_block = 1'b1;
reg dtack_block1 = 1'b1;

always @(posedge CLK_ALT or posedge AS) begin
	if (AS) dtack_block <= 1'b1;
	else if (state == RW1) dtack_block <= 1'b0;
end

always @(posedge CLK_ALT) dtack_block1 <= dtack_block;

reg DTACK_q = 1'b1;
assign DTACK_DRAM = DTACK_q | dtack_block;

// Get the SIMMs off the data bus the moment a read ends
reg RASA_q = 1'b1, RASB_q = 1'b1;
reg CASA0_q = 1'b1, CASA1_q = 1'b1, CASB0_q = 1'b1, CASB1_q = 1'b1;
reg rd_active = 1'b0;
wire rd_release = dtack_block & rd_active;
assign RASA = RASA_q | rd_release;
assign RASB = RASB_q | rd_release;
assign CASA0 = CASA0_q | rd_release;
assign CASA1 = CASA1_q | rd_release;
assign CASB0 = CASB0_q | rd_release;
assign CASB1 = CASB1_q | rd_release;

// ==== DRAM controller state machine
always @(posedge CLK_ALT) begin
	if (~RST) begin
		state <= IDLE;
		rd_active <= 1'b0;
		RASA_q <= 1'b1;
		CASA0_q <= 1'b1;
		CASA1_q <= 1'b1;
		RASB_q <= 1'b1;
		CASB0_q <= 1'b1;
		CASB1_q <= 1'b1;
		WRA <= 1'b1;
		WRB <= 1'b1;
		DTACK_q <= 1'b1;
	end
	else begin
		case (state)
			IDLE: begin
				rd_active <= 1'b0;
				if (refresh_request) begin
					// Start CAS-before-RAS refresh cycle
					state <= REFRESH1;
				end
				else if (~CS2 && ~AS2) begin
					// DRAM selected, start normal R/W cycle
					state <= RW1;
				end
			end

			RW1: begin
				// Mux in the address
				ADDR_OUT <= ADDR_IN[11:1];
				state <= RW2;
			end

			RW2: begin
				// Row address is valid, lower RAS
				if (BANK_A) RASA_q <= 1'b0;
				else RASB_q <= 1'b0;
				state <= RW3;
			end

			RW3: begin
				// Mux in the column address
				ADDR_OUT <= ADDR_IN[22:12];

				// Set the WE line
				if (BANK_A) WRA <= RW;
				else WRB <= RW;

				state <= RW4;
			end

			RW4: begin
				if (dtack_block1 | CS2) begin
					state <= RW5;
				end
				else if (RW | DS2) begin
					// Read, or write data now valid: column address is valid, lower CAS
					if (BANK_A) begin
						CASA0_q <= LDS;
						CASA1_q <= UDS;
					end
					else begin
						CASB0_q <= LDS;
						CASB1_q <= UDS;
					end
					rd_active <= RW;
					state <= RW5;
				end
				// else: wait for the data strobes, which a write asserts a CPU clock after /AS
			end

			RW5: begin
				if (dtack_block1 | CS2) begin
					DTACK_q <= 1'b1;
					state <= PRECHARGE;
				end
				else DTACK_q <= 1'b0;
			end

			REFRESH1: begin
				// Lower CAS
				CASA0_q <= 1'b0;
				CASA1_q <= 1'b0;
				CASB0_q <= 1'b0;
				CASB1_q <= 1'b0;
				WRA <= 1'b1;
				WRB <= 1'b1;
				state <= REFRESH2;
			end

			REFRESH2: begin
				// Lower RAS
				RASA_q <= 1'b0;
				RASB_q <= 1'b0;
				state <= REFRESH3;
			end

			// Hold RAS low (tRAS)
			REFRESH3: state <= REFRESH4;
			REFRESH4: state <= REFRESH5;

			REFRESH5: begin
				// Raise CAS. PRECHARGE raises RAS 4 clocks (80 ns) after it fell.
				CASA0_q <= 1'b1;
				CASA1_q <= 1'b1;
				CASB0_q <= 1'b1;
				CASB1_q <= 1'b1;
				state <= PRECHARGE;
			end

			PRECHARGE: begin
				// DRAM cycle finished, bring RAS and CAS HIGH
				DTACK_q <= 1'b1;
				RASA_q <= 1'b1;
				CASA0_q <= 1'b1;
				CASA1_q <= 1'b1;
				RASB_q <= 1'b1;
				CASB0_q <= 1'b1;
				CASB1_q <= 1'b1;
				state <= IDLE;
			end
		endcase
	end
end

endmodule
