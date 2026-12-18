# Quartus II 13.0sp1 tools, found on PATH (add its quartus/bin)

# Project name (without .qpf/.qsf extensions)
PROJECT := system-controller

# Output directory for compiled files
OUTPUT_DIR := output_files

# Programming file extension (for CPLDs, usually .pof; for FPGAs, .sof)
TARGET_FILE := $(OUTPUT_DIR)/$(PROJECT).pof

# Tools
MAP := quartus_map
FIT := quartus_fit
ASM := quartus_asm
STA := quartus_sta
PGM := quartus_pgm
JTAGCONFIG := jtagconfig

# Board settings:
# SEC: no (default) - 68000/68010 CPU running at half the oscillator frequency
#      yes - 68SEC000 CPU running at the full oscillator frequency
# OSC_HZ: the CPU oscillator frequency in Hz

SEC ?= no
ifeq ($(SEC),yes)
OSC_HZ ?= 33000000
MAP_ARGS := --verilog_macro=SEC=1
else
OSC_HZ ?= 20000000
endif
MAP_ARGS += --verilog_macro=OSC_HZ=$(OSC_HZ)
# The timing constraints (system-controller.sdc) read it too
export OSC_HZ

# Default target: build everything
all: $(TARGET_FILE)

# Step 1: Synthesis
$(PROJECT).map:
	@test -d cores/tiny_spi || { echo "cores/tiny_spi is missing: run ./get_cores.sh first" >&2; exit 1; }
	@echo ">> SEC=$(SEC), oscillator $(OSC_HZ) Hz"
	$(MAP) $(MAP_ARGS) $(PROJECT)

# Step 2: Fitting
$(PROJECT).fit: $(PROJECT).map
	$(FIT) $(PROJECT)

# Step 3: Assembler (bitstream generation)
$(TARGET_FILE): $(PROJECT).fit
	$(ASM) $(PROJECT)
	$(STA) $(PROJECT)

# Step 4: Flash device
flash:
	@test -f $(TARGET_FILE) || { echo "No bitstream -- run 'make [SEC=yes]' first" >&2; exit 1; }
	$(PGM) -m jtag -o "p;$(TARGET_FILE)"

# Step 5: Check connected devices
jtag:
	$(JTAGCONFIG)

# Cleanup
clean:
	rm -f *.rpt *.chg *.eqn *.pin *.sof *.pof *.pof.* *.map *.fit *.asm *.sta
	rm -rf $(OUTPUT_DIR) db incremental_db

.PHONY: all flash jtag clean
