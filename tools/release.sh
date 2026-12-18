#!/usr/bin/env bash
#
# Rebuilds every flashable artifact from source
#
# Artifacts:
#   mackerel-08-bootloader-*.bin
#   mackerel-08-{address,interrupt,dtack}-decoder-*.jed
#   mackerel-10-bootloader-{upper,lower}-*.bin
#   mackerel-30-bootloader-*.bin
#   mackerel-{10,30}-{system,dram}-controller-*.pof
#   mackerel-f-bootloader-*.bin + mackerel-f-*.fs
#   licenses/
#   sources/ (third-party cores at their pinned commits)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
FW="$REPO/firmware"

# Tools are found on PATH. The bare-metal toolchain may also be in crosstool-ng's default location.
command -v m68k-mackerel-elf-gcc >/dev/null || export PATH="$PATH:$HOME/x-tools/m68k-mackerel-elf/bin"
if ! command -v m68k-mackerel-elf-gcc >/dev/null; then
    echo "ERROR: m68k-mackerel-elf-gcc not found on PATH or in ~/x-tools/m68k-mackerel-elf/bin" >&2
    exit 1
fi
# The toolchain's install directory, where crosstool-ng keeps its licences and newlib's headers
TC_DIR="$(dirname "$(dirname "$(readlink -f "$(command -v m68k-mackerel-elf-gcc)")")")"

