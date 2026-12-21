#!/bin/sh
#
# On the system under test, as root: kern/60104.  Configure and
# unconfigure vnd0 over and over while race.c (the program of the
# report) opens and closes its nodes from many threads, as the import
# scan of zpool(8) does.  A kernel without the fix panics in a minute or
# so; the check is that this one is still up, with the same boot time.
#
#   vnd-race.sh DIR	(where vnd-race.c is)

set -eu
D=$1
cd "$D"
cc -O2 -pthread -o race vnd-race.c
boot=$(sysctl -n kern.boottime)
dd if=/dev/zero of=/var/tmp/vnd-race.img bs=1m count=16 2>/dev/null
./race 4000000 /dev/vnd0a /dev/vnd0d /dev/rvnd0a /dev/rvnd0d /dev/vnd0e /dev/rvnd0e \
    >race.log 2>&1 &
rp=$!
n=0
while [ $n -lt 300 ] && kill -0 $rp 2>/dev/null; do
	vnconfig vnd0 /var/tmp/vnd-race.img 2>/dev/null || :
	vnconfig -u vnd0 2>/dev/null || :
	n=$((n + 1))
done
wait $rp || :
tail -3 race.log
rm -f /var/tmp/vnd-race.img
echo "configure/unconfigure cycles: $n"
[ "$(sysctl -n kern.boottime)" = "$boot" ] && echo VND-RACE-OK
