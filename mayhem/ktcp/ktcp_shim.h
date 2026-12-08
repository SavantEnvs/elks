/*
 * Force-included (-include) into every elkscmd/ktcp/*.c when building ktcp for the host.
 *
 * ktcp is ELKS's user-mode TCP/IP stack. On ELKS it talks to two character devices: the NIC
 * (/dev/ne0 etc., one ethernet frame per read/write) and /dev/tcpdev (one socket request from the
 * kernel per read, replies written back). This header maps the ELKS types/libc calls ktcp uses to
 * glibc, and routes open/read/write/select/ioctl through mayhem/ktcp/ktcp_fuzz.c, which plays both
 * devices from the fuzz input. The stack's own code is compiled unmodified.
 */
#ifndef KTCP_SHIM_H
#define KTCP_SHIM_H
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <signal.h>
#include <termios.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/select.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <arpa/inet.h>

typedef uint8_t  __u8;
typedef uint16_t __u16;
typedef uint32_t __u32;
typedef int16_t  __s16;
typedef int32_t  __s32;
typedef uint32_t ipaddr_t;

/* ELKS libc / kernel ABI values ktcp uses (elks/include/linuxmt/{ioctl,errno,socket}.h). */
#define IOCTL_ETH_ADDR_GET 0x0901
#define MAX_PACKET_ETH 1536     /* elks/include/linuxmt/limits.h */
#ifndef ERESTARTSYS
#define ERESTARTSYS 512
#endif
#undef SO_REUSEADDR
#undef SO_RCVBUF
#undef SO_LINGER
#define SO_REUSEADDR 2
#define SO_RCVBUF    8
#define SO_LINGER    13
#define SO_NOBUFFER  14
/* ELKS numbers AF_INET 0 (elks/include/linuxmt/socket.h); the kernel sends that in tdb_bind/connect. */
#undef AF_INET
#define AF_INET 0

/* ELKS libc <arpa/inet.h> helpers (provided by ktcp_fuzz.c). */
ipaddr_t in_aton(const char *str);
ipaddr_t in_gethostbyname(const char *str);
char *in_ntoa(ipaddr_t in);
/* ELKS libc hexdump(off, seg, count, flags, prefix); only reached with debug output on. */
void hexdump(void *off, unsigned int seg, int count, int flags, const char *prefix);
/* ia16 far-pointer qualifier: a flat host pointer. */
#define __far

/* glibc declares dprintf(int, const char *, ...); ktcp defines its own debug dprintf. */
#define dprintf ktcp_dprintf

/* Device I/O, played from the fuzz input by ktcp_fuzz.c. */
int ktcp_h_open(const char *path, int flags, ...);
ssize_t ktcp_h_read(int fd, void *buf, size_t n);
ssize_t ktcp_h_write(int fd, const void *buf, size_t n);
int ktcp_h_select(int n, fd_set *r, fd_set *w, fd_set *e, struct timeval *tv);
int ktcp_h_ioctl(int fd, unsigned long req, ...);
#define open   ktcp_h_open
#define read   ktcp_h_read
#define write  ktcp_h_write
#define select ktcp_h_select
#define ioctl  ktcp_h_ioctl
#endif
