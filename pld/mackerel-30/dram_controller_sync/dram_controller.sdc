# 33 MHz CPU clock; the 50 MHz DRAM CLK pin is unused
create_clock -name CLK_CPU -period 30.000 [get_ports CLK_CPU]
