#include <stdio.h>
#include "netboot.h"
#include "w5500.h"
#include "mackerel.h"

// ===== Network configuration =====
// Set the IP of Mackerel and the netboot server (your PC)
#define NETBOOT_BOARD_IP    192, 168, 1, 199
#define NETBOOT_SERVER_IP   192, 168, 1, 200
#define NETBOOT_GATEWAY     192, 168, 1, 1
#define NETBOOT_NETMASK     255, 255, 255, 0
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

// W5500 register/connect calls take octet arrays, so expand the macros into them.
static const uint8_t mac[6] = {NETBOOT_MAC};
static const uint8_t ip[4] = {NETBOOT_BOARD_IP};
static const uint8_t gw[4] = {NETBOOT_GATEWAY};
static const uint8_t sub[4] = {NETBOOT_NETMASK};
static const uint8_t srv[4] = {NETBOOT_SERVER_IP};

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

// Fill RAM with the kernel image (ROMfs appended) over the network.
uint32_t netboot_load(void)
{
    printf("Netboot: initializing W5500...\r\n");
    if (!w5500_init(mac, ip, gw, sub))
    {
        printf("ERROR: W5500 not detected (VERSIONR != 0x04)\r\n");
        return 0;
    }

    printf("Connecting to %d.%d.%d.%d:%d ...\r\n", srv[0], srv[1], srv[2], srv[3], NETBOOT_SERVER_PORT);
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