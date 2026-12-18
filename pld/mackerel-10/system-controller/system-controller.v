module system_controller(
	input CLK,
	input RST_n,

	output CLK_CPU,
	
	output IPL0_n, IPL1_n, IPL2_n,
	
	output DTACK_n,
	
	output VPA_n,
	
	inout [7:0] DATA,

	input [23:14] ADDR_H,
	input [3:1] ADDR_L,

	input AS_n, UDS_n, LDS_n, RW,

	input FC0, FC1, FC2,

	output CS_ROM0_n, CS_ROM1_n,
	output CS_SRAM0_n, CS_SRAM1_n,

	output CS_EXP_n,
	input DTACK_EXP_n,
	output IACK_EXP_n,

	output CS_DUART_n,
	input IRQ_DUART_n,
	input DTACK_DUART_n,
	output IACK_DUART_n,

	output CS_DRAM_n,
	input DTACK_DRAM_n,

	input IDE_INT,
	output CS_IDE0_n,
	output CS_IDE1_n,
	input IDE_RDY,
	output IDE_RD_n,
	output IDE_WR_n,
	output IDE_BUF_n,

	// SPI master + W5500
	output SPI_SCK,
	output SPI_MOSI,
	input SPI_MISO,
	output NIC_CS_n,
	input NIC_INT_n
);

// Unused signals
assign IACK_EXP_n = 1;
assign CS_EXP_n = 1'b1;

// CPU is responding to an interrupt request
wire IACK_n = ~(FC0 && FC1 && FC2);

// The DUART supplies its own vector (level 5); the other levels are autovectored
wire DUART_IACK = ~IACK_n && ADDR_L[3:1] == 3'd5;
assign VPA_n = ~(~IACK_n && ~DUART_IACK && ~AS_n);

// BOOT signal generation
wire BOOT;
boot_signal bs1(RST_n, AS_n, BOOT);

