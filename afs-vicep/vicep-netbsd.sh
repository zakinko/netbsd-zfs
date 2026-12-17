#!/bin/sh
#
# Run as root in a NetBSD VM.  Does the fileserver attach a ZFS dataset
# mounted at /vicepa (no fstab line, no AlwaysAttach) and a UFS file
# system listed in /etc/fstab at /vicepb?  First with the pkgsrc binary
# package, then with zakinko/openafs from pkgsrc-zakinko, which reads
# the mount table instead of /etc/fstab.
#
set -ex
S=/usr/pkg/etc/openafs/server
L=/var/openafs
uname -a
export PKG_PATH="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$(uname -m)/$(uname -r | sed 's/_.*//')/All"

# --- the two vice partitions ---------------------------------------------
modload zfs || true
dd if=/dev/zero of=/var/vp.img bs=1m count=512
zpool create vp /var/vp.img
zfs create -o mountpoint=/vicepa vp/vicepa
dd if=/dev/zero of=/var/ufs.img bs=1m count=128
newfs -F -s 128m /var/ufs.img
vndconfig vnd0 /var/ufs.img
mkdir -p /vicepb
echo '/dev/vnd0d /vicepb ffs rw 0 0' >> /etc/fstab
mount /vicepb
mount | grep vicep
grep vicep /etc/fstab
ls -la /vicepa /vicepb

# --- a fileserver that only has to start far enough to attach ------------
pkg_add openafs
pkg_info -I openafs
mkdir -p $S $L/logs
echo test.afs > $S/ThisCell
GUEST_IP=$(ifconfig -a | awk '$1 == "inet" && $2 != "127.0.0.1" { sub("/.*", "", $2); print $2; exit }')
printf '>test.afs\n%s #afs1.test.afs\n' $GUEST_IP > $S/CellServDB
# akeyconvert opens the server config dir, which needs both files.
cp $S/ThisCell $S/CellServDB /usr/pkg/etc/openafs/
printf '[libdefaults]\n\tdefault_realm = TEST.AFS\n' > /etc/krb5.conf
ktutil -k $S/rxkad.keytab add -p afs/test.afs@TEST.AFS -V 1 \
    -e aes256-cts-hmac-sha1-96 -r
akeyconvert -all
echo admin > $S/UserList
echo "$GUEST_IP afs1.test.afs afs1" >> /etc/hosts
hostname afs1.test.afs

# The fileserver will not look at its partitions until a ptserver has
# answered, so run the databases under bosserver and the fileserver by
# hand, once per build.
/usr/pkg/sbin/bosserver
sleep 3
bos create localhost ptserver simple /usr/pkg/libexec/openafs/ptserver -localauth
bos create localhost vlserver simple /usr/pkg/libexec/openafs/vlserver -localauth
set +x
i=0
until udebug localhost 7002 | grep -q 'Recovery state 1f' && udebug localhost 7003 | grep -q 'Recovery state 1f'; do
	i=$((i + 1)); [ $i -lt 90 ] || exit 1; sleep 2
done
set -x

# run_fs LABEL: start the fileserver, wait until it has looked at the
# partitions and finished starting, and
# print what it said about them.
run_fs() {
	rm -f $L/logs/FileLog
	${FS:-/usr/pkg/libexec/openafs/fileserver} </dev/null >/var/fs.out 2>&1 &
	pid=$!
	i=0
	until grep -q 'File Server started' $L/logs/FileLog 2>/dev/null; do
		i=$((i + 1)); [ $i -lt 60 ] || break; sleep 2
	done
	sleep 2
	kill -9 $pid 2>/dev/null || true
	echo "=== $1"
	grep -E 'vicep|Partition|partition' $L/logs/FileLog || { ls -l $L/logs; cat $L/logs/FileLog /var/fs.out; exit 1; }
}

run_fs "pkgsrc binary $(pkg_info -e openafs)"

# --- zakinko/openafs vicep-mounts-ps3, built from source ----------------
# master has no NetBSD 11 sysname; take pkgsrc's patches for it.
pkg_add git autoconf automake libtool gmake bison flex perl
ftp -o /var/pkgsrc.tar.gz https://cdn.netbsd.org/pub/pkgsrc/current/pkgsrc.tar.gz
tar -xzf /var/pkgsrc.tar.gz -C /usr pkgsrc/filesystems/openafs
git clone -q --depth 1 -b vicep-mounts-ps3 https://github.com/zakinko/openafs.git /var/oafs
cd /var/oafs
git log -1 --format='%h %s'
for p in /usr/pkgsrc/filesystems/openafs/patches/patch-src_c[fo]*; do
	patch -f -p0 -s -i $p </dev/null
done
./regen.sh -q >/dev/null
./configure --prefix=/usr/pkg --sysconfdir=/usr/pkg/etc --localstatedir=/var \
    --disable-kernel-module --disable-gtx > /var/configure.log 2>&1 ||
    { tail -40 /var/configure.log; exit 1; }
grep -n getmntinfo /var/configure.log
grep GETMNTINFO src/config/afsconfig.h
gmake -j4 -k > /var/build.log 2>&1 || true
grep -E 'partition\.c:[0-9]+' /var/build.log || echo "no diagnostics from partition.c"
nm -u src/viced/partition.o | grep getmntinfo
# The fileserver links against shared libraries that are not installed;
# point the run-time linker at where the build left them.  (Installing
# would build src/tests, which does not link on NetBSD: __progname.)
LD_LIBRARY_PATH=$(find /var/oafs -name 'lib*.so.*' -type f | xargs -n1 dirname | sort -u | paste -sd: -)
export LD_LIBRARY_PATH
echo "$LD_LIBRARY_PATH"
FS=/var/oafs/src/viced/fileserver
ldd $FS
ls -l $FS
strings $FS | grep -E "^/(usr|var)/.*openafs" | sort -u | head

run_fs "zakinko/openafs vicep-mounts-ps3"

# A read-only mount is still skipped.
umount /vicepb && mount -o ro /dev/vnd0d /vicepb
run_fs "zakinko/openafs vicep-mounts-ps3, /vicepb mounted read-only"
