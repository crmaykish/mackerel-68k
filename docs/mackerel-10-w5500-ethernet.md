# Mackerel-10 W5500 Ethernet

Mackerel-10 has no Ethernet on the PCB, but its system controller CPLD contains an SPI
master, and the pins it uses are broken out to headers. Wire a W5500 Ethernet module to
those headers with jumper wires (directly, or through a breadboard) and the board gets a
network connection: the bootloader can `netboot` a kernel in seconds and Linux brings up
`eth0` with DHCP, a telnet server and a small web page, plus some basic tools - ping, wget,
etc.

This is more of a fun bonus rather than a deliberate design, but it works pretty well
and Ethernet opens up a lot of options. The bootloader and the Linux kernel both support it
out of the box (current releases). Nothing changes if you don't have a W5500, you'll just
get Linux without a network connection.

**Keep it off the internet.** This is a toy for a trusted home network, and none of it was
built with security in mind.

## What you need

- A **Mackerel-10 v1.2** with the system controller CPLD and bootloader ROMs from a
  current firmware release. The SPI master is part of the system controller image (both the
  `classic` and `sec` variants), and the `netboot` command is part of the bootloader.
- A **W5500 module**: the generic WIZnet W5500 breakout modules should work. I've tested
  with the green plug-in style boards, but anything else that brings out the W5500's SPI pins,
  `INT`, `RST` and power should work.
- **Eight female-female jumper wires**, or a breadboard and male-female wires.
- An Ethernet cable to the same network as your PC.

## Wiring

The signals are on three headers:

- **J2**, the 2x3 header next to the system controller CPLD, labelled `GP0`-`GP3`.
  It carries the four SPI lines and a ground.
- **J13**, the 40-pin expansion header - interrupt and reset pins.
- **J12**, the 2x3 power header next to the AMS1117 regulator - 3.3v and ground.

| Signal | Mackerel-10 pin | Silkscreen | W5500 module pin |
|---|---|---|---|
| SPI clock | J2 pin 6 | `GP3` | `SCLK` |
| MOSI | J2 pin 5 | `GP2` | `MOSI` |
| MISO | J2 pin 4 | `GP1` | `MISO` |
| Chip select | J2 pin 3 | `GP0` | `SCS` (or `CS`, `SS`) |
| Ground | J2 pin 2 | `GND` | `GND` |
| Interrupt | J13 pin 5 | `IRQ` | `INT` |
| Reset | J13 pin 39 | `RST` | `RST` |
| 3.3 V power | J12 pin 1, 3 or 5 | `3V3` | `3.3V` (or `VCC`) |

Module pinouts differ, so go by the signal names printed on your module. **J2 pin 1 is
5 V**: don't connect it to the module's 3.3 V pin.

A few notes on the electrical side:

- **Power the module from 3.3 V.** If your module has a 5 V input with its own regulator,
  you can feed that from J2 pin 1 instead.
- **No level shifting is needed.** The CPLD's 5 V outputs go straight into the W5500, whose
  inputs are 5 V tolerant, and the CPLD reads the W5500's 3.3 V `MISO` and `INT` outputs
  without trouble.
- **Don't leave `RST` floating.** Connect it to Mackerel's reset pin and it resets cleanly
  with the rest of the system.
- **Keep the wires short and use the ground on J2.** The bootloader runs the SPI clock at
  half the oscillator frequency, which is fast for jumper wires. The ground pin sits in the
  same header as the four SPI lines, which gives them a short return path. If you see basic
  functionality, but failing transfers, double check your wiring and grounding.

## Confirming the wiring

The quickest check is the bootloader's `netboot` command, even without a server running.
If the SPI link is broken it stops at once with `ERROR: W5500 not detected (VERSIONR != 0x04)`.
If it gets as far as `Board 192.168.1.199, connecting to 192.168.1.200:5000 ...`, the
W5500 is answering.

For a more detailed report, the `w5500test` RAM program reads the W5500's version register
at a slow SPI clock and says what it saw:

```sh
cd firmware
make clean && make BOARD=mack10 w5500test.bin
```

Load it with the bootloader's `ymodem` command and start it with `run`. It prints `PASS`
when the version register reads `0x04`. A reading of `0x00` means no data is coming back on
MISO (check `MISO`, `SCS`, power, ground and `RST`); any other value points at the clock or
data wiring.

## Netboot

`netboot` loads `IMAGE.BIN` over Ethernet from a small server on your PC. Run the server
from the kernel build tree. It re-reads `image.bin` on every connection, so you can rebuild
the kernel and netboot again without restarting it:

```sh
cd mackerel-linux
/path/to/mackerel-68k/tools/netboot_server.py
```

Then run `netboot` at the bootloader prompt with your PC's address:

```
> netboot 192.168.0.20
```

The board gives itself host number 199 on the server's network (`192.168.0.199` here). To
choose its address yourself, add it after the server's: `netboot 192.168.0.20 192.168.0.50`.
With no addresses, `netboot` uses server `192.168.1.200` and board `192.168.1.199`. The
bootloader prints the addresses it uses before it connects. Bootloaders older than v0.10.6
ignore the addresses and always use those defaults.

The bootloader doesn't use DHCP, so the board's address must be free, and it must be on
the same network as the PC: the board talks to the server directly, never through a
router. The MAC address is `02:4d:4b:52:10:01` and the server port is 5000, both set in
[`netboot.c`](../firmware/netboot.c).

## Linux

The Mackerel-10 kernel needs no configuration for the W5500: `mackerel10_defconfig`
includes the tiny_spi SPI master and the WIZnet driver, and the board code describes the
chip and its interrupt. Build and boot Linux as described in
[Building and Booting Linux on Mackerel](building-linux-for-mackerel.md), then look for
`eth0` in the boot log.

At startup, init brings `eth0` up with MAC address `02:4d:4b:52:10:01`, asks for an
address over DHCP and starts `telnetd`, so once the board has an address you can log in
with `telnet` (a root shell, no password). `ping`, `wget` and the other BusyBox network
tools work too.

It also starts a small web server. Open `http://<board address>/` in a browser (Lynx works
too) for a page with live numbers from the board: load, memory, uptime and so on. The
page is a shell script, `www/cgi-bin/index.cgi` in the `mackerel-linux` repo. Anything else
you put in `www/` is served as well after you rebuild the root filesystem and kernel image.

Without a module, the driver doesn't find the chip, there is no `eth0`, and init reports
that DHCP failed. The rest of the system boots as usual.

On a classic 68000 or 68010 at 10 MHz, heavy disk and network traffic at the same time can
make the driver report a transmit timeout (`NETDEV WATCHDOG`). It recovers by itself and no
data is lost, but downloads nearly stop while the disk is busy. A 68SEC000 at 33 MHz
doesn't have this problem.
