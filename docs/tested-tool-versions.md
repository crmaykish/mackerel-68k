# Tested Tool Versions

Mackerel is built and tested on Arch Linux (x86-64). These are the tool versions behind the current releases (firmware v0.10.4 and kernel 7.3.8, December 2026). Other versions often work, but these are the ones known to. Each release's README also records the versions it was built with.

For where each tool needs to be installed, see [Tool locations](how-to-compile-everything.md#tool-locations).

## Toolchains

All three toolchains (bare-metal, NOMMU Linux and Mackerel-30 Linux) are built from the crosstool-NG configs in [`tools/`](../tools/); see [Building the Mackerel Toolchains](building-the-mackerel-toolchains.md). The prebuilt archives on the `toolchains-2026-06-06` release are these versions.

| Component | Version |
|---|---|
| GCC | 16.1.0 |
| binutils | 2.46.0 |
| newlib (bare-metal) | 4.6.0 |
| uClibc-ng (Mackerel-08, -10 and -F Linux) | 1.0.54 |
| musl (Mackerel-30 Linux) | 1.2.6 |
| crosstool-NG | 1.28.0 (git `1193ab8`) |

## Programmable Logic and Flashing

| Tool | Version | Used for | Notes |
|---|---|---|---|
| Quartus II | 13.0sp1 (13.0.1 Build 232, Web Edition) | Mackerel-10 and Mackerel-30 CPLDs | The last Quartus that supports the MAX 7000S family (EPM7128S), so newer versions can't build these projects. The Web Edition is free. |
| Gowin EDA | V1.9.11.03 Education | Mackerel-F bitstream | The Education edition is free. Another version may place the design differently, and Mackerel-F's SDRAM timing has depended on placement before, so test a new version on hardware before relying on it. |
| GALasm | 2.1 | Mackerel-08 GAL logic | Built from source: <https://github.com/daveho/GALasm> |
| openFPGALoader | 1.1.1 | Loading the Mackerel-F bitstream | From oss-cad-suite 2026-06-08 |
| Icarus Verilog | 14.0 (development snapshot) | Mackerel-F RTL testbenches (optional) | From oss-cad-suite 2026-06-08 |
| minipro | 0.7.4 | Flashing ROMs and GALs with a TL866II+ | |

## Linux

| Tool | Version | Used for |
|---|---|---|
| Linux | 7.3.8 | The `mackerel` branch of [mackerel-linux](https://github.com/crmaykish/mackerel-linux) |
| BusyBox | 1.36.1 | Downloaded by `build_busybox.sh` |
| genromfs | 0.5.2 | The ROMfs root filesystems (Mackerel-08, -10 and -F) |
| dosfstools | 4.2 | The FAT16 boot partition on cards |
| e2fsprogs | 1.47.4 | The ext4 partition on cards |
| parted | 3.8 | Partitioning cards |
| mtools | 4.0.50 | Building release card images |
| Python | 3.14 | `tools/netboot_server.py` (standard library only) |
| lrzsz | 0.13.1 | YMODEM transfers (optional) |

## Hardware Design Files

| Tool | Version | Notes |
|---|---|---|
| KiCad | 10.0 | The board designs open in KiCad 10. The published gerbers were checked against KiCad 10.0.8 exports. |