# Version from the firmware, dated today; output always goes to dist/.
VERSION="$(grep -oE '#define VERSION "[^"]+"' "$FW/bootloader.c" | grep -oE '[0-9][^"]*')"
[ -z "$VERSION" ] && { echo "ERROR: could not read VERSION from bootloader.c"; exit 1; }
STAMP="v$VERSION-$(date +%Y-%m-%d)"
STAGE="$REPO/dist/mackerel-firmware-$STAMP"

# Releases must build from a committed tree, so the commit named in the README is the
# complete source. Untracked files (local notes, dist/) are fine.
DIRTY="$(git -C "$REPO" status -uno --porcelain 2>/dev/null)"
if [ -n "$DIRTY" ]; then
    echo "ERROR: repo has uncommitted tracked changes; the release would not match its commit." >&2
    echo "       Commit or stash these, then re-run:" >&2
    git -C "$REPO" status -uno --short >&2
    exit 1
fi
COMMIT="$(git -C "$REPO" rev-parse --short=12 HEAD)"
# Build dates (the bootloader banner's __DATE__/__TIME__) come from the commit, not the clock,
# so rebuilding a release's commit gives byte-identical images. GCC prints this time in UTC.
export SOURCE_DATE_EPOCH="$(git -C "$REPO" log -1 --format=%ct HEAD)"
CORES="$REPO/pld/mackerel-f/cores"

STAGED=0
FAILED=0
have() { echo "  [ok]   $1"; STAGED=$((STAGED + 1)); }
fail() { echo "  [FAIL] $*" >&2; FAILED=$((FAILED + 1)); }

stage() {
    local src="$1" name="$2"
    if [ -f "$src" ] && install -m 0644 "$src" "$STAGE/$name"; then have "$name"; else fail "$name -- could not stage from $src"; fi
}

# Build one board/variant bootloader and stage its image(s).
#   $1 board id  $2 nn  $3 variant label  $4 make SRAM arg  $5 split(1=upper/lower)
build_bootloader() {
    local board="$1" nn="$2" variant="$3" sramarg="$4" split="$5"
    local vpart=""; [ -n "$variant" ] && vpart="-$variant"
    local targets="bootloader.bin"
    [ "$split" = 1 ] && targets="$targets bootloader-upper.bin bootloader-lower.bin"
    local log="/tmp/rel_${board}_${variant:-x}.log"
    echo "  building mackerel-$nn bootloader ${variant:+($variant) }..."
    if ! ( make -C "$FW" clean && make -C "$FW" BOARD="$board" $sramarg $targets ) >"$log" 2>&1; then
        fail "mackerel-$nn$vpart bootloader -- build failed (see $log)"
        return
    fi
    stage "$FW/bootloader.bin" "mackerel-$nn-bootloader$vpart-$STAMP.bin"
    if [ "$split" = 1 ]; then
        stage "$FW/bootloader-upper.bin" "mackerel-$nn-bootloader$vpart-upper-$STAMP.bin"
        stage "$FW/bootloader-lower.bin" "mackerel-$nn-bootloader$vpart-lower-$STAMP.bin"
    fi
}

# Build one Quartus CPLD project and stage its .pof.
#   $1 project dir (rel to repo)  $2 project/pof basename  $3 release name  $4 extra make args
build_cpld() {
    local dir="$1" proj="$2" name="$3" margs="${4:-}"
    if ! command -v quartus_map >/dev/null; then
        fail "$name -- Quartus (quartus_map) not found on PATH"; return
    fi
    local log="/tmp/rel_cpld_$(echo "$name" | tr -c 'A-Za-z0-9' _).log"
    if [ -x "$REPO/$dir/get_cores.sh" ] && ! "$REPO/$dir/get_cores.sh" --check >"$log" 2>&1; then
        fail "$name -- cores not at their pinned commits (see $log)"; return
    fi
    echo "  building $name (Quartus)..."
    if ( make -C "$REPO/$dir" clean && make -C "$REPO/$dir" $margs ) >"$log" 2>&1; then
        stage "$REPO/$dir/output_files/$proj.pof" "$name"
    else
        fail "$name -- Quartus build failed (see $log)"
    fi
}

# Mackerel-08 GAL glue logic: three 22V10 JEDEC files from one galasm build.
build_gal() {
    if ! command -v galasm >/dev/null; then
        fail "mackerel-08 GAL logic -- galasm not found on PATH"; return
    fi
    local dir="$REPO/pld/mackerel-08"
    echo "  building mackerel-08 GAL logic (galasm)..."
    if ( make -C "$dir" clean && make -C "$dir" ) >/tmp/rel_gal.log 2>&1; then
        stage "$dir/address_decoder.jed"   "mackerel-08-address-decoder-$STAMP.jed"
        stage "$dir/interrupt_decoder.jed" "mackerel-08-interrupt-decoder-$STAMP.jed"
        stage "$dir/dtack_decoder.jed"     "mackerel-08-dtack-decoder-$STAMP.jed"
    else
        fail "mackerel-08 GAL logic -- galasm build failed (see /tmp/rel_gal.log)"
    fi
}

# Mackerel-F: bootloader image + full FPGA bitstream (bootloader baked in).
build_mackf() {
    echo "  building mackerel-f bootloader..."
    if ! ( make -C "$FW" clean && make -C "$FW" BOARD=mackf bootloader.hex ) >/tmp/rel_mackf.log 2>&1; then
        fail "mackerel-f bootloader -- build failed (see /tmp/rel_mackf.log)"; return
    fi
    stage "$FW/bootloader.bin" "mackerel-f-bootloader-$STAMP.bin"

    if ! command -v gw_sh >/dev/null; then
        fail "mackerel-f bitstream -- Gowin (gw_sh) not found on PATH"; return
    fi
    if ! "$REPO/pld/mackerel-f/get_cores.sh" --check >/tmp/rel_cores.log 2>&1; then
        fail "mackerel-f bitstream -- cores not at their pinned commits (see /tmp/rel_cores.log)"; return
    fi
    echo "  synthesizing mackerel-f bitstream (Gowin)..."
    cp "$FW/bootloader.hex" "$REPO/pld/mackerel-f/rom.hex"
    if ( cd "$REPO/pld/mackerel-f" && make ) >/tmp/rel_mackf_synth.log 2>&1; then
        stage "$REPO/pld/mackerel-f/impl/pnr/mackerel_f.fs" "mackerel-f-$STAMP.fs"
        # Gowin writes the build's wall-clock time into a header comment; use the commit's time
        local fs="$STAGE/mackerel-f-$STAMP.fs" when
        when="$(date -u -d "@$SOURCE_DATE_EPOCH" '+%a %b %e %T %Y')"
        [ -f "$fs" ] && sed -i "s|^//Created Time: .*|//Created Time: $when|" "$fs"
    else
        fail "mackerel-f bitstream -- Gowin synth failed (see /tmp/rel_mackf_synth.log)"
    fi
}

# --- Build ------------------------------------------------------------------
echo "==> Mackerel-68k firmware+logic release $STAMP -> $STAGE"
rm -rf "$STAGE"; mkdir -p "$STAGE"

echo "-- bootloaders --"
build_bootloader mack08 08 "" "" 0
build_bootloader mack10 10 "" "" 1
build_bootloader mack30 30 "" "" 0

echo "-- glue logic --"
build_gal
# Mackerel-10 system controller: classic (68000/010, 20 MHz oscillator ÷2) vs SEC (68SEC000, 33 MHz oscillator)
build_cpld pld/mackerel-10/system-controller system-controller "mackerel-10-system-controller-classic-$STAMP.pof" "SEC=no"
build_cpld pld/mackerel-10/system-controller system-controller "mackerel-10-system-controller-sec-$STAMP.pof" "SEC=yes"
build_cpld pld/mackerel-10/dram_controller   dram_controller   "mackerel-10-dram-controller-$STAMP.pof"
# Mackerel-30
build_cpld pld/mackerel-30/system_controller system_controller "mackerel-30-system-controller-$STAMP.pof"
build_cpld pld/mackerel-30/dram_controller   dram_controller   "mackerel-30-dram-controller-$STAMP.pof"

echo "-- Mackerel-F --"
build_mackf

# Licence texts for everything the artifacts contain. The toolchain's are installed by
# crosstool-ng under share/licenses. The OpenCores cores carry their notice in each
# source file's header; that block must accompany any derivative work.
echo "-- licences --"
TCLIC="$TC_DIR/share/licenses"
mkdir -p "$STAGE/licenses"
stage "$REPO/LICENSE"                         "licenses/mackerel-68k-MIT.txt"
stage "$TCLIC/newlib/COPYING.NEWLIB"          "licenses/newlib-COPYING.NEWLIB.txt"
stage "$TCLIC/gcc/COPYING3"                   "licenses/gcc-GPL-3.0.txt"
stage "$TCLIC/gcc/COPYING.RUNTIME"            "licenses/gcc-runtime-library-exception.txt"
stage "$TCLIC/newlib/COPYING.LIB"             "licenses/LGPL-2.1.txt"
stage "$CORES/fx68k/LICENSE"                  "licenses/fx68k-GPL-3.0.txt"
stage "$CORES/sdram-tang-nano-20k/LICENSE"    "licenses/sdram-tang-nano-20k-Apache-2.0.txt"
opencores_notice() {
    local src="$CORES/$1" name="licenses/$2"
    awk '{print} /lgpl\.shtml/{n=NR} n&&NR>=n+2{exit}' "$src" >"$STAGE/$name" 2>/dev/null
    if grep -q 'Lesser General Public' "$STAGE/$name"; then have "$name"; else fail "$name -- no licence header in $src"; fi
}
opencores_notice uart16550/rtl/verilog/uart_top.v "uart16550-NOTICE.txt"
opencores_notice tiny_spi/rtl/verilog/tiny_spi.v  "tiny_spi-NOTICE.txt"

# Source for the third-party cores at their pinned commits. The GPL/LGPL need it to stay
# available alongside the bitstream and .pof, and the upstream repos aren't ours to keep online.
echo "-- core sources --"
mkdir -p "$STAGE/sources"
core_src() {
    local dir="$1" name="$2" rev out
    rev="$(git -C "$dir" rev-parse --short=12 HEAD 2>/dev/null)" || { fail "sources/$name -- $dir is not a git checkout"; return; }
    out="sources/$name-$rev.tar.gz"
    # The Mackerel-10 tiny_spi is normally pinned to the same commit as Mackerel-F's
    [ -f "$STAGE/$out" ] && return
    if git -C "$dir" archive --format=tar.gz --prefix="$name-$rev/" -o "$STAGE/$out" HEAD; then have "$out"; else fail "$out -- git archive failed in $dir"; fi
}
for c in fx68k uart16550 tiny_spi sdram-tang-nano-20k; do core_src "$CORES/$c" "$c"; done
core_src "$REPO/pld/mackerel-10/system-controller/cores/tiny_spi" tiny_spi

if [ "$FAILED" -gt 0 ]; then
    echo
    echo "==================================================================="
    echo "  RELEASE ABORTED: $FAILED subtask(s) did not build cleanly."
    echo "  No release produced ($STAGED built artifact(s) discarded)."
    echo "  See the /tmp/rel_*.log files for details."
    echo "==================================================================="
    rm -rf "$STAGE"
    exit 1
fi

# --- README + checksums (only reached on a fully clean build) ---------------
cat >"$STAGE/README.md" <<'EOF'
# Mackerel 68k firmware release (@STAMP@)

Prebuilt, flashable artifacts for the [Mackerel 68k](https://github.com/crmaykish/mackerel-68k)
boards: bootloader ROM images, GAL/CPLD glue logic, and the Mackerel-F FPGA bitstream.

## Bootloaders

Flash the `.bin` images to the ROM chips with `minipro` or similar programmer.

| Board | Image | ROM chips |
|-------|-------|-----------|
| Mackerel-08 | `mackerel-08-bootloader-@STAMP@.bin` | one |
| Mackerel-10 | `mackerel-10-bootloader-{upper,lower}-@STAMP@.bin` | **two** |
| Mackerel-30 | `mackerel-30-bootloader-@STAMP@.bin` | one |
| Mackerel-F  | (in the FPGA bitstream, below) | — |

- **Mackerel-08 running Linux: flash the kernel release's `mackerel-08-rom-*.bin` instead.**
  That image holds a bootloader plus the read-only root filesystem Linux mounts from the ROM.
  Flashing the bootloader image here on its own erases that root, and the kernel panics at
  boot with "Unable to mount root fs".
- **Mackerel-10 uses two ROMs** — the `-upper-`/`-lower-` halves; the non-suffixed image
  is the combined one (reference only).

## GAL glue logic (Mackerel-08)

Three GAL22V10 chips — flash the `.jed` files with `minipro`

| Chip | Image |
|------|-------|
| Address decoder   | `mackerel-08-address-decoder-@STAMP@.jed` |
| Interrupt decoder | `mackerel-08-interrupt-decoder-@STAMP@.jed` |
| DTACK decoder     | `mackerel-08-dtack-decoder-@STAMP@.jed` |

## CPLD glue logic (Mackerel-10 / Mackerel-30)

Flash the `.pof` images over JTAG with a USB Blaster (`quartus_pgm`, or the per-project
`make flash`):

| Board | Image | Notes |
|-------|-------|-------|
| Mackerel-10 | `mackerel-10-system-controller-classic-@STAMP@.pof` | **classic 68000/68010**: 20 MHz oscillator, CPU at 10 MHz. Not for a faster oscillator: rebuild with `make OSC_HZ=...` |
| Mackerel-10 | `mackerel-10-system-controller-sec-@STAMP@.pof` | **68SEC000 adapter**: 33 MHz oscillator, CPU at 33 MHz |
| Mackerel-10 | `mackerel-10-dram-controller-@STAMP@.pof` | |
| Mackerel-30 | `mackerel-30-system-controller-@STAMP@.pof` | |
| Mackerel-30 | `mackerel-30-dram-controller-@STAMP@.pof` | |

Flashing the `sec` build on a real 68000/010 makes it run at about 3x its rated speed. Don't do that. The DRAM controller is the
same for both.

## Mackerel-F (FPGA)

The whole system runs inside a Tang Nano 20k with the bootloader baked into the FPGA ROM,
so the release ships the **full bitstream** `mackerel-f-@STAMP@.fs` (the
`mackerel-f-bootloader-@STAMP@.bin` is the raw bootloader, for reference). Load with
[`openFPGALoader`](https://github.com/trabucayre/openFPGALoader):

```sh
openFPGALoader -b tangnano20k -f mackerel-f-@STAMP@.fs   # -f = persist to SPI flash
```

## Source and licences

Built from [mackerel-68k](https://github.com/crmaykish/mackerel-68k) commit `@COMMIT@`.
The Mackerel firmware and logic are under the MIT licence (`licenses/mackerel-68k-MIT.txt`).

The bootloaders are linked with newlib @NEWLIB@ (BSD-style licences, listed in
`licenses/newlib-COPYING.NEWLIB.txt`) and libgcc (GPL-3.0 with the GCC Runtime Library
Exception: `licenses/gcc-GPL-3.0.txt`, `licenses/gcc-runtime-library-exception.txt`).
All licence texts are in `licenses/`.

The Mackerel-F bitstream also contains these third-party cores, fetched by
`pld/mackerel-f/get_cores.sh` at the commits it pins:

| Core | Upstream | Commit | Licence | Licence files |
|------|----------|--------|---------|---------------|
| fx68k (68000 CPU) | <https://github.com/ijor/fx68k> | `@FX68K@` | GPL-3.0 | `fx68k-GPL-3.0.txt` |
| uart16550 (console UART) | <https://github.com/freecores/uart16550> | `@UART16550@` | LGPL-2.1 or later | `uart16550-NOTICE.txt`, `LGPL-2.1.txt` |
| tiny_spi (SD and Ethernet SPI) | <https://github.com/freecores/tiny_spi> | `@TINY_SPI@` | LGPL-2.1 or later | `tiny_spi-NOTICE.txt`, `LGPL-2.1.txt` |
| sdram-tang-nano-20k (SDRAM controller) | <https://github.com/nand2mario/sdram-tang-nano-20k> | `@SDRAM@` | Apache-2.0 | `sdram-tang-nano-20k-Apache-2.0.txt` |

fx68k is GPL-3.0, so the bitstream as a whole is distributed under the GPL-3.0. Its
complete source is the mackerel-68k commit and the core commits above. The cores' source at
those commits is also in `sources/`.

The Mackerel-10 system controller (both `.pof` variants) contains tiny_spi as its W5500
SPI master, fetched by `pld/mackerel-10/system-controller/get_cores.sh` at commit
`@M10_TINY_SPI@` (LGPL-2.1 or later: `tiny_spi-NOTICE.txt`, `LGPL-2.1.txt`; source in `sources/`).

Tools: @GCC@; galasm (@GALASM@); Quartus II @QUARTUS@; Gowin EDA @GOWIN@.

## Verify

```sh
sha256sum -c SHA256SUMS
```

The build is reproducible: the bootloader banner's build date and the bitstream's
`Created Time` header are the commit's time (UTC), not the build time, so running
`tools/release.sh` on the same commit with the same tools gives the same files.
EOF

# A core checkout's commit, or "unknown" if it isn't a git checkout
core_rev() { git -C "$1" describe --always --abbrev=12 --dirty 2>/dev/null || echo unknown; }
NEWLIB="$(grep -rhoE --include=_newlib_version.h '_NEWLIB_VERSION "[^"]+"' "$TC_DIR" 2>/dev/null | head -1 | cut -d'"' -f2)"
GCC="$(m68k-mackerel-elf-gcc --version 2>/dev/null | head -1)"
GALASM="$(galasm 2>&1 | head -1)"
QUARTUS="$(quartus_map --version 2>/dev/null | grep -m1 -oE 'Version [0-9.]+ Build [0-9]+' | sed 's/^Version //')"
GOWIN="$(grep -m1 'Tool Version' "$REPO/pld/mackerel-f/impl/pnr/mackerel_f.rpt.txt" 2>/dev/null | sed 's/.*: *//')"
# Values never contain "|", so it is safe as the sed delimiter
sed -i -e "s|@STAMP@|$STAMP|g" -e "s|@COMMIT@|$COMMIT|g" -e "s|@NEWLIB@|${NEWLIB:-unknown}|g" \
    -e "s|@FX68K@|$(core_rev "$CORES/fx68k")|g" -e "s|@UART16550@|$(core_rev "$CORES/uart16550")|g" \
    -e "s|@TINY_SPI@|$(core_rev "$CORES/tiny_spi")|g" -e "s|@SDRAM@|$(core_rev "$CORES/sdram-tang-nano-20k")|g" \
    -e "s|@M10_TINY_SPI@|$(core_rev "$REPO/pld/mackerel-10/system-controller/cores/tiny_spi")|g" \
    -e "s|@GCC@|${GCC:-unknown}|g" -e "s|@GALASM@|${GALASM:-unknown}|g" \
    -e "s|@QUARTUS@|${QUARTUS:-unknown}|g" -e "s|@GOWIN@|${GOWIN:-unknown}|g" "$STAGE/README.md"

# GitHub release files have no folders, so list the sources by name only
( cd "$STAGE" && sha256sum *.bin *.jed *.pof *.fs sources/*.tar.gz | sed 's#  sources/#  #' > SHA256SUMS )

echo
echo "==================================================================="
echo "  Mackerel-68k firmware+logic release $STAMP"
echo "  staging: $STAGE"
echo "  artifacts: $STAGED staged (all built cleanly)"
echo "==================================================================="
