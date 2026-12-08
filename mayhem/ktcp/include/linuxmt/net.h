/* Host stand-in for ELKS <linuxmt/net.h>: ktcp only passes `struct socket *` through as an opaque
 * kernel handle and tests the SF_* flag bits (values copied from elks/include/linuxmt/net.h). */
#ifndef __LINUXMT_NET_H
#define __LINUXMT_NET_H
struct socket;
typedef enum {
    SS_FREE = 0,
    SS_UNCONNECTED,
    SS_CONNECTING,
    SS_CONNECTED,
    SS_DISCONNECTING
} socket_state;
#define SF_CLOSING	(1 << 0)
#define SF_ACCEPTCON	(1 << 1)
#define SF_WAITDATA	(1 << 2)
#define SF_NOSPACE	(1 << 3)
#define SF_RST_ON_CLOSE	(1 << 4)
#define SF_REUSE_ADDR	(1 << 5)
#define SF_CONNECT	(1 << 6)
#define SF_NOBUF        (1 << 7)
#endif
