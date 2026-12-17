#!/bin/sh
#
# Run as root in a FreeBSD VM: build the userland of zakinko/openafs
# branch vicep-mounts, where the getmntinfo() path uses struct statfs.
#
set -ex
uname -a
pkg install -y git autoconf automake libtool gmake perl5 bison flex pkgconf >/dev/null
git clone -q --depth 1 -b vicep-mounts-ps3 https://github.com/zakinko/openafs.git /var/oafs
cd /var/oafs
git log -1 --format='%h %s'
./regen.sh -q >/dev/null
./configure --disable-kernel-module --enable-namei-fileserver --disable-gtx \
    > /var/configure.log 2>&1 || { tail -40 /var/configure.log; exit 1; }
grep -E '^(SYS_NAME|AFS_SYSNAME)' /var/configure.log src/config/Makefile.config 2>/dev/null | head -3 || true
grep -n getmntinfo /var/configure.log; grep GETMNTINFO src/config/afsconfig.h || true
# -k: the build of master stops later in src/tests (write-ro-file
# defines __progname, which FreeBSD 14's crt1.o also does); that is
# not this change, so build on past it and look at what we need.
gmake -j4 -k > /var/build.log 2>&1 || true
grep -n 'Error [0-9]' /var/build.log | head
grep -n 'partition' /var/build.log | head -5
grep -E 'warning:.*partition\.c' /var/build.log || echo "no warnings from partition.c"
find src -name 'partition*.o' -o -name 'fileserver' -type f -o -name 'dafileserver' -type f | xargs ls -l
grep -E 'partition\.c' /var/build.log | head -5
for o in src/vol/partition.o src/viced/partition.o; do echo "$o:"; nm -u $o | grep -E 'getmntinfo|getfsent|setfsent' || nm -u $o | head -40; done
