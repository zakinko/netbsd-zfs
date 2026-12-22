#!/bin/sh
#
# On the NetBSD system under test, as root: the group-shared areas of the
# scene, and the NFSv4 server exporting them.
#
#   /scene, a file system in the pool of the root or of the first pool
#   there is, or a pool scene on a 1 GB file under /var/db
#   users m1 and m2 in group scnproj, out in none (uids 2901-2903, gid
#   3900, away from the ones a site would use first)
#   /scene/or/area    aclmode=passthrough: owner_rights@ with read_acl
#                     only, and the group's entry without write_acl and
#                     write_owner, both inherited
#   /scene/as/area    aclscope=directory: the group's entries on the
#                     directory only, as AFS has them
#   /scene/plain/area the control: the group's entry alone, as today
#
# Numbers are fixed because AUTH_SYS carries numbers, and the client of
# the NFS test makes the same ones.  It can be run again: what exists is
# left as it is.  /etc/exports gets its lines added, not replaced.

set -eu
export LD_LIBRARY_PATH=/lib
GRP='g:scnproj:rwxpDdaARWcs:fd:allow'	# no write_acl (C), no write_owner (o)

uname -a
grep -q '^scnproj:' /etc/group || groupadd -g 3900 scnproj
id m1 >/dev/null 2>&1 || useradd -u 2901 -g 100 -G scnproj -s /bin/sh -m m1
id m2 >/dev/null 2>&1 || useradd -u 2902 -g 100 -G scnproj -s /bin/sh -m m2
id out >/dev/null 2>&1 || useradd -u 2903 -g 100 -s /bin/sh -m out

modstat zfs 2>/dev/null | grep -q '^zfs[[:space:]]' || modload zfs
zpool version
# Scan every disk's labels (zpool reads them with pread: NO_AIO).
zpool import -d /dev 2>&1 | head -5 || :
echo "zpool import scan: done"
# In a pool there is already (rpool first): a pool on a file inside
# another pool is asking for trouble.  Otherwise a pool scene on a file.
POOL=$(zpool list -H -o name rpool 2>/dev/null || zpool list -H -o name 2>/dev/null | head -1)
if [ -z "$POOL" ]; then
	if [ ! -f /var/db/scene-pool.img ]; then
		dd if=/dev/zero of=/var/db/scene-pool.img.tmp bs=1m count=1024 2>/dev/null
		mv /var/db/scene-pool.img.tmp /var/db/scene-pool.img
	fi
	zpool import -d /var/db scene 2>/dev/null ||
	    zpool create -m none scene /var/db/scene-pool.img
	POOL=scene
fi
P=$POOL/scene
zfs list $P >/dev/null 2>&1 || zfs create -o mountpoint=/scene $P
zpool history $POOL | head -5
zpool get -H all $POOL | grep feature@ | awk '{print $2, $3}' | tr '\n' ' '; echo
# The installer should have made rpool with every feature enabled;
# fail rather than paper over it.
f=$(zpool get -H -o value feature@acl_owner_rights $POOL)
if [ "$f" != enabled ] && [ "$f" != active ]; then
	echo "feature@acl_owner_rights is disabled on $POOL"
	exit 1
fi
zfs list $P/or >/dev/null 2>&1 ||
    zfs create -o aclmode=passthrough -o aclinherit=passthrough $P/or
zfs list $P/as >/dev/null 2>&1 ||
    zfs create -o aclinherit=passthrough -o aclscope=directory $P/as
zfs list $P/plain >/dev/null 2>&1 ||
    zfs create -o aclmode=passthrough -o aclinherit=passthrough $P/plain
zpool get -H all $POOL | grep -E 'feature@(acl_owner_rights|aclscope)' || :
zfs get -H aclmode,aclinherit,aclscope $P/or $P/as $P/plain

for d in /scene/or /scene/as /scene/plain; do
	mkdir -p $d/area
	chown root:scnproj $d/area
	chmod 770 $d/area
	chmod 755 $d
done
setfacl -m "owner_rights@:c:fd:allow,$GRP" /scene/or/area
setfacl -m "$GRP" /scene/plain/area
# aclscope=directory: only the directory's ACL counts, so it says what
# the group may do to the files (fdi) and to the directory itself (d).
chmod 0700 /scene/as/area
setfacl -b /scene/as/area
chmod 0700 /scene/as/area
setfacl -a 0 g:scnproj:rwpdaARWcs:fdi:allow /scene/as/area
setfacl -a 0 g:scnproj:rwxpDaRcs:d:allow /scene/as/area
for d in or as plain; do
	echo "--- /scene/$d/area"
	getfacl -q /scene/$d/area | sed 's/^/    /'
done

# The NFSv4 server: the modules for the running kernel and the daemon
# that hands it the connections.
# -noresvport: the client comes through a forwarded port, so it is only
# for this host: -network 127.0.0.1.  Root is not mapped, and nothing
# set-id runs from these datasets.
zfs set setuid=off $P
for d in or as plain; do
	grep -q "^/scene/$d " /etc/exports 2>/dev/null ||
	    echo "/scene/$d -noresvport -network 127.0.0.1 -mask 255.255.255.255" >>/etc/exports
done
/etc/rc.d/rpcbind onestart >/dev/null 2>&1 || :
if [ -f /var/run/mountd.pid ]; then
	kill -HUP "$(cat /var/run/mountd.pid)"
else
	/usr/sbin/mountd
fi
/etc/rc.d/nfsv4d onestart
sleep 2
tail -5 /var/log/nfsv4d.log 2>/dev/null || :
modstat | grep -E '^(xdr|oncrpc|nfsv4|zfs)[[:space:]]'
netstat -an -f inet | grep '\.2049 '
echo SCENE-SERVER-READY
