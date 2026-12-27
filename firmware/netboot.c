#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "netboot.h"
#include "w5500.h"
#include "mackerel.h"

// ===== Network configuration =====
// The server (your PC) when netboot is given no address, and the host number the board
// takes on the server's /24 when it isn't given its own address
#define NETBOOT_SERVER_IP   192, 168, 1, 200
#define NETBOOT_BOARD_HOST  199
#define NETBOOT_SERVER_PORT 5000
// 02 = locally administered unicast, 4D4B52 = "MKR", then a byte per board type, then the unit number
#if defined(MACKEREL_10)
#define NETBOOT_MAC         0x02, 0x4d, 0x4b, 0x52, 0x10, 0x01
#elif defined(MACKEREL_F)
#define NETBOOT_MAC         0x02, 0x4d, 0x4b, 0x52, 0x46, 0x01 // 0x46 = 'F'
#else
#error "No netboot MAC for this board"
#endif
// =================================================================

static const uint8_t mac[6] = {NETBOOT_MAC};
static const uint8_t default_srv[4] = {NETBOOT_SERVER_IP};

// A zero netmask makes every address on-link, so the W5500 ARPs for the server directly
// and needs no gateway. The server must be on the board's LAN.
static const uint8_t no_gw[4] = {0, 0, 0, 0};
static const uint8_t no_sub[4] = {0, 0, 0, 0};

#define NETBOOT_SRC_PORT 3333 // local TCP source port (arbitrary)

// Pull one length-prefixed blob ([u32 big-endian length][bytes]) from the open TCP
// socket into RAM at addr, storing its length. Returns false on a short/failed read.
static bool netboot_blob(const char *name, uint32_t addr, uint32_t *len_out)
{
    uint8_t lb[4];
    if (!w5500_tcp_recv(lb, 4))
    {
        printf("ERROR: %s length recv failed\r\n", name);
        return false;
    }
    uint32_t len = ((uint32_t)lb[0] << 24) | ((uint32_t)lb[1] << 16) | ((uint32_t)lb[2] << 8) | lb[3];
    printf("%s: %lu bytes -> 0x%lX\r\n", name, (unsigned long)len, (unsigned long)addr);
    if (!load_fits(addr, len))
    {
        printf("ERROR: %s is too large to load at 0x%lX\r\n", name, (unsigned long)addr);
        return false;
    }
    if (!w5500_tcp_recv((uint8_t *)addr, len))
    {
        printf("ERROR: %s data recv failed (short read)\r\n", name);
        return false;
    }
    *len_out = len;
    return true;
}

// Parse a dotted-quad IPv4 address: exactly four decimal octets, 0-255
static bool parse_ip(const char *s, uint8_t ip[4])
{
    for (int i = 0; i < 4; i++)
    {
        if (*s < '0' || *s > '9')
            return false;
        char *end;
        unsigned long v = strtoul(s, &end, 10);
        if (v > 255 || *end != (i < 3 ? '.' : '\0'))
            return false;
        ip[i] = v;
        s = end + 1;
    }
    return true;
}

// Fill RAM with the kernel image (ROMfs appended) over the network.
uint32_t netboot_load(const char *server, const char *board)
{
    uint8_t srv[4], ip[4];

    if (server == NULL)
        memcpy(srv, default_srv, 4);
    else if (!parse_ip(server, srv))
    {
        printf("ERROR: bad server address '%s'\r\n", server);
        return 0;
    }

    if (board == NULL)
    {
        if (srv[3] == NETBOOT_BOARD_HOST)
        {
            printf("ERROR: the server has the board's default address, give the board's address too\r\n");
            return 0;
        }
        memcpy(ip, srv, 3);
        ip[3] = NETBOOT_BOARD_HOST;
    }
    else if (!parse_ip(board, ip))
    {
        printf("ERROR: bad board address '%s'\r\n", board);
        return 0;
    }

    if (memcmp(srv, ip, 4) == 0)
    {
        printf("ERROR: the board and the server have the same address\r\n");
        return 0;
    }

    printf("Netboot: initializing W5500...\r\n");
    if (!w5500_init(mac, ip, no_gw, no_sub))
    {
        printf("ERROR: W5500 not detected (VERSIONR != 0x04)\r\n");
        return 0;
    }

    printf("Board %d.%d.%d.%d, connecting to %d.%d.%d.%d:%d ...\r\n", ip[0], ip[1], ip[2], ip[3],
           srv[0], srv[1], srv[2], srv[3], NETBOOT_SERVER_PORT);
    if (!w5500_tcp_connect(srv, NETBOOT_SERVER_PORT, NETBOOT_SRC_PORT))
    {
        printf("ERROR: TCP connect failed (server running? cable in?)\r\n");
        return 0;
    }

    uint32_t len = 0;
    bool ok = netboot_blob("IMAGE.BIN", PROGRAM_START, &len);

    w5500_tcp_close();
    if (!ok)
        return 0;
    printf("Netboot load complete.\r\n");
    return len;
}