// The CPU clock: the oscillator itself for a 68SEC000 (SEC), half of it for a classic 68000/68010. OSC_HZ comes from the Makefile.
// A write's /DS lags a clock edge by the CPU's output delay (#12: 25 ns on the 68SEC000, up to 60 ns at 8-12 MHz) + 15 ns into the CPLD.
`ifdef SEC
localparam CPU_DIV2 = 0;
localparam CPU_CLK_HZ = `OSC_HZ;
localparam DS_WR_NS = 40;
`else
localparam CPU_DIV2 = 1;
localparam CPU_CLK_HZ = `OSC_HZ / 2;
localparam DS_WR_NS = 75;
`endif
clock_gen #(.DIV2(CPU_DIV2)) cg1(CLK, CLK_CPU);

// W5500 IRQ enable (software mask)
wire nic_irq_en;

// Encode interrupt sources to the CPU's IPL pins
irq_encoder ie1(
	.irq1(0),
	.irq2(0),
	.irq3(IDE_INT),
	.irq4(~NIC_INT_n & nic_irq_en),
	.irq5(~IRQ_DUART_n),
	.irq6(0),
	.irq7(0),
	.ipl0_n(IPL0_n),
	.ipl1_n(IPL1_n),
	.ipl2_n(IPL2_n)
);

//================================//
// Address Decoding
//================================//

//   0x000000-0xDFFFFF  DRAM     (~HIGH1M & ~SRAM_SEL)
//   0xE00000-0xEFFFFF  SRAM     (SRAM_SEL)
//   0xF00000-0xFEFFFF  ROM      (HIGH1M & ~TOP64K)
//   0xFF0000-0xFF3FFF  SPI
//   0xFF4000-0xFF7FFF  IDE1
//   0xFF8000-0xFFBFFF  DUART
//   0xFFC000-0xFFFFFF  IDE0
wire HIGH1M = (ADDR_H[23:20] == 4'hF);
wire SRAM_SEL = (ADDR_H[23:20] == 4'hE);
wire TOP64K = HIGH1M && (ADDR_H[19:16] == 4'hF);
wire [1:0] sub = ADDR_H[15:14];
wire DECODE = BOOT && IACK_n;

// ROM at 0xF00000 - 0xFEFFFF (shadowed at 0x000000 during BOOT)
wire ROM_EN = ~BOOT || (IACK_n && HIGH1M && ~TOP64K);
assign CS_ROM0_n = ~(~AS_n && ~LDS_n && ROM_EN);
assign CS_ROM1_n = ~(~AS_n && ~UDS_n && ROM_EN);

//================================//
// SPI master + W5500 NIC
//================================//

// SPI registers at 0xFF0000 - 0xFF3FFF, low byte lane (LDS / D0-7).
wire SPI_SEL = DECODE && TOP64K && sub == 2'b00;
wire CS_SPI_n = ~(SPI_SEL && ~LDS_n);
wire spi_dtack_n;

wire [7:0] spi_data_out;
wire spi_irq;

wire reg_wr;
spi spi1(
	.clk(CLK), // the SPI core runs at the CPU oscillator speed
	.rst_n(RST_n),
	.bus_clk(CLK_CPU),
	.reg_wr(reg_wr),
	.cs_n(CS_SPI_n),
	.reg_addr(ADDR_L[3:1]),
	.rwn(RW),
	.ds_n(LDS_n),
	.data_in(DATA),
	.data_out(spi_data_out),
	.dtack_n(spi_dtack_n),
	.irq(spi_irq),
	.mosi(SPI_MOSI),
	.sck(SPI_SCK),
	.miso(SPI_MISO),
	.nic_cs_n(NIC_CS_n),
	.nic_irq_en(nic_irq_en)
);

// Drive the low data byte back to the CPU only on an SPI read
assign DATA = (~CS_SPI_n && RW && ~LDS_n) ? spi_data_out : 8'bz;

// SRAM at 0xE00000 - 0xEFFFFF (1 MB). /WE is R/W, so a write ends with CE, at the ack.
wire RAM_EN = DECODE && SRAM_SEL;
wire sram_ack;
wire SRAM_CE = ~AS_n && RAM_EN && (RW || ~sram_ack);
assign CS_SRAM0_n = ~(SRAM_CE && ~LDS_n);
assign CS_SRAM1_n = ~(SRAM_CE && ~UDS_n);

// DRAM at 0x000000 - 0xDFFFFF
assign CS_DRAM_n = ~(DECODE && ~HIGH1M && ~SRAM_SEL);

// DUART at 0xFF8000 - 0xFFBFFF (low byte lane). CS and IACK are timed by the wait states; a write's CS ends at the ack.
wire DUART_SEL = DECODE && TOP64K && sub == 2'b10;
wire duart_cs, duart_ack;
assign CS_DUART_n = ~(DUART_SEL && ~LDS_n && duart_cs && (RW || ~duart_ack));
assign IACK_DUART_n = ~(DUART_IACK && duart_cs);

// IDE at 0xFF4000 (IDE1) and 0xFFC000 (IDE0)
assign CS_IDE0_n = ~(DECODE && TOP64K && sub == 2'b11);
assign CS_IDE1_n = ~(DECODE && TOP64K && sub == 2'b01);
wire IDE_SEL = ~CS_IDE0_n || ~CS_IDE1_n;
assign IDE_BUF_n = ~(~AS_n && IDE_SEL);

// The ROM, SRAM, DUART, IDE and SPI register wait states, their DTACK, and the IDE strobes
wire dtack;
wait_states #(.CPU_CLK_HZ(CPU_CLK_HZ), .DS_WR_NS(DS_WR_NS)) ws(
	.CLK(CLK_CPU),
	.AS_n(AS_n),
	.RW(RW),
	.UDS_n(UDS_n),
	.ROM_SEL(ROM_EN), // ROM, and everything during the boot shadow
	.SRAM_SEL(RAM_EN),
	.DUART_SEL(DUART_SEL || DUART_IACK), // the other IACKs end on VPA
	.IDE_SEL(IDE_SEL),
	.REG_SEL(SPI_SEL && (ADDR_L[3:1] >= 3'd5 || LDS_n)), // the core is 0-4; an upper-byte-only access has no SPI cycle
	.SPI_ACK(SPI_SEL && ~spi_dtack_n),
	.dtack(dtack),
	.sram_ack(sram_ack),
	.duart_cs(duart_cs),
	.duart_ack(duart_ack),
	.IDE_RD_n(IDE_RD_n),
	.IDE_WR_n(IDE_WR_n),
	.reg_wr(reg_wr)
);

//================================//
// DTACK
//================================//

// The DRAM controller's DTACK, or the wait states'
assign DTACK_n = ~((~CS_DRAM_n && ~DTACK_DRAM_n) || dtack);

endmodule
