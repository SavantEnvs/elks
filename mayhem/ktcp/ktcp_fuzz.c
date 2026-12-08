/*
 * ktcp_fuzz.c - run ELKS's user-mode TCP/IP stack (elkscmd/ktcp) on a recorded device session.
 *
 * Usage: ktcp_fuzz <input-file>
 *
 * ktcp's main() (compiled with -Dmain=ktcp_main) is run unmodified with a fixed static config
 * (ip 10.0.2.15, gateway 10.0.2.2, netmask 255.255.255.0, ethernet link). Its two devices are
 * played from the input file, a sequence of records:
 *     [kind:1][len:2, little-endian][len bytes]
 *     kind & 1 == 0 : one ethernet frame arriving on the NIC         (read by eth_process)
 *     kind & 1 == 1 : one socket request from the kernel on /dev/tcpdev (read by tcpdev_process:
 *                     TDC_BIND/LISTEN/CONNECT/ACCEPT/READ/WRITE/RELEASE + struct tdb_*)
 * select() reports the device the next record is for as readable; everything ktcp writes back
 * (frames, tcpdev replies) is discarded. When the records run out ktcp is stopped with exit(0).
 * Time is a counter advanced on each select() so retransmit/timeout paths run deterministically.
 * This replaces elkscmd/ktcp/timer.c, which reads kernel jiffies through a far pointer.
 */
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <arpa/inet.h>

#include "../../elkscmd/ktcp/timer.h"

typedef uint32_t ipaddr_t;

#define ETH_FD    100
#define TCPDEV_FD 101

int ktcp_main(int argc, char **argv);

static unsigned char *in_buf;
static size_t in_len, in_pos;

/* Next record: returns its fd (or -1 at end) and sets *body/*blen. Does not consume it. */
static int next_record(const unsigned char **body, size_t *blen)
{
    size_t len;
    if (in_len - in_pos < 3)
        return -1;
    len = in_buf[in_pos + 1] | (in_buf[in_pos + 2] << 8);
    if (len > in_len - in_pos - 3)
        len = in_len - in_pos - 3;
    *body = in_buf + in_pos + 3;
    *blen = len;
    return (in_buf[in_pos] & 1) ? TCPDEV_FD : ETH_FD;
}

int ktcp_h_open(const char *path, int flags, ...)
{
    if (!strcmp(path, "/dev/tcpdev"))
        return TCPDEV_FD;
    if (!strncmp(path, "/dev/", 5) && strcmp(path, "/dev/console") != 0)
        return ETH_FD;          /* the NIC (/dev/ne0, /dev/wd0, ...) */
    errno = ENOENT;
    return -1;
}

ssize_t ktcp_h_read(int fd, void *buf, size_t n)
{
    const unsigned char *body;
    size_t blen;
    int rfd = next_record(&body, &blen);

    if (fd != ETH_FD && fd != TCPDEV_FD)
        return read(fd, buf, n);
    if (rfd != fd) {            /* nothing pending on this device (non-blocking) */
        errno = EAGAIN;
        return -1;
    }
    in_pos = (size_t)(body - in_buf) + blen;   /* consume the whole record */
    if (blen > n)
        blen = n;                               /* a device read returns at most n bytes */
    memcpy(buf, body, blen);
    return (ssize_t)blen;
}

ssize_t ktcp_h_write(int fd, const void *buf, size_t n)
{
    if (fd == ETH_FD || fd == TCPDEV_FD)
        return (ssize_t)n;      /* frames sent / replies to the kernel: discarded */
    return write(fd, buf, n);
}

static timeq_t fake_now;

int ktcp_h_select(int n, fd_set *r, fd_set *w, fd_set *e, struct timeval *tv)
{
    const unsigned char *body;
    size_t blen;
    int fd = next_record(&body, &blen);

    (void)n; (void)w; (void)e;
    fake_now += tv ? (timeq_t)(tv->tv_sec * 16 + 1) : 1;
    if (fd < 0)
        exit(0);                /* session over */
    if (r) {
        FD_ZERO(r);
        FD_SET(fd, r);
    }
    return 1;
}

int ktcp_h_ioctl(int fd, unsigned long req, ...)
{
    static const unsigned char mac[6] = { 0x52, 0x54, 0x00, 0x12, 0x34, 0x56 };
    va_list ap;
    void *arg;

    va_start(ap, req);
    arg = va_arg(ap, void *);
    va_end(ap);
    if (fd == ETH_FD && req == 0x0901 /* IOCTL_ETH_ADDR_GET */) {
        memcpy(arg, mac, sizeof(mac));
        return 0;
    }
    errno = EINVAL;
    return -1;
}

/* timer.c replacement */
timeq_t Now;
timeq_t get_time(void) { return fake_now; }
int timer_init(void) { fake_now = 1; return 0; }

/* ELKS libc <arpa/inet.h> helpers */
ipaddr_t in_aton(const char *str) { return inet_addr(str); }
ipaddr_t in_gethostbyname(const char *str) { return str ? inet_addr(str) : 0; }
char *in_ntoa(ipaddr_t in)
{
    struct in_addr a;
    a.s_addr = in;
    return inet_ntoa(a);
}
void hexdump(void *off, unsigned int seg, int count, int flags, const char *prefix)
{
    (void)off; (void)seg; (void)count; (void)flags; (void)prefix;
}

int main(int argc, char **argv)
{
    static char *kargv[] = { "ktcp", "10.0.2.15", "10.0.2.2", "255.255.255.0", NULL };
    struct stat st;
    FILE *f;

    if (argc < 2) {
        fprintf(stderr, "usage: %s <input-file>\n", argv[0]);
        return 2;
    }
    f = fopen(argv[1], "rb");
    if (!f || fstat(fileno(f), &st) < 0) {
        perror(argv[1]);
        return 2;
    }
    in_len = (size_t)st.st_size;
    in_buf = malloc(in_len ? in_len : 1);
    if (!in_buf || fread(in_buf, 1, in_len, f) != in_len) {
        perror(argv[1]);
        return 2;
    }
    fclose(f);
    setvbuf(stdout, NULL, _IONBF, 0);
    return ktcp_main(4, kargv);
}
