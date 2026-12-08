/*
 * Force-included (-include) when building elkscmd/misc_utils/tar.c for the host (glibc).
 * tar.c declares its own `typedef unsigned long daddr_t` (ELKS's <sys/types.h> has none), which
 * clashes with glibc's; pull glibc's in first and give ELKS's typedef its own name.
 */
#include <sys/types.h>
#define daddr_t elks_daddr_t
