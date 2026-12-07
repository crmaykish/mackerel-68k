#!/usr/bin/env bash
# Clone the external soft cores used by Mackerel-F, each at a pinned commit.
#
#   ./get_cores.sh          clone any missing core at its pinned commit
#   ./get_cores.sh --check  exit 1 unless every core is present, at its pinned commit,
#                           and has no modified files (tools/release.sh runs this)
#
# The pins are the commits the current bitstream was built and tested with. To move a
# core forward, check out the new commit in cores/<name>, rebuild and test on hardware,
# then update its pin here.

set -euo pipefail

# Clone into the cores directory regardless of where this script is called from.
CORES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/cores"

CHECK=0
if [ "${1:-}" = "--check" ]; then
    CHECK=1
elif [ $# -gt 0 ]; then
    echo "usage: $0 [--check]" >&2
    exit 2
fi
BAD=0

# core <name> <url> <commit> -- clone into $CORES_DIR/<name> and check out <commit>.
# An existing checkout is never changed: if it is on another commit you get a warning
# (or, with --check, a failure).
core() {
    local name="$1" url="$2" commit="$3" dest="$CORES_DIR/$1" have
    if [ ! -d "$dest" ]; then
        if [ "$CHECK" = 1 ]; then
            echo "MISSING  $name (run ./get_cores.sh)"
            BAD=1
            return
        fi
        echo "Cloning $name into $dest..."
        git clone --quiet "$url" "$dest"
        git -C "$dest" -c advice.detachedHead=false checkout --quiet "$commit"
        echo "  at $commit"
        return
    fi
    have="$(git -C "$dest" rev-parse HEAD 2>/dev/null || echo none)"
    if [ "$have" != "$commit" ]; then
        echo "WRONG    $name is at $have, pinned $commit"
        echo "         (git -C $dest checkout $commit, or delete it and re-run)"
        BAD=1
    elif [ -n "$(git -C "$dest" status --porcelain --untracked-files=no)" ]; then
        echo "MODIFIED $name has local changes to its files (git -C $dest status)"
        BAD=1
    else
        echo "OK       $name at the pinned commit"
    fi
}

# fx68k 68000 soft core
core fx68k https://github.com/ijor/fx68k.git 0602ee4627b10f301298f2673d826cdd6baa9327

# OpenCores 16550-compatible UART (freecores GitHub mirror)
core uart16550 https://github.com/freecores/uart16550.git 2b0ad80d0968f201f95506854ad769c8a44abe2b

# nand2mario's byte-addressable SDRAM controller for the Tang Nano 20k
core sdram-tang-nano-20k https://github.com/nand2mario/sdram-tang-nano-20k.git 918ae4143eed676d29b706df6ec7ebcb61e257c1

# OpenCores tiny_spi SPI master
core tiny_spi https://github.com/freecores/tiny_spi.git 562bf1fd8385410eedb91cec97bddeecee0ec0d9

if [ "$BAD" = 1 ]; then
    if [ "$CHECK" = 1 ]; then
        echo "Cores do not match their pins."
        exit 1
    fi
    echo "Done, with warnings: some existing cores don't match their pins (see above)."
else
    echo "Done."
fi
