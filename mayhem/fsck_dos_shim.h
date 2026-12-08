/*
 * Force-included (-include) when building elkscmd/fsck_dos (BSD fsck_msdosfs) for the host (glibc).
 * - ext.h declares `typedef unsigned long u_int32_t`, which clashes with glibc's <sys/types.h>
 *   (unsigned int); pull glibc's in first and give ELKS's typedef its own name. The code computes
 *   these values from on-disk bytes, so the wider host `long` does not change what it parses.
 * - NetBSD's __RCSID/__dead from <sys/cdefs.h> do not exist in glibc.
 */
#include <sys/types.h>
#include <sys/cdefs.h>
#define u_int32_t elks_u_int32_t
#define __RCSID(x)
#define __dead
