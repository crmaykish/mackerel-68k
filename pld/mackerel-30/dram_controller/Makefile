# Quartus II 13.0sp1 tools, found on PATH (add its quartus/bin)

# Project name (without .qpf/.qsf extensions)
PROJECT := dram_controller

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

# Default target: build everything
all: $(TARGET_FILE)

# Step 1: Synthesis
$(PROJECT).map:
	$(MAP) $(PROJECT)

# Step 2: Fitting
$(PROJECT).fit: $(PROJECT).map
	$(FIT) $(PROJECT)

# Step 3: Assembler (bitstream generation)
$(TARGET_FILE): $(PROJECT).fit
	$(ASM) $(PROJECT)
	$(STA) $(PROJECT)

# Step 4: Flash device
flash: $(TARGET_FILE)
	$(PGM) -m jtag -o "p;$(TARGET_FILE)"

# Step 5: Check connected devices
jtag:
	$(JTAGCONFIG)

# Cleanup
clean:
	rm -f *.rpt *.chg *.eqn *.pin *.sof *.pof *.pof.* *.map *.fit *.asm *.sta *.qws *.bak
	rm -rf $(OUTPUT_DIR) db incremental_db

.PHONY: all flash jtag clean
