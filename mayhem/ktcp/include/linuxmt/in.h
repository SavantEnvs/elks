/* Host stand-in for ELKS <linuxmt/in.h>: use glibc's sockaddr_in/in_addr (same fields ktcp uses). */
#ifndef __LINUXMT_IN_H
#define __LINUXMT_IN_H
#include <netinet/in.h>
#define PORT_ANY        ((unsigned short) 0x0000)
#endif
