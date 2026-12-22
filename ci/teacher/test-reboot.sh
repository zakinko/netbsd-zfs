#!/bin/bash
#
# After the scene, with "ssh netbsd" reaching an installed root on ZFS:
# record rpool's acl_owner_rights, reboot, and check that the system
# comes back with its root in rpool.  The boot loader reads only the
# FFS boot partition, so the pool's features should not matter to it;
# this is what shows it.
#
#   test-reboot.sh OUT

set -u
OUT=$1
P='PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH;'
ssh netbsd "$P zpool get -H feature@acl_owner_rights rpool; sysctl -n kern.boottime" \
    >"$OUT/reboot-before.txt" 2>&1
cat "$OUT/reboot-before.txt"
ssh netbsd "$P shutdown -r now" || :
sleep 20
i=0
until ssh -o ConnectTimeout=5 netbsd "$P sysctl -n kern.boottime" \
    >"$OUT/reboot-bt.txt" 2>/dev/null &&
    ! cmp -s "$OUT/reboot-bt.txt" <(tail -1 "$OUT/reboot-before.txt") 2>/dev/null; do
	i=$((i + 1))
	[ $i -lt 60 ] || { echo "did not come back"; exit 1; }
	sleep 5
done
ssh netbsd "$P uname -r; mount | grep ' on / '; zpool get -H feature@acl_owner_rights rpool; getfacl /scene/or/area | head -3" \
    2>&1 | tee "$OUT/reboot-after.txt"
grep -q ' on / type zfs' "$OUT/reboot-after.txt" &&
    grep -qE 'acl_owner_rights[[:space:]]+(enabled|active)' "$OUT/reboot-after.txt" &&
    echo REBOOT-OK
