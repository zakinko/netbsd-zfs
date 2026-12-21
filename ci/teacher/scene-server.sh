#!/bin/sh
#
# On the NetBSD system under test, as root: the group-shared areas of the
# scene, and the NFSv4 server exporting them.
#
#   pool tank (a 1 GB file), users m1 and m2 in group proj, out in none
#   /tank/or/area     aclmode=passthrough: owner_rights@ with read_acl
#                     only, and the group's entry without write_acl and
#                     write_owner, both inherited
#   /tank/as/area     aclscope=directory: the group's entries on the
#                     directory only, as AFS has them
#   /tank/plain/area  the control: the group's entry alone, as today
#
# Numbers are fixed because AUTH_SYS carries numbers, and the client of
# the NFS test makes the same ones.

set -eu
export LD_LIBRARY_PATH=/lib
GRP='g:proj:rwxpDdaARWcs:fd:allow'	# no write_acl (C), no write_owner (o)

uname -a
grep -q '^proj:' /etc/group || groupadd -g 3000 proj
id m1 >/dev/null 2>&1 || useradd -u 2001 -g 100 -G proj -s /bin/sh -m m1
id m2 >/dev/null 2>&1 || useradd -u 2002 -g 100 -G proj -s /bin/sh -m m2
id out >/dev/null 2>&1 || useradd -u 2003 -g 100 -s /bin/sh -m out

modstat zfs >/dev/null 2>&1 || modload zfs
zpool version
if ! zpool list tank >/dev/null 2>&1; then
	dd if=/dev/zero of=/var/tmp/tank.img bs=1m count=1024 2>/dev/null
	zpool create -f tank /var/tmp/tank.img
fi
zfs create -o aclmode=passthrough -o aclinherit=passthrough tank/or
zfs create -o aclinherit=passthrough -o aclscope=directory tank/as
zfs create -o aclmode=passthrough -o aclinherit=passthrough tank/plain
zpool get -H feature@acl_owner_rights,feature@aclscope tank
zfs get -H aclmode,aclinherit,aclscope tank/or tank/as tank/plain

for d in /tank/or /tank/as /tank/plain; do
	mkdir $d/area
	chown root:proj $d/area
	chmod 770 $d/area
	chmod 755 $d
done
setfacl -m "owner_rights@:c:fd:allow,$GRP" /tank/or/area
setfacl -m "$GRP" /tank/plain/area
# aclscope=directory: only the directory's ACL counts, so it says what
# the group may do to the files (fdi) and to the directory itself (d).
chmod 0700 /tank/as/area
setfacl -b /tank/as/area
setfacl -a 0 g:proj:rwpdaARWcs:fdi:allow /tank/as/area
setfacl -a 0 g:proj:rwxpDaRcs:d:allow /tank/as/area
for d in or as plain; do
	echo "--- /tank/$d/area"
	getfacl -q /tank/$d/area | sed 's/^/    /'
done

# The NFSv4 server: the modules for the running kernel and the daemon
# that hands it the connections.
cat >/etc/exports <<EOT
/tank/or -maproot=root -noresvport
/tank/as -maproot=root -noresvport
/tank/plain -maproot=root -noresvport
EOT
/etc/rc.d/rpcbind onestart >/dev/null 2>&1 || :
if [ -f /var/run/mountd.pid ]; then
	kill -HUP "$(cat /var/run/mountd.pid)"
else
	/usr/sbin/mountd
fi
/etc/rc.d/nfsv4d onestart
sleep 2
modstat | grep -E '^(xdr|oncrpc|nfsv4|zfs)[[:space:]]'
netstat -an -f inet | grep '\.2049 '
echo SCENE-SERVER-READY
