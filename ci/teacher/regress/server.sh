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
cc -o rst rst.c && cc -o aio-user aio-user.c -lrt &&
    cc -o aio-dev aio-dev.c -lrt || exit 1
id regru >/dev/null 2>&1 || useradd -m -s /bin/sh regru
cp aio-user ~regru/ && chown regru ~regru/aio-user
sync
su regru -c ~regru/aio-user || r=1
# Several pieces, both directions, on a disk.
dd if=/dev/zero of=/var/tmp/regress/aio.img bs=1m count=4 2>/dev/null
vnconfig vnd3 /var/tmp/regress/aio.img &&
    { ./aio-dev /dev/rvnd3d || r=1; vnconfig -u vnd3; } || r=1
rm -f /var/tmp/regress/aio.img
# regru may look up names in d and stat the files (read_attributes,
# for files only: fi) but read nothing; f itself is 0644.
# The controls: root reads f through the snapshot, and regru can see f
# is there (lookup), so a refusal is the read being refused.
P=$(zfs list -H -o name /scene)/snapt
zfs destroy -r $P 2>/dev/null
S=/scene/snapt/.zfs/snapshot/s/d/f
set -x
if zfs create -o aclscope=directory -o aclinherit=passthrough $P &&
    mkdir /scene/snapt/d && chmod 0700 /scene/snapt/d &&
    setfacl -a 0 u:regru:x::allow /scene/snapt/d &&
    setfacl -a 0 u:regru:a:fi:allow /scene/snapt/d &&
    echo secret >/scene/snapt/d/f && chmod 0644 /scene/snapt/d/f &&
    zfs snapshot $P@s && grep -q secret $S &&
    su regru -c "test -e /scene/snapt/d/f"; then
	# Recorded, not judged: whether the snapshot lets regru look the
	# name up, as the live directory does.
	su regru -c "test -e $S" && echo "snapshot: regru can look f up" ||
	    echo "snapshot: regru cannot look f up"
	for f in /scene/snapt/d/f $S; do
		if su regru -c "cat $f" >/dev/null 2>&1; then
			echo "regru READ $f"; r=1
		else
			echo "regru kept out of $f"
		fi
	done
else
	echo "snapshot setup or its controls failed"; r=1
fi
set +x
zfs destroy -r $P
# rc.subr knows the daemon by its pid file and name; ask it.
up() { /etc/rc.d/nfsv4d onestatus >/dev/null 2>&1; }
ps -axo pid,comm,args | grep -i nfsv4 | grep -v grep
up || { echo "nfsv4d is not running"; tail -5 /var/log/nfsv4d.log; exit 1; }
# Stopped, nfsv4d cannot accept before the resets: every one of them
# is then aborted in its queue.
pid=$(ps -axo pid,args | awk '$2 ~ /nfsv4d$/ { print $1; exit }')
[ -n "$pid" ] || { echo "no nfsv4d pid"; exit 1; }
# The listen queue takes a few; that is enough to abort them all.
kill -STOP $pid
( sleep 60; kill -CONT $pid 2>/dev/null ) &
./rst 20
kill -CONT $pid; sleep 2
if up; then echo "nfsv4d alive after the resets"
else echo "nfsv4d DIED after the resets"; r=1; fi
/etc/rc.d/nfsv4d onestop; sleep 1
/etc/rc.d/nfsv4d onestart; sleep 2
if up && netstat -an -f inet | grep -q '\.2049 .*LISTEN'
then echo "nfsv4d back after a restart"
else echo "nfsv4d did NOT come back"; tail -5 /var/log/nfsv4d.log; r=1; fi
userdel -r regru
[ $r = 0 ] && echo REGRESS-SERVER-OK
exit $r
