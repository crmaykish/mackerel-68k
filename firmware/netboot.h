// Network boot over the W5500 (Mackerel-10 and Mackerel-F)
#ifndef _NETBOOT_H
#define _NETBOOT_H

#include <stdint.h>

// Fetch IMAGE.BIN into RAM at PROGRAM_START over raw TCP from the netboot server.
// server and board are dotted-quad addresses, or NULL for the defaults (see netboot.c).
// Returns the number of bytes loaded, 0 on failure.
uint32_t netboot_load(const char *server, const char *board);

#endif
