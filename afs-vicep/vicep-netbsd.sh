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
	/usr/pkg/libexec/openafs/fileserver </dev/null >/dev/null 2>&1 &
	pid=$!
	i=0
	until grep -q 'File Server started' $L/logs/FileLog 2>/dev/null; do
		i=$((i + 1)); [ $i -lt 60 ] || break; sleep 2
	done
	sleep 2
	kill -9 $pid 2>/dev/null || true
	echo "=== $1"
	grep -E 'vicep|Partition|partition' $L/logs/FileLog || { cat $L/logs/FileLog; exit 1; }
}

run_fs "pkgsrc binary $(pkg_info -e openafs)"

# --- zakinko/openafs, built from source -----------------------------------
ftp -o /var/pkgsrc.tar.gz https://cdn.netbsd.org/pub/pkgsrc/current/pkgsrc.tar.gz
tar -xzf /var/pkgsrc.tar.gz -C /usr
ftp -o /var/pz.tar.gz https://github.com/zakinko/pkgsrc-zakinko/archive/refs/heads/main.tar.gz
mkdir -p /usr/pkgsrc/zakinko
tar -xzf /var/pz.tar.gz -C /var
cp -R /var/pkgsrc-zakinko-main/openafs /usr/pkgsrc/zakinko/
cd /usr/pkgsrc/zakinko/openafs
grep -n 'PKGREVISION' Makefile
grep partition distinfo
# pkgsrc refuses to build with PKG_PATH set.
BINSITE=${PKG_PATH%/All}
unset PKG_PATH
make MAKE_JOBS=4 DEPENDS_TARGET=bin-install BINPKG_SITES="$BINSITE" \
    PKG_DEVELOPER=yes package > /var/build.log 2>&1 || { tail -60 /var/build.log; exit 1; }
tail -3 /var/build.log
grep -c getmntinfo work/openafs-*/src/vol/partition.c
bos shutdown localhost -wait -localauth
pkg_delete openafs
PKG_PATH=$BINSITE/All pkg_add /usr/pkgsrc/packages/All/openafs-1.8.16.1nb1.tgz
pkg_info -I openafs
bos startup localhost -localauth
sleep 10

run_fs "zakinko/openafs $(pkg_info -e openafs)"

# A read-only mount is still skipped.
umount /vicepb && mount -o ro /dev/vnd0d /vicepb
run_fs "zakinko/openafs, /vicepb mounted read-only"
