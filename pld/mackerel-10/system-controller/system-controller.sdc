# The oscillator, which is the CPU clock with SEC=yes. The Makefile passes its frequency (OSC_HZ);
# without it (Quartus run by hand) the fastest default, 33 MHz, is assumed.
set osc_hz [expr {[info exists ::env(OSC_HZ)] ? $::env(OSC_HZ) : 33000000}]
create_clock -name CLK -period [format %.3f [expr {1e9 / $osc_hz}]] [get_ports CLK]
set cpu_clocks {CLK}

# Without SEC the CPU clock is the oscillator divided by two in clock_gen
if {[get_collection_size [get_registers -nowarn {*cg1|clk_buf}]] > 0} {
	create_generated_clock -name CLK_CPU -source [get_ports CLK] -divide_by 2 [get_registers {*cg1|clk_buf}]
	lappend cpu_clocks CLK_CPU
}

# /AS clocks the boot shadow counter; it has no fixed relation to the others
create_clock -name AS_n -period 100 [get_ports AS_n]
set_clock_groups -asynchronous -group $cpu_clocks -group {AS_n}

# The NIC CS and IRQ mask registers are written on two consecutive clocks (reg_wr), so the second
# write gives their enable two clocks to settle
set_multicycle_path -setup -end 2 -from [get_registers {*wait_cnt*}] -to [get_registers {*spi1|intc* *spi1|nic_cs*}]
set_multicycle_path -hold -end 1 -from [get_registers {*wait_cnt*}] -to [get_registers {*spi1|intc* *spi1|nic_cs*}]
