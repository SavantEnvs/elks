#!/usr/bin/env bash
#
# mayhem/build.sh — build the ELKS host-compilable parsers as fuzz targets + a normal-flag oracle copy.
#
# ELKS is a 16-bit 8086 OS whose own build needs an ia16 cross toolchain and produces binaries that
# cannot run on x86_64, so upstream's build is NOT used. Instead each program that parses untrusted
# data and compiles for a 64-bit host is compiled directly from its upstream sources (unmodified):
#   - fuzz build:   afl-clang-fast + $SANITIZER_FLAGS (ASan+UBSan, halting) + $DEBUG_FLAGS (DWARF 3)
#                   -> mayhem/out/fuzz/<tool>   (Mayhemfile `afl: true`; each binary is its own reproducer)
#   - oracle build: $CC with normal flags        -> mayhem/out/test/<tool>   (run by mayhem/test.sh)
# Stdin-driven programs (login, compress -d) are linked with mayhem/stdin_main.c, which takes the
# input file as argv[1] and makes it fd 0. Idempotent and offline: no fetches, outputs overwritten.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}"
: "${AFL_CC:=afl-clang-fast}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
OUT="$SRC/mayhem/out"
mkdir -p "$OUT/fuzz" "$OUT/test" "$OUT/obj"

# ELKS sources are old K&R-era C written for 16-bit int; silence warnings, keep the code as is.
COMMON="-w -D_GNU_SOURCE"
FUZZ_CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -O1 $COMMON"
TEST_CFLAGS="-O1 $COMMON $COVERAGE_FLAGS"

# LeakSanitizer off at build time for every ASan binary (leaks are not the class we fuzz for).
AFL_QUIET=1 "$AFL_CC" $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.c -o "$OUT/obj/lsan_off.o"
AFL_QUIET=1 "$AFL_CC" $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/stdin_main.c -o "$OUT/obj/stdin_main_fuzz.o"
"$CC" $TEST_CFLAGS -c mayhem/stdin_main.c -o "$OUT/obj/stdin_main_test.o"

# build <name> "<extra cflags>" "<extra ldflags/objs-kind>" sources...
#   kind "file"  : the program's own main (input path on its command line)
#   kind "stdin" : main renamed to elks_tool_main, linked with stdin_main.c
build() {
  local name="$1" extra="$2" kind="$3" libs="$4"; shift 4
  local fobj="" tobj="" rename=""
  if [ "$kind" = stdin ]; then
    rename="-Dmain=elks_tool_main"
    fobj="$OUT/obj/stdin_main_fuzz.o"; tobj="$OUT/obj/stdin_main_test.o"
  fi
  AFL_QUIET=1 "$AFL_CC" $FUZZ_CFLAGS $extra $rename "$@" $fobj "$OUT/obj/lsan_off.o" $libs -o "$OUT/fuzz/$name"
  "$CC" $TEST_CFLAGS $extra $rename "$@" $tobj $libs -o "$OUT/test/$name"
}

# Minix v1 filesystem image checker and reader (elks/tools).
build mfsck "" file "" elks/tools/mfsck/mfsck.c
build mfs   "" file "" elks/tools/mfs/*.c
# Object / executable format dumpers and converters (elks/tools/objtools).
# These read little-endian fields by casting unaligned byte pointers to uint16_t/uint32_t (fine on
# x86, the only host they are built for); UBSan's `alignment` check fires on the first record of
# every input, so ONLY that check is relaxed here. ASan and the rest of UBSan stay on and halting.
OBJ="-fno-sanitize=alignment"
build omfdump   "$OBJ" file "" elks/tools/objtools/omfdump.c
build omf2elf   "$OBJ" file "" elks/tools/objtools/omf2elf.c
build os2dump   "$OBJ" file "" elks/tools/objtools/os2dump.c
build os2toelks "$OBJ" file "" elks/tools/objtools/os2toelks.c
build objdump86 "$OBJ" file "" elks/tools/objtools/objdump86.c
# Userland: LZW .Z decompressor (stdin -> stdout) and minix sed (script + text).
build compress "" stdin "" elkscmd/misc_utils/compress.c
build sed      "" file  "" elkscmd/minix3/sed.c
# FAT12/16/32 checker (BSD fsck_msdosfs), with upstream's Makefile defines.
build fsck_dos "-Dlint -DELKS=1 -D__huge= -include $SRC/mayhem/fsck_dos_shim.h" file "" \
  elkscmd/fsck_dos/main.c elkscmd/fsck_dos/boot.c elkscmd/fsck_dos/check.c elkscmd/fsck_dos/dir.c elkscmd/fsck_dos/fat.c
# V7 tar (list mode). K&R C with implicit int: compiled as gnu89.
build tar "-std=gnu89 -include $SRC/mayhem/tar_shim.h" file "" elkscmd/misc_utils/tar.c
# login: the user name typed at the "login:" prompt is read from stdin.
build login "-include $SRC/mayhem/login_shim.h" stdin "-lcrypt" elkscmd/sys_utils/login.c

# ktcp, the user-mode TCP/IP stack (ethernet/IP/ARP/ICMP/UDP/DHCP/TCP + the kernel's /dev/tcpdev
# socket requests). Built for the host with mayhem/ktcp/ktcp_shim.h (ELKS types and libc helpers,
# device I/O routed to the session player mayhem/ktcp/ktcp_fuzz.c, which also replaces timer.c).
KTCP_SRCS=""
for f in ktcp slip ip icmp tcp tcp_cb tcp_output tcpdev netconf vjhc deveth arp udp dhcp; do
  KTCP_SRCS="$KTCP_SRCS elkscmd/ktcp/$f.c"
done
# Frames are parsed in place at a 14-byte ethernet offset (struct iphdr_s at a 2-mod-4 address):
# benign on x86 and on the 8086 ktcp targets, but UBSan's `alignment` check fires on every IP frame,
# so ONLY that check is relaxed, as for objtools above.
KTCP_CFLAGS="-fno-sanitize=alignment -include $SRC/mayhem/ktcp/ktcp_shim.h -I$SRC/mayhem/ktcp/include -I$SRC/elks/include -Dmain=ktcp_main"
# ktcp_fuzz.c must not get the shim's open/read/write macros or the main rename: compile it apart.
AFL_QUIET=1 "$AFL_CC" $FUZZ_CFLAGS -c mayhem/ktcp/ktcp_fuzz.c -o "$OUT/obj/ktcp_fuzz_fuzz.o"
"$CC" $TEST_CFLAGS -c mayhem/ktcp/ktcp_fuzz.c -o "$OUT/obj/ktcp_fuzz_test.o"
AFL_QUIET=1 "$AFL_CC" $FUZZ_CFLAGS $KTCP_CFLAGS $KTCP_SRCS "$OUT/obj/ktcp_fuzz_fuzz.o" "$OUT/obj/lsan_off.o" -o "$OUT/fuzz/ktcp"
"$CC" $TEST_CFLAGS $KTCP_CFLAGS $KTCP_SRCS "$OUT/obj/ktcp_fuzz_test.o" -o "$OUT/test/ktcp"

for t in ktcp fsck_dos tar mfsck mfs omfdump omf2elf os2dump os2toelks objdump86 compress sed login; do
  [ -x "$OUT/fuzz/$t" ] && [ -x "$OUT/test/$t" ] || { echo "missing $t" >&2; exit 1; }
done
echo "built: $(ls "$OUT/fuzz" | tr '\n' ' ')"
