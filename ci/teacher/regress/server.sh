#!/bin/sh
#
# On the system under test, as root, after scene-server.sh has started
# nfsv4d: the regressions found in review.
#
#   aio as an ordinary user on a device must not panic and must read
#   the right data;
#   under aclscope=directory a file the directory keeps from a user must
#   stay kept from them in a snapshot;
#   connections reset before accept must not stop nfsv4d, and nfsv4d
#   must come back after a restart.
#
#   server.sh DIR    (DIR holds rst.c and aio-user.c)

PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH
cd "$1" || exit 1
r=0
cc -o rst rst.c && cc -o aio-user aio-user.c -lrt || exit 1
id regru >/dev/null 2>&1 || useradd -m -s /bin/sh regru
cp aio-user ~regru/ && chown regru ~regru/aio-user
sync
su regru -c ~regru/aio-user || r=1
# regru may look up names in d but read nothing; f itself is 0644.
P=$(zfs list -H -o name /scene)/snapt
zfs destroy -r $P 2>/dev/null
zfs create -o aclscope=directory -o aclinherit=passthrough $P
mkdir /scene/snapt/d; chmod 0700 /scene/snapt/d
setfacl -a 0 u:regru:x::allow /scene/snapt/d
echo secret >/scene/snapt/d/f; chmod 0644 /scene/snapt/d/f
zfs snapshot $P@s
if su regru -c "cat /scene/snapt/d/f" >/dev/null 2>&1; then
	echo "live: regru READ the file"; r=1
else
	echo "live: regru kept out"
fi
if su regru -c "cat /scene/snapt/.zfs/snapshot/s/d/f" >/dev/null 2>&1; then
	echo "snapshot: regru READ the file"; r=1
else
	echo "snapshot: regru kept out"
fi
zfs destroy -r $P
pgrep -x nfsv4d >/dev/null || { echo "nfsv4d is not running"; exit 1; }
./rst 300; sleep 2
if pgrep -x nfsv4d >/dev/null; then echo "nfsv4d alive after the resets"
else echo "nfsv4d DIED after the resets"; r=1; fi
/etc/rc.d/nfsv4d onestop; sleep 1
/etc/rc.d/nfsv4d onestart; sleep 2
if pgrep -x nfsv4d >/dev/null && netstat -an -f inet | grep -q '\.2049 .*LISTEN'
then echo "nfsv4d back after a restart"
else echo "nfsv4d did NOT come back"; tail -5 /var/log/nfsv4d.log; r=1; fi
userdel -r regru
[ $r = 0 ] && echo REGRESS-SERVER-OK
exit $r
