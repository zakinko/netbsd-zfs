#!/bin/sh
#
# Build REF of zakinko/openafs with AddressSanitizer and with the stack
# filled with a pattern, then let volinfo look at the vice partitions.
#
set -e
sudo apt-get -qq update >/dev/null
sudo apt-get -qq install -y autoconf automake libtool bison flex \
    libkrb5-dev libncurses-dev perl >/dev/null
git clone -q --depth 1 -b $1 https://github.com/zakinko/openafs.git oafs
cd oafs
git log -1 --format='%h %s'
export ASAN_OPTIONS=detect_leaks=0
./regen.sh -q >/dev/null 2>&1
./configure CC="gcc -g -fsanitize=address -ftrivial-auto-var-init=pattern" \
    --disable-kernel-module --enable-warnings > configure.log 2>&1 ||
    { tail -30 configure.log; exit 1; }
make -j4 -k vol > build.log 2>&1 || true
grep -E 'partition\.c:[0-9]+' build.log || echo "no diagnostics from partition.c"
V=$(find . -name volinfo -type f | head -1)
[ -n "$V" ] || { grep -n 'Error [0-9]' build.log | head; tail -40 build.log; exit 1; }

LP=$(find $PWD -name 'lib*.so.*' | xargs -n1 dirname | sort -u | paste -sd: -)
LD_LIBRARY_PATH=$LP ldd $V > ldd.out
if grep 'not found' ldd.out; then exit 1; fi

N=$(printf '%0120d' 0)
L=$(printf '%0245d' 0)
sudo mkdir -p /vicepa /vicepb /vicepc
sudo mount -t tmpfs tmpfs /vicepa
sudo mount -t tmpfs tmpfs /vicepb
sudo touch /vicepb/NeverAttach /vicepc/AlwaysAttach
cat > b.gdb <<'G'
set breakpoint pending on
break VInitPartition
commands
silent
printf "attach %s\n", path
continue
end
run
G
sudo apt-get -qq install -y gdb >/dev/null
run() {
	echo "=== $1"
	sudo env LD_LIBRARY_PATH=$LP ASAN_OPTIONS=detect_leaks=0 $V 2>&1 | head -40
	sudo env LD_LIBRARY_PATH=$LP ASAN_OPTIONS=detect_leaks=0 gdb -q -batch -x b.gdb $V 2>&1 |
	    tee gdb.out | grep -E '^attach|ERROR' || tail -20 gdb.out
}
run "short paths only"
sudo mkdir /vicepa/$N && sudo mount -t tmpfs tmpfs /vicepa/$N
run "a mount at /vicepa/<120 bytes>"
sudo umount /vicepa/$N
sudo mkdir /vicepa/$L && sudo mount -t tmpfs tmpfs /vicepa/$L
run "a mount at /vicepa/<245 bytes>"
