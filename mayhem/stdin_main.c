/*
 * stdin_main.c - deliver a file input on standard input.
 *
 * Usage: <tool> <input-file> [tool args...]
 * Opens <input-file>, makes it fd 0, then runs the tool's own main() (compiled with
 * -Dmain=elks_tool_main) with argv = { argv[0], tool args... }. Used for the ELKS programs
 * whose untrusted input is stdin (login's name prompt, compress -d), so Mayhem can pass @@.
 */
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int elks_tool_main(int argc, char **argv);

int main(int argc, char **argv)
{
    int fd;

    if (argc < 2) {
        fprintf(stderr, "usage: %s <input-file> [args...]\n", argv[0]);
        return 2;
    }
    fd = open(argv[1], O_RDONLY);
    if (fd < 0) {
        perror(argv[1]);
        return 2;
    }
    if (fd != 0) {
        dup2(fd, 0);
        close(fd);
    }
    argv[1] = argv[0];
    return elks_tool_main(argc - 1, argv + 1);
}
