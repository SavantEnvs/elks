#!/usr/bin/env bash
#
# mayhem/test.sh — known-answer probes of the normal-flag ELKS host tools built by mayhem/build.sh.
# exit 0 = pass. PATCH-grade oracle: after an agent patches the source, the grader rebuilds
# (build.sh) then runs this.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# ELKS has no host-runnable test suite (its tests run on the 16-bit target), so this oracle is a
# set of known-answer probes: each runs one of the normal-flag tools built by mayhem/build.sh
# (mayhem/out/test/) on a committed fixture (mayhem/testdata/) and compares its OUTPUT with the
# exact expected value. A missing binary or fixture is a failure, never a skip.
B="$SRC/mayhem/out/test"
D="$SRC/mayhem/testdata"
W="$(mktemp -d "${TMPDIR:-/tmp}/elks-test.XXXXXX")"
trap 'rm -rf "$W"' EXIT
pass=0 fail=0

# check <name> <expected> <actual>
check() {
  if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "PASS $1"
  else fail=$((fail+1)); echo "FAIL $1"; echo "  expected: $(printf %q "$2")"; echo "  actual:   $(printf %q "$3")"; fi
}
# contains <name> <needle> <haystack>
contains() {
  if printf '%s' "$3" | grep -qF -- "$2"; then pass=$((pass+1)); echo "PASS $1"
  else fail=$((fail+1)); echo "FAIL $1 (missing: $2)"; printf '%s\n' "$3" | head -20 | sed 's/^/  | /'; fi
}

cp "$D/minix.img" "$W/minix.img"   # mfs opens the image read-write

# Minix fs reader: directory listing, symlink target, file content, superblock stats.
contains mfs-ls-symlink "link -> /dir/h.txt" "$("$B/mfs" "$W/minix.img" ls -l / 2>&1)"
check    mfs-cat "hello world" "$("$B/mfs" "$W/minix.img" cat /dir/h.txt 2>&1)"
contains mfs-stat "inodes inuse 4, free 27, overhead 1, total 32" "$("$B/mfs" "$W/minix.img" stat 2>&1)"

# Minix fs checker: full file list and totals of a clean image.
out="$("$B/mfsck" -fl "$W/minix.img" 2>&1)"
contains mfsck-file "3 0100644   1 /dir/h.txt" "$out"
contains mfsck-symlink "1 symbolic links" "$out"
contains mfsck-total "4 files" "$out"

# OMF object dumper and OMF -> ELF converter.
out="$("$B/omfdump" "$D/hello.obj" 2>&1)"
contains omfdump-theadr "THEADR        9 bytes, checksum CB (valid)" "$out"
contains omfdump-pubdef "public name '_main' offset 0000" "$out"
"$B/omf2elf" -o "$W/hello.o" "$D/hello.obj" >/dev/null 2>&1
check omf2elf-elf-magic "7f454c46" "$(head -c4 "$W/hello.o" 2>/dev/null | od -An -tx1 | tr -d ' \n')"
contains omf2elf-symbol "_main" "$(strings "$W/hello.o" 2>/dev/null)"

# LZW .Z: decompress the fixture, and compress the plain text back to the identical .Z bytes.
check compress-d "$(cat "$D/plain.txt")" "$("$B/compress" "$D/plain.Z" -d -c 2>/dev/null)"
check compress-c "$(od -An -tx1 "$D/plain.Z")" "$("$B/compress" "$D/plain.txt" -c 2>/dev/null | od -An -tx1)"

# minix sed: substitution and line addressing.
printf 'hello world\nsecond hello\nthird\n' > "$W/in.txt"
printf 's/hello/bye/g\n' > "$W/s1.sed"
check sed-subst "$(printf 'bye world\nsecond bye\nthird')" "$("$B/sed" -f "$W/s1.sed" "$W/in.txt" 2>&1)"
printf '2d\n' > "$W/s2.sed"
check sed-delete "$(printf 'hello world\nthird')" "$("$B/sed" -f "$W/s2.sed" "$W/in.txt" 2>&1)"

# login: an unknown user is refused after the password prompt, then EOF ends it (exit 1).
printf 'nosuchuser-elks\nwrong\n' > "$W/login.txt"
out="$("$B/login" "$W/login.txt" 2>&1)"; rc=$?
contains login-refused "Login incorrect" "$out"
check login-eof-exit 1 "$rc"

# FAT checker: a clean FAT12 image (volume label + HELLO.TXT) passes all phases with these totals.
out="$("$B/fsck_dos" -n "$D/fat12.img" 2>&1)"
contains fsck_dos-phase4 "** Phase 4 - Checking for Lost Files" "$out"
contains fsck_dos-totals "2 files, 29 free (59 clusters)" "$out"

# V7 tar: list a two-entry archive (owner, size, mtime in UTC, names).
out="$(TZ=UTC "$B/tar" tvf "$D/small.tar" 2>&1)"
contains tar-list-file "rw-r--r--  0/0     10 Jan  2 03:04 2020 d/a.txt" "$out"
contains tar-list-dir "0/0      0 Jan  2 03:04 2020 d/" "$out"

# ktcp: replay a recorded session (bind/listen/accept + SYN, ACK, data from 10.0.2.2) and check the
# stack's own report of it: its configuration, and that its replies to the peer wait on ARP.
out="$("$B/ktcp" "$D/ktcp-server.bin" 2>&1)"
contains ktcp-config "ktcp: ip 10.0.2.15, gateway 10.0.2.2, netmask 255.255.255.0" "$out"
contains ktcp-arp-queue "eth: DROPPING packet to 10.0.2.2, one already queued awaiting ARP reply" "$out"

# OS/2 NE tools on hello-ne.exe (mayhem/testdata/mkne.py: DPL3 code + data segments, one fixup each).
# os2toelks: both fixup tables read, and the exact ELKS a.out it writes (0x30 reloc header, code,
# data with the far pointer at 8 patched to offset 0002, then the text and data relocations).
out="$("$B/os2toelks" -f elks -o "$W/hello.elks" "$D/hello-ne.exe" 2>&1)"
contains os2toelks-relocs "info: data has 1 relocs" "$out"
check os2toelks-aout "$(cat <<'HEX'
010330043000010010000000100000000000000000000000000200010000000008000000080000000000000000000000b8ffff8ed8c3000000000000000000004869210000000000020000000000000001000000fdff50000a000000feff5000
HEX
)" "$(od -An -tx1 "$W/hello.elks" 2>/dev/null | tr -d ' \n')"
out="$("$B/os2dump" "$D/hello-ne.exe" 2>&1)"
contains os2dump-fixup "Fixup type: INTERNALREF (segment 0001, offset 0002)" "$out"
contains os2dump-resname "0: 'HELLO' (ordinal 0)" "$out"
# objdump86 on the committed a.out that os2toelks produces (mayhem/testdata/hello.elks).
out="$("$B/objdump86" "$D/hello.elks" 2>&1)"
contains objdump86-flags "FLAGS: A_EXEC A_SEP" "$out"
contains objdump86-size "$(printf '16\t16\t0\t32\t20\t')" "$out"

emit_ctrf "elks-kat" "$pass" "$fail" 0
