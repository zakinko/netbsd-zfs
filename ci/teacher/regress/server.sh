#!/bin/sh
#
# On the system under test, as root, after scene-server.sh has started
# nfsv4d: the regressions found in review.
#
#   aio as an ordinary user on a device must not panic and must read
#   the right data;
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
