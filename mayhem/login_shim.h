/*
 * Force-included (-include) when building elkscmd/sys_utils/login.c for the host (glibc).
 * - ELKS login.c defines its own `void login(struct passwd *, struct utmp *)`, which clashes with
 *   glibc's <utmp.h> prototype `void login(const struct utmp *)`. Pull <utmp.h> in first (its
 *   include guard makes login.c's own #include a no-op), then rename ELKS's function.
 * - ELKS libc declares `environ`, perror, crypt and itoa in the headers login.c includes; glibc
 *   does not, so provide them here (itoa is ELKS libc's int -> decimal string).
 */
#include <stdio.h>
#include <crypt.h>
#include <utmp.h>
#define login elks_login
extern char **environ;
static inline char *itoa(int i)
{
    static char buf[16];
    snprintf(buf, sizeof(buf), "%d", i);
    return buf;
}
