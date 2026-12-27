# Building Baremetal Programs (the bootloader), GAL and CPLD Logic

This document describes building the bootloader and other bare metal programs from source. This process requires a Linux PC, ideally a Debian derivative or Arch.

NOTE: Make sure you have the [toolchain](building-the-mackerel-toolchains.md) set up before building code.

## Tool locations

Every build finds its tools on your `PATH` (for the versions known to work, see [Tested Tool Versions](tested-tool-versions.md)):

| Tool | Used for | Add to `PATH` |
|---|---|---|
| `m68k-mackerel-elf-` toolchain | The bootloader and other bare-metal programs | Its `bin/`. Not needed if it is in `~/x-tools/m68k-mackerel-elf/` (crosstool-ng's default, and where the prebuilt toolchains are extracted): the build looks there too. |
| `galasm` | Mackerel-08 GAL logic | Wherever you installed it |
| Quartus II 13.0sp1 | Mackerel-10 and Mackerel-30 CPLDs | `quartus/bin` |
| Gowin EDA (`gw_sh`) | The Mackerel-F bitstream | `IDE/bin` |
| `openFPGALoader`, `iverilog`/`vvp` | Loading the Mackerel-F bitstream; the RTL testbenches | e.g. [oss-cad-suite](https://github.com/YosysHQ/oss-cad-suite-build)'s `bin/` |

For example, with each tool in its default location under your home directory:

```sh
export PATH="$PATH:$HOME/altera/13.0sp1/quartus/bin:$HOME/Gowin_EDA/IDE/bin:$HOME/oss-cad-suite/bin"
```

Append them, as above, rather than putting them first: Quartus and oss-cad-suite ship their own copies of a few common programs (`tclsh`, `lsusb`, `dot`), and appending keeps your system's versions in front. Put the line where non-interactive shells see it too (for zsh, `~/.zshenv`), so scripts and SSH sessions find the same tools.

## Build the Bootloader

Once you have the cross-compiler built and installed, the bootloader and other programs can be compiled by running `make` from the [firmware](../firmware/) folder. By default, this will create programs for Mackerel-30. To build for other boards, use the `BOARD` flag with `mack08`, `mack10`, or `mackf` (the Tang Nano FPGA), e.g. `make BOARD=mack08`. Note: object files don't encode the board, so run `make clean` when switching boards.

## Running From ROM vs. RAM

The bootloader runs from ROM. When compiled, `minipro` can be used with a TL866II-style programmer to flash the resulting `bootloader.bin` file to the ROM chip. On powerup, Mackerel should run it immediately.

On Mackerel-10, the bootloader is split into `-upper.bin` and `-lower.bin` files for the two ROM chips. They should both be flashed each time the bootloader code changes.

All other bare-metal programs are loaded into RAM over serial. Run the bootloader's `ymodem` command, send the program's `.bin` file with a YMODEM sender (e.g. `lrzsz-sb --ymodem -k -b program.bin`), then `run` will start execution.

See the firmware [Makefile](../firmware/Makefile) for all the specifics.

## Building GAL Logic

This only applies to Mackerel-08 which implements all of its programmable logic on three 22V10 GAL chips. The logic equations for these are defined in the [PLD directory](../pld/mackerel-08/). Compiling them into JED files requires the [galasm tool](https://github.com/daveho/GALasm). There's a [Makefile](../pld/mackerel-08/Makefile) in the PLD directory to build all of these JEDs, just run `make`.

They are also flashed using `minipro` and a compatible programmer.

## Building and Flashing the CPLDs

Mackerel-10 and Mackerel-30 both implement glue logic and a DRAM controller on two separate CPLDs. Building and flashing these projects requires Altera Quartus 13.0sp1 and an Altera USB blaster (or clone). The Linux version of this old Quartus application still installs and runs for the most part on modern Linux, but it's a buggy mess and the UI is terrible. I have created Makefiles for each of the CPLD projects. It's much more tolerable to edit the Verilog and pin mappings in a nice editor and then use the Makefiles to compile and flash (`make` and `make flash` respectively) with the command line tools.

For a Mackerel-10 with a 68SEC000, build the system controller with `make SEC=yes`. Plain `make` is for a classic 68000 or 68010.

The Makefiles run the Quartus command-line tools (`quartus_map`, `quartus_pgm`, ...) from your `PATH`, so add Quartus's `quartus/bin` directory to it (see [Tool locations](#tool-locations)).

The Mackerel-10 system controller uses the OpenCores tiny_spi core as its W5500 SPI master. It isn't stored in this repo: run `./get_cores.sh` in [`pld/mackerel-10/system-controller`](../pld/mackerel-10/system-controller/) once before building, which clones it into `cores/` at the commit the released `.pof` was built and tested with. `./get_cores.sh --check` reports whether an existing checkout still matches that commit.

Note: JTAG setup can be tricky. You may need to manually run `jtagd` (in the same `quartus/bin`) before the USB blaster is detected.

## Building the Mackerel-F FPGA Bitstream

Mackerel-F is different - the whole system (CPU, glue logic, memory controller, and peripherals) is FPGA logic synthesized for a Tang Nano 20k. The bootloader is built as a bare-metal program (`make BOARD=mackf bootloader.hex`) and then baked into the bitstream as on-chip ROM. Building the bitstream uses Gowin EDA and `openFPGALoader` rather than minipro. See [Building and Running Mackerel-F (FPGA)](building-and-running-mackerel-f.md) for the full flow.
