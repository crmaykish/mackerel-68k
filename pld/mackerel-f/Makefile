CORE   = cores/fx68k
UART   = cores/uart16550/rtl/verilog
SDRAM  = cores/sdram-tang-nano-20k/src
SPI    = cores/tiny_spi/rtl/verilog
TOP    = mackerel_f
# Tools are found on PATH: Gowin's IDE/bin (gw_sh) and openFPGALoader/iverilog/vvp (e.g.
# oss-cad-suite's bin). gw_sh needs Gowin's lib/ next to its bin/, and QT_QPA_PLATFORM=offscreen
# to run headless (e.g. over SSH).
GW_SH    := $(shell readlink -f "$$(command -v gw_sh)" 2>/dev/null)
GW       = QT_QPA_PLATFORM=offscreen LD_LIBRARY_PATH=$(dir $(GW_SH))../lib $(GW_SH)
LOADER   = openFPGALoader
IVERILOG = iverilog
VVP      = vvp
BIT      = impl/pnr/$(TOP).fs

# fx68k SystemVerilog sources
FX68K  = $(CORE)/fx68k.sv $(CORE)/fx68kAlu.sv $(CORE)/uaddrPla.sv

# Everything build.tcl feeds to Gowin -> editing any of it forces a re-synth
SRCS   = mackerel_f.v pll.v sdram_controller.v sdram_cache.v $(SDRAM)/sdram.v uart.v spi.v $(SPI)/tiny_spi.v timer.v ws2812.v irq_encoder.v bus_watchdog.v boot_signal.v $(FX68K) $(wildcard $(UART)/*.v)
INPUTS = $(SRCS) $(TOP).cst $(TOP).sdc build.tcl microrom.mem nanorom.mem rom.hex

$(BIT): $(INPUTS)
	@test -n "$(GW_SH)" || { echo "gw_sh not found on PATH (add Gowin's IDE/bin)" >&2; exit 1; }
	$(GW) build.tcl

# Load the bitstream into SPI flash (persistent)
flash: $(BIT)
	$(LOADER) -b tangnano20k -f $(BIT)

# Load the bitstream into SRAM (volatile)
prog: $(BIT)
	$(LOADER) -b tangnano20k $(BIT)


timer-test: timer.v timer_tb.v
	$(IVERILOG) -g2012 -Wall -o timer_tb.vvp timer.v timer_tb.v && $(VVP) timer_tb.vvp

cache-test: sdram_cache.v sdram_cache_tb.v
	$(IVERILOG) -g2012 -o sdram_cache_tb.vvp sdram_cache.v sdram_cache_tb.v && $(VVP) sdram_cache_tb.vvp

clean:
	rm -f microrom.mem nanorom.mem *.json *.vvp *.vcd
	rm -rf impl

microrom.mem: $(CORE)/microrom.mem ; cp $< $@
nanorom.mem:  $(CORE)/nanorom.mem ; cp $< $@

.PHONY: flash prog clean test timer-test cache-test
